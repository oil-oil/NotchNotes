import Foundation
import ServiceManagement
import SleepGuardCore
import XCTest
@testable import NotchNotes

final class SystemSleepGuardTests: XCTestCase {
    func testSleepDisabledParserRequiresEnabledValue() {
        XCTAssertTrue(SleepGuardPowerState.isDisabled(in: "SleepDisabled\t\t1\n"))
        XCTAssertFalse(SleepGuardPowerState.isDisabled(in: "SleepDisabled 0\n"))
        XCTAssertFalse(SleepGuardPowerState.isDisabled(in: "sleep 1\n"))
    }

    @MainActor
    func testUnpackagedAppDoesNotFallBackToPasswordPrompt() {
        let sleepGuard = SystemSleepGuard()
        XCTAssertThrowsError(try sleepGuard.start()) { error in
            XCTAssertEqual(error as? SystemSleepGuardError, .notPackaged)
        }
        XCTAssertFalse(sleepGuard.isRunning)
    }

    @MainActor
    func testXPCErrorAndInvalidationOnBackgroundQueueDoNotTrapMainActorIsolation() async {
        let suiteName = "SystemSleepGuardTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removeTestSuiteAndPlist(named: suiteName) }

        let delegate = RejectingXPCListenerDelegate()
        let listener = NSXPCListener.anonymous()
        listener.delegate = delegate
        listener.resume()
        defer { listener.invalidate() }

        let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
        connection.remoteObjectInterface = NSXPCInterface(with: SleepGuardXPC.self)

        let sleepGuard = SystemSleepGuard(defaults: defaults)
        var didNotifyUnexpectedStop = false
        sleepGuard.onUnexpectedStop = { _ in
            didNotifyUnexpectedStop = true
        }
        sleepGuard.configureConnectionForTesting(connection, markActive: true)

        do {
            try await sleepGuard.sendBeginForTesting(over: connection)
            XCTFail("Expected rejected anonymous XPC connection to throw an error")
        } catch {
            // Expected XPC error delivered on NSXPCConnection background queue.
        }

        let deadline = ContinuousClock.now + .seconds(2)
        while !didNotifyUnexpectedStop, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(didNotifyUnexpectedStop)
        XCTAssertFalse(sleepGuard.isRunning)
    }

    @MainActor
    func testEnsureServiceReRegistersWhenSigningSignatureChangesWithSameBuildNumber() async throws {
        let suiteName = "SystemSleepGuardTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removeTestSuiteAndPlist(named: suiteName) }

        let service = FakeSleepDaemonService(initialStatus: .notRegistered)
        var currentSignature = "38\napp-cdhash-1\nhelper-cdhash-1"

        let sleepGuard = SystemSleepGuard(
            defaults: defaults,
            serviceFactory: { service },
            registrationSignatureProvider: { currentSignature },
            bundleValidator: {}
        )

        try await sleepGuard.ensureServiceIsEnabledForTesting()
        XCTAssertEqual(service.events, ["register"])

        // Same CFBundleVersion (38), unchanged signature -> reuses existing registration.
        service.events.removeAll()
        try await sleepGuard.ensureServiceIsEnabledForTesting()
        XCTAssertEqual(service.events, [])

        // Same CFBundleVersion (38), rebuilt ad-hoc cdhash -> must unregister then register.
        currentSignature = "38\napp-cdhash-2\nhelper-cdhash-2"
        service.events.removeAll()
        try await sleepGuard.ensureServiceIsEnabledForTesting()
        XCTAssertEqual(service.events, ["unregister", "register"])
    }

