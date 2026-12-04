import AppKit
import IOKit.pwr_mgt
import OSLog

/// Request display sleep without writing a brightness value or an ambient-light preference.
@MainActor
final class LidDisplayController {
    struct Snapshot {
        let closed: Bool?
        let internalAsleep: Bool?
        let hasOtherDisplays: Bool
    }

    private let snapshot: @MainActor () -> Snapshot
    private let sleep: @MainActor (@escaping @MainActor (Bool) -> Void) -> Void
    private let wake: @MainActor () -> Void
    private let observe: @MainActor (@escaping @MainActor () -> Void) -> AnyObject?
    private let settle: Duration
    private var observation: AnyObject?
    private var pending: Task<Void, Never>?
    private var enabled = false
    private var sleepInFlight = false
    private var didRequestDisplaySleep = false
    private var justCompletedDisplaySleep = false
    private var attempts = 0
    nonisolated private static let logger = Logger(subsystem: "NotchNotes", category: "LidDisplay")

    init(snapshot: @escaping @MainActor () -> Snapshot = LidDisplayObservation.snapshot,
         sleep: @escaping @MainActor (@escaping @MainActor (Bool) -> Void) -> Void = LidDisplayController.sleepDisplay,
         wake: @escaping @MainActor () -> Void = LidDisplayController.wakeDisplay,
         observe: @escaping @MainActor (@escaping @MainActor () -> Void) -> AnyObject? = { LidDisplayObservation($0) },
         settle: Duration = .milliseconds(400)) {
        self.snapshot = snapshot
        self.sleep = sleep
        self.wake = wake
        self.observe = observe
        self.settle = settle
    }

    func setEnabled(_ value: Bool) {
        if value && !enabled { attempts = 0 }
        enabled = value
        if value && observation == nil {
            observation = observe { [weak self] in self?.scheduleCheck() }
        }
        scheduleCheck()
    }

    private func scheduleCheck() {
        pending?.cancel()
        if !enabled && !didRequestDisplaySleep && !sleepInFlight {
            observation = nil
            return
        }
        pending = Task { [weak self, settle] in
            do { try await Task.sleep(for: settle) } catch { return }
            self?.check()
        }
    }

    private func check() {
        guard !sleepInFlight else { return }
        let state = snapshot()
        if justCompletedDisplaySleep {
            justCompletedDisplaySleep = false
            if state.hasOtherDisplays {
                // pmset displaysleepnow is global and may have turned off an external or
                // virtual display connected while the command was in flight.
                didRequestDisplaySleep = false
                attempts = 0
                wake()
                if !enabled { observation = nil }
                return
            }
        }
        guard let closed = state.closed else { return }
        if !closed {
            // The internal display may briefly disappear during reconfiguration.
            // Keep observing until macOS publishes its state again.
            if didRequestDisplaySleep && state.internalAsleep == nil && !state.hasOtherDisplays { return }
            // Opening the lid normally wakes the panel. Only help if it is still
            // asleep after our own request. The OS owns the brightness on wake.
            if didRequestDisplaySleep && state.internalAsleep == true && !state.hasOtherDisplays { wake() }
            didRequestDisplaySleep = false
            attempts = 0
            if !enabled { observation = nil }
            return
        }
        // pmset's display-sleep request is global. In docked or remote-display
        // configurations let macOS manage the built-in panel independently.
        guard enabled else { return }
        if state.hasOtherDisplays {
            attempts = 0
            return
        }
        if state.internalAsleep == true {
            attempts = 0
            return
        }
        guard state.internalAsleep == false, attempts < 2 else { return }
        attempts += 1
        sleepInFlight = true
        sleep { [weak self] succeeded in
            guard let self else { return }
            self.sleepInFlight = false
            self.didRequestDisplaySleep = self.didRequestDisplaySleep || succeeded
            if succeeded { self.justCompletedDisplaySleep = true }
            // Re-read physical state even if the lid opened or an external display
            // connected while pmset was running.
            self.scheduleCheck()
        }
    }

