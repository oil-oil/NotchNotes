import Foundation
import XCTest
@testable import SleepGuardCore

final class SleepLeaseControllerTests: XCTestCase {
    private let session = UUID()

    func testNormalDisconnectRestoresSleepAndClearsJournal() throws {
        let fixture = Fixture()
        try fixture.controller.begin(session: session)
        XCTAssertTrue(fixture.power.disabled)
        XCTAssertTrue(fixture.journal.owned)
        XCTAssertTrue(fixture.power.wasJournaledBeforeEnabling)

        try fixture.controller.end(session: session)
        XCTAssertFalse(fixture.power.disabled)
        XCTAssertFalse(fixture.journal.owned)
    }

    func testMissingHeartbeatsRestoreSleepAndLateHeartbeatCannotReactivateIt() throws {
        let fixture = Fixture()
        try fixture.controller.begin(session: session)
        fixture.clock.time = 7
        try fixture.controller.renew(session: session)
        fixture.clock.time = 14
        try fixture.controller.tick()
        XCTAssertTrue(fixture.power.disabled)

        fixture.clock.time = 15
        try fixture.controller.tick()
        XCTAssertFalse(fixture.power.disabled)
        XCTAssertFalse(fixture.journal.owned)
        XCTAssertThrowsError(try fixture.controller.renew(session: session))
        XCTAssertFalse(fixture.power.disabled)
    }

    func testDaemonRestartRecoversStateLeftByKilledHelper() throws {
        let fixture = Fixture()
        try fixture.controller.begin(session: session)
        let restarted = SleepLeaseController(power: fixture.power, ownership: fixture.journal)

        try restarted.recoverAfterRestart()
        XCTAssertFalse(fixture.power.disabled)
        XCTAssertFalse(fixture.journal.owned)
        XCTAssertThrowsError(try restarted.renew(session: session))
    }

    func testGracefulHelperShutdownRestoresSleep() throws {
        let fixture = Fixture()
        try fixture.controller.begin(session: session)
        try fixture.controller.shutdown()
        XCTAssertFalse(fixture.power.disabled)
        XCTAssertFalse(fixture.journal.owned)
    }

    func testRecoveryFailureRetainsJournalAndRetriesWithoutClient() throws {
        let fixture = Fixture()
        try fixture.controller.begin(session: session)
        fixture.power.failRestore = true
        XCTAssertThrowsError(try fixture.controller.end(session: session))
        XCTAssertTrue(fixture.journal.owned)
        XCTAssertTrue(fixture.power.disabled)

        fixture.power.failRestore = false
        try fixture.controller.tick()
        XCTAssertFalse(fixture.power.disabled)
        XCTAssertFalse(fixture.journal.owned)
    }

    func testFailureToJournalNeverDisablesSleep() {
        let fixture = Fixture()
        fixture.journal.failWrite = true
        XCTAssertThrowsError(try fixture.controller.begin(session: session))
        XCTAssertFalse(fixture.power.disabled)
        XCTAssertTrue(fixture.power.changes.isEmpty)
    }

    func testUnverifiedEnableRollsBackAndNeverStartsSession() {
        let fixture = Fixture()
        fixture.power.ignoreEnable = true
        XCTAssertThrowsError(try fixture.controller.begin(session: session))
        XCTAssertFalse(fixture.power.disabled)
        XCTAssertFalse(fixture.journal.owned)
        XCTAssertThrowsError(try fixture.controller.renew(session: session))
    }

    func testUnverifiedRestoreKeepsJournalUntilConfirmed() throws {
        let fixture = Fixture()
        try fixture.controller.begin(session: session)
        fixture.power.ignoreRestore = true
        XCTAssertThrowsError(try fixture.controller.end(session: session))
        XCTAssertTrue(fixture.journal.owned)
        fixture.power.ignoreRestore = false
        try fixture.controller.tick()
        XCTAssertFalse(fixture.journal.owned)
    }

    func testOtherConnectionCannotRenewOrStopActiveSession() throws {
        let fixture = Fixture()
        try fixture.controller.begin(session: session)
        let other = UUID()
        XCTAssertThrowsError(try fixture.controller.begin(session: other))
        XCTAssertThrowsError(try fixture.controller.renew(session: other))
        XCTAssertThrowsError(try fixture.controller.recoverLegacySleep())
        try fixture.controller.end(session: other)
        XCTAssertTrue(fixture.power.disabled)
        try fixture.controller.end(session: session)
        XCTAssertFalse(fixture.power.disabled)
    }

    func testDoesNotTakeOverExternalSleepSetting() throws {
        let fixture = Fixture()
        fixture.power.disabled = true
        XCTAssertThrowsError(try fixture.controller.begin(session: session))
        try fixture.controller.tick()
        try fixture.controller.shutdown()
        XCTAssertTrue(fixture.power.disabled)
        XCTAssertTrue(fixture.power.changes.isEmpty)
    }

