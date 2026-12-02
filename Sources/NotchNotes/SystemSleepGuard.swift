import Foundation
import OSLog
import ServiceManagement
import SleepGuardCore

enum SystemSleepGuardError: Error, Equatable {
    case approvalRequired
    case helperUnreachable
    case notPackaged
    case helperLaunchFailed(String)
    case stateVerificationFailed

    var userMessage: String? {
        userMessage(for: .english)
    }

    func userMessage(for language: AppLanguage = .english) -> String? {
        AppStrings(language: language).sleepGuardErrorMessage(self)
    }
}

struct SleepHelperRegistration {
    let identity: String
    let isReady: Bool
    let needsApproval: Bool
}

@MainActor
protocol SystemSleepGuardControlling: AnyObject {
    var isRunning: Bool { get }
    var requiresApproval: Bool { get }
    var onUnexpectedStop: ((SleepGuardFailure?) -> Void)? { get set }
    var setupRegistration: SleepHelperRegistration? { get }
    func prepareRegistration() async throws
    func start() throws
    func waitUntilReady() async throws
    func requestStop()
    func resetSleepIfNeeded(includingLegacyState: Bool) async -> Bool
}

extension SystemSleepGuardControlling {
    func resetSleepIfNeeded() async -> Bool {
        await resetSleepIfNeeded(includingLegacyState: false)
    }
}

@MainActor
protocol SleepDaemonServiceManaging: AnyObject {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() async throws
}

private final class SystemDaemonServiceAdapter: SleepDaemonServiceManaging {
    private let plistName: String

    init(plistName: String = SleepGuardService.plistName) {
        self.plistName = plistName
    }

    var status: SMAppService.Status {
        SMAppService.daemon(plistName: plistName).status
    }

    func register() throws {
        try SMAppService.daemon(plistName: plistName).register()
    }

    func unregister() async throws {
        let service = SMAppService.daemon(plistName: plistName)
        try await service.unregister()
    }
}

private enum SleepGuardXPCOperation: String, Sendable {
    case ping
    case begin
    case renew
    case recoverOwned
    case recoverLegacy

    var timeout: TimeInterval {
        switch self {
        case .ping: 15
        case .begin: SleepGuardTiming.startupRequest
        case .renew: SleepGuardTiming.renewalRequest
        case .recoverOwned, .recoverLegacy: SleepGuardTiming.recoveryRequest
        }
    }
}

// Keep NSXPCConnection block callbacks outside @MainActor so Swift 6 does not
// attach a main-queue isolation assertion when XPC invokes them on its private queue.
private enum SleepGuardXPCBridge {
    static func configureHandlers(
        on connection: NSXPCConnection,
        onDisconnect: @escaping @MainActor @Sendable () -> Void
    ) {
        connection.invalidationHandler = {
            Task { @MainActor in
                onDisconnect()
            }
        }
        connection.interruptionHandler = {
            Task { @MainActor in
                onDisconnect()
            }
        }
    }

    static func send(
        _ operation: SleepGuardXPCOperation,
        over connection: NSXPCConnection,
        completion: @escaping @MainActor @Sendable (Result<Void, Error>) -> Void
    ) {
        let proxy = connection.remoteObjectProxyWithErrorHandler { error in
            let cause = error as NSError
            Logger(subsystem: SleepGuardService.identifier, category: "Client").error(
                "XPC transport failed operation=\(operation.rawValue, privacy: .public) domain=\(cause.domain, privacy: .public) code=\(cause.code)"
            )
            let message = error.localizedDescription
            Task { @MainActor in
                completion(.failure(SleepGuardFailure(message)))
            }
        } as? SleepGuardXPC

        guard let proxy else {
            Task { @MainActor in
                completion(.failure(SleepGuardFailure("The keep-awake helper couldn’t be reached.")))
            }
            return
        }

        let reply: @Sendable (Bool, String?) -> Void = { success, message in
            let result: Result<Void, Error> = success
                ? .success(())
                : .failure(SleepGuardFailure.fromWire(message ?? "The keep-awake session ended."))
            Task { @MainActor in
                completion(result)
            }
        }

        switch operation {
        case .ping: proxy.ping(withReply: reply)
        case .begin: proxy.begin(withReply: reply)
        case .renew: proxy.renew(withReply: reply)
        case .recoverOwned: proxy.recoverOwnedSleep(withReply: reply)
        case .recoverLegacy: proxy.recoverLegacySleep(withReply: reply)
        }
    }
}

