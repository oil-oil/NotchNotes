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
    var setupRegistration: SleepHelperRegistration? { nil }
    func prepareRegistration() async throws {}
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
    func customDrawerSizeSurvivesSpaceChange() throws {
        let context = try makeIsolatedController(triggerMode: .click)
        defer { context.cleanup() }
        let controller = context.controller
        controller.expand(animated: false, activate: false)
        controller.appSettingsStore.setCustomDrawerSize(width: 560, height: 450)
        let expected = controller.currentDrawerFrame
        let source = controller.drawerPanel

        controller.activeSpaceChanged()
        controller.toggle(animated: false)

        #expect(controller.drawerPanel !== source)
        #expect(controller.currentDrawerFrame == expected)
        #expect(controller.drawerPanel.frame == expected)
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

    @Test
    func reopeningAfterSpaceChangeKeepsTheEditorAndUndoHistory() async throws {
        let context = try makeIsolatedController()
        defer { context.cleanup() }
        let controller = context.controller
        for _ in 0..<5 {
            controller.expand(animated: false)
            let source = controller.drawerPanel
            let editor = source.contentView
            let undo = source.undoManager
            #expect(source.styleMask.contains(.nonactivatingPanel))
            #expect(source.collectionBehavior.contains(.moveToActiveSpace))
            #expect(!source.collectionBehavior.contains(.canJoinAllSpaces))
            #expect(!source.canBecomeMain)
            controller.collapse(animated: true)
            controller.activeSpaceChanged()
            #expect(!controller.isExpanded)
            #expect(!source.isVisible)
            controller.toggle(animated: false)
            let destination = controller.drawerPanel
            #expect(destination !== source)
            #expect(editor != nil && destination.contentView === editor)
            #expect(undo != nil && destination.undoManager === undo)
            try await Task.sleep(for: .milliseconds(220))
            #expect(controller.isExpanded && destination.allowsKeyActivation)
            controller.activeSpaceChanged()
            #expect(!controller.isExpanded)
        }
    }

    @Test
    func firstHoverAfterSpaceChangeOpensWhetherEnteringOrAlreadyInside() throws {
        let context = try makeIsolatedController()
        defer { context.cleanup() }
        let controller = context.controller
        let screen = try #require(NotchGeometry.targetScreen())
        let inside = NSPoint(x: screen.frame.midX, y: screen.frame.maxY - 1)
        let outside = NSPoint(x: screen.frame.minX, y: screen.frame.midY)

        controller.handleMouseLocation(outside, pressedMouseButtons: 0)
        controller.activeSpaceChanged()
        controller.handleMouseLocation(inside, pressedMouseButtons: 0)
        #expect(controller.isExpanded)
        #expect(!controller.drawerPanel.allowsKeyActivation)

        controller.activeSpaceChanged()
        #expect(!controller.isExpanded)
        controller.handleMouseLocation(inside, pressedMouseButtons: 0)
        #expect(controller.isExpanded)
        #expect(!controller.drawerPanel.allowsKeyActivation)
    }

    @Test
    func explicitDismissalStillRequiresExitingBeforeAnotherHover() throws {
        let context = try makeIsolatedController()
        defer { context.cleanup() }
        let controller = context.controller
        let screen = try #require(NotchGeometry.targetScreen())
        let inside = NSPoint(x: screen.frame.midX, y: screen.frame.maxY - 1)
        let outside = NSPoint(x: screen.frame.minX, y: screen.frame.midY)

        controller.handleMouseLocation(inside, pressedMouseButtons: 0)
        controller.collapse(animated: false)
        controller.handleMouseLocation(inside, pressedMouseButtons: 0)
        #expect(!controller.isExpanded)
        controller.handleMouseLocation(outside, pressedMouseButtons: 0)
        controller.handleMouseLocation(inside, pressedMouseButtons: 1)
        #expect(!controller.isExpanded)
        controller.handleMouseLocation(inside, pressedMouseButtons: 0)
        #expect(controller.isExpanded)
    }

    @Test
    func clickModeAfterSpaceChangeStillWaitsForAnExplicitClick() throws {
        let context = try makeIsolatedController(triggerMode: .click)
        defer { context.cleanup() }
        let controller = context.controller
        let screen = try #require(NotchGeometry.targetScreen())
        let inside = NSPoint(x: screen.frame.midX, y: screen.frame.maxY - 1)

        controller.activeSpaceChanged()
        controller.handleMouseLocation(inside, pressedMouseButtons: 0)
        #expect(!controller.isExpanded)
        let time = ProcessInfo.processInfo.systemUptime
        #expect(controller.handleTriggerClick(at: inside, timestamp: time))
        #expect(controller.isExpanded)
        #expect(controller.handleTriggerClick(at: inside, timestamp: time + 1))
        #expect(!controller.isExpanded)
    }

    @Test
    func notchClicksToggleOnEachSpaceAndRejectOldEvents() throws {
        let context = try makeIsolatedController()
        defer { context.cleanup() }
        let c = context.controller
        c.appSettingsStore.triggerMode = .click
        let screen = try #require(NotchGeometry.targetScreen(preferredDisplayID: c.appSettingsStore.selectedDisplayID))
        let point = NSPoint(x: screen.frame.midX, y: screen.frame.maxY - 1)
        var t = ProcessInfo.processInfo.systemUptime - 0.2
        #expect(c.handleTriggerClick(at: point, timestamp: t))
        #expect(c.isExpanded)
        #expect(c.handleTriggerClick(at: point, timestamp: t))
        #expect(c.isExpanded)
        c.recordOpeningPresentation(atNotch: true, timestamp: t, sampledAt: t + 0.15)
        c.activeSpaceChanged()
        #expect(c.handleTriggerClick(at: point, timestamp: t))
        #expect(!c.isExpanded)
        t = ProcessInfo.processInfo.systemUptime + 1
        #expect(c.handleTriggerClick(at: point, timestamp: t))
        #expect(c.isExpanded)
        #expect(c.handleTriggerClick(at: point, timestamp: t + 1))
        #expect(!c.isExpanded)
    }

    @Test
    func delayedSpaceNotificationKeepsUnprocessedNotchClick() throws {
        let context = try makeIsolatedController()
        defer { context.cleanup() }
        let controller = context.controller
        controller.appSettingsStore.triggerMode = .click
        let screen = try #require(NotchGeometry.targetScreen())
        let point = NSPoint(x: screen.frame.midX, y: screen.frame.maxY - 1)
        let clickTime = ProcessInfo.processInfo.systemUptime - 0.1
        controller.activeSpaceChanged()
        #expect(controller.handleTriggerClick(at: point, timestamp: clickTime))
        #expect(controller.isExpanded)
        #expect(controller.handleTriggerClick(at: point, timestamp: clickTime))
        #expect(controller.isExpanded)
    }

    @Test
    func openingClickAcrossLandingIsHonoredOnce() throws {
        let context = try makeIsolatedController(triggerMode: .click)
        defer { context.cleanup() }
        let c = context.controller
        let screen = try #require(NotchGeometry.targetScreen())
        let point = CGPoint(x: screen.frame.midX, y: screen.frame.maxY - 1)
        for (time, held) in [(10.0, false), (20.0, true)] {
            #expect(c.handleTriggerClick(at: point, timestamp: time))
            c.activeSpaceChanged(leftButtonDown: held, now: time + 0.1)
            #expect(c.isExpanded)
            #expect(c.handleTriggerClick(at: point, timestamp: time))
            #expect(c.isExpanded)
            c.activeSpaceChanged(now: time + 0.2)
            #expect(!c.isExpanded)
        }
    }

    @Test
    func completedClickStaysOnItsSourceAndDisplacedClickReachesDestination() throws {
        let context = try makeIsolatedController(triggerMode: .click)
        defer { context.cleanup() }
        let c = context.controller
        let screen = try #require(NotchGeometry.targetScreen())
        let point = CGPoint(x: screen.frame.midX, y: screen.frame.maxY - 1)
        #expect(c.handleTriggerClick(at: point, timestamp: 10))
        c.recordOpeningPresentation(atNotch: true, timestamp: 10, sampledAt: 10.15)
        c.activeSpaceChanged(now: 10.2)
        #expect(!c.isExpanded)
        #expect(c.handleTriggerClick(at: point, timestamp: 11))
        c.recordOpeningPresentation(atNotch: false, timestamp: 11, sampledAt: 11.1)
        c.recordOpeningPresentation(atNotch: true, timestamp: 10, sampledAt: 10.15)
        c.activeSpaceChanged(now: 11.2)
        #expect(c.isExpanded)
    }

    @Test
    func prolongedTransitionAndCanceledTransitionKeepDifferentClickOutcomes() throws {
        let context = try makeIsolatedController(triggerMode: .click)
        defer { context.cleanup() }
        let c = context.controller
        let screen = try #require(NotchGeometry.targetScreen())
        let point = CGPoint(x: screen.frame.midX, y: screen.frame.maxY - 1)
        for canceled in [false, true] {
            let t = canceled ? 20.0 : 10.0
            #expect(c.handleTriggerClick(at: point, timestamp: t))
            for sample in 1...30 {
                c.recordOpeningPresentation(atNotch: false, timestamp: t, sampledAt: t + Double(sample) / 10)
            }
            if canceled { c.recordOpeningPresentation(atNotch: true, timestamp: t, sampledAt: t + 3.2) }
            c.activeSpaceChanged(now: t + 3.3)
            #expect(c.isExpanded == !canceled)
            c.collapse(animated: false)
        }
    }

    @Test
    func landingDiscardsExpiredAndDismissedOpeningClicks() throws {
        let context = try makeIsolatedController(triggerMode: .click)
        defer { context.cleanup() }
        let c = context.controller
        let screen = try #require(NotchGeometry.targetScreen())
        let point = CGPoint(x: screen.frame.midX, y: screen.frame.maxY - 1)
        #expect(c.handleTriggerClick(at: point, timestamp: 10))
        c.activeSpaceChanged(now: 12)
        #expect(!c.isExpanded)
        #expect(c.handleTriggerClick(at: point, timestamp: 13))
        #expect(c.handleTriggerClick(at: point, timestamp: 13.2))
        c.activeSpaceChanged(leftButtonDown: true, now: 13.3)
        #expect(!c.isExpanded)
    }

    @Test
    func revealGrowsFromTopCenterAtEveryProgressValue() {
        let compact = CGSize(width: 190, height: 32)
        let canvas = CGRect(x: 45, y: 18, width: 480, height: 408)
        for percent in 0...100 {
            let t = CGFloat(percent) / 100
            let bounds = NotchRevealShape(compact: compact, progress: t).path(in: canvas).boundingRect
            #expect(abs(bounds.minY - canvas.minY) < 0.001)
            #expect(abs(bounds.midX - canvas.midX) < 0.001)
            #expect(abs(bounds.height - (compact.height + (canvas.height - compact.height) * t)) < 0.001)
        }
    }

    @Test
    func queuedClickFromRetiredDrawerDoesNotToggleNewDrawer() throws {
        let context = try makeIsolatedController()
        defer { context.cleanup() }
        let controller = context.controller
        controller.appSettingsStore.triggerMode = .click
        controller.expand(animated: false)
        let outgoing = controller.drawerPanel
        let click = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: outgoing.frame.width / 2, y: outgoing.frame.height - 1),
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: outgoing.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        )!
        controller.activeSpaceChanged()
        #expect(outgoing.onTriggerClick?(click) == true)
        #expect(!controller.isExpanded)
        controller.expand(animated: false)
        #expect(controller.drawerPanel !== outgoing)
        #expect(outgoing.onTriggerClick?(click) == true)
        #expect(controller.isExpanded)
    }

    @Test
    func fractionalNotchEdgesAgreeWithCompactWindowBounds() {
        let layout = NotchLayout(
            notchSize: NSSize(width: 185, height: 27.5), compactSize: .zero,
            expandedSize: .zero, compactTopOffset: 0, expandedTopOffset: 0
        )
        for origin in [NSPoint.zero, NSPoint(x: -1512, y: -982)] {
            let screen = NSRect(origin: origin, size: NSSize(width: 1512, height: 982))
            let trigger = NotchGeometry.activationFrame(for: layout, in: screen)
            #expect(trigger.minX == screen.minX + 663)
            #expect(trigger.maxX == screen.minX + 849)
            #expect(trigger.minY == screen.maxY - 28)
            #expect(trigger.maxY == screen.maxY && trigger.height == 28)
            #expect(NotchGeometry.fileDropFrame(for: layout, in: screen).width == trigger.width)
        }
    }

    @Test
    func displacedDrawerReturnsToNotchWithoutReopening() async throws {
        let context = try makeIsolatedController()
        defer { context.cleanup() }
        let controller = context.controller
        let screen = try #require(NotchGeometry.targetScreen())
        for _ in 0..<2 {
            controller.expand(animated: false, activate: false)
            let panel = controller.drawerPanel
            defer { panel.orderOut(nil) }
            panel.orderFrontRegardless()
            let expected = panel.frame
            #expect(abs(expected.maxY - screen.frame.maxY) <= 0.5)
            panel.setFrameOrigin(NSPoint(x: expected.minX, y: screen.frame.minY))
            for _ in 0..<20 where panel.frame != expected {
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(panel.frame == expected)
            #expect(panel.isVisible && controller.isExpanded)
            controller.activeSpaceChanged()
        }
    }

    @Test
    func queuedCorrectionUsesLatestPlacementAndKeepsHiddenPanelHidden() async throws {
        let screen = try #require(NotchGeometry.targetScreen())
        let layout = NotchGeometry.layout(for: screen)
        let compact = NotchGeometry.activationFrame(for: layout, in: screen.frame)
        let drop = NotchGeometry.fileDropFrame(for: layout, in: screen.frame)
        let panel = NotchPanel(previous: nil)
        defer { panel.orderOut(nil) }

        panel.placeAtNotch(compact)
        panel.orderFrontRegardless()
        panel.setFrameOrigin(screen.frame.origin)
        panel.placeAtNotch(drop)
        panel.setFrame(NSRect(origin: screen.frame.origin, size: compact.size), display: true)
        try await Task.sleep(for: .milliseconds(75))
        #expect(abs(panel.frame.midX - drop.midX) <= 0.5)
        #expect(panel.frame.maxY == drop.maxY && panel.frame.size == drop.size)

        panel.setFrameOrigin(screen.frame.origin)
        panel.orderOut(nil)
        panel.placeAtNotch(compact)
        try await Task.sleep(for: .milliseconds(75))
        #expect(!panel.isVisible)
        #expect(abs(panel.frame.midX - compact.midX) <= 0.5)
        #expect(panel.frame.maxY == compact.maxY && panel.frame.size == compact.size)
    }

    @Test
    func retiredDrawerClearsCallbacksAndHandlesUnorderedWindowNumberSafely() throws {
        let context = try makeIsolatedController(triggerMode: .click)
        defer { context.cleanup() }
        let controller = context.controller

        // Before ordering on screen, windowNumber may be <= 0; presentedDrawerBounds must never trap.
        _ = controller.presentedDrawerBounds()

        controller.expand(animated: false, activate: false)
        let retired = controller.drawerPanel
        #expect(retired.onEscape != nil)
        #expect(retired.onMouseEvent != nil)

        controller.activeSpaceChanged()
        controller.expand(animated: false, activate: false)
        #expect(controller.drawerPanel !== retired)
        #expect(retired.onEscape == nil)
        #expect(retired.onMouseEvent == nil)
        #expect(controller.isExpanded)

        // Closing the active panel drops its window device (windowNumber == -1); must still return nil safely.
        controller.drawerPanel.close()
        #expect(controller.presentedDrawerBounds() == nil)
    }

    @Test
    func activeSpaceChangedRespectsModalPanelAndSeparateDisplayActiveSpace() throws {
        let context = try makeIsolatedController(triggerMode: .click)
        defer { context.cleanup() }
        let controller = context.controller

        controller.expand(animated: false, activate: false)
        let originalPanel = controller.drawerPanel

        // Modal dialog active (e.g. Custom Window Size or Choose Storage Folder): Space change must not dismiss.
        controller.workspaceState.isPresentingModalPanel = true
        controller.activeSpaceChanged()
        #expect(controller.isExpanded)
        #expect(controller.drawerPanel === originalPanel)
        controller.workspaceState.isPresentingModalPanel = false

        // Separate display Space switch while drawer remains on its own active Space must not dismiss.
        controller.activeSpaceChanged(drawerStillOnActiveSpace: true)
        #expect(controller.isExpanded)
        #expect(controller.drawerPanel === originalPanel)

        // When drawer is no longer on the active Space, normal retirement occurs.
        controller.activeSpaceChanged(drawerStillOnActiveSpace: false)
        #expect(!controller.isExpanded)
    }

    @Test
    func placementCorrectionStopsAfterRetryCapUntilNextPlacement() async throws {
        let screen = try #require(NotchGeometry.targetScreen())
        let layout = NotchGeometry.layout(for: screen)
        let target = NotchGeometry.activationFrame(for: layout, in: screen.frame)
        let displacedOrigin = NSPoint(x: target.minX, y: screen.frame.minY)
        let panel = NotchPanel(previous: nil)
        defer { panel.orderOut(nil) }

        panel.placeAtNotch(target)
        // Trigger 3 allowed corrections.
        for _ in 0..<3 {
            panel.setFrameOrigin(displacedOrigin)
            for _ in 0..<20 where panel.frame != target {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(panel.frame == target)
        }

        // 4th displacement without a new placeAtNotch(_:) stops retrying to avoid unbounded loops.
        panel.setFrameOrigin(displacedOrigin)
        try await Task.sleep(for: .milliseconds(50))
        #expect(panel.frame.origin == displacedOrigin)

        // A fresh placeAtNotch(_:) resets the retry budget.
        panel.placeAtNotch(target)
        #expect(panel.frame == target)
    }

    private func makePanel() -> NotchPanel {
        NotchPanel(
            contentRect: .zero,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
    }

    private func makeIsolatedController(triggerMode: TriggerMode = .hover) throws -> (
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
        settingsStore.triggerMode = triggerMode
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
