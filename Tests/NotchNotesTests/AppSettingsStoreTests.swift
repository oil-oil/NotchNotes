import AppKit
import Carbon
import Combine
import Foundation
import SleepGuardCore
import XCTest
@testable import NotchNotes

@MainActor
final class AppSettingsStoreTests: XCTestCase {
    func testMenuBarOnlyModeSurvivesRestartAndCanBeChangedBack() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults, sleepDisabledState: { false })

        store.triggerMode = .menuBar
        let restored = AppSettingsStore(defaults: defaults, sleepDisabledState: { false })
        XCTAssertEqual(restored.triggerMode, .menuBar)

        restored.triggerMode = .hover
        let switchedBack = AppSettingsStore(defaults: defaults, sleepDisabledState: { false })
        XCTAssertEqual(switchedBack.triggerMode, .hover)
    }

    func testSelectedDisplayIDPersistsAndRestores() {
        let defaults = makeDefaults()
        defaults.set(1234, forKey: "notchNotes.selectedDisplayID")

        let store = AppSettingsStore(
            defaults: defaults,
            sleepDisabledState: { false }
        )

        XCTAssertEqual(store.selectedDisplayID, 1234)

        store.selectedDisplayID = 5678
        XCTAssertEqual(defaults.integer(forKey: "notchNotes.selectedDisplayID"), 5678)

        store.selectedDisplayID = nil
        XCTAssertNil(defaults.object(forKey: "notchNotes.selectedDisplayID"))
    }

    func testDisplaySelectionBridgesFollowPointerAndFixedDisplayID() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults, sleepDisabledState: { false })

        XCTAssertEqual(store.displaySelection, .followPointer)
        XCTAssertNil(store.selectedDisplayID)

        store.displaySelection = .fixed(4242)
        XCTAssertEqual(store.selectedDisplayID, 4242)
        XCTAssertEqual(store.displaySelection, .fixed(4242))

        let restored = AppSettingsStore(defaults: defaults, sleepDisabledState: { false })
        XCTAssertEqual(restored.displaySelection, .fixed(4242))

        restored.displaySelection = .followPointer
        XCTAssertNil(restored.selectedDisplayID)
        XCTAssertEqual(restored.displaySelection, .followPointer)
    }

    func testDrawerSizePresetAndCustomDimensionsPersistAndClamp() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults, sleepDisabledState: { false })

        XCTAssertEqual(store.drawerSizePreset, .medium)
        XCTAssertEqual(store.customDrawerWidth, DrawerSizeBounds.defaultCustomWidth)
        XCTAssertEqual(store.customDrawerHeight, DrawerSizeBounds.defaultCustomHeight)

        store.drawerSizePreset = .large
        let restoredLarge = AppSettingsStore(defaults: defaults, sleepDisabledState: { false })
        XCTAssertEqual(restoredLarge.drawerSizePreset, .large)

        restoredLarge.setCustomDrawerSize(width: 680, height: 520)
        XCTAssertEqual(restoredLarge.drawerSizePreset, .custom)
        XCTAssertEqual(restoredLarge.customDrawerWidth, 680)
        XCTAssertEqual(restoredLarge.customDrawerHeight, 520)

        let restoredCustom = AppSettingsStore(defaults: defaults, sleepDisabledState: { false })
        XCTAssertEqual(restoredCustom.drawerSizePreset, .custom)
        XCTAssertEqual(restoredCustom.customDrawerWidth, 680)
        XCTAssertEqual(restoredCustom.customDrawerHeight, 520)

        // Out-of-bounds values clamp cleanly to safe limits.
        restoredCustom.setCustomDrawerSize(width: 120, height: 9999)
        XCTAssertEqual(restoredCustom.customDrawerWidth, DrawerSizeBounds.minWidth)
        XCTAssertEqual(restoredCustom.customDrawerHeight, DrawerSizeBounds.maxHeight)

        // Corrupted persisted values fall back and clamp safely on init.
        defaults.set("invalid-preset", forKey: "notchNotes.drawerSizePreset")
        defaults.set(99999.0, forKey: "notchNotes.customDrawerWidth")
        defaults.set(-50.0, forKey: "notchNotes.customDrawerHeight")
        let recovered = AppSettingsStore(defaults: defaults, sleepDisabledState: { false })
        XCTAssertEqual(recovered.drawerSizePreset, .medium)
        XCTAssertEqual(recovered.customDrawerWidth, DrawerSizeBounds.maxWidth)
        XCTAssertEqual(recovered.customDrawerHeight, DrawerSizeBounds.minHeight)
    }

    func testCustomWindowSizeParserValidatesAndClampsInput() {
        XCTAssertEqual(
            DrawerSizePreference.parseCustomSize(widthText: " 640 ", heightText: "480"),
            NSSize(width: 640, height: 480)
        )
        XCTAssertEqual(
            DrawerSizePreference.parseCustomSize(widthText: "700pt", heightText: "500 px"),
            NSSize(width: 700, height: 500)
        )
        XCTAssertEqual(
            DrawerSizePreference.parseCustomSize(widthText: "200", heightText: "2000"),
            NSSize(width: DrawerSizeBounds.minWidth, height: DrawerSizeBounds.maxHeight)
        )
        XCTAssertNil(DrawerSizePreference.parseCustomSize(widthText: "", heightText: "480"))
        XCTAssertNil(DrawerSizePreference.parseCustomSize(widthText: "abc", heightText: "480"))
        XCTAssertNil(DrawerSizePreference.parseCustomSize(widthText: "0", heightText: "480"))
        XCTAssertNil(DrawerSizePreference.parseCustomSize(widthText: "-400", heightText: "480"))
    }

    func testSetCustomDrawerSizePublishesPreferenceAtomicallyOnce() {
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults, sleepDisabledState: { false })
        var received: [DrawerSizePreference] = []
        let cancellable = store.$drawerSizePreference
            .dropFirst()
            .sink { received.append($0) }
        defer { cancellable.cancel() }

        store.setCustomDrawerSize(width: 640, height: 500)

        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(
            received.first,
            DrawerSizePreference(preset: .custom, customSize: NSSize(width: 640, height: 500))
        )
    }

    func testSleepRecoveryWaitsUntilApplicationIsVisible() async {
        let defaults = makeDefaults()
        defaults.set(true, forKey: "notchNotes.completedSleepGuardRecoveryV1")
        defaults.set(true, forKey: "notchNotes.ownsSleepDisabled")
        let sleepGuard = FakeSystemSleepGuard()
        sleepGuard.resetResult = true

        let store = AppSettingsStore(
            defaults: defaults,
            systemSleepGuard: sleepGuard,
            sleepDisabledState: { true }
        )

        XCTAssertTrue(store.isKeepingAwake)
        XCTAssertFalse(store.isChangingKeepAwake)
        XCTAssertEqual(sleepGuard.resetCallCount, 0)

        store.recoverSleepAfterLaunchIfNeeded()
        await waitUntil { !store.isChangingKeepAwake }

        XCTAssertEqual(sleepGuard.resetCallCount, 1)
        XCTAssertFalse(defaults.bool(forKey: "notchNotes.ownsSleepDisabled"))
        XCTAssertFalse(store.isKeepingAwake)
    }

    func testLidObservationRequiresAnActiveCupIncludingExternalSessions() async {
        for external in [false, true] {
            var registrations = 0
            weak var installedObserver: NSObject?
            let lid = LidDisplayController(snapshot: {
                .init(closed: false, internalAsleep: false, hasOtherDisplays: false)
            }, sleep: { _ in XCTFail("Open lid requested display sleep") },
               wake: { XCTFail("Open lid requested display wake") }, observe: { _ in
                registrations += 1
                let observer = NSObject()
                installedObserver = observer
                return observer
            })
            let guardService = FakeSystemSleepGuard()
            guardService.shouldSuspendReadiness = true
            let store = AppSettingsStore(defaults: makeDefaults(), lidDisplay: lid,
                                         systemSleepGuard: guardService, sleepDisabledState: { external })
            XCTAssertEqual(registrations, 0)
            store.toggleKeepAwake()
            if !external {
                await waitUntil { guardService.isWaitingForReadiness }
                XCTAssertEqual(registrations, 0)
                guardService.resolveReadiness(.success(()))
                await waitUntil { !store.isChangingKeepAwake }
            }
            XCTAssertEqual(registrations, 1)
            XCTAssertNotNil(installedObserver)
            store.stopKeepingAwake()
            XCTAssertNil(installedObserver)
            await waitUntil { !store.isChangingKeepAwake }
        }
    }

    func testHelperFailureNeverClaimsSleepOwnership() async {
        let defaults = makeDefaults()
        defaults.set(true, forKey: "notchNotes.completedSleepGuardRecoveryV1")
        let sleepGuard = FakeSystemSleepGuard()
        sleepGuard.shouldSuspendReadiness = true
        sleepGuard.resetResult = true
        let store = AppSettingsStore(
            defaults: defaults,
            systemSleepGuard: sleepGuard,
            sleepDisabledState: { false }
        )

        store.toggleKeepAwake()
        await waitUntil { sleepGuard.isWaitingForReadiness }

        XCTAssertTrue(store.isChangingKeepAwake)
        XCTAssertFalse(defaults.bool(forKey: "notchNotes.ownsSleepDisabled"))

        sleepGuard.resolveReadiness(.failure(SystemSleepGuardError.helperLaunchFailed("Helper unavailable")))
        await waitUntil { !store.isChangingKeepAwake }

        XCTAssertFalse(defaults.bool(forKey: "notchNotes.ownsSleepDisabled"))
        XCTAssertFalse(store.isKeepingAwake)
        XCTAssertNotNil(store.keepAwakeErrorMessage)
    }

    func testPendingApprovalOffersSettingsWithoutStartingSession() {
        let defaults = makeDefaults()
        defaults.set(true, forKey: "notchNotes.completedSleepGuardRecoveryV1")
        let sleepGuard = FakeSystemSleepGuard()
        sleepGuard.startError = .approvalRequired
        sleepGuard.requiresApproval = true
        let store = AppSettingsStore(
            defaults: defaults,
            systemSleepGuard: sleepGuard,
            sleepDisabledState: { false }
        )

        store.toggleKeepAwake()
        XCTAssertFalse(store.isKeepingAwake)
        XCTAssertFalse(store.isChangingKeepAwake)
        XCTAssertTrue(store.keepAwakeNeedsApproval)
        XCTAssertNotNil(store.keepAwakeErrorMessage)
        XCTAssertFalse(defaults.bool(forKey: "notchNotes.ownsSleepDisabled"))
    }

    func testExternalKeepAwakeDoesNotStartHelperOrClaimOwnership() {
        let defaults = makeDefaults()
        let sleepGuard = FakeSystemSleepGuard()
        sleepGuard.resetResult = false
        let store = AppSettingsStore(defaults: defaults, systemSleepGuard: sleepGuard, sleepDisabledState: { true })
        store.recoverSleepAfterLaunchIfNeeded()
        XCTAssertEqual(sleepGuard.resetCallCount, 0)
        XCTAssertFalse(store.isKeepingAwake)
        store.toggleKeepAwake()
        XCTAssertTrue(store.isKeepingAwake)
        XCTAssertTrue(store.isUsingExternalKeepAwake)
        XCTAssertFalse(store.isChangingKeepAwake)
        XCTAssertNil(store.keepAwakeErrorMessage)
        XCTAssertEqual(sleepGuard.startCallCount, 0)
        XCTAssertFalse(defaults.bool(forKey: "notchNotes.ownsSleepDisabled"))

        store.toggleKeepAwake()
        store.stopKeepingAwake() // Quitting after toggling off must also be inert.
        XCTAssertEqual(sleepGuard.resetCallCount, 0)
        XCTAssertFalse(sleepGuard.recoveredLegacyState)
        XCTAssertFalse(store.isKeepingAwake)
        XCTAssertFalse(store.isUsingExternalKeepAwake)
        XCTAssertFalse(defaults.bool(forKey: "notchNotes.ownsSleepDisabled"))
    }

    func testExternalKeepAwakeTransfersToOwnedLeaseWhenOtherAppStops() async {
        let sleepGuard = FakeSystemSleepGuard()
        sleepGuard.shouldSuspendReadiness = true
        var sleepDisabled: Bool? = true
        let defaults = makeDefaults()
        let store = AppSettingsStore(defaults: defaults, systemSleepGuard: sleepGuard,
                                     sleepDisabledState: { sleepDisabled })
        store.toggleKeepAwake()
        XCTAssertTrue(store.isUsingExternalKeepAwake)
        sleepDisabled = nil
        await store.refreshExternalKeepAwakeState()
        XCTAssertTrue(store.isUsingExternalKeepAwake)
        XCTAssertEqual(sleepGuard.startCallCount, 0)
        sleepDisabled = false
        await store.refreshExternalKeepAwakeState()
        await waitUntil { sleepGuard.isWaitingForReadiness }
        XCTAssertFalse(store.isUsingExternalKeepAwake)
        XCTAssertTrue(store.isChangingKeepAwake)
        XCTAssertEqual(sleepGuard.startCallCount, 1)
        sleepGuard.resolveReadiness(.success(()))
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertTrue(store.isKeepingAwake)
        XCTAssertTrue(defaults.bool(forKey: "notchNotes.ownsSleepDisabled"))
        XCTAssertNil(store.keepAwakeErrorMessage)
        store.stopKeepingAwake()
        await waitUntil { !store.isChangingKeepAwake }
    }

    func testHandoffRetriesWhenExternalOwnerReleasesBeforeRecheck() async {
        let defaults = makeDefaults()
        let helper = FakeSystemSleepGuard()
        helper.shouldSuspendReadiness = true
        var disabled = true
        let store = AppSettingsStore(defaults: defaults, systemSleepGuard: helper, sleepDisabledState: { disabled })
        store.toggleKeepAwake()
        disabled = false
        await store.refreshExternalKeepAwakeState()
        await waitUntil { helper.isWaitingForReadiness }
        // The helper saw the external flag set. It is clear again before the UI sees the reply.
        helper.resolveReadiness(.failure(SleepGuardFailure("externally held", code: .alreadyDisabled)))
        await waitUntil { helper.isWaitingForReadiness || !store.isChangingKeepAwake }
        XCTAssertEqual(helper.startCallCount, 2)
        helper.resolveReadiness(.success(()))
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertTrue(store.isKeepingAwake)
        XCTAssertFalse(store.isUsingExternalKeepAwake)
        XCTAssertTrue(defaults.bool(forKey: "notchNotes.ownsSleepDisabled"))
        XCTAssertNil(store.keepAwakeErrorMessage)
        store.stopKeepingAwake()
        await waitUntil { !store.isChangingKeepAwake }
    }

    func testExplicitExternalRefusalRejoinsSharedSessionWithoutResettingPower() async {
        let helper = FakeSystemSleepGuard()
        helper.shouldSuspendReadiness = true
        helper.resetResult = false
        var disabled = true
        let store = AppSettingsStore(defaults: makeDefaults(), systemSleepGuard: helper, sleepDisabledState: { disabled })
        store.toggleKeepAwake()
        disabled = false
        await store.refreshExternalKeepAwakeState()
        await waitUntil { helper.isWaitingForReadiness }
        disabled = true
        helper.resolveReadiness(.failure(SleepGuardFailure("held", code: .alreadyDisabled)))
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertTrue(store.isUsingExternalKeepAwake)
        XCTAssertEqual(helper.resetCallCount, 0)
        XCTAssertFalse(helper.isRunning)
        XCTAssertNil(store.keepAwakeErrorMessage)
        store.stopKeepingAwake()
    }

    func testRepeatedExternalRefusalsStopAfterOneRetry() async {
        let helper = FakeSystemSleepGuard()
        helper.shouldSuspendReadiness = true
        let store = AppSettingsStore(defaults: makeDefaults(), systemSleepGuard: helper, sleepDisabledState: { false })
        store.toggleKeepAwake()
        for _ in 0..<2 {
            await waitUntil { helper.isWaitingForReadiness }
            helper.resolveReadiness(.failure(SleepGuardFailure("contended", code: .alreadyDisabled)))
        }
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertEqual(helper.startCallCount, 2)
        XCTAssertEqual(helper.resetCallCount, 0)
        XCTAssertFalse(store.isKeepingAwake)
        XCTAssertNotNil(store.keepAwakeErrorMessage)
    }

    func testUnknownPowerAfterRefusalDoesNotRetryOrClaimASession() async {
        let helper = FakeSystemSleepGuard()
        helper.shouldSuspendReadiness = true
        var disabled: Bool? = false
        let store = AppSettingsStore(defaults: makeDefaults(), systemSleepGuard: helper, sleepDisabledState: { disabled })
        store.toggleKeepAwake()
        await waitUntil { helper.isWaitingForReadiness }
        disabled = nil
        helper.resolveReadiness(.failure(SleepGuardFailure("held", code: .alreadyDisabled)))
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertEqual(helper.startCallCount, 1)
        XCTAssertFalse(store.isKeepingAwake)
        XCTAssertFalse(store.isUsingExternalKeepAwake)
        XCTAssertNotNil(store.keepAwakeErrorMessage)
    }

    func testQuittingDuringExternalHandoffCannotReactivateKeepAwake() async {
        let sleepGuard = FakeSystemSleepGuard()
        sleepGuard.shouldSuspendReadiness = true
        var disabled = true
        let store = AppSettingsStore(defaults: makeDefaults(), systemSleepGuard: sleepGuard,
                                     sleepDisabledState: { disabled })
        store.toggleKeepAwake()
        disabled = false
        await store.refreshExternalKeepAwakeState()
        await waitUntil { sleepGuard.isWaitingForReadiness }
        store.stopKeepingAwake()
        sleepGuard.resolveReadiness(.success(()))
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertFalse(store.isKeepingAwake)
        XCTAssertFalse(store.isUsingExternalKeepAwake)
        XCTAssertEqual(sleepGuard.startCallCount, 1)
    }

    func testHandoffFailureShowsActualCauseAndStops() async {
        let sleepGuard = FakeSystemSleepGuard()
        sleepGuard.startError = .approvalRequired
        sleepGuard.requiresApproval = true
        var disabled = true
        let store = AppSettingsStore(defaults: makeDefaults(), systemSleepGuard: sleepGuard,
                                     sleepDisabledState: { disabled })
        store.toggleKeepAwake()
        disabled = false
        await store.refreshExternalKeepAwakeState()
        XCTAssertFalse(store.isKeepingAwake)
        XCTAssertFalse(store.isChangingKeepAwake)
        XCTAssertTrue(store.keepAwakeNeedsApproval)
        await store.refreshExternalKeepAwakeState()
        XCTAssertEqual(sleepGuard.startCallCount, 1)
    }

    func testExternalMonitorHandsOffWithoutManualRefresh() async {
        let guardService = FakeSystemSleepGuard()
        guardService.shouldSuspendReadiness = true
        var disabled = true
        let store = AppSettingsStore(defaults: makeDefaults(), systemSleepGuard: guardService,
                                     sleepDisabledState: { disabled })
        store.toggleKeepAwake()
        disabled = false
        let deadline = ContinuousClock.now + .seconds(4)
        while !guardService.isWaitingForReadiness, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(guardService.isWaitingForReadiness)
        XCTAssertEqual(guardService.startCallCount, 1)
        guardService.resolveReadiness(.success(()))
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertTrue(store.isKeepingAwake)
        XCTAssertFalse(store.isUsingExternalKeepAwake)
        XCTAssertNil(store.keepAwakeErrorMessage)
        store.stopKeepingAwake()
        await waitUntil { !store.isChangingKeepAwake }
    }

    func testStoppingExternalModePreventsLaterAutomaticHandoff() async {
        let guardService = FakeSystemSleepGuard()
        var disabled = true
        let store = AppSettingsStore(defaults: makeDefaults(), systemSleepGuard: guardService,
                                     sleepDisabledState: { disabled })
        store.toggleKeepAwake()
        store.stopKeepingAwake()
        disabled = false
        try? await Task.sleep(for: .milliseconds(2200))
        XCTAssertEqual(guardService.startCallCount, 0)
        XCTAssertEqual(guardService.resetCallCount, 0)
        XCTAssertFalse(store.isKeepingAwake)
        XCTAssertNil(store.keepAwakeErrorMessage)
    }

    func testQuittingAndRelaunchingExternalSessionDoesNotRestoreSleep() {
        let defaults = makeDefaults()
        let sleepGuard = FakeSystemSleepGuard()
        let store = AppSettingsStore(defaults: defaults, systemSleepGuard: sleepGuard, sleepDisabledState: { true })
        store.toggleKeepAwake()
        store.stopKeepingAwake()
        XCTAssertEqual(sleepGuard.resetCallCount, 0)

        let restored = AppSettingsStore(defaults: defaults, systemSleepGuard: sleepGuard, sleepDisabledState: { true })
        restored.recoverSleepAfterLaunchIfNeeded()
        XCTAssertEqual(sleepGuard.resetCallCount, 0)
        XCTAssertFalse(restored.isKeepingAwake)
        XCTAssertFalse(defaults.bool(forKey: "notchNotes.ownsSleepDisabled"))
    }

    func testExternalKeepAwakeEnabledDuringStartupIsJoinedAfterCleanup() async {
        let sleepGuard = FakeSystemSleepGuard()
        sleepGuard.shouldSuspendReadiness = true
        var sleepDisabled = false
        let defaults = makeDefaults()
        let store = AppSettingsStore(
            defaults: defaults, systemSleepGuard: sleepGuard,
            sleepDisabledState: { sleepDisabled }
        )
        store.toggleKeepAwake()
        await waitUntil { sleepGuard.isWaitingForReadiness }
        sleepDisabled = true
        sleepGuard.resolveReadiness(.failure(SystemSleepGuardError.helperLaunchFailed("Sleep already disabled")))
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertTrue(store.isUsingExternalKeepAwake)
        XCTAssertTrue(store.isKeepingAwake)
        XCTAssertNil(store.keepAwakeErrorMessage)
        XCTAssertFalse(defaults.bool(forKey: "notchNotes.ownsSleepDisabled"))
        XCTAssertEqual(sleepGuard.resetCallCount, 1)
        store.stopKeepingAwake()
        XCTAssertEqual(sleepGuard.resetCallCount, 1)
    }

    func testExternalKeepAwakeDuringStartupIsNotJoinedWhenCleanupFails() async {
        let sleepGuard = FakeSystemSleepGuard()
        sleepGuard.shouldSuspendReadiness = true
        sleepGuard.resetResult = false
        var sleepDisabled = false
        let defaults = makeDefaults()
        let store = AppSettingsStore(
            defaults: defaults,
            systemSleepGuard: sleepGuard,
            sleepDisabledState: { sleepDisabled }
        )
        store.toggleKeepAwake()
        await waitUntil { sleepGuard.isWaitingForReadiness }
        sleepDisabled = true
        sleepGuard.resolveReadiness(.failure(SystemSleepGuardError.stateVerificationFailed))
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertFalse(store.isUsingExternalKeepAwake)
        XCTAssertFalse(store.isKeepingAwake)
        XCTAssertNotNil(store.keepAwakeErrorMessage)
        XCTAssertFalse(defaults.bool(forKey: "notchNotes.ownsSleepDisabled"))
    }

    func testOnlyLegacyOwnedStateRequestsLegacyRecovery() async {
        let defaults = makeDefaults()
        defaults.set(true, forKey: "notchNotes.ownsSleepDisabled")
        let sleepGuard = FakeSystemSleepGuard()
        let store = AppSettingsStore(defaults: defaults, systemSleepGuard: sleepGuard, sleepDisabledState: { true })
        store.recoverSleepAfterLaunchIfNeeded()
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertTrue(sleepGuard.recoveredLegacyState)
        XCTAssertTrue(defaults.bool(forKey: "notchNotes.completedPrivilegedSleepGuardMigrationV1"))
    }

    func testModernOwnedStateOnlyRequestsJournalRecovery() async {
        let defaults = makeDefaults()
        defaults.set(true, forKey: "notchNotes.ownsSleepDisabled")
        defaults.set(true, forKey: "notchNotes.completedPrivilegedSleepGuardMigrationV1")
        let sleepGuard = FakeSystemSleepGuard()
        let store = AppSettingsStore(defaults: defaults, systemSleepGuard: sleepGuard, sleepDisabledState: { true })
        store.recoverSleepAfterLaunchIfNeeded()
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertFalse(sleepGuard.recoveredLegacyState)
    }

    func testLegacyRecoveryCanRetryViaCoffeeAfterApproval() async {
        let defaults = makeDefaults()
        defaults.set(true, forKey: "notchNotes.ownsSleepDisabled")
        let sleepGuard = FakeSystemSleepGuard()
        sleepGuard.resetResult = false
        let store = AppSettingsStore(defaults: defaults, systemSleepGuard: sleepGuard, sleepDisabledState: { true })
        store.recoverSleepAfterLaunchIfNeeded()
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertTrue(store.isKeepingAwake)
        XCTAssertTrue(sleepGuard.recoveredLegacyState)
        XCTAssertFalse(defaults.bool(forKey: "notchNotes.completedPrivilegedSleepGuardMigrationV1"))

        sleepGuard.resetResult = true
        store.toggleKeepAwake()
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertEqual(sleepGuard.resetCallCount, 2)
        XCTAssertTrue(sleepGuard.recoveredLegacyState)
        XCTAssertFalse(store.isKeepingAwake)
        XCTAssertFalse(defaults.bool(forKey: "notchNotes.ownsSleepDisabled"))
        XCTAssertTrue(defaults.bool(forKey: "notchNotes.completedPrivilegedSleepGuardMigrationV1"))
    }

    func testLegacyRecoveryAfterRevocationCleansUpBeforeStartingHelperInSameProcess() async {
        let defaults = makeDefaults()
        defaults.set(true, forKey: "notchNotes.ownsSleepDisabled")
        var sleepDisabled = true
        let sleepGuard = FakeSystemSleepGuard()
        sleepGuard.requiresApproval = true
        sleepGuard.resetResult = false
        sleepGuard.shouldSuspendReadiness = true
        sleepGuard.onReset = { includingLegacyState, didReset in
            if includingLegacyState && didReset {
                sleepDisabled = false
            }
        }
        let store = AppSettingsStore(
            defaults: defaults,
            systemSleepGuard: sleepGuard,
            sleepDisabledState: { sleepDisabled }
        )

        store.recoverSleepAfterLaunchIfNeeded()
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertTrue(store.hasRevocationNotice)
        XCTAssertFalse(store.isKeepingAwake)
        XCTAssertFalse(store.isUsingExternalKeepAwake)
        XCTAssertEqual(sleepGuard.resetCallCount, 1)
        XCTAssertTrue(sleepGuard.recoveredLegacyState)
        XCTAssertTrue(defaults.bool(forKey: "notchNotes.ownsSleepDisabled"))
        XCTAssertFalse(defaults.bool(forKey: "notchNotes.completedPrivilegedSleepGuardMigrationV1"))

        sleepGuard.requiresApproval = false
        sleepGuard.resetResult = true
        store.toggleKeepAwake()
        store.toggleKeepAwake() // Concurrent click while recovery is in flight must be ignored.
        await waitUntil { sleepGuard.isWaitingForReadiness }

        XCTAssertEqual(sleepGuard.resetCallCount, 2)
        XCTAssertTrue(sleepGuard.recoveredLegacyState)
        XCTAssertTrue(defaults.bool(forKey: "notchNotes.completedPrivilegedSleepGuardMigrationV1"))
        XCTAssertEqual(sleepGuard.startCallCount, 1)
        XCTAssertFalse(store.isUsingExternalKeepAwake)

        sleepGuard.resolveReadiness(.success(()))
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertTrue(store.isKeepingAwake)
        XCTAssertFalse(store.isUsingExternalKeepAwake)
        XCTAssertTrue(defaults.bool(forKey: "notchNotes.ownsSleepDisabled"))
        XCTAssertNil(store.keepAwakeErrorMessage)

        store.toggleKeepAwake()
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertFalse(store.isKeepingAwake)
        XCTAssertFalse(defaults.bool(forKey: "notchNotes.ownsSleepDisabled"))
    }

    func testLegacyRecoveryFailureOnCoffeeRetryPreservesOwnershipAndNeverEntersExternalMode() async {
        let defaults = makeDefaults()
        defaults.set(true, forKey: "notchNotes.ownsSleepDisabled")
        var sleepDisabled = true
        let sleepGuard = FakeSystemSleepGuard()
        sleepGuard.requiresApproval = true
        sleepGuard.resetResult = false
        sleepGuard.shouldSuspendReadiness = true
        sleepGuard.onReset = { includingLegacyState, didReset in
            if includingLegacyState && didReset {
                sleepDisabled = false
            }
        }
        let store = AppSettingsStore(
            defaults: defaults,
            systemSleepGuard: sleepGuard,
            sleepDisabledState: { sleepDisabled }
        )

        store.recoverSleepAfterLaunchIfNeeded()
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertTrue(store.hasRevocationNotice)
        XCTAssertFalse(store.isKeepingAwake)

        // Retry after permission change while helper recovery still fails.
        sleepGuard.requiresApproval = false
        sleepGuard.resetResult = false
        store.toggleKeepAwake()
        await waitUntil { !store.isChangingKeepAwake }

        XCTAssertEqual(sleepGuard.resetCallCount, 2)
        XCTAssertTrue(sleepGuard.recoveredLegacyState)
        XCTAssertEqual(sleepGuard.startCallCount, 0)
        XCTAssertFalse(store.isKeepingAwake)
        XCTAssertFalse(store.isUsingExternalKeepAwake)
        XCTAssertTrue(defaults.bool(forKey: "notchNotes.ownsSleepDisabled"))
        XCTAssertFalse(defaults.bool(forKey: "notchNotes.completedPrivilegedSleepGuardMigrationV1"))
        XCTAssertNotNil(store.keepAwakeErrorMessage)

        // Legacy recovery remains pending and succeeds on a later retry.
        sleepGuard.resetResult = true
        store.toggleKeepAwake()
        await waitUntil { sleepGuard.isWaitingForReadiness }
        XCTAssertEqual(sleepGuard.resetCallCount, 3)
        XCTAssertTrue(sleepGuard.recoveredLegacyState)
        XCTAssertTrue(defaults.bool(forKey: "notchNotes.completedPrivilegedSleepGuardMigrationV1"))
        XCTAssertEqual(sleepGuard.startCallCount, 1)
        sleepGuard.resolveReadiness(.success(()))
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertTrue(store.isKeepingAwake)
        XCTAssertFalse(store.isUsingExternalKeepAwake)
        store.prepareForTermination()
    }

    func testRepeatedCoffeeClicksStartOnceAndStopRestoresIdle() async {
        let defaults = makeDefaults()
        let sleepGuard = FakeSystemSleepGuard()
        sleepGuard.shouldSuspendReadiness = true
        let store = AppSettingsStore(
            defaults: defaults,
            systemSleepGuard: sleepGuard,
            sleepDisabledState: { false }
        )
        store.toggleKeepAwake()
        store.toggleKeepAwake()
        await waitUntil { sleepGuard.isWaitingForReadiness }
        sleepGuard.resolveReadiness(.success(()))
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertTrue(store.isKeepingAwake)
        XCTAssertEqual(sleepGuard.startCallCount, 1)
        XCTAssertTrue(defaults.bool(forKey: "notchNotes.ownsSleepDisabled"))

        store.toggleKeepAwake()
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertFalse(store.isKeepingAwake)
        XCTAssertFalse(defaults.bool(forKey: "notchNotes.ownsSleepDisabled"))
    }

    func testUnexpectedHelperLossEndsTheAppSession() async {
        let sleepGuard = FakeSystemSleepGuard()
        sleepGuard.shouldSuspendReadiness = true
        let store = AppSettingsStore(
            defaults: makeDefaults(),
            systemSleepGuard: sleepGuard,
            sleepDisabledState: { false }
        )
        store.toggleKeepAwake()
        await waitUntil { sleepGuard.isWaitingForReadiness }
        sleepGuard.resolveReadiness(.success(()))
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertTrue(store.isKeepingAwake)

        sleepGuard.onUnexpectedStop?(SleepGuardFailure("Power-setting conflict", code: .powerConflict))
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertFalse(store.isKeepingAwake)
        XCTAssertEqual(store.keepAwakeErrorMessage, "Power-setting conflict")
    }

    func testExplicitLaunchStartsOnlyAfterSuccessfulCleanup() async {
        for initiallyDisabled in [false, true] {
            let defaults = makeDefaults()
            defaults.set(true, forKey: "notchNotes.ownsSleepDisabled")
            let helper = FakeSystemSleepGuard()
            helper.shouldSuspendReadiness = true
            let store = AppSettingsStore(defaults: defaults, systemSleepGuard: helper,
                                         sleepDisabledState: { initiallyDisabled && helper.resetCallCount == 0 })
            store.recoverSleepAfterLaunchIfNeeded(enableKeepAwake: true)
            XCTAssertEqual(helper.startCallCount, 0)
            await waitUntil { helper.isWaitingForReadiness }
            XCTAssertEqual(helper.resetCallCount, 1)
            helper.resolveReadiness(.success(()))
            await waitUntil { store.isKeepingAwake }
            store.recoverSleepAfterLaunchIfNeeded(enableKeepAwake: true)
            XCTAssertEqual(helper.startCallCount, 1)
            store.prepareForTermination()
        }
    }

    func testExplicitLaunchRespectsFailedCleanupCancellationAndExternalOwnership() async {
        for outcome in ["failed", "quit", "stop", "external", "revoked"] {
            let defaults = makeDefaults()
            defaults.set(true, forKey: "notchNotes.ownsSleepDisabled")
            let helper = FakeSystemSleepGuard()
            helper.requiresApproval = outcome == "revoked"
            helper.resetResult = outcome != "failed"
            let store = AppSettingsStore(defaults: defaults, systemSleepGuard: helper,
                                         sleepDisabledState: { outcome == "external" })
            store.recoverSleepAfterLaunchIfNeeded(enableKeepAwake: true)
            if outcome == "quit" { store.prepareForTermination() }
            if outcome == "stop" { store.stopKeepingAwake() }
            await waitUntil { !store.isChangingKeepAwake }
            XCTAssertEqual(helper.startCallCount, 0, outcome)
            XCTAssertEqual(store.isUsingExternalKeepAwake, outcome == "external", outcome)
            if outcome == "failed" || outcome == "revoked" { XCTAssertNotNil(store.keepAwakeErrorMessage) }
            store.prepareForTermination()
        }
    }

    func testExplicitLaunchWithPreviousInterruptionUsesCurrentPermissionOnce() async {
        for revoked in [true, false] {
            let defaults = makeDefaults()
            defaults.set(true, forKey: "notchNotes.interruptedByBackgroundPermission")
            let helper = FakeSystemSleepGuard()
            helper.requiresApproval = revoked
            helper.shouldSuspendReadiness = true
            let store = AppSettingsStore(defaults: defaults, systemSleepGuard: helper, sleepDisabledState: { false })
            var notices = 0
            store.onRevocationNotice = { notices += 1 }
            store.recoverSleepAfterLaunchIfNeeded(enableKeepAwake: true)
            if !revoked {
                await waitUntil { helper.isWaitingForReadiness }
                helper.resolveReadiness(.success(()))
                await waitUntil { store.isKeepingAwake }
            }
            XCTAssertEqual(notices, revoked ? 1 : 0)
            XCTAssertEqual(helper.startCallCount, revoked ? 0 : 1)
            XCTAssertEqual(store.hasRevocationNotice, revoked)
            store.prepareForTermination()
        }
    }

    func testKeepAwakeAlertTitlesIdentifyRevocationRestorationAndNewStartFailures() {
        for language in [AppLanguage.chinese, .english] {
            let defaults = makeDefaults()
            defaults.set(true, forKey: "notchNotes.interruptedByBackgroundPermission")
            let helper = FakeSystemSleepGuard()
            let store = AppSettingsStore(defaults: defaults, systemSleepGuard: helper, sleepDisabledState: { false })
            store.language = language
            for revoked in [true, false] {
                helper.requiresApproval = revoked
                store.recoverSleepAfterLaunchIfNeeded()
                let expected = revoked
                    ? (language == .chinese ? "后台运行权限已关闭" : "Background Permission Turned Off")
                    : (language == .chinese ? "后台运行权限已恢复" : "Background Permission Restored")
                XCTAssertEqual(store.keepAwakeAlertTitle, expected)
                XCTAssertEqual(store.keepAwakeNeedsApproval, revoked)
                store.dismissKeepAwakeError(acknowledging: false)
            }
            store.dismissKeepAwakeError()
            helper.startError = .helperUnreachable
            store.toggleKeepAwake()
            XCTAssertEqual(store.keepAwakeAlertTitle, store.strings.couldNotKeepMacAwakeTitle)
            XCTAssertNotNil(store.keepAwakeErrorMessage)
        }
    }

    func testRevokedPermissionStopsTheCupAndSurvivesSystemQuitUntilAcknowledged() async {
        let defaults = makeDefaults()
        let helper = FakeSystemSleepGuard()
        helper.shouldSuspendReadiness = true
        let store = AppSettingsStore(defaults: defaults, systemSleepGuard: helper, sleepDisabledState: { false })
        store.toggleKeepAwake()
        await waitUntil { helper.isWaitingForReadiness }
        helper.resolveReadiness(.success(()))
        await waitUntil { store.isKeepingAwake }
        var shown = 0
        store.onRevocationNotice = { shown += 1 }
        helper.requiresApproval = true
        helper.onUnexpectedStop?(nil)
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertFalse(store.isKeepingAwake)
        XCTAssertEqual(shown, 1)
        XCTAssertTrue(store.keepAwakeNeedsApproval)
        XCTAssertEqual(store.keepAwakeErrorMessage, store.strings.revokedCupRequiresRelaunch(needsApproval: true))
        XCTAssertFalse(store.shouldOfferPermissionSetup)
        store.dismissKeepAwakeError(acknowledging: false)
        let reopened = AppSettingsStore(defaults: defaults, systemSleepGuard: helper, sleepDisabledState: { false })
        reopened.recoverSleepAfterLaunchIfNeeded()
        XCTAssertEqual(reopened.keepAwakeErrorMessage, reopened.strings.backgroundPermissionRevoked)
        XCTAssertTrue(reopened.keepAwakeNeedsApproval)
        reopened.dismissKeepAwakeError()
        reopened.recoverSleepAfterLaunchIfNeeded()
        XCTAssertNil(reopened.keepAwakeErrorMessage)
        XCTAssertEqual(helper.startCallCount, 1)
        XCTAssertEqual(helper.preparationCount, 0)
    }

    func testRestoringPermissionBeforeDelayedQuitCannotRestartCupUntilRelaunch() async {
        let defaults = makeDefaults()
        let helper = FakeSystemSleepGuard()
        helper.shouldSuspendReadiness = true
        var disabled = false
        let store = AppSettingsStore(defaults: defaults, systemSleepGuard: helper, sleepDisabledState: { disabled })
        store.toggleKeepAwake()
        await waitUntil { helper.isWaitingForReadiness }
        helper.resolveReadiness(.success(()))
        await waitUntil { store.isKeepingAwake }
        helper.requiresApproval = true
        helper.onUnexpectedStop?(nil)
        await waitUntil { !store.isChangingKeepAwake }
        store.dismissKeepAwakeError()
        helper.requiresApproval = false
        for external in [true, false] {
            disabled = external
            store.toggleKeepAwake()
            XCTAssertTrue(store.cupRequiresRelaunch)
            XCTAssertFalse(store.isKeepingAwake)
            XCTAssertFalse(store.isUsingExternalKeepAwake)
            XCTAssertFalse(store.keepAwakeNeedsApproval)
            XCTAssertEqual(store.keepAwakeErrorMessage, store.strings.revokedCupRequiresRelaunch(needsApproval: false))
            store.dismissKeepAwakeError()
        }
        store.prepareForTermination()
        store.prepareForTermination()
        store.toggleKeepAwake()
        XCTAssertEqual(helper.startCallCount, 1)

        let fresh = AppSettingsStore(defaults: defaults, systemSleepGuard: helper, sleepDisabledState: { false })
        XCTAssertFalse(fresh.cupRequiresRelaunch)
        fresh.toggleKeepAwake()
        await waitUntil { helper.isWaitingForReadiness }
        helper.resolveReadiness(.success(()))
        await waitUntil { fresh.isKeepingAwake }
        XCTAssertEqual(helper.startCallCount, 2)
        fresh.prepareForTermination()
        XCTAssertTrue(defaults.bool(forKey: "notchNotes.ownsSleepDisabled"))
        XCTAssertFalse(helper.isRunning)
    }

    func testQuitReviewExcludesUserQuitLogoutShutdownRestartAndUnknownReasons() {
        let quit = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEQuitApplication),
            targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        XCTAssertFalse(AppDelegate.canReviewQuit(event: nil, senderIsLoginWindow: true, sessionIsEnding: false))
        XCTAssertFalse(AppDelegate.canReviewQuit(event: quit, senderIsLoginWindow: false, sessionIsEnding: false))
        XCTAssertFalse(AppDelegate.canReviewQuit(event: quit, senderIsLoginWindow: true, sessionIsEnding: true))
        XCTAssertTrue(AppDelegate.canReviewQuit(event: quit, senderIsLoginWindow: true, sessionIsEnding: false))
        for reason in [kAEQuitAll, kAEShutDown, kAERestart, kAEReallyLogOut, 42] {
            quit.setParam(NSAppleEventDescriptor(enumCode: OSType(reason)), forKeyword: AEKeyword(kAEQuitReason))
            XCTAssertFalse(AppDelegate.canReviewQuit(event: quit, senderIsLoginWindow: true, sessionIsEnding: false))
        }
    }

    func testContinueRequiresFreshApprovalAndDoesNotStartCup() async {
        let helper = FakeSystemSleepGuard()
        let store = AppSettingsStore(defaults: makeDefaults(), systemSleepGuard: helper, sleepDisabledState: { false })
        helper.setupRegistration = .init(identity: "81", isReady: true, needsApproval: false)
        XCTAssertFalse(store.confirmContinueAfterReapproval())
        helper.shouldSuspendReadiness = true
        store.toggleKeepAwake()
        await waitUntil { helper.isWaitingForReadiness }
        helper.resolveReadiness(.success(()))
        await waitUntil { store.isKeepingAwake }
        helper.requiresApproval = true
        helper.setupRegistration = .init(identity: "81", isReady: false, needsApproval: true)
        helper.onUnexpectedStop?(nil)
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertFalse(store.confirmContinueAfterReapproval())
        helper.requiresApproval = false
        helper.setupRegistration = .init(identity: "81", isReady: true, needsApproval: false)
        XCTAssertTrue(store.confirmContinueAfterReapproval())
        XCTAssertFalse(store.confirmContinueAfterReapproval())
        XCTAssertFalse(store.cupRequiresRelaunch)
        XCTAssertFalse(store.isKeepingAwake)
        XCTAssertEqual(helper.startCallCount, 1)
    }

    func testSystemQuitBeforeDisconnectSavesNoticeAndRespectsRestoredPermission() async {
        let defaults = makeDefaults()
        let helper = FakeSystemSleepGuard()
        defaults.set(true, forKey: "notchNotes.ownsSleepDisabled")
        let interrupted = AppSettingsStore(defaults: defaults, systemSleepGuard: helper, sleepDisabledState: { true })
        helper.requiresApproval = true
        interrupted.prepareForTermination()
        helper.requiresApproval = false
        let reopened = AppSettingsStore(defaults: defaults, systemSleepGuard: helper, sleepDisabledState: { false })
        reopened.recoverSleepAfterLaunchIfNeeded()
        await waitUntil { !reopened.isChangingKeepAwake }
        XCTAssertFalse(reopened.keepAwakeNeedsApproval)
        XCTAssertEqual(reopened.keepAwakeErrorMessage, reopened.strings.interruptedCupPermissionRestored)
        XCTAssertFalse(reopened.isKeepingAwake)
        XCTAssertEqual(helper.startCallCount, 0)
    }

    func testNotesRemainEditableAcrossReopensWhileBackgroundPermissionStaysOff() throws {
        let defaults = makeDefaults()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = directory.appendingPathComponent("notes.json")
        let helper = FakeSystemSleepGuard()
        helper.requiresApproval = true
        defaults.set(true, forKey: "notchNotes.interruptedByBackgroundPermission")
        var expectedText = ""
        for launch in 1...3 {
            let settings = AppSettingsStore(defaults: defaults, systemSleepGuard: helper, sleepDisabledState: { false })
            settings.recoverSleepAfterLaunchIfNeeded()
            if launch == 1 {
                XCTAssertTrue(settings.keepAwakeNeedsApproval)
                settings.dismissKeepAwakeError()
            } else {
                XCTAssertNil(settings.keepAwakeErrorMessage)
            }
            let notes = NoteStore(defaults: defaults, archiveURL: archive)
            XCTAssertEqual(notes.text, expectedText)
            expectedText += "第\(launch)次编辑📝\n"
            notes.updateText(expectedText)
            settings.prepareForTermination()
            notes.flush()
            XCTAssertFalse(settings.isKeepingAwake)
        }
        // A fresh preferences domain forces the last reopen to read the disk archive.
        XCTAssertEqual(NoteStore(defaults: makeDefaults(), archiveURL: archive).text, expectedText)
        XCTAssertTrue(helper.requiresApproval)
        XCTAssertEqual(helper.startCallCount, 0)
        XCTAssertEqual(helper.preparationCount, 0)
    }

    func testRevokedPermissionWithoutAnOwnedSessionDoesNotInterruptNotes() {
        let helper = FakeSystemSleepGuard()
        helper.requiresApproval = true
        let store = AppSettingsStore(defaults: makeDefaults(), systemSleepGuard: helper, sleepDisabledState: { true })
        store.recoverSleepAfterLaunchIfNeeded()
        XCTAssertNil(store.keepAwakeErrorMessage)
        store.toggleKeepAwake()
        XCTAssertTrue(store.isUsingExternalKeepAwake)
        store.prepareForTermination()
        XCTAssertFalse(store.hasRevocationNotice)
        XCTAssertEqual(helper.startCallCount, 0)
        store.stopKeepingAwake()
    }

    func testQuittingWhileStartingCannotReactivateKeepAwake() async {
        let sleepGuard = FakeSystemSleepGuard()
        sleepGuard.shouldSuspendReadiness = true
        let store = AppSettingsStore(
            defaults: makeDefaults(),
            systemSleepGuard: sleepGuard,
            sleepDisabledState: { false }
        )
        store.toggleKeepAwake()
        await waitUntil { sleepGuard.isWaitingForReadiness }
        store.prepareForTermination()
        sleepGuard.resolveReadiness(.success(()))
        await waitUntil { !store.isChangingKeepAwake }
        await Task.yield()
        store.toggleKeepAwake()
        XCTAssertEqual(sleepGuard.startCallCount, 1)
        XCTAssertFalse(store.isKeepingAwake)
    }

    func testPermissionSetupAsksOnceAndOnlyOffersAnUpgradeForTheSelectedHelper() async {
        let helper = FakeSystemSleepGuard()
        let login = FakeLaunchAtLoginController()
        let store = AppSettingsStore(defaults: makeDefaults(), systemSleepGuard: helper, launchAtLoginController: login)
        XCTAssertFalse(store.shouldOfferPermissionSetup)
        helper.setupRegistration = SleepHelperRegistration(identity: "first", isReady: false, needsApproval: false)
        XCTAssertTrue(store.shouldOfferPermissionSetup)
        store.recordPermissionSetupPresented()
        XCTAssertFalse(store.shouldOfferPermissionSetup)
        helper.setupRegistration = SleepHelperRegistration(identity: "second", isReady: false, needsApproval: false)
        XCTAssertFalse(store.shouldOfferPermissionSetup)
        let result = await store.applyPermissionSetup(helper: true, login: false)
        XCTAssertNil(result.helper)
        XCTAssertFalse(store.permissionSetupStatus.allEnabled(helper: true, login: false))
        XCTAssertEqual(helper.preparationCount, 1)
        XCTAssertEqual(helper.startCallCount, 0)
        XCTAssertEqual(login.registerCallCount, 0)
        XCTAssertFalse(store.isKeepingAwake)
        XCTAssertTrue(store.shouldOfferPermissionSetup)
        helper.setupRegistration = SleepHelperRegistration(identity: "second", isReady: true, needsApproval: false)
        XCTAssertFalse(store.shouldOfferPermissionSetup)
    }

    func testPermissionSetupCanEnableLoginAloneAndRetainsAlreadyEnabledItems() async {
        let helper = FakeSystemSleepGuard()
        let login = FakeLaunchAtLoginController()
        let store = AppSettingsStore(defaults: makeDefaults(), systemSleepGuard: helper, launchAtLoginController: login)
        let loginOnly = await store.applyPermissionSetup(helper: false, login: true)
        XCTAssertNil(loginOnly.login)
        XCTAssertTrue(store.permissionSetupStatus.allEnabled(helper: false, login: true))
        XCTAssertEqual(helper.preparationCount, 0)
        XCTAssertEqual(login.status, .enabled)
        _ = await store.applyPermissionSetup(helper: false, login: false)
        XCTAssertEqual(login.unregisterCallCount, 0)
        XCTAssertEqual(login.status, .enabled)
        let menu = AppDelegate()
        menu.settingsStoreOverrideForTesting = store
        let setup = menu.makeStatusContextMenu(language: .chinese).items.first { $0.title == "权限设置" }
        XCTAssertNotNil(setup?.action)
        XCTAssertTrue(setup?.target === menu)
    }

    func testPermissionSetupCombinesApprovalsAndKeepsIndependentErrors() async {
        let helper = FakeSystemSleepGuard()
        let login = FakeLaunchAtLoginController()
        let store = AppSettingsStore(defaults: makeDefaults(), systemSleepGuard: helper, launchAtLoginController: login)
        helper.setupRegistration = SleepHelperRegistration(identity: "build", isReady: false, needsApproval: true)
        login.registerError = .approvalRequired
        let both = await store.applyPermissionSetup(helper: true, login: true)
        XCTAssertTrue(store.permissionSetupStatus.needsApproval(helper: true, login: true))
        XCTAssertFalse(store.permissionSetupStatus.allEnabled(helper: true, login: true))
        XCTAssertNil(both.helper)
        XCTAssertNil(both.login)
        XCTAssertEqual(login.registerCallCount, 1)
        XCTAssertEqual(helper.preparationCount, 0)
        helper.setupRegistration = SleepHelperRegistration(identity: "build", isReady: false, needsApproval: false)
        helper.preparationError = SystemSleepGuardError.helperUnreachable
        let partial = await store.applyPermissionSetup(helper: true, login: true)
        XCTAssertTrue(store.permissionSetupStatus.needsApproval(helper: true, login: true))
        XCTAssertFalse(store.permissionSetupStatus.needsApproval(helper: true, login: false))
        XCTAssertFalse(store.permissionSetupStatus.allEnabled(helper: true, login: true))
        XCTAssertNotNil(partial.helper)
        XCTAssertNil(partial.login)
        XCTAssertEqual(login.registerCallCount, 1)
        XCTAssertEqual(helper.startCallCount, 0)
    }

    func testUnreachableHelperAndStaleApprovalUseCurrentStatusForSettingsAndMessage() async {
        for cause in [SystemSleepGuardError.helperUnreachable, .approvalRequired] {
            for pending in [false, true] {
                let helper = FakeSystemSleepGuard()
                helper.shouldSuspendReadiness = true
                let store = AppSettingsStore(defaults: makeDefaults(), systemSleepGuard: helper, sleepDisabledState: { false })
                store.toggleKeepAwake()
                await waitUntil { helper.isWaitingForReadiness }
                helper.requiresApproval = pending
                helper.resolveReadiness(.failure(cause))
                await waitUntil { !store.isChangingKeepAwake }
                let expected: SystemSleepGuardError = pending ? .approvalRequired : .helperUnreachable
                XCTAssertEqual(store.keepAwakeErrorMessage, expected.userMessage(for: store.language))
                XCTAssertEqual(store.keepAwakeNeedsApproval, pending)
                XCTAssertFalse(store.isKeepingAwake)
            }
        }
        for language in [AppLanguage.english, .chinese] {
            let text = SystemSleepGuardError.helperUnreachable.userMessage(for: language) ?? ""
            XCTAssertFalse(text.contains("登录项") || text.contains("Login Items"))
            XCTAssertFalse(text.contains("重新登记") || text.contains("re-registered"))
        }
    }

    func testPermissionRefreshNeverAddsTheOtherItemToTheSubmittedSelection() {
        for helperReady in [false, true] {
            for login in [LaunchAtLoginStatus.enabled, .notRegistered, .requiresApproval] {
                let status = PermissionSetupStatus(helper: SleepHelperRegistration(identity: "current", isReady: helperReady, needsApproval: false), login: login)
                let helperOnly = PermissionSetupSelection(helper: true).available(in: status, canConfigureLogin: true)
                XCTAssertFalse(helperOnly.login)
                XCTAssertEqual(helperOnly.helper, !helperReady)
                let loginOnly = PermissionSetupSelection(login: true).available(in: status, canConfigureLogin: true)
                XCTAssertFalse(loginOnly.helper)
                XCTAssertEqual(loginOnly.login, login != .enabled)
            }
        }
    }

    func testPermissionSetupChecksBothStatesAfterApprovalAndSkipsReadyItemsOnRetry() async {
        let helper = FakeSystemSleepGuard()
        let login = FakeLaunchAtLoginController()
        let store = AppSettingsStore(defaults: makeDefaults(), systemSleepGuard: helper, launchAtLoginController: login)
        helper.setupRegistration = SleepHelperRegistration(identity: "current", isReady: false, needsApproval: false)
        login.statusAfterRegister = .requiresApproval
        _ = await store.applyPermissionSetup(helper: true, login: true)
        XCTAssertFalse(store.permissionSetupStatus.allEnabled(helper: true, login: true))
        XCTAssertTrue(store.permissionSetupStatus.needsApproval(helper: true, login: true))
        login.status = .enabled
        XCTAssertFalse(store.permissionSetupStatus.needsApproval(helper: true, login: true))
        XCTAssertFalse(store.permissionSetupStatus.allEnabled(helper: true, login: true))
        helper.setupRegistration = SleepHelperRegistration(identity: "current", isReady: true, needsApproval: false)
        XCTAssertTrue(store.permissionSetupStatus.allEnabled(helper: true, login: true))
        _ = await store.applyPermissionSetup(helper: true, login: true)
        XCTAssertEqual(helper.preparationCount, 1)
        XCTAssertEqual(login.registerCallCount, 1)
        login.status = .notRegistered
        XCTAssertFalse(store.permissionSetupStatus.allEnabled(helper: true, login: true))
        XCTAssertTrue(store.permissionSetupStatus.allEnabled(helper: true, login: false))
        XCTAssertFalse(store.permissionSetupStatus.allEnabled(helper: false, login: false))
    }

    func testPermissionSetupWithMissingHelperOrUnconfirmedRegistrationDoesNotFinish() async {
        let helper = FakeSystemSleepGuard()
        let login = FakeLaunchAtLoginController()
        let store = AppSettingsStore(defaults: makeDefaults(), systemSleepGuard: helper, launchAtLoginController: login)
        login.statusAfterRegister = .notRegistered
        let result = await store.applyPermissionSetup(helper: true, login: true)
        XCTAssertEqual(result.helper, store.strings.setupInApplications)
        XCTAssertEqual(helper.preparationCount, 0)
        XCTAssertFalse(store.permissionSetupStatus.allEnabled(helper: true, login: true))
        XCTAssertFalse(store.permissionSetupStatus.needsApproval(helper: true, login: true))
        helper.setupRegistration = SleepHelperRegistration(identity: "build", isReady: false, needsApproval: false)
        helper.preparationError = SystemSleepGuardError.approvalRequired
        _ = await store.applyPermissionSetup(helper: true, login: false)
        XCTAssertFalse(store.permissionSetupStatus.needsApproval(helper: true, login: false))
        XCTAssertFalse(store.permissionSetupStatus.allEnabled(helper: true, login: false))
    }

    func testLaunchAtLoginTogglesOnAndOffWithoutRegisteringOnInit() {
        let controller = FakeLaunchAtLoginController(status: .notRegistered)
        let store = AppSettingsStore(
            defaults: makeDefaults(),
            sleepDisabledState: { false },
            launchAtLoginController: controller
        )

        XCTAssertTrue(store.canConfigureLaunchAtLogin)
        XCTAssertFalse(store.isLaunchAtLoginEnabled)
        XCTAssertNil(store.launchAtLoginErrorMessage)
        XCTAssertFalse(store.launchAtLoginNeedsApproval)
        XCTAssertEqual(controller.registerCallCount, 0)
        XCTAssertEqual(controller.unregisterCallCount, 0)

        store.toggleLaunchAtLogin()
        XCTAssertEqual(controller.registerCallCount, 1)
        XCTAssertTrue(store.isLaunchAtLoginEnabled)
        XCTAssertNil(store.launchAtLoginErrorMessage)
        XCTAssertFalse(store.launchAtLoginNeedsApproval)

        store.toggleLaunchAtLogin()
        XCTAssertEqual(controller.unregisterCallCount, 1)
        XCTAssertFalse(store.isLaunchAtLoginEnabled)
        XCTAssertNil(store.launchAtLoginErrorMessage)
        XCTAssertFalse(store.launchAtLoginNeedsApproval)

        controller.status = .enabled
        let restored = AppSettingsStore(
            defaults: makeDefaults(),
            sleepDisabledState: { false },
            launchAtLoginController: controller
        )
        XCTAssertTrue(restored.isLaunchAtLoginEnabled)
        XCTAssertEqual(controller.registerCallCount, 1)
    }

    func testUnpackagedEnvironmentBlocksLaunchAtLoginWithoutCallingRegister() {
        let controller = FakeLaunchAtLoginController(canConfigure: false, status: .notRegistered)
        let store = AppSettingsStore(
            defaults: makeDefaults(),
            sleepDisabledState: { false },
            launchAtLoginController: controller
        )

        XCTAssertFalse(store.canConfigureLaunchAtLogin)
        XCTAssertFalse(store.isLaunchAtLoginEnabled)

        store.setLaunchAtLoginEnabled(true)
        XCTAssertEqual(controller.registerCallCount, 0)
        XCTAssertFalse(store.isLaunchAtLoginEnabled)
        XCTAssertFalse(store.launchAtLoginNeedsApproval)
        XCTAssertEqual(
            store.launchAtLoginErrorMessage,
            LaunchAtLoginError.notPackaged.userMessage
        )

        store.dismissLaunchAtLoginError()
        XCTAssertNil(store.launchAtLoginErrorMessage)

        store.setLaunchAtLoginEnabled(false)
        XCTAssertEqual(controller.unregisterCallCount, 0)
        XCTAssertFalse(store.isLaunchAtLoginEnabled)
        XCTAssertNil(store.launchAtLoginErrorMessage)
    }

    func testLaunchAtLoginRequiresApprovalSurfacesSettingsAction() {
        let controller = FakeLaunchAtLoginController(status: .notRegistered)
        controller.registerError = .approvalRequired
        let store = AppSettingsStore(
            defaults: makeDefaults(),
            sleepDisabledState: { false },
            launchAtLoginController: controller
        )

        store.setLaunchAtLoginEnabled(true)
        XCTAssertEqual(controller.registerCallCount, 1)
        XCTAssertFalse(store.isLaunchAtLoginEnabled)
        XCTAssertTrue(store.launchAtLoginNeedsApproval)
        XCTAssertEqual(
            store.launchAtLoginErrorMessage,
            LaunchAtLoginError.approvalRequired.userMessage
        )

        store.openLaunchAtLoginApprovalSettings()
        XCTAssertEqual(controller.openApprovalSettingsCallCount, 1)
        XCTAssertFalse(store.launchAtLoginNeedsApproval)
        XCTAssertNil(store.launchAtLoginErrorMessage)
    }

    func testRefreshLaunchAtLoginStateSyncsExternalChangesAndApplicationActivation() {
        let controller = FakeLaunchAtLoginController(status: .notRegistered)
        controller.registerError = .approvalRequired
        let store = AppSettingsStore(
            defaults: makeDefaults(),
            sleepDisabledState: { false },
            launchAtLoginController: controller
        )

        store.setLaunchAtLoginEnabled(true)
        XCTAssertTrue(store.launchAtLoginNeedsApproval)
        XCTAssertNotNil(store.launchAtLoginErrorMessage)

        controller.status = .enabled
        store.refreshLaunchAtLoginState()
        XCTAssertTrue(store.isLaunchAtLoginEnabled)
        XCTAssertFalse(store.launchAtLoginNeedsApproval)
        XCTAssertNil(store.launchAtLoginErrorMessage)

        controller.status = .requiresApproval
        NotificationCenter.default.post(
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )
        XCTAssertFalse(store.isLaunchAtLoginEnabled)
        XCTAssertFalse(store.launchAtLoginNeedsApproval)
        XCTAssertNil(store.launchAtLoginErrorMessage)

        controller.status = .enabled
        NotificationCenter.default.post(
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )
        XCTAssertTrue(store.isLaunchAtLoginEnabled)
    }

    func testLaunchAtLoginUnregisterFailurePreservesEnabledStateAndReportsError() {
        let controller = FakeLaunchAtLoginController(status: .enabled)
        controller.unregisterError = .unregistrationFailed("Permission denied.")
        let store = AppSettingsStore(
            defaults: makeDefaults(),
            sleepDisabledState: { false },
            launchAtLoginController: controller
        )

        XCTAssertTrue(store.isLaunchAtLoginEnabled)

        store.setLaunchAtLoginEnabled(false)
        XCTAssertEqual(controller.unregisterCallCount, 1)
        XCTAssertTrue(store.isLaunchAtLoginEnabled)
        XCTAssertFalse(store.launchAtLoginNeedsApproval)
        XCTAssertEqual(
            store.launchAtLoginErrorMessage,
            LaunchAtLoginError.unregistrationFailed("Permission denied.").userMessage
        )
    }

    private func makeDefaults() -> UserDefaults {
        let suiteName = "AppSettingsStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        addTeardownBlock {
            UserDefaults.removeTestSuiteAndPlist(named: suiteName)
        }
        return defaults
    }

    private func waitUntil(
        _ condition: @escaping @MainActor () -> Bool
    ) async {
        for _ in 0..<100 where !condition() {
            await Task.yield()
        }
        XCTAssertTrue(condition())
    }
}

