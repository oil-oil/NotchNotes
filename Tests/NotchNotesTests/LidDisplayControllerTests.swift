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
            return NSObject()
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
