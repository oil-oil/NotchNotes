import XCTest
@testable import NotchNotes

@MainActor
final class LidDisplayControllerTests: XCTestCase {
    @MainActor private final class Rig {
        var closed: Bool? = false
        var asleep: Bool? = false
        var external = false
        var sleeps = 0
        var wakes = 0
        var changed: (@MainActor () -> Void)?
        var completion: (@MainActor (Bool) -> Void)?
        weak var observer: NSObject?
        lazy var controller = LidDisplayController(snapshot: { [unowned self] in
            .init(closed: self.closed, internalAsleep: self.asleep, hasOtherDisplays: self.external)
        }, sleep: { [unowned self] done in
            self.sleeps += 1
            self.completion = done
        }, wake: { [unowned self] in
            self.wakes += 1
            self.asleep = false
        }, observe: { [unowned self] changed in
            self.changed = changed
            let token = NSObject()
            self.observer = token
            return token
        }, settle: .milliseconds(1))

        func update() async {
            changed?()
            try? await Task.sleep(for: .milliseconds(15))
        }
        func finish(_ success: Bool) {
            let done = completion
            completion = nil
            done?(success)
        }
    }

    func testReopenOnlyWakesDisplayWeSleptAndOnlyIfStillAsleep() async {
        for nativeWake in [true, false] {
            let rig = Rig()
            rig.controller.setEnabled(true)
            await rig.update()
            XCTAssertEqual(rig.sleeps, 0)
            rig.closed = true
            await rig.update()
            XCTAssertEqual(rig.sleeps, 1)
            rig.asleep = true
            rig.finish(true)
            await rig.update()
            XCTAssertEqual(rig.sleeps, 1)
            rig.closed = false
            rig.asleep = !nativeWake
            await rig.update()
            await rig.update()
            XCTAssertEqual(rig.wakes, nativeWake ? 0 : 1)
        }
    }

    func testLateCommandAfterReopenAndCupOffStillRecovers() async {
        let rig = Rig()
        rig.closed = true
        rig.controller.setEnabled(true)
        await rig.update()
        rig.closed = false
        rig.controller.setEnabled(false)
        await rig.update()
        rig.asleep = true
        rig.finish(true)
        await rig.update()
        XCTAssertEqual(rig.wakes, 1)
        rig.closed = true
        await rig.update()
        XCTAssertEqual(rig.sleeps, 1)
    }

    func testUnknownOfflineExternalAndAlreadySleepingAreLeftAlone() async {
        let rig = Rig()
        rig.controller.setEnabled(true)
        rig.closed = nil
        await rig.update()
        rig.closed = true
        rig.asleep = nil
        await rig.update()
        rig.asleep = false
        rig.external = true
        await rig.update()
        rig.external = false
        rig.asleep = true
        await rig.update()
        rig.closed = false
        await rig.update()
        XCTAssertEqual(rig.sleeps, 0)
        XCTAssertEqual(rig.wakes, 0)
    }

    func testExternalHotPlugAndRapidReopenCancelQueuedSleep() async {
        let rig = Rig()
        rig.controller.setEnabled(true)
        rig.closed = true
        rig.changed?()
        rig.external = true
        await rig.update()
        rig.external = false
        rig.changed?()
        rig.closed = false
        await rig.update()
        XCTAssertEqual(rig.sleeps, 0)
        rig.closed = true
        await rig.update()
        XCTAssertEqual(rig.sleeps, 1)
        rig.external = true
        rig.closed = false
        rig.asleep = true
        rig.finish(true)
        await rig.update()
        XCTAssertEqual(rig.wakes, 1)
        await rig.update()
        XCTAssertEqual(rig.wakes, 1)
    }

    func testExternalDisplayConnectedDuringInFlightSleepWhileClosedWakesOnce() async {
        let rig = Rig()
        weak var installedObserver: NSObject?
        var wakes = 0
        var sleeps = 0
        var finishSleep: (@MainActor (Bool) -> Void)?
        var triggerChange: (@MainActor () -> Void)?
        rig.closed = true
        rig.asleep = false
        rig.external = false
        let controller = LidDisplayController(snapshot: {
            .init(closed: rig.closed, internalAsleep: rig.asleep, hasOtherDisplays: rig.external)
        }, sleep: { done in
            sleeps += 1
            finishSleep = done
        }, wake: {
            wakes += 1
            rig.asleep = false
        }, observe: { changed in
            triggerChange = changed
            let token = NSObject()
            installedObserver = token
            return token
        }, settle: .milliseconds(1))

        controller.setEnabled(true)
        try? await Task.sleep(for: .milliseconds(15))
        XCTAssertEqual(sleeps, 1)
        XCTAssertEqual(wakes, 0)

        // External display attaches while pmset displaysleepnow is still in flight; lid stays closed.
        rig.external = true
        rig.asleep = true
        finishSleep?(true)
        finishSleep = nil
        try? await Task.sleep(for: .milliseconds(15))
        XCTAssertEqual(wakes, 1)
        XCTAssertEqual(sleeps, 1)
        XCTAssertNotNil(installedObserver)

        // Subsequent display/lid changes must not repeat wake() or issue sleep() while external is connected.
        triggerChange?()
        try? await Task.sleep(for: .milliseconds(15))
        rig.asleep = true
        triggerChange?()
        try? await Task.sleep(for: .milliseconds(15))
        rig.closed = false
        triggerChange?()
        try? await Task.sleep(for: .milliseconds(15))
        XCTAssertEqual(wakes, 1)
        XCTAssertEqual(sleeps, 1)

        // Turning off keep-awake while in-flight sleep completes with an external display cleans up observation after wake.
        rig.external = false
        rig.closed = true
        rig.asleep = false
        triggerChange?()
        try? await Task.sleep(for: .milliseconds(15))
        XCTAssertEqual(sleeps, 2)
        rig.external = true
        controller.setEnabled(false)
        finishSleep?(true)
        finishSleep = nil
        try? await Task.sleep(for: .milliseconds(15))
        XCTAssertEqual(wakes, 2)
        XCTAssertNil(installedObserver)
    }

