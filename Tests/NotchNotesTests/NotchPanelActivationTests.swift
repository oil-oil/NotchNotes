import AppKit
import Foundation
import SleepGuardCore
import Testing
@testable import NotchNotes

private final class StubPanelLaunchAtLoginController: LaunchAtLoginControlling {
    var canConfigure = true
    var status: LaunchAtLoginStatus = .notRegistered

    func register() throws {
        status = .enabled
    }

    func unregister() throws {
        status = .notRegistered
    }

    func openApprovalSettings() {}
}

@MainActor
private final class StubPanelSystemSleepGuard: SystemSleepGuardControlling {
    var onUnexpectedStop: ((SleepGuardFailure?) -> Void)?
    var requiresApproval = false
    var isRunning = false
    private(set) var requestStopCallCount = 0
    private(set) var resetCallCount = 0

    func start() throws {
        isRunning = true
    }

    func waitUntilReady() async throws {}

    func requestStop() {
        requestStopCallCount += 1
        isRunning = false
    }

    func resetSleepIfNeeded(includingLegacyState: Bool) async -> Bool {
        resetCallCount += 1
        isRunning = false
        return true
    }
}

@MainActor
struct NotchPanelActivationTests {
    @Test
    func panelIsPassiveByDefault() {
        let panel = makePanel()

        #expect(!panel.canBecomeKey)
        #expect(!panel.canBecomeMain)
    }

    @Test
    func panelBecomesFocusableOnlyAfterExplicitActivation() {
        let panel = makePanel()

        panel.allowsKeyActivation = true
        #expect(panel.canBecomeKey)
        #expect(panel.canBecomeMain)

        panel.allowsKeyActivation = false
        #expect(!panel.canBecomeKey)
        #expect(!panel.canBecomeMain)
    }

    @Test
    func drawerEscapeDismissesSlashMenuBeforeCollapsingDrawer() throws {
        let context = try makeIsolatedController()
        defer { context.cleanup() }

        context.controller.expand(animated: false, activate: false)
        #expect(context.controller.isExpanded)

        context.slashSession.update(
            text: "/h",
            selectedRange: NSRange(location: 2, length: 0),
            hasMarkedText: false
        )
        #expect(context.slashSession.isPresented)

        context.controller.handleDrawerEscape()
        #expect(!context.slashSession.isPresented)
        #expect(context.controller.isExpanded)

        context.controller.handleDrawerEscape()
        #expect(!context.controller.isExpanded)
    }

    @Test
    func statusItemTogglesActiveDrawerAndPromotesPassivePreview() throws {
        let context = try makeIsolatedController()
        defer { context.cleanup() }

        context.controller.toggle(animated: false)
        #expect(context.controller.isExpanded)
        context.controller.toggle(animated: false)
        #expect(!context.controller.isExpanded)

        context.controller.expand(animated: false, activate: false)
        context.controller.toggle(animated: false)
        #expect(context.controller.isExpanded)
        context.controller.toggle(animated: false)
        #expect(!context.controller.isExpanded)
    }

    @Test
    func panelCommandsToggleAndCollapseResetsSlashSession() throws {
        let context = try makeIsolatedController()
        defer { context.cleanup() }

        #expect(context.controller.handlePanelCommand(.open))
        #expect(context.controller.isExpanded)

        context.slashSession.update(
            text: "/",
            selectedRange: NSRange(location: 1, length: 0),
            hasMarkedText: false
        )
        #expect(context.slashSession.isPresented)

        #expect(!context.controller.handlePanelCommand(.toggle))
        #expect(!context.controller.isExpanded)
        #expect(!context.slashSession.isPresented)
    }

