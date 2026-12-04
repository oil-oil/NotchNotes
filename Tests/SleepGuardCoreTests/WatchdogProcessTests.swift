import Darwin
import Foundation
import XCTest
import SleepGuardCore
@testable import NotchNotesSleepHelper

final class WatchdogProcessTests: XCTestCase {
    func testRuntimeFailureKeepsItsCategoryAcrossWorkerPipe() throws {
        let failure = SleepGuardFailure("Power-setting conflict", code: .powerConflict)
        try withWorker(finalReply: "ERROR: " + failure.wireMessage) { watchdog, session in
            XCTAssertThrowsError(try watchdog.renew(session: session)) { error in
                XCTAssertEqual((error as? SleepGuardFailure)?.code, .powerConflict)
                XCTAssertEqual(error.localizedDescription, failure.message)
            }
        }
    }

    func testClosedPipeIsWorkerExitRatherThanTimeout() throws {
        try withWorker(finalReply: nil) { watchdog, session in
            XCTAssertThrowsError(try watchdog.renew(session: session)) { error in
                XCTAssertEqual((error as? SleepGuardFailure)?.code, .workerExited)
            }
        }
    }

    func testCleanupFailureDoesNotReplaceOriginalSessionError() throws {
        let failure = SleepGuardFailure("Original session failure", code: .powerConflict)
        try withWorker(finalReply: "ERROR: " + failure.wireMessage, journal: FailingJournal()) { watchdog, session in
            XCTAssertThrowsError(try watchdog.renew(session: session)) {
                XCTAssertEqual(($0 as? SleepGuardFailure)?.code, .powerConflict)
                XCTAssertEqual($0.localizedDescription, failure.message)
            }
        }
    }

    func testFailedLaunchesReleaseAllConnectionDescriptors() {
        let watchdog = WatchdogProcess(executable: URL(fileURLWithPath: "/nonexistent/NotchNotes-test-worker"), journal: EmptyJournal())
        let baseline = descriptorCount()
        for _ in 0..<100 { XCTAssertThrowsError(try watchdog.begin(session: UUID())) }
        XCTAssertEqual(descriptorCount(), baseline)
    }