    func testExternalDisplayConnectedDuringInFlightSleepAndReopenedWakesOnce() async {
        let rig = Rig()
        rig.closed = true
        rig.controller.setEnabled(true)
        await rig.update()
        XCTAssertEqual(rig.sleeps, 1)

        rig.external = true
        rig.closed = false
        rig.asleep = true
        rig.finish(true)
        await rig.update()
        XCTAssertEqual(rig.wakes, 1)

        await rig.update()
        XCTAssertEqual(rig.wakes, 1)
        XCTAssertEqual(rig.sleeps, 1)
    }

    func testDelayedExternalDisplayNotificationWhileClosedAndEnabledWakesOnce() async {
        let rig = Rig()
        rig.closed = true
        rig.asleep = false
        rig.external = false
        rig.controller.setEnabled(true)
        await rig.update()
        XCTAssertEqual(rig.sleeps, 1)
        XCTAssertEqual(rig.wakes, 0)

        // pmset finishes before the external/virtual display appears in the online list.
        rig.asleep = true
        rig.external = false
        rig.finish(true)
        await rig.update()
        XCTAssertEqual(rig.sleeps, 1)
        XCTAssertEqual(rig.wakes, 0)

        // Delayed topology notification reports the external display while lid stays closed.
        rig.external = true
        await rig.update()
        XCTAssertEqual(rig.sleeps, 1)
        XCTAssertEqual(rig.wakes, 1)

        // Subsequent notifications must not trigger duplicate wakes or new sleeps.
        await rig.update()
        rig.asleep = true
        await rig.update()
        rig.closed = false
        await rig.update()
        XCTAssertEqual(rig.sleeps, 1)
        XCTAssertEqual(rig.wakes, 1)
    }

    func testDelayedExternalDisplayNotificationWhileClosedAndDisabledWakesOnceAndReleasesObserver() async {
        let rig = Rig()
        rig.closed = true
        rig.asleep = false
        rig.external = false
        rig.controller.setEnabled(true)
        await rig.update()
        XCTAssertEqual(rig.sleeps, 1)
        XCTAssertEqual(rig.wakes, 0)
        XCTAssertNotNil(rig.observer)

        // pmset finishes before external display appears, then keep-awake is disabled.
        rig.asleep = true
        rig.external = false
        rig.finish(true)
        rig.controller.setEnabled(false)
        await rig.update()
        XCTAssertEqual(rig.sleeps, 1)
        XCTAssertEqual(rig.wakes, 0)
        XCTAssertNotNil(rig.observer)

        // Delayed topology notification reports the external display while lid stays closed.
        rig.external = true
        await rig.update()
        XCTAssertEqual(rig.sleeps, 1)
        XCTAssertEqual(rig.wakes, 1)
        XCTAssertNil(rig.observer)
    }

    func testAlreadyConnectedExternalDisplayNeverSleepsOrWakes() async {
        let rig = Rig()
        rig.external = true
        rig.controller.setEnabled(true)
        rig.closed = true
        rig.asleep = false
        await rig.update()
        rig.asleep = true
        await rig.update()
        rig.closed = false
        await rig.update()
        rig.controller.setEnabled(false)
        await rig.update()
        XCTAssertEqual(rig.sleeps, 0)
        XCTAssertEqual(rig.wakes, 0)
    }

    func testFailureRetriesAreBoundedAndResetOnNewSession() async {
        let rig = Rig()
        rig.closed = true
        rig.controller.setEnabled(true)
        await rig.update()
        rig.finish(false)
        await rig.update()
        rig.finish(false)
        await rig.update()
        await rig.update()
        XCTAssertEqual(rig.sleeps, 2)
        rig.controller.setEnabled(false)
        rig.controller.setEnabled(true)
        await rig.update()
        XCTAssertEqual(rig.sleeps, 3)
    }

    func testDisplayWakingWhileStillClosedAndOfflineDuringReopen() async {
        let rig = Rig()
        rig.closed = true
        rig.controller.setEnabled(true)
        await rig.update()
        rig.asleep = true
        rig.finish(true)
        await rig.update()
        rig.asleep = false
        await rig.update()
        XCTAssertEqual(rig.sleeps, 2)
        rig.finish(true)
        rig.closed = false
        rig.asleep = nil
        await rig.update()
        rig.asleep = true
        await rig.update()
        XCTAssertEqual(rig.wakes, 1)
    }
}
