import AppKit
import Combine
import CoreGraphics
import Foundation

enum TriggerMode: String, CaseIterable, Identifiable {
    case hover
    case click
    case menuBar

    var id: String { rawValue }

    var title: String {
        title(for: .english)
    }

    func title(for language: AppLanguage) -> String {
        AppStrings(language: language).triggerModeTitle(self)
    }

    var systemImage: String {
        switch self {
        case .hover:
            return "cursorarrow.motionlines"
        case .click:
            return "cursorarrow.click.2"
        case .menuBar:
            return "menubar.rectangle"
        }
    }
}

enum DrawerSizePreset: String, CaseIterable, Identifiable, Sendable {
    case small
    case medium
    case large
    case custom

    var id: String { rawValue }

    var title: String {
        title(for: .english)
    }

    func title(for language: AppLanguage) -> String {
        AppStrings(language: language).drawerSizePresetTitle(self)
    }

    var referenceSize: NSSize? {
        switch self {
        case .small:
            return NSSize(width: 420, height: 340)
        case .medium:
            return NSSize(width: 480, height: 408)
        case .large:
            return NSSize(width: 620, height: 540)
        case .custom:
            return nil
        }
    }

    var systemImage: String {
        switch self {
        case .small:
            return "rectangle.compress.vertical"
        case .medium:
            return "rectangle"
        case .large:
            return "rectangle.expand.vertical"
        case .custom:
            return "slider.horizontal.3"
        }
    }
}

enum DrawerSizeBounds {
    static let minWidth: CGFloat = 400
    static let maxWidth: CGFloat = 1200
    static let minHeight: CGFloat = 300
    static let maxHeight: CGFloat = 900
    static let defaultCustomWidth: CGFloat = 480
    static let defaultCustomHeight: CGFloat = 408

    static func clampWidth(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return defaultCustomWidth }
        return min(max(value.rounded(), minWidth), maxWidth)
    }

    static func clampHeight(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return defaultCustomHeight }
        return min(max(value.rounded(), minHeight), maxHeight)
    }
}

struct DrawerSizePreference: Equatable, Sendable {
    let preset: DrawerSizePreset
    let customSize: NSSize

    static let defaultPreference = DrawerSizePreference(
        preset: .medium,
        customSize: NSSize(
            width: DrawerSizeBounds.defaultCustomWidth,
            height: DrawerSizeBounds.defaultCustomHeight
        )
    )

    static func parseCustomSize(widthText: String, heightText: String) -> NSSize? {
        guard let rawWidth = parseDimension(widthText),
              let rawHeight = parseDimension(heightText),
              rawWidth > 0,
              rawHeight > 0 else {
            return nil
        }
        return NSSize(
            width: DrawerSizeBounds.clampWidth(rawWidth),
            height: DrawerSizeBounds.clampHeight(rawHeight)
        )
    }