    @Test
    func statusContextMenuRefreshesLaunchAtLoginState() {
        let suiteName = "NotchNotesTests.StatusMenu.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removeTestSuiteAndPlist(named: suiteName) }

        let launchController = StubPanelLaunchAtLoginController()
        let settingsStore = AppSettingsStore(
            defaults: defaults,
            systemSleepGuard: StubPanelSystemSleepGuard(),
            sleepDisabledState: { false },
            launchAtLoginController: launchController
        )
        let appDelegate = AppDelegate()
        appDelegate.settingsStoreOverrideForTesting = settingsStore

        let menu = appDelegate.makeStatusContextMenu()
        let launchItem = menu.items.first { $0.title == "Launch at Login" }
        #expect(launchItem != nil)
        #expect(launchItem?.state == .off)

        launchController.status = .enabled
        appDelegate.menuNeedsUpdate(menu)
        #expect(launchItem?.state == .on)
        #expect(launchItem?.target as? AppDelegate === appDelegate)
        #expect(launchItem?.action == #selector(AppDelegate.toggleLaunchAtLogin))

        appDelegate.toggleLaunchAtLogin()
        #expect(launchController.status == .notRegistered)
        #expect(launchItem?.state == .off)
    }

    @Test
    func drawerEscapeRespectsMarkedTextAndDismissesFindBarBeforeCollapse() throws {
        let context = try makeIsolatedController()
        defer { context.cleanup() }

        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 180))
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 180))
        textView.usesFindBar = true
        scrollView.documentView = textView
        context.editorInteractionState.bind(containerView: scrollView, textView: textView)

        context.controller.expand(animated: false, activate: false)
        #expect(context.controller.isExpanded)

        // While IME marked text is active, Esc must pass through to IME instead of dismissing drawer/menus.
        textView.setMarkedText(
            "ni",
            selectedRange: NSRange(location: 2, length: 0),
            replacementRange: NSRange(location: 0, length: 0)
        )
        #expect(textView.hasMarkedText())
        #expect(!context.controller.handleDrawerEscape())
        #expect(context.controller.isExpanded)

        textView.unmarkText()
        #expect(!textView.hasMarkedText())

        // With Find bar visible, first Esc dismisses the Find bar without collapsing the drawer.
        let findBarView = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 28))
        scrollView.findBarView = findBarView
        scrollView.isFindBarVisible = true
        #expect(scrollView.isFindBarVisible)
        #expect(context.controller.handleDrawerEscape())
        #expect(!scrollView.isFindBarVisible)
        #expect(context.controller.isExpanded)

        // Second Esc collapses the drawer.
        #expect(context.controller.handleDrawerEscape())
        #expect(!context.controller.isExpanded)
    }

    @Test
    func changingWindowSizeResizesOpenDrawerImmediately() throws {
        let context = try makeIsolatedController()
        defer { context.cleanup() }

        context.controller.expand(animated: false, activate: false)
        #expect(context.controller.isExpanded)

        let mediumSize = context.controller.currentDrawerFrame.size
        context.controller.appSettingsStore.drawerSizePreset = .small
        let smallSize = context.controller.currentDrawerFrame.size
        #expect(smallSize.width < mediumSize.width)
        #expect(smallSize.height < mediumSize.height)
        #expect(smallSize.width == 420)
        #expect(smallSize.height == 340)

        context.controller.appSettingsStore.drawerSizePreset = .large
        let largeSize = context.controller.currentDrawerFrame.size
        #expect(largeSize.width >= mediumSize.width)
        #expect(largeSize.height >= mediumSize.height)

        context.controller.appSettingsStore.setCustomDrawerSize(width: 560, height: 450)
        let customSize = context.controller.currentDrawerFrame.size
        #expect(customSize.width <= 560)
        #expect(customSize.height <= 450)
        #expect(customSize.width > smallSize.width)
        #expect(customSize.height > smallSize.height)
    }

    @Test
    func statusContextMenuReflectsWindowSizeDisplayAndStorageLocation() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotchStatusMenuTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let suiteName = "NotchNotesTests.StatusMenuExtra.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            defaults.removeTestSuiteAndPlist(named: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let noteStore = NoteStore(
            defaults: defaults,
            archiveURL: tempDir.appendingPathComponent("notes.json")
        )
        let settingsStore = AppSettingsStore(
            defaults: defaults,
            systemSleepGuard: StubPanelSystemSleepGuard(),
            sleepDisabledState: { false },
            launchAtLoginController: StubPanelLaunchAtLoginController()
        )
        let appDelegate = AppDelegate()
        appDelegate.settingsStoreOverrideForTesting = settingsStore
        appDelegate.noteStoreOverrideForTesting = noteStore

        let menu = appDelegate.makeStatusContextMenu()

        let sizeSubmenu = try #require(menu.items.first { $0.title == "Window Size" }?.submenu)
        let smallItem = try #require(sizeSubmenu.items.first { $0.title.hasPrefix("Small") })
        let mediumItem = try #require(sizeSubmenu.items.first { $0.title.hasPrefix("Medium") })
        #expect(mediumItem.state == .on)
        #expect(smallItem.state == .off)

        appDelegate.selectDrawerSizePresetFromMenu(smallItem)
        appDelegate.menuNeedsUpdate(menu)
        #expect(settingsStore.drawerSizePreset == .small)
        #expect(smallItem.state == .on)
        #expect(mediumItem.state == .off)

        let displaySubmenu = try #require(menu.items.first { $0.title == "Display" }?.submenu)
        let autoDisplayItem = try #require(displaySubmenu.items.first { $0.title == "Automatic (Follow Pointer)" })
        #expect(autoDisplayItem.state == .on)

        let storageSubmenu = try #require(menu.items.first { $0.title == "Storage Location" }?.submenu)
        #expect(!storageSubmenu.autoenablesItems)
        appDelegate.menuNeedsUpdate(storageSubmenu)
        storageSubmenu.update()
        #expect(storageSubmenu.items.first?.title.contains(tempDir.lastPathComponent) == true)
        let resetItem = try #require(storageSubmenu.items.first { $0.title == "Reset to Default" })
        #expect(!resetItem.isEnabled)

        // Switching to a custom directory enables Reset to Default even after AppKit's menu.update().
        let customDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotchStatusMenuCustom-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: customDir) }
        _ = try noteStore.switchStorageDirectory(to: customDir)
        appDelegate.menuNeedsUpdate(storageSubmenu)
        storageSubmenu.update()
        #expect(resetItem.isEnabled)
        #expect(storageSubmenu.items.first?.title.contains(customDir.lastPathComponent) == true)

        // Pinning a disconnected display ID surfaces a clear Disconnected Display entry.
        settingsStore.displaySelection = .fixed(999_999)
        appDelegate.menuNeedsUpdate(displaySubmenu)
        displaySubmenu.update()
        let disconnectedItem = displaySubmenu.items.first { $0.title == "Disconnected Display" }
        #expect(disconnectedItem != nil)
        #expect(disconnectedItem?.state == .on)
    }

    private func makePanel() -> NotchPanel {
        NotchPanel(
            contentRect: .zero,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
    }

    private func makeIsolatedController() throws -> (
        controller: NotchPanelController,
        slashSession: SlashCommandSession,
        editorInteractionState: EditorInteractionState,
        cleanup: @MainActor () -> Void
    ) {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotchPanelTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let suiteName = "NotchNotesTests.Panel.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let store = NoteStore(
            defaults: defaults,
            archiveURL: tempDir.appendingPathComponent("notes.json")
        )
        let settingsStore = AppSettingsStore(
            defaults: defaults,
            systemSleepGuard: StubPanelSystemSleepGuard(),
            sleepDisabledState: { false },
            launchAtLoginController: StubPanelLaunchAtLoginController()
        )
        let fileShelfStore = FileShelfStore(defaults: defaults)
        let editorInteractionState = EditorInteractionState()
        let slashSession = SlashCommandSession()
        let controller = NotchPanelController(
            store: store,
            settingsStore: settingsStore,
            fileShelfStore: fileShelfStore,
            editorInteractionState: editorInteractionState,
            slashSession: slashSession,
            startsIPCServer: false,
            startsEventMonitoring: false
        )

        let cleanup: @MainActor () -> Void = {
            controller.flush()
            defaults.removeTestSuiteAndPlist(named: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
        return (controller, slashSession, editorInteractionState, cleanup)
    }
}
