import AppKit
import Combine
import CoreGraphics
import Foundation
import SleepGuardCore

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

struct PermissionSetupStatus {
    var helper: SleepHelperRegistration?
    var login: LaunchAtLoginStatus = .notRegistered

    func allEnabled(helper selectedHelper: Bool, login selectedLogin: Bool) -> Bool {
        (selectedHelper || selectedLogin) && (!selectedHelper || helper?.isReady == true)
            && (!selectedLogin || login == .enabled)
    }

    func needsApproval(helper selectedHelper: Bool, login selectedLogin: Bool) -> Bool {
        (selectedHelper && helper?.needsApproval == true) || (selectedLogin && login == .requiresApproval)
    }
}

struct PermissionSetupErrors {
    var helper: String?
    var login: String?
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
    private struct KeepAwakeAlert {
        let title: String
        let message: String
        var needsApproval = false
    }
    @Published private var keepAwakeAlert: KeepAwakeAlert?
    var keepAwakeAlertTitle: String { keepAwakeAlert?.title ?? strings.couldNotKeepMacAwakeTitle }
    var keepAwakeErrorMessage: String? { keepAwakeAlert?.message }
    var keepAwakeNeedsApproval: Bool { keepAwakeAlert?.needsApproval ?? false }
    @Published private(set) var isLaunchAtLoginEnabled = false
    @Published private(set) var launchAtLoginErrorMessage: String?
    @Published private(set) var launchAtLoginNeedsApproval = false

    private static let triggerModeKey = "notchNotes.triggerMode"
    private static let selectedDisplayIDKey = "notchNotes.selectedDisplayID"
    private static let drawerSizePresetKey = "notchNotes.drawerSizePreset"
    private static let customDrawerWidthKey = "notchNotes.customDrawerWidth"
    private static let customDrawerHeightKey = "notchNotes.customDrawerHeight"
    private static let languageKey = "notchNotes.language"
    private static let interruptedByRevocationKey = "notchNotes.interruptedByBackgroundPermission"
    var hasRevocationNotice: Bool { defaults.bool(forKey: Self.interruptedByRevocationKey) }
    // The system can deliver the quit requested for this process after access
    // has already been restored. A fresh process may start a new session.
    @Published private(set) var cupRequiresRelaunch = false
    private var isQuitting = false
    var onRevocationNotice: (() -> Void)?