@MainActor
private final class FakeSystemSleepGuard: SystemSleepGuardControlling {
    var setupRegistration: SleepHelperRegistration?
    var preparationError: Error?
    private(set) var preparationCount = 0
    func prepareRegistration() async throws {
        preparationCount += 1
        if let preparationError { throw preparationError }
    }
    var onUnexpectedStop: ((SleepGuardFailure?) -> Void)?
    var requiresApproval = false
    var startError: SystemSleepGuardError?
    private(set) var startCallCount = 0
    var isRunning = false
    var shouldSuspendReadiness = false
    var resetResult = true
    private(set) var isWaitingForReadiness = false
    private(set) var resetCallCount = 0
    private var readinessContinuation: CheckedContinuation<Void, Error>?

    func start() throws {
        startCallCount += 1
        if let startError { throw startError }
        isRunning = true
    }

    func waitUntilReady() async throws {
        guard shouldSuspendReadiness else {
            throw SystemSleepGuardError.helperLaunchFailed("Fake helper was not configured.")
        }

        isWaitingForReadiness = true
        return try await withCheckedThrowingContinuation { continuation in
            readinessContinuation = continuation
        }
    }

    func resolveReadiness(_ result: Result<Void, Error>) {
        isWaitingForReadiness = false
        readinessContinuation?.resume(with: result)
        readinessContinuation = nil
    }