    func testFailedRecoveryRepliesReleaseDescriptorsAndAllowRetry() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NotchNotesRecoveryTest-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("worker")
        try "#!/bin/sh\nprintf 'ERROR: recovery rejected\\n'\n".write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let watchdog = WatchdogProcess(executable: executable, journal: OwnedJournal())
        let baseline = descriptorCount()
        for _ in 0..<20 {
            XCTAssertThrowsError(try watchdog.recoverAfterRestart()) {
                XCTAssertEqual($0.localizedDescription, "recovery rejected")
            }
        }
        XCTAssertEqual(descriptorCount(), baseline)
    }

    func testSlowStartupAndRenewalDoNotCloseHealthyPipe() throws {
        try withWorker(finalReply: "ALIVE", startupDelay: 4.3, replyDelay: 2.4) { watchdog, session in
            XCTAssertNoThrow(try watchdog.renew(session: session))
        }
    }

    func testFailureIsReturnedBeforeSlowWorkerCleanup() throws {
        let failure = SleepGuardFailure("Expected power failure", code: .powerConflict)
        try withWorker(finalReply: "ERROR: " + failure.wireMessage, exitDelay: 3) { watchdog, session in
            let start = ProcessInfo.processInfo.systemUptime
            XCTAssertThrowsError(try watchdog.renew(session: session)) {
                XCTAssertEqual(($0 as? SleepGuardFailure)?.code, .powerConflict)
            }
            XCTAssertTrue(ProcessInfo.processInfo.systemUptime - start < 1)
            // The daemon's next recovery tick must reap an aborted worker even
            // while it is still alive, before admitting a replacement session.
            XCTAssertNoThrow(try watchdog.recoverIfWorkerExited())
        }
    }

    func testUnresponsiveWorkerStillHasBoundedTimeout() throws {
        try withWorker(finalReply: "ALIVE", replyDelay: SleepGuardTiming.renewalReply + 2) { watchdog, session in
            let started = ProcessInfo.processInfo.systemUptime
            XCTAssertThrowsError(try watchdog.renew(session: session)) {
                XCTAssertEqual(($0 as? SleepGuardFailure)?.code, .timedOut)
            }
            XCTAssertTrue(ProcessInfo.processInfo.systemUptime - started < SleepGuardTiming.renewalReply + 1)
        }
    }

    func testRepeatedCleanupOnDifferentThreadDoesNotBlockLaterSessions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NotchNotesThreadExit-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("worker")
        try "#!/bin/sh\nprintf 'READY\\n'\nwhile IFS= read -r stamp; do printf 'ALIVE\\n'; done\n"
            .write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let box = ThreadedWatchdog(WatchdogProcess(executable: executable, journal: EmptyJournal()))
        for _ in 0..<100 {
            let id = UUID()
            try box.onNewThread { try $0.begin(session: id) }
            try box.onNewThread { try $0.end(session: id) }
        }
    }

    private func descriptorCount() -> Int {
        (0..<4096).filter { fcntl(Int32($0), F_GETFD) != -1 }.count
    }

    private func withWorker(
        finalReply: String?,
        journal: any SleepOwnershipStoring = EmptyJournal(),
        startupDelay: TimeInterval = 0,
        replyDelay: TimeInterval = 0,
        exitDelay: TimeInterval = 0,
        body: (WatchdogProcess, UUID) throws -> Void
    ) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NotchNotesReplyTest-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("worker")
        let lastLine = finalReply.map { "printf '%s\\n' '\($0)'" } ?? "exit 0"
        let script = "#!/bin/bash\nsleep \(startupDelay)\nprintf 'READY\\n'\nIFS= read -r stamp\nprintf 'ALIVE\\n'\nIFS= read -r stamp\nsleep \(replyDelay)\n" + lastLine + "\nsleep \(exitDelay)\n"
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let watchdog = WatchdogProcess(executable: executable, journal: journal)
        defer { try? watchdog.shutdown() }
        let session = UUID()
        try watchdog.begin(session: session)
        try body(watchdog, session)
    }

    func testLateRenewFromAnotherConnectionDoesNotRevokeActiveSession() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NotchNotesWatchdogTests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("worker")
        let script = """
        #!/bin/bash
        printf 'READY\\n'
        while IFS= read -r -t 2 stamp; do printf 'ALIVE\\n'; done
        """
        try Data(script.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let watchdog = WatchdogProcess(executable: executable, journal: EmptyJournal())
        let session = UUID()
        defer { try? watchdog.shutdown() }
        try watchdog.begin(session: session)

        XCTAssertThrowsError(try watchdog.renew(session: UUID()))
        XCTAssertNoThrow(try watchdog.renew(session: session))
        XCTAssertNoThrow(try watchdog.end(session: session))
    }
}

private struct EmptyJournal: SleepOwnershipStoring {
    func isOwned() throws -> Bool { false }
    func setOwned(_ owned: Bool) throws {}
}

private struct FailingJournal: SleepOwnershipStoring {
    func isOwned() throws -> Bool { throw SleepGuardFailure("Cleanup journal failure") }
    func setOwned(_ owned: Bool) throws {}
}

private struct OwnedJournal: SleepOwnershipStoring {
    func isOwned() throws -> Bool { true }
    func setOwned(_ owned: Bool) throws {}
}

// Calls are sequential; the semaphore publishes the error back to the test.
private final class ThreadedWatchdog: @unchecked Sendable {
    let watchdog: WatchdogProcess
    private var failure: Error?
    init(_ watchdog: WatchdogProcess) { self.watchdog = watchdog }
    func onNewThread(_ body: @escaping @Sendable (WatchdogProcess) throws -> Void) throws {
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread { [self] in
            do { try body(watchdog); failure = nil }
            catch { failure = error }
            done.signal()
        }
        guard done.wait(timeout: .now() + SleepGuardTiming.startupRequest) == .success else {
            throw SleepGuardFailure("Worker lifecycle blocked after switching threads")
        }
        if let failure { throw failure }
    }
}