    private static let ownsSleepDisabledKey = "notchNotes.ownsSleepDisabled"
    private static let completedSleepGuardMigrationKey = "notchNotes.completedPrivilegedSleepGuardMigrationV1"
    private let defaults: UserDefaults
    private let systemSleepGuard: any SystemSleepGuardControlling
    private let injectedSleepDisabledState: (() -> Bool?)?
    private let lidDisplay: LidDisplayController?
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
        lidDisplay: LidDisplayController? = nil,
        systemSleepGuard: (any SystemSleepGuardControlling)? = nil,
        sleepDisabledState: (() -> Bool?)? = nil,
        launchAtLoginController: (any LaunchAtLoginControlling)? = nil,
        preferredLanguages: [String] = Bundle.main.bundleURL.pathExtension == "app"
            ? Locale.preferredLanguages
            : ["en"]
    ) {
        self.lidDisplay = lidDisplay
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
            guard let self, !self.isQuitting else { return }
            let revoked = self.systemSleepGuard.requiresApproval
            if revoked { self.cupRequiresRelaunch = true }
            self.stopKeepingAwake()
            if revoked {
                self.reportPermissionRevocation()
            } else {
                self.keepAwakeAlert = KeepAwakeAlert(
                    title: self.strings.keepAwakeEndedTitle,
                    message: failure?.message ?? self.strings.keepAwakeDisconnectedMessage
                )
            }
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

    func recoverSleepAfterLaunchIfNeeded(enableKeepAwake: Bool = false) {
        guard !isQuitting else { return }
        if hasRevocationNotice || needsSleepRecoveryAfterLaunch && systemSleepGuard.requiresApproval {
            if !enableKeepAwake || systemSleepGuard.requiresApproval {
                reportPermissionRevocation()
            }
        }
        guard keepAwakeTask == nil else { return }
        guard needsSleepRecoveryAfterLaunch else {
            if enableKeepAwake { enableKeepAwakeAfterLaunch() }
            return
        }

        needsSleepRecoveryAfterLaunch = false
        isChangingKeepAwake = true
        keepAwakeTask = Task { [weak self] in
            guard let self else { return }
            let didReset = await systemSleepGuard.resetSleepIfNeeded(includingLegacyState: needsLegacySleepRecovery)
            await finishSleepRecovery(didReset: didReset)
            if enableKeepAwake, didReset, !Task.isCancelled { enableKeepAwakeAfterLaunch() }
        }
    }

    private func enableKeepAwakeAfterLaunch() {
        guard !isQuitting, !isChangingKeepAwake, !isKeepingAwake else { return }
        if hasRevocationNotice {
            guard !systemSleepGuard.requiresApproval else {
                if !keepAwakeNeedsApproval { reportPermissionRevocation() }
                return
            }
            dismissKeepAwakeError()
        }
        requestKeepAwake()
    }

    func toggleKeepAwake() {
        guard !isQuitting else { return }
        if cupRequiresRelaunch {
            reportPermissionRevocation()
            return
        }
        guard !isChangingKeepAwake else { return }

        if isKeepingAwake {
            stopKeepingAwake()
        } else {
            requestKeepAwake()
        }
    }

    func stopKeepingAwake() {
        guard !isQuitting else { return }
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

    private func reportPermissionRevocation() {
        defaults.set(true, forKey: Self.interruptedByRevocationKey)
        let revoked = systemSleepGuard.requiresApproval
        let message = cupRequiresRelaunch
            ? strings.revokedCupRequiresRelaunch(needsApproval: revoked)
            : (revoked ? strings.backgroundPermissionRevoked : strings.interruptedCupPermissionRestored)
        keepAwakeAlert = KeepAwakeAlert(title: revoked ? strings.backgroundPermissionOffTitle : strings.backgroundPermissionRestoredTitle,
                                        message: message, needsApproval: revoked)
        onRevocationNotice?()
    }

    var canContinueAfterReapproval: Bool {
        cupRequiresRelaunch && !isQuitting && setupHelper?.isReady == true
    }

    func confirmContinueAfterReapproval() -> Bool {
        guard canContinueAfterReapproval else { return false }
        cupRequiresRelaunch = false
        dismissKeepAwakeError()
        return true
    }

    func prepareForTermination() {
        guard !isQuitting else { return }
        isQuitting = true
        if !isUsingExternalKeepAwake && defaults.bool(forKey: Self.ownsSleepDisabledKey) && systemSleepGuard.requiresApproval {
            defaults.set(true, forKey: Self.interruptedByRevocationKey)
        }
        keepAwakeTask?.cancel()
        keepAwakeTask = nil
        externalKeepAwakeTask?.cancel()
        externalKeepAwakeTask = nil
        endKeepAwakeActivity()
        // The helper releases its lease when the connection closes. Keep the
        // ownership marker for next-launch verification, never clear it early.
        systemSleepGuard.requestStop()
        isKeepingAwake = false
        isUsingExternalKeepAwake = false
        isChangingKeepAwake = false
    }

    func dismissKeepAwakeError(acknowledging: Bool = true) {
        if acknowledging { defaults.removeObject(forKey: Self.interruptedByRevocationKey) }
        keepAwakeAlert = nil
    }

    func openKeepAwakeApprovalSettings() {
        let stillNeedsApproval = systemSleepGuard.requiresApproval
        dismissKeepAwakeError()
        if stillNeedsApproval { SystemSleepGuard.openApprovalSettings() }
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

    private static let lastSetupIdentityKey = "notchNotes.lastSetupIdentity"
    private static let setupHelperSelectedKey = "notchNotes.setupHelperSelected"

    var setupHelper: SleepHelperRegistration? { systemSleepGuard.setupRegistration }
    var permissionSetupStatus: PermissionSetupStatus {
        PermissionSetupStatus(helper: setupHelper, login: launchAtLoginController.status)
    }

    var shouldOfferPermissionSetup: Bool {
        guard !hasRevocationNotice, let helper = setupHelper else { return false }
        guard let previous = defaults.string(forKey: Self.lastSetupIdentityKey) else { return true }
        return previous != helper.identity && !helper.isReady && defaults.bool(forKey: Self.setupHelperSelectedKey)
    }

    func recordPermissionSetupPresented() {
        guard let helper = setupHelper else { return }
        defaults.set(helper.identity, forKey: Self.lastSetupIdentityKey)
    }

    func applyPermissionSetup(helper: Bool, login: Bool) async -> PermissionSetupErrors {
        if helper || setupHelper?.isReady == false {
            defaults.set(helper, forKey: Self.setupHelperSelectedKey)
        }
        var errors = PermissionSetupErrors()
        if helper {
            let before = setupHelper
            if before == nil {
                errors.helper = strings.setupInApplications
            } else if before?.isReady == false && before?.needsApproval == false {
                do {
                    try await systemSleepGuard.prepareRegistration()
                } catch SystemSleepGuardError.approvalRequired {
                    // Only macOS's current status can send the user to Settings.
                } catch {
                    errors.helper = (error as? SystemSleepGuardError)?.userMessage(for: language) ?? error.localizedDescription
                }
            }
        }
        if login {
            let before = launchAtLoginController.status
            if before != .enabled && before != .requiresApproval {
                setLaunchAtLoginEnabled(true)
                if !launchAtLoginNeedsApproval { errors.login = launchAtLoginErrorMessage }
            }
        }
        return errors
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

    private func reportKeepAwakeStartFailure(_ error: Error) {
        let cause = error as? SystemSleepGuardError
        var current = cause
        var needsApproval = false
        if cause == .approvalRequired || cause == .helperUnreachable {
            needsApproval = systemSleepGuard.requiresApproval
            current = needsApproval ? .approvalRequired : .helperUnreachable
        }
        keepAwakeAlert = KeepAwakeAlert(title: strings.couldNotKeepMacAwakeTitle,
                                        message: current?.userMessage(for: language) ?? error.localizedDescription,
                                        needsApproval: needsApproval)
    }

    private func requestKeepAwake(checkExternalState: Bool = true, retryExternalRelease: Bool = true) {
        guard !isQuitting, !cupRequiresRelaunch, !systemSleepGuard.isRunning else { return }
        if needsLegacySleepRecovery || needsSleepRecoveryAfterLaunch || defaults.bool(forKey: Self.ownsSleepDisabledKey) {
            recoverPendingSleepBeforeStarting(
                checkExternalState: checkExternalState,
                retryExternalRelease: retryExternalRelease
            )
            return
        }
        beginKeepAwakeActivity()

        isChangingKeepAwake = true
        keepAwakeAlert = nil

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
            reportKeepAwakeStartFailure(error)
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
                let refusedExternalLease = (error as? SleepGuardFailure)?.code == .alreadyDisabled
                let safeToRecheck: Bool
                if refusedExternalLease {
                    // begin refused before claiming the journal or changing power.
                    self.systemSleepGuard.requestStop()
                    safeToRecheck = true
                } else {
                    safeToRecheck = await self.systemSleepGuard.resetSleepIfNeeded()
                }
                guard !Task.isCancelled else { return }
                let disabled = safeToRecheck ? await self.asyncSleepDisabledState() : nil
                guard !Task.isCancelled else { return }
                self.setOwnsSleepDisabled(false)
                self.keepAwakeTask = nil
                if disabled == true {
                    self.beginExternalKeepAwake()
                    return
                }
                if refusedExternalLease, disabled == false, retryExternalRelease {
                    // The external owner released between the helper's check and our reply.
                    self.requestKeepAwake(checkExternalState: false, retryExternalRelease: false)
                    return
                }
                self.endKeepAwakeActivity()
                self.isKeepingAwake = false
                self.isChangingKeepAwake = false
                self.reportKeepAwakeStartFailure(error)
                return
            }

            guard !Task.isCancelled else { return }

            self.setOwnsSleepDisabled(true)

            self.isKeepingAwake = true
            self.lidDisplay?.setEnabled(true)
            self.isChangingKeepAwake = false
            self.keepAwakeTask = nil
        }
    }

    private func recoverPendingSleepBeforeStarting(
        checkExternalState: Bool,
        retryExternalRelease: Bool
    ) {
        guard keepAwakeTask == nil else { return }
        needsSleepRecoveryAfterLaunch = false
        isChangingKeepAwake = true
        keepAwakeAlert = nil
        keepAwakeTask = Task { [weak self] in
            guard let self else { return }
            let didReset = await self.systemSleepGuard.resetSleepIfNeeded(
                includingLegacyState: self.needsLegacySleepRecovery
            )
            await self.finishSleepRecovery(didReset: didReset)
            guard didReset, !Task.isCancelled, !self.isQuitting, !self.cupRequiresRelaunch else { return }
            self.requestKeepAwake(
                checkExternalState: checkExternalState,
                retryExternalRelease: retryExternalRelease
            )
        }
    }

    private func beginExternalKeepAwake() {
        beginKeepAwakeActivity()
        setOwnsSleepDisabled(false)
        isUsingExternalKeepAwake = true
        lidDisplay?.setEnabled(true)
        isKeepingAwake = true
        isChangingKeepAwake = false
        keepAwakeAlert = nil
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

    private func finishSleepRecovery(didReset: Bool) async {
        guard !Task.isCancelled else { return }

        if didReset {
            needsSleepRecoveryAfterLaunch = false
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
        isKeepingAwake = remainsDisabled && !cupRequiresRelaunch && !hasRevocationNotice
        isChangingKeepAwake = false
        if !didReset && !(hasRevocationNotice && !remainsDisabled) {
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
        lidDisplay?.setEnabled(false)
        keepAwakeActivity = nil
    }

    private func reportSleepRecoveryFailure() {
        let needsApproval = systemSleepGuard.requiresApproval
        keepAwakeAlert = KeepAwakeAlert(title: strings.sleepRecoveryFailedTitle,
                                        message: needsApproval ? strings.sleepRecoveryNeedsApprovalMessage : strings.sleepRecoveryRetryingMessage,
                                        needsApproval: needsApproval)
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