    static func sleepDisplay(completion: @escaping @MainActor (Bool) -> Void) {
        let process = Process()
        let diagnostic = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["displaysleepnow"]
        process.standardError = diagnostic
        process.terminationHandler = { child in
            // pmset can print a display-server failure and still exit zero.
            defer { try? diagnostic.fileHandleForReading.close() }
            let message = diagnostic.fileHandleForReading.readDataToEndOfFile()
            let ok = child.terminationStatus == 0 && message.isEmpty
            if !ok { logger.error("Display sleep request failed: \(String(decoding: message, as: UTF8.self), privacy: .public)") }
            Task { @MainActor in completion(ok) }
        }
        do {
            try process.run()
            // A wedged display server must not hold the controller in flight
            // indefinitely. pmset is our own short-lived, unprivileged child.
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) {
                if process.isRunning { process.terminate() }
            }
        } catch {
            logger.error("Could not launch display sleep request: \(error.localizedDescription)")
            completion(false)
        }
    }

    static func wakeDisplay() {
        var assertion = IOPMAssertionID(0)
        let result = IOPMAssertionDeclareUserActivity("NotchNotes lid opened" as CFString,
                                                      kIOPMUserActiveLocal, &assertion)
        if result == kIOReturnSuccess { IOPMAssertionRelease(assertion) }
    }
}

private final class LidDisplayObservation {
    private let changed: @MainActor () -> Void
    private var port: IONotificationPortRef?
    private var notification: io_object_t = 0
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var fallback: Timer?

    @MainActor init(_ changed: @escaping @MainActor () -> Void) {
        self.changed = changed
        let root = Self.rootDomain()
        if root != 0 {
            defer { IOObjectRelease(root) }
            port = IONotificationPortCreate(kIOMainPortDefault)
            if let port {
                IONotificationPortSetDispatchQueue(port, .main)
                let result = IOServiceAddInterestNotification(port, root, kIOGeneralInterest, { ref, _, type, _ in
                    // kIOPMMessageClamshellStateChange is a C function-like macro.
                    guard type == (0xe0000000 | (13 << 14) | 0x100), let ref else { return }
                    MainActor.assumeIsolated {
                        Unmanaged<LidDisplayObservation>.fromOpaque(ref).takeUnretainedValue().changed()
                    }
                }, Unmanaged.passUnretained(self).toOpaque(), &notification)
                if result != KERN_SUCCESS { notification = 0 }
            }
        }
        if notification == 0 && root != 0 {
            fallback = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
                MainActor.assumeIsolated { changed() }
            }
        }
        for (center, name) in [(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification),
                               (NSWorkspace.shared.notificationCenter, NSWorkspace.screensDidSleepNotification),
                               (NSWorkspace.shared.notificationCenter, NSWorkspace.screensDidWakeNotification)] {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { changed() }
            }
            observers.append((center, observer))
        }
    }

    deinit {
        fallback?.invalidate()
        for (center, observer) in observers { center.removeObserver(observer) }
        if notification != 0 { IOObjectRelease(notification) }
        if let port { IONotificationPortDestroy(port) }
    }

    private static func rootDomain() -> io_registry_entry_t {
        IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    }

    static func snapshot() -> LidDisplayController.Snapshot {
        let root = rootDomain()
        var closed: Bool?
        if root != 0 {
            closed = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString,
                                                     kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
            IOObjectRelease(root)
        }
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success,
              count < ids.count else {
            return .init(closed: closed, internalAsleep: nil, hasOtherDisplays: true)
        }
        let online = ids.prefix(Int(count))
        let internalID = online.first { CGDisplayIsBuiltin($0) != 0 }
        return .init(closed: closed, internalAsleep: internalID.map { CGDisplayIsAsleep($0) != 0 },
                     hasOtherDisplays: online.contains { CGDisplayIsBuiltin($0) == 0 })
    }
}