@MainActor
final class SystemSleepGuard: SystemSleepGuardControlling {
    var onUnexpectedStop: ((SleepGuardFailure?) -> Void)?
    var requiresApproval: Bool { serviceFactory().status == .requiresApproval }
    private let defaults: UserDefaults
    private let serviceFactory: @MainActor () -> any SleepDaemonServiceManaging
    private let registrationSignatureProvider: () throws -> String
    private let bundleValidator: () throws -> Void
    private var connection: NSXPCConnection?
    private var connectionID: UUID?
    private let launchConfigurationFailed: () async -> Bool
    private var registrationTask: Task<Void, Error>?
    private var heartbeatTask: Task<Void, Never>?
    private var isActive = false

    private static let registeredSignatureKey = "notchNotes.registeredSleepHelperSignature"

    var isRunning: Bool { connectionID != nil }

    init(
        defaults: UserDefaults = .standard,
        serviceFactory: (@MainActor () -> any SleepDaemonServiceManaging)? = nil,
        registrationSignatureProvider: (() throws -> String)? = nil,
        bundleValidator: (() throws -> Void)? = nil,
        launchConfigurationFailed: @escaping () async -> Bool = { await SleepHelperLaunchStatus.configurationFailed() }
    ) {
        self.defaults = defaults
        self.launchConfigurationFailed = launchConfigurationFailed
        self.serviceFactory = serviceFactory ?? { SystemDaemonServiceAdapter() }
        self.registrationSignatureProvider = registrationSignatureProvider ?? {
            try Self.currentRegistrationSignature()
        }
        self.bundleValidator = bundleValidator ?? {
            try Self.validateMainBundle()
        }
    }

    var setupRegistration: SleepHelperRegistration? {
        do { try bundleValidator() } catch { return nil }
        guard let identity = try? registrationSignatureProvider() else { return nil }
        let status = serviceFactory().status
        return SleepHelperRegistration(
            identity: identity,
            isReady: status == .enabled && defaults.string(forKey: Self.registeredSignatureKey) == identity,
            needsApproval: status == .requiresApproval
        )
    }

    func prepareRegistration() async throws {
        guard !isActive else { return }
        try await ensureServiceIsEnabled()
    }

    func start() throws {
        guard !isRunning else { return }
        try bundleValidator()
        connectionID = UUID()
    }