    func requestStop() {
        isRunning = false
    }

    private(set) var recoveredLegacyState = false
    var onReset: ((Bool, Bool) -> Void)?

    func resetSleepIfNeeded(includingLegacyState: Bool) async -> Bool {
        recoveredLegacyState = includingLegacyState
        resetCallCount += 1
        isRunning = false
        onReset?(includingLegacyState, resetResult)
        return resetResult
    }
}

@MainActor
private final class FakeLaunchAtLoginController: LaunchAtLoginControlling {
    var canConfigure: Bool
    var status: LaunchAtLoginStatus
    var registerError: LaunchAtLoginError?
    var unregisterError: LaunchAtLoginError?
    var statusAfterRegister: LaunchAtLoginStatus = .enabled
    var statusAfterUnregister: LaunchAtLoginStatus = .notRegistered
    private(set) var registerCallCount = 0
    private(set) var unregisterCallCount = 0
    private(set) var openApprovalSettingsCallCount = 0

    init(
        canConfigure: Bool = true,
        status: LaunchAtLoginStatus = .notRegistered
    ) {
        self.canConfigure = canConfigure
        self.status = status
    }

    func register() throws {
        registerCallCount += 1
        if let registerError {
            if registerError == .approvalRequired {
                status = .requiresApproval
            }
            throw registerError
        }
        status = statusAfterRegister
    }

    func unregister() throws {
        unregisterCallCount += 1
        if let unregisterError {
            throw unregisterError
        }
        status = statusAfterUnregister
    }

    func openApprovalSettings() {
        openApprovalSettingsCallCount += 1
    }
}

extension UserDefaults {
    static func removeTestSuiteAndPlist(named suiteName: String) {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        CFPreferencesAppSynchronize(suiteName as CFString)
        let plistURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/\(suiteName).plist")
        try? FileManager.default.removeItem(at: plistURL)
    }

    func removeTestSuiteAndPlist(named suiteName: String) {
        Self.removeTestSuiteAndPlist(named: suiteName)
    }
}