    func testExplicitLegacyRecoveryRestoresOldPersistentSetting() throws {
        let fixture = Fixture()
        fixture.power.disabled = true
        try fixture.controller.recoverLegacySleep()
        XCTAssertFalse(fixture.power.disabled)
        XCTAssertFalse(fixture.journal.owned)
    }

    func testPowerSourceChangeRestoresLiveOwnedSession() throws {
        let fixture = Fixture()
        try fixture.controller.begin(session: session)
        fixture.power.disabled = false
        try fixture.controller.renew(session: session)
        XCTAssertTrue(fixture.journal.owned)
        XCTAssertTrue(fixture.power.disabled)
        try fixture.controller.end(session: session)
        XCTAssertFalse(fixture.journal.owned)
        XCTAssertFalse(fixture.power.disabled)
    }

    func testRepeatedPowerConflictStopsInsteadOfFightingIndefinitely() throws {
        let fixture = Fixture()
        try fixture.controller.begin(session: session)
        for time in 1...3 {
            fixture.clock.time = Double(time)
            fixture.power.disabled = false
            try fixture.controller.renew(session: session)
        }
        fixture.power.disabled = false
        XCTAssertThrowsError(try fixture.controller.renew(session: session)) { error in
            XCTAssertEqual((error as? SleepGuardFailure)?.code, .powerConflict)
        }
        XCTAssertFalse(fixture.journal.owned)
        XCTAssertFalse(fixture.power.disabled)
        XCTAssertThrowsError(try fixture.controller.renew(session: session))
    }

    func testRepairAllowanceRecoversAfterQuietPeriod() throws {
        let fixture = Fixture()
        try fixture.controller.begin(session: session)
        for time in 1...3 {
            fixture.clock.time = Double(time)
            fixture.power.disabled = false
            try fixture.controller.renew(session: session)
        }
        for time in 4...31 {
            fixture.clock.time = Double(time)
            try fixture.controller.renew(session: session)
        }
        fixture.power.disabled = false
        try fixture.controller.renew(session: session)
        XCTAssertTrue(fixture.power.disabled)
    }

    func testFailedPowerRepairReleasesOwnershipAndCannotBeRenewed() throws {
        let fixture = Fixture()
        try fixture.controller.begin(session: session)
        fixture.power.disabled = false
        fixture.power.ignoreEnable = true
        XCTAssertThrowsError(try fixture.controller.renew(session: session))
        XCTAssertFalse(fixture.journal.owned)
        XCTAssertFalse(fixture.power.disabled)
        XCTAssertThrowsError(try fixture.controller.renew(session: session))
    }

    func testForeignOrExpiredLeaseCannotRestoreExternallyClearedSetting() throws {
        let fixture = Fixture()
        try fixture.controller.begin(session: session)
        fixture.power.disabled = false
        XCTAssertThrowsError(try fixture.controller.renew(session: UUID()))
        XCTAssertFalse(fixture.power.disabled)
        fixture.clock.time = 8
        XCTAssertThrowsError(try fixture.controller.renew(session: session))
        XCTAssertFalse(fixture.power.disabled)
        XCTAssertFalse(fixture.journal.owned)
    }

    func testLeaseThatExpiresDuringPowerQueryCannotTurnSleepOff() throws {
        let fixture = Fixture()
        try fixture.controller.begin(session: session)
        fixture.power.disabled = false
        fixture.clock.time = 7
        fixture.power.onRead = { fixture.clock.time = 9 }
        defer { fixture.power.onRead = nil }

        XCTAssertThrowsError(try fixture.controller.renew(session: session)) { error in
            XCTAssertEqual((error as? SleepGuardFailure)?.code, .sessionExpired)
        }
        XCTAssertEqual(fixture.power.changes.filter { $0 }, [true])
        XCTAssertFalse(fixture.power.disabled)
        XCTAssertFalse(fixture.journal.owned)
    }

    func testSlowReadCannotReviveAnExpiredLease() throws {
        let f = Fixture()
        try f.controller.begin(session: session)
        f.power.disabled = false
        f.power.onNextRead = { f.clock.time = 9 }
        XCTAssertThrowsError(try f.controller.renew(session: session)) {
            XCTAssertEqual(($0 as? SleepGuardFailure)?.code, .sessionExpired)
        }
        XCTAssertFalse(f.power.disabled)
        XCTAssertFalse(f.journal.owned)
        XCTAssertEqual(f.power.changes.filter { $0 }.count, 1)
    }

    func testSlowRepairMustRestoreIfLeaseExpiresDuringWrite() throws {
        let f = Fixture()
        try f.controller.begin(session: session)
        f.power.disabled = false
        f.power.onNextEnable = { f.clock.time = 9 }
        XCTAssertThrowsError(try f.controller.renew(session: session)) {
            XCTAssertEqual(($0 as? SleepGuardFailure)?.code, .sessionExpired)
        }
        XCTAssertFalse(f.power.disabled)
        XCTAssertFalse(f.journal.owned)
    }