    @MainActor
    func testListenerCanReturnAfterThreeRejectedXPCConnections() async throws {
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removeTestSuiteAndPlist(named: name) }
        let service = FakeSleepDaemonService(initialStatus: .notRegistered)
        var diagnoses = 0
        let client = SystemSleepGuard(defaults: defaults, serviceFactory: { service },
                                      registrationSignatureProvider: { "current" }, bundleValidator: {},
                                      launchConfigurationFailed: { diagnoses += 1; return false })
        let rejecting = RejectingXPCListenerDelegate()
        let ready = ReadinessListener()
        let listener = NSXPCListener.anonymous()
        listener.delegate = rejecting
        listener.resume()
        defer { listener.invalidate(); withExtendedLifetime((rejecting, ready)) {} }
        var attempts: [ContinuousClock.Instant] = []
        try await client.ensureReachableService { timeout in
            attempts.append(.now)
            if attempts.count == 4 { listener.delegate = ready }
            let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
            connection.remoteObjectInterface = NSXPCInterface(with: SleepGuardXPC.self)
            try await client.checkReadiness(over: connection, timeout: timeout)
        }
        XCTAssertEqual(attempts.count, 4)
        XCTAssertGreaterThanOrEqual(attempts[0].duration(to: attempts[3]), .milliseconds(500))
        XCTAssertEqual(diagnoses, 1)
        XCTAssertEqual(service.events, ["register"])
        XCTAssertFalse(client.isRunning)
    }

    @MainActor
    func testSlowListenerIsReusedWithoutReregistering() async throws {
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removeTestSuiteAndPlist(named: name) }
        let service = FakeSleepDaemonService(initialStatus: .notRegistered)
        let client = SystemSleepGuard(defaults: defaults, serviceFactory: { service },
                                      registrationSignatureProvider: { "current" },
                                      bundleValidator: {}, launchConfigurationFailed: { false })
        let delegate = ReadinessListener()
        let listener = NSXPCListener.anonymous()
        listener.delegate = delegate
        let activation = Task {
            try await Task.sleep(for: .seconds(24))
            listener.resume()
        }
        defer {
            activation.cancel()
            listener.invalidate()
            withExtendedLifetime(delegate) {}
        }
        var budgets: [Duration] = []
        try await client.ensureReachableService { timeout in
            budgets.append(timeout)
            let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
            connection.remoteObjectInterface = NSXPCInterface(with: SleepGuardXPC.self)
            try await client.checkReadiness(over: connection, timeout: timeout)
        }
        XCTAssertEqual(budgets.count, 2)
        XCTAssertEqual(budgets.first, .seconds(15))
        XCTAssertLessThanOrEqual(try XCTUnwrap(budgets.last), .seconds(45))
        XCTAssertGreaterThan(try XCTUnwrap(budgets.last), .seconds(35))
        XCTAssertEqual(service.events, ["register"])
    }

    @MainActor
    func testConcurrentRestartsAndPermanentFailureRespectTheRealReadinessDeadline() async {
        let tasks = (0..<16).map { index in
            Task { @MainActor in
                let name = UUID().uuidString
                let defaults = UserDefaults(suiteName: name)!
                defer { defaults.removeTestSuiteAndPlist(named: name) }
                let service = FakeSleepDaemonService(initialStatus: .notRegistered)
                let client = SystemSleepGuard(defaults: defaults, serviceFactory: { service },
                                              registrationSignatureProvider: { "current" }, bundleValidator: {},
                                              launchConfigurationFailed: { false })
                let start = ContinuousClock.now
                let permanent = index == 15
                let recovery = index == 14 ? Duration.seconds(53) : .milliseconds(150 * index)
                var attempts = 0
                do {
                    try await client.ensureReachableService { _ in
                        attempts += 1
                        if permanent || start.duration(to: .now) < recovery { throw SleepGuardFailure("restarting") }
                    }
                    XCTAssertFalse(permanent)
                } catch {
                    XCTAssertTrue(permanent)
                    XCTAssertEqual(error as? SystemSleepGuardError, .helperUnreachable)
                }
                let elapsed = start.duration(to: .now)
                XCTAssertGreaterThanOrEqual(elapsed, permanent ? .seconds(60) : recovery)
                XCTAssertLessThan(elapsed, permanent ? .seconds(65) : recovery + .seconds(4))
                XCTAssertLessThan(attempts, 36)
                XCTAssertEqual(service.events, ["register"])
                XCTAssertFalse(client.isRunning)
            }
        }
        for task in tasks { await task.value }
    }

    @MainActor
    func testCancellingReadinessDoesNotWaitForLongRetryOrRegisterAgain() async throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removeTestSuiteAndPlist(named: suite) }
        let service = FakeSleepDaemonService(initialStatus: .notRegistered)
        let client = SystemSleepGuard(defaults: defaults, serviceFactory: { service },
                                      registrationSignatureProvider: { "current" }, bundleValidator: {})
        let listener = NSXPCListener.anonymous()
        defer { listener.resume(); listener.invalidate() }
        let request = Task {
            try await client.ensureReachableService { timeout in
                let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
                connection.remoteObjectInterface = NSXPCInterface(with: SleepGuardXPC.self)
                try await client.checkReadiness(over: connection, timeout: timeout)
            }
        }
        try await Task.sleep(for: .milliseconds(100))
        let cancelled = ContinuousClock.now
        request.cancel()
        do { try await request.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertLessThan(cancelled.duration(to: .now), .seconds(2))
        XCTAssertEqual(service.events, ["register"])
    }

    @MainActor
    func testCancellationAndPermissionRevocationDuringReadinessBackoff() async throws {
        for revoke in [false, true] {
            let name = UUID().uuidString
            let defaults = UserDefaults(suiteName: name)!
            defer { defaults.removeTestSuiteAndPlist(named: name) }
            let service = FakeSleepDaemonService(initialStatus: .notRegistered)
            let client = SystemSleepGuard(defaults: defaults, serviceFactory: { service },
                                          registrationSignatureProvider: { "current" }, bundleValidator: {},
                                          launchConfigurationFailed: { false })
            var probes = 0
            let request = Task {
                try await client.ensureReachableService { _ in
                    probes += 1
                    throw SleepGuardFailure("restarting")
                }
            }
            while probes == 0 { await Task.yield() }
            if revoke { service.status = .requiresApproval } else { request.cancel() }
            do { try await request.value; XCTFail("Expected readiness to stop") }
            catch {
                if revoke { XCTAssertEqual(error as? SystemSleepGuardError, .approvalRequired) }
                else { XCTAssertTrue(error is CancellationError) }
            }
            XCTAssertEqual(probes, 1)
            XCTAssertEqual(service.events, ["register"])
        }
    }

    @MainActor
    func testPreparingAndStartingTogetherShareRegistrationWithoutStartingPowerSession() async throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removeTestSuiteAndPlist(named: suite) }
        let service = FakeSleepDaemonService(initialStatus: .notRegistered)
        let client = SystemSleepGuard(defaults: defaults, serviceFactory: { service },
                                      registrationSignatureProvider: { "new" }, bundleValidator: {})
        XCTAssertEqual(client.setupRegistration?.isReady, false)
        async let first: Void = client.prepareRegistration()
        async let second: Void = client.ensureServiceIsEnabledForTesting()
        _ = try await (first, second)
        XCTAssertEqual(service.events, ["register"])
        XCTAssertEqual(client.setupRegistration?.isReady, true)
        XCTAssertFalse(client.isRunning)
    }

    @MainActor
    func testUnresponsiveServiceIsReplacedOnlyForAConfirmedLaunchFailure() async throws {
        for confirmed in [false, true] {
            for responds in [false, true] {
                let name = UUID().uuidString
                let defaults = UserDefaults(suiteName: name)!
                defer { defaults.removeTestSuiteAndPlist(named: name) }
                let service = FakeSleepDaemonService(initialStatus: .notRegistered)
                let client = SystemSleepGuard(defaults: defaults, serviceFactory: { service },
                                              registrationSignatureProvider: { "current" }, bundleValidator: {},
                                              launchConfigurationFailed: { confirmed })
                var probes = 0
                do {
                    try await client.ensureReachableService(readinessTimeout: .seconds(2)) { _ in
                        probes += 1
                        if probes == 1 || !responds { throw SleepGuardFailure("no reply") }
                    }
                    XCTAssertTrue(responds)
                } catch {
                    XCTAssertFalse(responds)
                    XCTAssertEqual(error as? SystemSleepGuardError, .helperUnreachable)
                }
                if responds { XCTAssertEqual(probes, 2) }
                else { XCTAssertTrue((3...5).contains(probes)) }
                XCTAssertEqual(service.events, confirmed ? ["register", "unregister", "register"] : ["register"])
            }
        }
    }

    @MainActor
    func testApprovalCheckTracksSystemChangesWithoutRegisteringOrStartingAHelper() {
        let service = FakeSleepDaemonService(initialStatus: .enabled)
        let client = SystemSleepGuard(serviceFactory: { service })
        for status in [SMAppService.Status.enabled, .requiresApproval, .enabled, .notFound, .notRegistered] {
            service.status = status
            XCTAssertEqual(client.requiresApproval, status == .requiresApproval)
        }
        XCTAssertTrue(service.events.isEmpty)
        XCTAssertFalse(client.isRunning)
    }

    @MainActor
    func testAuthorizationDeniedDuringProbeDoesNotCycleRegistration() async throws {
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removeTestSuiteAndPlist(named: name) }
        let service = FakeSleepDaemonService(initialStatus: .notRegistered)
        let client = SystemSleepGuard(defaults: defaults, serviceFactory: { service },
                                      registrationSignatureProvider: { "current" }, bundleValidator: {})
        do {
            try await client.ensureReachableService { _ in
                service.status = .requiresApproval
                throw SleepGuardFailure("denied")
            }
            XCTFail("Expected approval instruction")
        } catch {
            XCTAssertEqual(error as? SystemSleepGuardError, .approvalRequired)
            XCTAssertTrue(client.requiresApproval)
        }
        XCTAssertEqual(service.events, ["register"])
    }

    @MainActor
    func testRejectedLaunchReportsCurrentApprovalStatus() async throws {
        let delegate = RejectingXPCListenerDelegate()
        let listener = NSXPCListener.anonymous()
        listener.delegate = delegate
        listener.resume()
        defer { listener.invalidate(); withExtendedLifetime(delegate) {} }
        for status in [SMAppService.Status.enabled, .requiresApproval] {
            let service = FakeSleepDaemonService(initialStatus: status)
            let client = SystemSleepGuard(serviceFactory: { service })
            let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
            connection.remoteObjectInterface = NSXPCInterface(with: SleepGuardXPC.self)
            client.configureConnectionForTesting(connection)
            defer { client.requestStop() }
            do {
                try await client.sendBeginForTesting(over: connection)
                XCTFail("A rejected connection cannot establish a lease")
            } catch {
                XCTAssertEqual((error as? SystemSleepGuardError) == .approvalRequired, status == .requiresApproval)
                XCTAssertEqual(client.requiresApproval, status == .requiresApproval)
            }
        }
    }

    @MainActor
    func testUpgradeWaitsForOldJobToRetireDuringOneStart() async throws {
        let name = "SystemSleepGuardTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removeTestSuiteAndPlist(named: name) }
        let service = FakeSleepDaemonService(initialStatus: .enabled)
        service.registrationErrors = [NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))]
        let client = SystemSleepGuard(defaults: defaults, serviceFactory: { service },
                                      registrationSignatureProvider: { "new" }, bundleValidator: {})
        try await client.ensureServiceIsEnabledForTesting()
        XCTAssertEqual(service.events, ["unregister", "register", "register"])
        XCTAssertEqual(service.status, .enabled)
    }

    @MainActor
    func testFreshRegistrationFailureIsReportedImmediately() async throws {
        let service = FakeSleepDaemonService(initialStatus: .notRegistered)
        service.registrationErrors = [NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))]
        let client = SystemSleepGuard(serviceFactory: { service },
                                      registrationSignatureProvider: { "new" }, bundleValidator: {})
        do { try await client.ensureServiceIsEnabledForTesting(); XCTFail("Expected registration failure") }
        catch { XCTAssertEqual(service.events, ["register"]) }
    }

    @MainActor
    func testSlowStartupReplyAfterFourSecondsSucceeds() async throws {
        try await withDelayedService(delay: 4.3) { guardService, connection in
            try await guardService.sendBeginForTesting(over: connection)
        }
    }

    @MainActor
    func testSlowRenewalReplyUsesRenewalBudget() async throws {
        try await withDelayedService(delay: 2.4) { guardService, connection in
            try await guardService.sendRenewForTesting(over: connection)
        }
    }

    @MainActor
    func testCancellingPendingStartupDoesNotWaitForLongTimeout() async throws {
        try await withDelayedService(delay: 1) { guardService, connection in
            let request = Task { try await guardService.sendBeginForTesting(over: connection) }
            try await Task.sleep(for: .milliseconds(30))
            let cancelledAt = ProcessInfo.processInfo.systemUptime
            request.cancel()
            do { try await request.value; XCTFail("Cancelled request succeeded") }
            catch { XCTAssertTrue(error is CancellationError) }
            XCTAssertTrue(ProcessInfo.processInfo.systemUptime - cancelledAt < 0.5)
            // A late reply for the cancelled call must neither double-resume
            // its continuation nor complete a different request.
            try await guardService.sendBeginForTesting(over: connection)
        }
    }

    @MainActor
    private func withDelayedService(
        delay: TimeInterval,
        body: @MainActor (SystemSleepGuard, NSXPCConnection) async throws -> Void
    ) async throws {
        let suite = "SystemSleepGuardTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removeTestSuiteAndPlist(named: suite) }
        let delegate = DelayedListenerDelegate(delay: delay)
        let listener = NSXPCListener.anonymous()
        listener.delegate = delegate; listener.resume()
        defer { listener.invalidate() }
        let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
        connection.remoteObjectInterface = NSXPCInterface(with: SleepGuardXPC.self)
        let guardService = SystemSleepGuard(defaults: defaults)
        guardService.configureConnectionForTesting(connection)
        defer { guardService.requestStop() }
        try await body(guardService, connection)
    }

    @MainActor
    func testRepairRequiresJobLevelConfigurationFailure() {
        let report = """
        system/\(SleepGuardService.identifier) = {
        \tparent bundle identifier = \(SleepGuardService.appIdentifier)
        \tprogram identifier = Contents/Library/LaunchServices/\(SleepGuardService.helperName) (mode: 2)
        \tstate = spawn scheduled
        \tlast exit code = 78: EX_CONFIG
        }
        """
        XCTAssertTrue(SleepHelperLaunchStatus.reportsConfigurationFailure(report))
        for (field, replacement) in [("spawn scheduled", "running"), ("78: EX_CONFIG", "0"),
                                     ("\tlast exit", "\t\tlast exit"), ("system/", "gui/"),
                                     ("mode: 2", "unknown")] {
            XCTAssertFalse(SleepHelperLaunchStatus.reportsConfigurationFailure(
                report.replacingOccurrences(of: field, with: replacement)))
        }
    }

    @MainActor
    func testConnectionHandlersCanRunOnBackgroundQueue() async {
        let suiteName = "SystemSleepGuardTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removeTestSuiteAndPlist(named: suiteName) }

        let sleepGuard = SystemSleepGuard(defaults: defaults)
        let connection = NSXPCConnection(machServiceName: "NotchNotesTests.unused")
        sleepGuard.configureConnectionForTesting(connection, id: UUID())
        defer { sleepGuard.requestStop() }

        let callbacks = ConnectionCallbacks(
            interrupted: connection.interruptionHandler!,
            invalidated: connection.invalidationHandler!
        )
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                XCTAssertFalse(Thread.isMainThread)
                callbacks.interrupted()
                callbacks.invalidated()
                continuation.resume()
            }
        }
    }
}

private final class RejectingXPCListenerDelegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        false
    }
}

@MainActor
private final class FakeSleepDaemonService: SleepDaemonServiceManaging {
    var status: SMAppService.Status
    var events: [String] = []
    var registrationErrors: [NSError] = []

    init(initialStatus: SMAppService.Status) {
        self.status = initialStatus
    }

    func register() throws {
        events.append("register")
        if !registrationErrors.isEmpty { throw registrationErrors.removeFirst() }
        status = .enabled
    }

    func unregister() async throws {
        events.append("unregister")
        status = .notRegistered
    }
}

// NSXPCConnection invokes these unannotated Objective-C blocks off the main
// queue. Preserve their original types so the test catches inherited isolation.
private struct ConnectionCallbacks: @unchecked Sendable {
    let interrupted: () -> Void
    let invalidated: () -> Void
}

private final class DelayedListenerDelegate: NSObject, NSXPCListenerDelegate {
    let service: DelayedSleepService
    init(delay: TimeInterval) { service = DelayedSleepService(delay: delay) }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: SleepGuardXPC.self)
        connection.exportedObject = service
        connection.resume()
        return true
    }
}

private final class DelayedSleepService: NSObject, SleepGuardXPC, @unchecked Sendable {
    let delay: TimeInterval
    init(delay: TimeInterval) { self.delay = delay }
    private func respond(_ reply: @escaping @Sendable (Bool, String?) -> Void) {
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { reply(true, nil) }
    }
    func ping(withReply reply: @escaping @Sendable (Bool, String?) -> Void) { reply(true, nil) }

