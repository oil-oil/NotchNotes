import AppKit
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
        store.stopKeepingAwake()
        sleepGuard.resolveReadiness(.success(()))
        await waitUntil { !store.isChangingKeepAwake }
        XCTAssertFalse(store.isKeepingAwake)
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

    func resetSleepIfNeeded(includingLegacyState: Bool) async -> Bool {
        recoveredLegacyState = includingLegacyState
        resetCallCount += 1
        isRunning = false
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