    private static func parseDimension(_ rawText: String) -> CGFloat? {
        var trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for suffix in ["pt", "px"] where trimmed.hasSuffix(suffix) {
            trimmed = String(trimmed.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !trimmed.isEmpty, let value = Double(trimmed), value.isFinite else {
            return nil
        }
        return CGFloat(value)
    }
}

enum DisplaySelection: Equatable, Sendable {
    case followPointer
    case fixed(CGDirectDisplayID)
}

@MainActor
final class AppSettingsStore: ObservableObject {
    @Published var triggerMode: TriggerMode {
        didSet {
            defaults.set(triggerMode.rawValue, forKey: Self.triggerModeKey)
        }
    }
    @Published var selectedDisplayID: CGDirectDisplayID? {
        didSet {
            if let selectedDisplayID {
                defaults.set(Int(selectedDisplayID), forKey: Self.selectedDisplayIDKey)
            } else {
                defaults.removeObject(forKey: Self.selectedDisplayIDKey)
            }
        }
    }
    @Published var drawerSizePreset: DrawerSizePreset {
        didSet {
            defaults.set(drawerSizePreset.rawValue, forKey: Self.drawerSizePresetKey)
            publishDrawerSizePreferenceIfNeeded()
        }
    }
    @Published var customDrawerWidth: CGFloat {
        didSet {
            let clamped = DrawerSizeBounds.clampWidth(customDrawerWidth)
            if customDrawerWidth != clamped {
                customDrawerWidth = clamped
                return
            }
            defaults.set(Double(clamped), forKey: Self.customDrawerWidthKey)
            publishDrawerSizePreferenceIfNeeded()
        }
    }
    @Published var customDrawerHeight: CGFloat {
        didSet {
            let clamped = DrawerSizeBounds.clampHeight(customDrawerHeight)
            if customDrawerHeight != clamped {
                customDrawerHeight = clamped
                return
            }
            defaults.set(Double(clamped), forKey: Self.customDrawerHeightKey)
            publishDrawerSizePreferenceIfNeeded()
        }
    }
    @Published private(set) var drawerSizePreference: DrawerSizePreference
    @Published var language: AppLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: Self.languageKey)
        }
    }
    @Published private(set) var isKeepingAwake = false
    @Published private(set) var isUsingExternalKeepAwake = false
    @Published private(set) var isChangingKeepAwake = false
    @Published private(set) var keepAwakeErrorMessage: String?
    @Published private(set) var keepAwakeNeedsApproval = false
    @Published private(set) var isLaunchAtLoginEnabled = false
    @Published private(set) var launchAtLoginErrorMessage: String?
    @Published private(set) var launchAtLoginNeedsApproval = false

    private static let triggerModeKey = "notchNotes.triggerMode"
    private static let selectedDisplayIDKey = "notchNotes.selectedDisplayID"
    private static let drawerSizePresetKey = "notchNotes.drawerSizePreset"
    private static let customDrawerWidthKey = "notchNotes.customDrawerWidth"
    private static let customDrawerHeightKey = "notchNotes.customDrawerHeight"
    private static let languageKey = "notchNotes.language"
    private static let ownsSleepDisabledKey = "notchNotes.ownsSleepDisabled"
    private static let completedSleepGuardMigrationKey = "notchNotes.completedPrivilegedSleepGuardMigrationV1"
    private let defaults: UserDefaults
    private let systemSleepGuard: any SystemSleepGuardControlling
    private let injectedSleepDisabledState: (() -> Bool?)?
    private let launchAtLoginController: any LaunchAtLoginControlling
    private var keepAwakeTask: Task<Void, Never>?
    private var externalKeepAwakeTask: Task<Void, Never>?
    private var keepAwakeActivity: KeepAwakeActivity?
    private var applicationDidBecomeActiveCancellable: AnyCancellable?
    private var isBatchUpdatingDrawerSize = false
    private var needsSleepRecoveryAfterLaunch = false
    private var needsLegacySleepRecovery = false

    var strings: AppStrings {
        AppStrings(language: language)
    }

    var displaySelection: DisplaySelection {
        get {
            selectedDisplayID.map(DisplaySelection.fixed) ?? .followPointer
        }
        set {
            switch newValue {
            case .followPointer:
                selectedDisplayID = nil
            case let .fixed(displayID):
                selectedDisplayID = displayID
            }
        }
    }

    func setCustomDrawerSize(width: CGFloat, height: CGFloat) {
        let clampedWidth = DrawerSizeBounds.clampWidth(width)
        let clampedHeight = DrawerSizeBounds.clampHeight(height)
        isBatchUpdatingDrawerSize = true
        customDrawerWidth = clampedWidth
        customDrawerHeight = clampedHeight
        drawerSizePreset = .custom
        isBatchUpdatingDrawerSize = false
        publishDrawerSizePreferenceIfNeeded()
    }

    private func publishDrawerSizePreferenceIfNeeded() {
        guard !isBatchUpdatingDrawerSize else { return }
        let next = DrawerSizePreference(
            preset: drawerSizePreset,
            customSize: NSSize(width: customDrawerWidth, height: customDrawerHeight)
        )
        if drawerSizePreference != next {
            drawerSizePreference = next
        }
    }

    var canConfigureLaunchAtLogin: Bool {
        launchAtLoginController.canConfigure
    }

    init(
        defaults: UserDefaults = .standard,
        systemSleepGuard: (any SystemSleepGuardControlling)? = nil,
        sleepDisabledState: (() -> Bool?)? = nil,
        launchAtLoginController: (any LaunchAtLoginControlling)? = nil,
        preferredLanguages: [String] = Bundle.main.bundleURL.pathExtension == "app"
            ? Locale.preferredLanguages
            : ["en"]
    ) {
        self.defaults = defaults
        self.systemSleepGuard = systemSleepGuard ?? SystemSleepGuard()
        self.injectedSleepDisabledState = sleepDisabledState
        self.launchAtLoginController = launchAtLoginController ?? LaunchAtLoginController()

        let rawMode = defaults.string(forKey: Self.triggerModeKey)
        triggerMode = rawMode.flatMap(TriggerMode.init(rawValue:)) ?? .hover
        selectedDisplayID = (defaults.object(forKey: Self.selectedDisplayIDKey) as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) }
        let initialPreset = defaults.string(forKey: Self.drawerSizePresetKey)
            .flatMap(DrawerSizePreset.init(rawValue:)) ?? .medium
        let storedCustomWidth = (defaults.object(forKey: Self.customDrawerWidthKey) as? NSNumber)
            .map { CGFloat($0.doubleValue) } ?? DrawerSizeBounds.defaultCustomWidth
        let storedCustomHeight = (defaults.object(forKey: Self.customDrawerHeightKey) as? NSNumber)
            .map { CGFloat($0.doubleValue) } ?? DrawerSizeBounds.defaultCustomHeight
        let clampedWidth = DrawerSizeBounds.clampWidth(storedCustomWidth)
        let clampedHeight = DrawerSizeBounds.clampHeight(storedCustomHeight)
        drawerSizePreset = initialPreset
        customDrawerWidth = clampedWidth
        customDrawerHeight = clampedHeight
        drawerSizePreference = DrawerSizePreference(
            preset: initialPreset,
            customSize: NSSize(width: clampedWidth, height: clampedHeight)
        )
        language = defaults.string(forKey: Self.languageKey)
            .flatMap(AppLanguage.init(rawValue:))
            ?? AppLanguage.defaultLanguage(forPreferredLanguages: preferredLanguages)

        let needsOwnedStateRecovery = defaults.bool(forKey: Self.ownsSleepDisabledKey)
        needsLegacySleepRecovery = needsOwnedStateRecovery
            && !defaults.bool(forKey: Self.completedSleepGuardMigrationKey)

        if needsOwnedStateRecovery {
            isKeepingAwake = currentSleepDisabledState() == true
            needsSleepRecoveryAfterLaunch = true
        } else {
            defaults.set(true, forKey: Self.completedSleepGuardMigrationKey)
            defaults.set(false, forKey: Self.ownsSleepDisabledKey)
        }
        self.systemSleepGuard.onUnexpectedStop = { [weak self] failure in
            guard let self else { return }
            self.stopKeepingAwake()
            self.keepAwakeErrorMessage = failure?.message ?? self.strings.keepAwakeDisconnectedMessage
        }
        refreshLaunchAtLoginState()
        applicationDidBecomeActiveCancellable = NotificationCenter.default
            .publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                if Thread.isMainThread {
                    MainActor.assumeIsolated {
                        self?.refreshLaunchAtLoginState()
                    }
                } else {
                    Task { @MainActor [weak self] in
                        self?.refreshLaunchAtLoginState()
                    }
                }
            }
    }

    func recoverSleepAfterLaunchIfNeeded() {
        guard needsSleepRecoveryAfterLaunch, keepAwakeTask == nil else { return }

        needsSleepRecoveryAfterLaunch = false
        isChangingKeepAwake = true
        keepAwakeTask = Task { [weak self] in
            await self?.recoverSleepAfterUnexpectedExit()
        }
    }

    func toggleKeepAwake() {
        guard !isChangingKeepAwake else { return }

        if isKeepingAwake {
            stopKeepingAwake()
        } else {
            requestKeepAwake()
        }
    }

    func stopKeepingAwake() {
        endKeepAwakeActivity()
        if isUsingExternalKeepAwake {
            endExternalKeepAwake()
            return
        }

        let wasIdle = keepAwakeTask == nil
            && !isKeepingAwake
            && !isChangingKeepAwake
            && !systemSleepGuard.isRunning
            && !defaults.bool(forKey: Self.ownsSleepDisabledKey)
            && !needsLegacySleepRecovery
            && !needsSleepRecoveryAfterLaunch
        if wasIdle {
            return
        }

        keepAwakeTask?.cancel()
        keepAwakeTask = nil
        systemSleepGuard.requestStop()
        isChangingKeepAwake = true

        keepAwakeTask = Task { [weak self] in
            guard let self else { return }
            let didStop = await self.systemSleepGuard.resetSleepIfNeeded(includingLegacyState: self.needsLegacySleepRecovery)
            await self.finishSleepRecovery(didReset: didStop)
        }
    }

    func dismissKeepAwakeError() {
        keepAwakeErrorMessage = nil
        keepAwakeNeedsApproval = false
    }

    func openKeepAwakeApprovalSettings() {
        dismissKeepAwakeError()
        SystemSleepGuard.openApprovalSettings()
    }

    func setLaunchAtLoginEnabled(_ enabled: Bool) {
        dismissLaunchAtLoginError()

        guard canConfigureLaunchAtLogin else {
            isLaunchAtLoginEnabled = false
            if enabled {
                launchAtLoginErrorMessage = LaunchAtLoginError.notPackaged.userMessage(for: language)
            }
            return
        }

        do {
            if enabled {
                try launchAtLoginController.register()
            } else {
                try launchAtLoginController.unregister()
            }
        } catch {
            refreshLaunchAtLoginState()
            if let launchError = error as? LaunchAtLoginError {
                launchAtLoginNeedsApproval = launchError == .approvalRequired
                launchAtLoginErrorMessage = launchError.userMessage(for: language)
            } else {
                launchAtLoginNeedsApproval = launchAtLoginController.status == .requiresApproval
                launchAtLoginErrorMessage = error.localizedDescription
            }
            return
        }

        refreshLaunchAtLoginState()
        if enabled, launchAtLoginController.status == .requiresApproval {
            launchAtLoginNeedsApproval = true
            launchAtLoginErrorMessage = LaunchAtLoginError.approvalRequired.userMessage(for: language)
        }
    }

    func toggleLaunchAtLogin() {
        setLaunchAtLoginEnabled(!isLaunchAtLoginEnabled)
    }

    func refreshLaunchAtLoginState() {
        let status = launchAtLoginController.status
        let isEnabled = canConfigureLaunchAtLogin && status.isEnabled
        if isLaunchAtLoginEnabled != isEnabled {
            isLaunchAtLoginEnabled = isEnabled
        }
        if isEnabled, launchAtLoginNeedsApproval {
            dismissLaunchAtLoginError()
        }
    }

    func dismissLaunchAtLoginError() {
        launchAtLoginErrorMessage = nil
        launchAtLoginNeedsApproval = false
    }

    func openLaunchAtLoginApprovalSettings() {
        dismissLaunchAtLoginError()
        launchAtLoginController.openApprovalSettings()
    }

    private func requestKeepAwake(checkExternalState: Bool = true) {
        guard !systemSleepGuard.isRunning else { return }
        beginKeepAwakeActivity()

        isChangingKeepAwake = true
        keepAwakeErrorMessage = nil
        keepAwakeNeedsApproval = false

        if checkExternalState, !defaults.bool(forKey: Self.ownsSleepDisabledKey), currentSleepDisabledState() == true {
            beginExternalKeepAwake()
            return
        }

        do {
            try systemSleepGuard.start()
        } catch {
            endKeepAwakeActivity()
            setOwnsSleepDisabled(false)
            isChangingKeepAwake = false
            if let guardError = error as? SystemSleepGuardError {
                keepAwakeNeedsApproval = guardError == .approvalRequired
                keepAwakeErrorMessage = guardError.userMessage(for: language)
            } else {
                keepAwakeErrorMessage = error.localizedDescription
            }
            return
        }

        keepAwakeTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.systemSleepGuard.waitUntilReady()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                let didReset = await self.systemSleepGuard.resetSleepIfNeeded()
                guard !Task.isCancelled else { return }
                let externalSleepRemainsDisabled = didReset
                    ? await self.asyncSleepDisabledState() == true
                    : false
                guard !Task.isCancelled else { return }
                self.setOwnsSleepDisabled(false)
                self.keepAwakeTask = nil
                // Another app may have enabled sleep prevention while our
                // helper was starting. Only join after owned cleanup succeeds.
                if didReset, externalSleepRemainsDisabled {
                    self.beginExternalKeepAwake()
                    return
                }
                self.endKeepAwakeActivity()
                self.isKeepingAwake = false
                self.isChangingKeepAwake = false
                if let sleepGuardError = error as? SystemSleepGuardError {
                    self.keepAwakeNeedsApproval = sleepGuardError == .approvalRequired
                    self.keepAwakeErrorMessage = sleepGuardError.userMessage(for: self.language)
                } else {
                    self.keepAwakeErrorMessage = error.localizedDescription
                }
                return
            }

            guard !Task.isCancelled else { return }

            self.setOwnsSleepDisabled(true)

            self.isKeepingAwake = true
            self.isChangingKeepAwake = false
            self.keepAwakeTask = nil
        }
    }

    private func beginExternalKeepAwake() {
        beginKeepAwakeActivity()
        setOwnsSleepDisabled(false)
        isUsingExternalKeepAwake = true
        isKeepingAwake = true
        isChangingKeepAwake = false
        keepAwakeErrorMessage = nil
        keepAwakeNeedsApproval = false
        externalKeepAwakeTask?.cancel()
        externalKeepAwakeTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) }
                catch { return }
                guard let self, self.isUsingExternalKeepAwake else { return }
                await self.refreshExternalKeepAwakeState()
            }
        }
    }

    func refreshExternalKeepAwakeState() async {
        guard isUsingExternalKeepAwake else { return }
        let isDisabled = await asyncSleepDisabledState()
        guard !Task.isCancelled, isUsingExternalKeepAwake, isDisabled == false else { return }
        endExternalKeepAwake()
        // The helper checks the current power state again before claiming it.
        requestKeepAwake(checkExternalState: false)
    }

    private func currentSleepDisabledState() -> Bool? {
        if let injectedSleepDisabledState { return injectedSleepDisabledState() }
        return SystemSleepGuard.readSleepDisabledState()
    }

    private func asyncSleepDisabledState() async -> Bool? {
        if let injectedSleepDisabledState { return injectedSleepDisabledState() }
        return await Task.detached(priority: .utility) {
            SystemSleepGuard.readSleepDisabledState()
        }.value
    }

    private func endExternalKeepAwake() {
        endKeepAwakeActivity()
        externalKeepAwakeTask?.cancel()
        externalKeepAwakeTask = nil
        isUsingExternalKeepAwake = false
        isKeepingAwake = false
        isChangingKeepAwake = false
        // This session never owned the setting or registered a helper. Do not
        // restore sleep here: a remote-access app may still depend on it.
    }

    private func recoverSleepAfterUnexpectedExit() async {
        let didReset = await systemSleepGuard.resetSleepIfNeeded(includingLegacyState: needsLegacySleepRecovery)
        await finishSleepRecovery(didReset: didReset)
    }

    private func finishSleepRecovery(didReset: Bool) async {
        guard !Task.isCancelled else { return }

        if didReset {
            needsLegacySleepRecovery = false
            defaults.set(true, forKey: Self.completedSleepGuardMigrationKey)
        }

        let remainsDisabled: Bool
        if didReset {
            remainsDisabled = false
        } else {
            remainsDisabled = await asyncSleepDisabledState() ?? defaults.bool(forKey: Self.ownsSleepDisabledKey)
            guard !Task.isCancelled else { return }
        }
        setOwnsSleepDisabled(remainsDisabled)
        isKeepingAwake = remainsDisabled
        isChangingKeepAwake = false
        if !didReset {
            reportSleepRecoveryFailure()
        }
        keepAwakeTask = nil
    }

    private func setOwnsSleepDisabled(_ ownsSleepDisabled: Bool) {
        defaults.set(ownsSleepDisabled, forKey: Self.ownsSleepDisabledKey)
    }

    private func beginKeepAwakeActivity() {
        guard keepAwakeActivity == nil else { return }
        // Keep the heartbeat and external-state monitor out of App Nap without
        // an independent sleep assertion that could outlive the helper's lease.
        keepAwakeActivity = KeepAwakeActivity()
    }

    private func endKeepAwakeActivity() {
        keepAwakeActivity = nil
    }

    private func reportSleepRecoveryFailure() {
        keepAwakeNeedsApproval = systemSleepGuard.requiresApproval
        keepAwakeErrorMessage = keepAwakeNeedsApproval
            ? strings.sleepRecoveryNeedsApprovalMessage
            : strings.sleepRecoveryRetryingMessage
    }
}

// Ending the activity on deinit also covers an owner released during startup.
private final class KeepAwakeActivity {
    private let token = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep,
        reason: "Maintain the user-requested keep-awake session"
    )
    deinit { ProcessInfo.processInfo.endActivity(token) }
}