    func testSlowQueryDoesNotAddTimeToLease() throws {
        let f = Fixture()
        try f.controller.begin(session: session)
        f.clock.time = 1
        f.power.onNextRead = { f.clock.time = 3.8 }
        try f.controller.renew(session: session)
        f.clock.time = 9
        try f.controller.tick()
        XCTAssertFalse(f.power.disabled)
        XCTAssertFalse(f.journal.owned)
    }

    func testConsecutiveSlowRepairsFitLeaseWithoutExtendingFromCompletion() throws {
        let f = Fixture()
        let controller = SleepLeaseController(power: f.power, ownership: f.journal,
            now: { f.clock.time })
        try controller.begin(session: session)
        for _ in 0..<3 {
            f.clock.time += SleepGuardTiming.heartbeat
            let started = f.clock.time
            f.power.disabled = false
            f.power.onNextRead = { f.clock.time += SleepGuardTiming.command }
            f.power.onNextEnable = { f.clock.time += 2 * SleepGuardTiming.command + 0.5 }
            try controller.renew(session: session)
            XCTAssertTrue(f.power.disabled)
            XCTAssertTrue(f.journal.owned)
            XCTAssertTrue(f.clock.time > started)
        }
        f.clock.time += SleepGuardTiming.leaseDuration
        try controller.tick()
        XCTAssertFalse(f.power.disabled)
        XCTAssertFalse(f.journal.owned)
    }

    func testTimedOutPowerReadIsNotRetriedAndDoesNotExtendLease() throws {
        let f = Fixture()
        try f.controller.begin(session: session)
        f.clock.time = 6
        f.power.onNextRead = { throw SleepGuardFailure("Timeout", code: .timedOut) }
        XCTAssertThrowsError(try f.controller.renew(session: session)) {
            XCTAssertEqual(($0 as? SleepGuardFailure)?.code, .timedOut)
        }
        f.clock.time = 8
        try f.controller.tick()
        XCTAssertFalse(f.journal.owned)
    }

    func testTimeoutBudgetsCoverNestedOperationsAndLease() {
        XCTAssertTrue(SleepGuardTiming.renewalReply > 3 * SleepGuardTiming.command)
        XCTAssertTrue(SleepGuardTiming.startupRequest > SleepGuardTiming.startupReply + SleepGuardTiming.renewalReply)
        XCTAssertTrue(SleepGuardTiming.recoveryRequest > SleepGuardTiming.recoveryReply + SleepGuardTiming.workerExit)
        XCTAssertTrue(SleepGuardTiming.leaseDuration > SleepGuardTiming.heartbeat + 2 * SleepGuardTiming.renewalReply)
    }

    func testFailureWireFormatPreservesCategoryAndNewlines() {
        let original = SleepGuardFailure("Conflict\nTry another setting", code: .powerConflict)
        let decoded = SleepGuardFailure.fromWire(original.wireMessage)
        XCTAssertEqual(decoded.code, original.code)
        XCTAssertEqual(decoded.message, original.message)
        XCTAssertFalse(original.wireMessage.contains("\n"))
        XCTAssertEqual(SleepGuardFailure.fromWire("Legacy helper error").message, "Legacy helper error")
    }
}

private final class Clock { var time: TimeInterval = 0 }

private final class Journal: SleepOwnershipStoring {
    var owned = false
    var failWrite = false
    func isOwned() throws -> Bool { owned }
    func setOwned(_ value: Bool) throws {
        if failWrite { throw SleepGuardFailure("Journal unavailable") }
        owned = value
    }
}

private final class Power: SleepPowerControlling {
    let journal: Journal
    var disabled = false
    var failRestore = false
    var ignoreRestore = false
    var ignoreEnable = false
    var changes: [Bool] = []
    var onRead: (() -> Void)?
    var wasJournaledBeforeEnabling = false
    init(journal: Journal) { self.journal = journal }
    var onNextRead: (() throws -> Void)?
    var onNextEnable: (() -> Void)?
    func isSleepDisabled() throws -> Bool {
        onRead?()
        let action = onNextRead; onNextRead = nil; try action?()
        return disabled
    }
    func setSleepDisabled(_ value: Bool) throws {
        if !value && failRestore { throw SleepGuardFailure("Restore failed") }
        changes.append(value)
        if value { wasJournaledBeforeEnabling = journal.owned }
        if (value && ignoreEnable) || (!value && ignoreRestore) { return }
        disabled = value
        if value { let action = onNextEnable; onNextEnable = nil; action?() }
    }
}

private final class Fixture {
    let clock = Clock()
    let journal = Journal()
    let power: Power
    let controller: SleepLeaseController
    init() {
        power = Power(journal: journal)
        controller = SleepLeaseController(power: power, ownership: journal, leaseDuration: 8, now: { [clock] in clock.time })
    }
}