    func begin(withReply reply: @escaping @Sendable (Bool, String?) -> Void) { respond(reply) }
    func renew(withReply reply: @escaping @Sendable (Bool, String?) -> Void) { respond(reply) }
    func recoverOwnedSleep(withReply reply: @escaping @Sendable (Bool, String?) -> Void) { respond(reply) }
    func recoverLegacySleep(withReply reply: @escaping @Sendable (Bool, String?) -> Void) { respond(reply) }
}

private final class ReadinessListener: NSObject, NSXPCListenerDelegate, SleepGuardXPC, @unchecked Sendable {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: SleepGuardXPC.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }
    func ping(withReply reply: @escaping @Sendable (Bool, String?) -> Void) { reply(true, nil) }
    func begin(withReply reply: @escaping @Sendable (Bool, String?) -> Void) { XCTFail("Probe created a lease") }
    func renew(withReply reply: @escaping @Sendable (Bool, String?) -> Void) { XCTFail("Probe renewed a lease") }
    func recoverOwnedSleep(withReply reply: @escaping @Sendable (Bool, String?) -> Void) { XCTFail("Probe ran recovery") }
    func recoverLegacySleep(withReply reply: @escaping @Sendable (Bool, String?) -> Void) { XCTFail("Probe ran recovery") }
}