    func waitUntilReady() async throws {
        guard let id = connectionID else {
            throw SystemSleepGuardError.helperLaunchFailed("The keep-awake helper isn’t connected.")
        }
        try await ensureReachableService { timeout in
            try await self.checkReadiness(over: self.makeConnection(), timeout: timeout)
        }
        try Task.checkCancellation()
        guard connectionID == id else {
            throw SystemSleepGuardError.helperLaunchFailed("The keep-awake session was stopped while starting.")
        }
        let connection = try makeConnection()
        configureHandlers(on: connection, id: id)
        self.connection = connection
        connection.resume()
        try await begin(over: connection)
        try Task.checkCancellation()
        guard connectionID == id else {
            throw SystemSleepGuardError.helperLaunchFailed("The keep-awake helper disconnected while starting. Please try again.")
        }
        guard await Self.asyncIsSleepDisabled() == true else { throw SystemSleepGuardError.stateVerificationFailed }
        try Task.checkCancellation()
        guard connectionID == id else {
            throw SystemSleepGuardError.helperLaunchFailed("The keep-awake helper disconnected while starting. Please try again.")
        }
        isActive = true
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(SleepGuardTiming.heartbeat))
                    guard let self, self.connectionID == id else { return }
                    if self.requiresApproval {
                        self.connectionEnded(id: id)
                        return
                    }
                    try await self.send(.renew, over: connection)
                } catch is CancellationError {
                    return
                } catch {
                    Logger(subsystem: SleepGuardService.identifier, category: "Client").error("Keep-awake renewal failed: \(error.localizedDescription, privacy: .public)")
                    let failure = error as? SleepGuardFailure
                    let userFacingFailure = failure?.code == .powerConflict ? failure : nil
                    self?.connectionEnded(id: id, failure: userFacingFailure)
                    return
                }
            }
        }
    }

    func configureConnectionForTesting(_ connection: NSXPCConnection, id: UUID = UUID(), markActive: Bool = false) {
        connectionID = id
        isActive = markActive
        configureHandlers(on: connection, id: id)
        self.connection = connection
        connection.resume()
    }

    func sendBeginForTesting(over connection: NSXPCConnection) async throws {
        try await begin(over: connection)
    }

    func checkReadiness(over probe: NSXPCConnection, timeout: Duration) async throws {
        probe.resume()
        defer { probe.invalidate() }
        let cancelProbe: @MainActor @Sendable () -> Void = { probe.invalidate() }
        try await withTaskCancellationHandler { @MainActor in
            try Task.checkCancellation()
            try await send(.ping, over: probe, timeout: timeout)
        } onCancel: {
            Task { @MainActor in cancelProbe() }
        }
    }

    private func begin(over connection: NSXPCConnection) async throws {
        do {
            try await send(.begin, over: connection)
        } catch {
            try Task.checkCancellation()
            // Approval can change after register() succeeds, before launchd starts the helper.
            let status = serviceFactory().status
            Logger(subsystem: SleepGuardService.identifier, category: "Registration").error(
                "Helper startup failed with service status=\(status.rawValue) error=\(error.localizedDescription, privacy: .public)"
            )
            if status == .requiresApproval {
                throw SystemSleepGuardError.approvalRequired
            }
            throw error
        }
    }

    func sendRenewForTesting(over connection: NSXPCConnection) async throws {
        try await send(.renew, over: connection)
    }

    func ensureServiceIsEnabledForTesting() async throws {
        try await ensureServiceIsEnabled()
    }

    func requestStop() {
        heartbeatTask?.cancel()
        heartbeatTask = nil
        isActive = false
        connectionID = nil
        let previous = connection
        connection = nil
        // Invalidation is delivered even if the UI app immediately exits or is
        // SIGKILLed. The daemon restores sleep without waiting for app cleanup.
        previous?.invalidate()
    }

    func resetSleepIfNeeded(includingLegacyState: Bool) async -> Bool {
        requestStop()
        let deadline = ContinuousClock.now + .seconds(2)
        repeat {
            let isDisabled = await Self.asyncIsSleepDisabled()
            guard !Task.isCancelled else { return false }
            if isDisabled == false { return true }
            do { try await Task.sleep(for: .milliseconds(100)) }
            catch { return false }
        } while ContinuousClock.now < deadline

        guard !Task.isCancelled else { return false }
        // The worker restores its lease on disconnect. Respect revoked consent
        // if that cleanup is still in progress or the power query was inconclusive.
        guard !requiresApproval else { return false }
        // Also migrates a persistent disablesleep flag left by older app builds.
        do {
            try await ensureServiceIsEnabled()
            let recoveryConnection = try makeConnection()
            recoveryConnection.resume()
            defer { recoveryConnection.invalidate() }
            try await send(includingLegacyState ? .recoverLegacy : .recoverOwned, over: recoveryConnection)
            return true
        } catch {
            return false
        }
    }

    nonisolated static func readSleepDisabledState() -> Bool? {
        try? SystemSleepPower().isSleepDisabled()
    }

    private static func asyncIsSleepDisabled() async -> Bool? {
        await Task.detached(priority: .utility) {
            readSleepDisabledState()
        }.value
    }

    static func openApprovalSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private static var defaultHelperURL: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LaunchServices/\(SleepGuardService.helperName)")
    }

    private static func validateMainBundle() throws {
        guard Bundle.main.bundleURL.pathExtension == "app",
              FileManager.default.isExecutableFile(atPath: defaultHelperURL.path),
              FileManager.default.fileExists(atPath: Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LaunchDaemons/\(SleepGuardService.plistName)").path),
              Bundle.main.bundleURL.deletingLastPathComponent().standardizedFileURL.path == "/Applications" else {
            throw SystemSleepGuardError.notPackaged
        }
    }

    private static func currentRegistrationSignature(
        bundle: Bundle = .main
    ) throws -> String {
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let appRequirement = try SleepGuardService.signingRequirement(
            for: bundle.bundleURL,
            expectedIdentifier: SleepGuardService.appIdentifier
        )
        let helperRequirement = try SleepGuardService.signingRequirement(
            for: defaultHelperURL,
            expectedIdentifier: SleepGuardService.identifier
        )
        return "\(build)\n\(appRequirement)\n\(helperRequirement)"
    }

    // Registration describes permission, not whether launchd actually launched the signed helper.
    // Probe without creating a power lease; never replay a possibly successful begin.
    func ensureReachableService(
        readinessTimeout: Duration = .seconds(60),
        probe: (Duration) async throws -> Void
    ) async throws {
        try Task.checkCancellation()
        try await ensureServiceIsEnabled()
        let deadline = ContinuousClock.now + readinessTimeout
        var attempt = 0
        var delay = Duration.milliseconds(250)
        var repairedRegistration = false
        while true {
            try Task.checkCancellation()
            guard !requiresApproval else { throw SystemSleepGuardError.approvalRequired }
            let remaining = ContinuousClock.now.duration(to: deadline)
            guard remaining > .zero else { throw SystemSleepGuardError.helperUnreachable }
            attempt += 1
            do {
                try await probe(attempt == 1 ? min(.seconds(15), remaining) : remaining)
                try Task.checkCancellation()
                return
            } catch {
                try Task.checkCancellation()
                let status = serviceFactory().status
                if status == .requiresApproval { throw SystemSleepGuardError.approvalRequired }
                Logger(subsystem: SleepGuardService.identifier, category: "Registration").error(
                    "Helper readiness check failed (attempt \(attempt), status \(status.rawValue)): \(error.localizedDescription, privacy: .public)"
                )
                guard ContinuousClock.now < deadline else { throw SystemSleepGuardError.helperUnreachable }
                // Repair a confirmed registration problem at most once. A launchd restart
                // can reject multiple fresh connections while registration stays healthy.
                switch status {
                case .enabled:
                    if attempt == 1, await launchConfigurationFailed() {
                        try Task.checkCancellation()
                        try await ensureServiceIsEnabled(refresh: true)
                        repairedRegistration = true
                    }
                case .notRegistered, .notFound:
                    if !repairedRegistration {
                        try await ensureServiceIsEnabled()
                        repairedRegistration = true
                    }
                default:
                    throw SystemSleepGuardError.helperUnreachable
                }
                try await Task.sleep(until: min(.now + delay, deadline), clock: .continuous)
                delay = min(delay * 2, .seconds(2))
            }
        }
    }

    private func ensureServiceIsEnabled(refresh: Bool = false) async throws {
        // Opening the cup and completing first-launch setup can overlap while
        // Service Management is retiring an old registration.
        while let running = registrationTask {
            try await running.value
            try Task.checkCancellation()
            if !refresh { return }
        }
        try Task.checkCancellation()
        let task = Task { @MainActor in
            defer { registrationTask = nil }
            try await updateRegistration(refresh: refresh)
        }
        registrationTask = task
        try await task.value
    }

    private func updateRegistration(refresh: Bool) async throws {
        try Task.checkCancellation()
        try bundleValidator()
        let service = serviceFactory()
        let signature = try registrationSignatureProvider()
        let replacing = service.status == .enabled && (refresh || defaults.string(forKey: Self.registeredSignatureKey) != signature)
        if replacing {
            // launchd caches helper metadata and ad-hoc rebuilds change cdhash even
            // when CFBundleVersion is unchanged; unregister so register loads the new helper.
            try await service.unregister()
            try Task.checkCancellation()
        }
        let attemptedRegistration = service.status != .requiresApproval && (replacing || service.status == .notRegistered || service.status == .notFound)
        if attemptedRegistration {
            // unregister() can return before launchd finishes removing the old job.
            // smd rejects its replacement with EPERM during this short transition.
            let deadline = ContinuousClock.now + .seconds(12)
            var delay = Duration.milliseconds(200)
            while true {
                try Task.checkCancellation()
                do {
                    try service.register()
                    break
                } catch {
                    let cause = error as NSError
                    if service.status == .requiresApproval ||
                        (cause.domain == "SMAppServiceErrorDomain" && cause.code == kSMErrorLaunchDeniedByUser) {
                        if service.status == .requiresApproval {
                            defaults.set(signature, forKey: Self.registeredSignatureKey)
                        }
                        throw SystemSleepGuardError.approvalRequired
                    }
                    guard replacing, ["SMAppServiceErrorDomain", NSPOSIXErrorDomain].contains(cause.domain),
                          cause.code == Int(EPERM), ContinuousClock.now + delay < deadline else {
                        throw SystemSleepGuardError.helperLaunchFailed("The keep-awake helper couldn’t be registered. \(error.localizedDescription)")
                    }
                    Logger(subsystem: SleepGuardService.identifier, category: "Registration").info("Waiting for old helper registration to retire (\(cause.domain, privacy: .public), \(cause.code)).")
                    try await Task.sleep(for: delay)
                    delay = min(.seconds(1), delay * 2)
                }
            }
        }
        switch service.status {
        case .enabled:
            defaults.set(signature, forKey: Self.registeredSignatureKey)
            return
        case .requiresApproval:
            if attemptedRegistration {
                defaults.set(signature, forKey: Self.registeredSignatureKey)
            }
            throw SystemSleepGuardError.approvalRequired
        default:
            throw SystemSleepGuardError.helperLaunchFailed("The keep-awake helper is unavailable. Reinstall NotchNotes in Applications and try again.")
        }
    }

    private func makeConnection() throws -> NSXPCConnection {
        let requirement = try SleepGuardService.signingRequirement(for: Self.defaultHelperURL)
        let connection = NSXPCConnection(machServiceName: SleepGuardService.identifier, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: SleepGuardXPC.self)
        connection.setCodeSigningRequirement(requirement)
        return connection
    }

    private func configureHandlers(on connection: NSXPCConnection, id: UUID) {
        SleepGuardXPCBridge.configureHandlers(on: connection) { [weak self] in
            self?.connectionEnded(id: id)
        }
    }

    private func connectionEnded(id: UUID, failure: SleepGuardFailure? = nil) {
        guard connectionID == id else { return }
        let wasActive = isActive
        requestStop()
        if wasActive { onUnexpectedStop?(failure) }
    }

    private func send(_ operation: SleepGuardXPCOperation, over connection: NSXPCConnection, timeout: Duration? = nil) async throws {
        let budget = timeout ?? .seconds(operation.timeout)
        let pending = PendingReply(timeout: budget)
        let started = ProcessInfo.processInfo.systemUptime
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    pending.install(continuation)
                    if Task.isCancelled {
                        pending.finish(.failure(CancellationError()))
                        return
                    }
                    SleepGuardXPCBridge.send(operation, over: connection) { result in
                        pending.finish(result)
                    }
                }
            } onCancel: {
                Task { @MainActor in pending.finish(.failure(CancellationError())) }
            }
        } catch {
            if !(error is CancellationError) {
                let elapsed = ProcessInfo.processInfo.systemUptime - started
                Logger(subsystem: SleepGuardService.identifier, category: "Client").error(
                    "Keep-awake request failed operation=\(operation.rawValue, privacy: .public) elapsed=\(elapsed) budget=\(String(describing: budget), privacy: .public) error=\(error.localizedDescription, privacy: .public)"
                )
            }
            throw error
        }
    }
}

@MainActor
private final class PendingReply {
    private var continuation: CheckedContinuation<Void, Error>?
    private var timer: Task<Void, Never>?
    private let timeout: Duration
    private var completed = false

    init(timeout: Duration) { self.timeout = timeout }

    func install(_ continuation: CheckedContinuation<Void, Error>) {
        // Cancellation may reach MainActor before the operation installs its continuation.
        guard !completed else { continuation.resume(throwing: CancellationError()); return }
        self.continuation = continuation
        timer = Task { [weak self, timeout] in
            do { try await Task.sleep(for: timeout) }
            catch { return }
            self?.finish(.failure(SleepGuardFailure("The keep-awake helper didn’t respond. Please try again.", code: .timedOut)))
        }
    }

    func finish(_ result: Result<Void, Error>) {
        guard !completed else { return }
        completed = true
        let previous = continuation
        continuation = nil
        timer?.cancel()
        timer = nil
        previous?.resume(with: result)
    }
}
