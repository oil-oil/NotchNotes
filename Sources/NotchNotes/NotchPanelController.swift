import AppKit
import Combine
import SwiftUI

@MainActor
final class NotchPanel: NSPanel, NSWindowDelegate {
    var onTriggerClick: ((NSEvent) -> Bool)?
    private var editorUndoManager = UndoManager()

    convenience init(previous: NotchPanel? = nil) {
        self.init(contentRect: .zero, styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel],
                  backing: .buffered, defer: false)
        if let previous { editorUndoManager = previous.editorUndoManager }
        delegate = self
    }

    private static let maxPlacementCorrectionAttempts = 3

    private var notchFrame: NSRect?
    private var placementCheckPending = false
    private var placementCorrectionAttempts = 0

    func placeAtNotch(_ frame: NSRect) {
        notchFrame = frame
        placementCorrectionAttempts = 0
        setFrame(frame, display: true)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // A notch overlay deliberately occupies the menu bar area, including in full screen.
        notchFrame ?? super.constrainFrameRect(frameRect, to: screen)
    }

    func windowDidMove(_ notification: Notification) { checkPlacementAfterLayout() }
    func windowDidResize(_ notification: Notification) { checkPlacementAfterLayout() }

    private var needsPlacementCorrection: Bool {
        guard let notchFrame else { return false }
        // The window server may round fractional origins to the nearest pixel.
        return abs(frame.midX - notchFrame.midX) > 0.5
            || abs(frame.maxY - notchFrame.maxY) > 0.5
            || abs(frame.width - notchFrame.width) > 0.5
            || abs(frame.height - notchFrame.height) > 0.5
    }

    private func checkPlacementAfterLayout() {
        guard !placementCheckPending,
              placementCorrectionAttempts < Self.maxPlacementCorrectionAttempts,
              needsPlacementCorrection else { return }
        placementCheckPending = true
        placementCorrectionAttempts += 1
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            defer { self.placementCheckPending = false }
            // A display change or file drag may have selected a new frame in the meantime.
            guard self.needsPlacementCorrection, let target = self.notchFrame else { return }
            self.setFrame(target, display: true)
        }
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { editorUndoManager }

    var onMouseEvent: ((NSEvent) -> Void)?
    var onEscape: (() -> Bool)?
    var allowsKeyActivation = false

    override var canBecomeKey: Bool { allowsKeyActivation }
    override var canBecomeMain: Bool { allowsKeyActivation && !styleMask.contains(.nonactivatingPanel) }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, onTriggerClick?(event) == true { return }
        if event.type == .keyDown, event.keyCode == 53 {
            let isComposingText = (firstResponder as? NSTextView)?.hasMarkedText() == true
            if !isComposingText, onEscape?() == true {
                return
            }
        }

        if event.type == .leftMouseDown || event.type == .leftMouseDragged || event.type == .leftMouseUp {
            onMouseEvent?(event)
        }

        super.sendEvent(event)
    }
}

@MainActor
class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

@MainActor
class TransparentHitHostingView<Content: View>: FirstMouseHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard bounds.contains(point) else { return nil }
        // SwiftUI may return nil when every rendered pixel is transparent.
        // Keep the panel's full compact frame interactive without drawing a background.
        return super.hitTest(point) ?? self
    }
}

@MainActor
final class CompactFileDropHostingView<Content: View>: TransparentHitHostingView<Content> {
    var onFileDragTargeted: ((Bool) -> Void)?
    var onFilesDropped: (([URL]) -> Bool)?

    private var isFileDragTargeted = false

    required init(rootView: Content) {
        super.init(rootView: rootView)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard supportsFileURLs(sender.draggingPasteboard) else { return [] }
        setFileDragTargeted(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        supportsFileURLs(sender.draggingPasteboard) ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        setFileDragTargeted(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        setFileDragTargeted(false)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        supportsFileURLs(sender.draggingPasteboard)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { setFileDragTargeted(false) }
        let urls = FileDropPasteboardReader.fileURLs(from: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        return onFilesDropped?(urls) ?? false
    }

    private func supportsFileURLs(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.availableType(from: [.fileURL]) != nil
    }

    private func setFileDragTargeted(_ isTargeted: Bool) {
        guard isFileDragTargeted != isTargeted else { return }
        isFileDragTargeted = isTargeted
        onFileDragTargeted?(isTargeted)
    }
}

@MainActor
struct FileDragTrackingState {
    private(set) var mouseDownLocation: NSPoint?
    private(set) var mouseDownPasteboardChangeCount: Int?
    private(set) var didReachActivationDistance = false

    mutating func mouseDown(at location: NSPoint, pasteboardChangeCount: Int) {
        mouseDownLocation = location
        mouseDownPasteboardChangeCount = pasteboardChangeCount
        didReachActivationDistance = false
    }

    mutating func mouseDragged(to location: NSPoint) {
        guard let mouseDownLocation else { return }
        if FileDragGesturePolicy.shouldBegin(from: mouseDownLocation, to: location) {
            didReachActivationDistance = true
        }
    }

    mutating func mouseUp() {
        mouseDownLocation = nil
        mouseDownPasteboardChangeCount = nil
        didReachActivationDistance = false
    }

    func shouldTreatAsFileDrag(
        at point: NSPoint,
        isLeftMouseButtonDown: Bool,
        pasteboard: NSPasteboard,
        fileDropFrame: NSRect
    ) -> Bool {
        guard isLeftMouseButtonDown,
              didReachActivationDistance,
              let mouseDownPasteboardChangeCount,
              pasteboard.changeCount != mouseDownPasteboardChangeCount,
              FileDropPasteboardReader.containsFileURLs(pasteboard),
              NotchGeometry.containsPoint(point, in: fileDropFrame, inclusiveMaxEdge: true) else {
            return false
        }

        return true
    }
}

@MainActor
final class NotchPanelController: NSObject {
    private let store: NoteStore
    private let settingsStore: AppSettingsStore
    private let imageStore: LocalImageStore
    private let fileShelfStore: FileShelfStore
    let workspaceState = NotebookWorkspaceState()
    private let drawerState = DrawerState()
    private let editorInteractionState: EditorInteractionState
    private let slashSession: SlashCommandSession
    let slashPopupController: SlashCommandPopupController
    private let hotPanel: NotchPanel
    private(set) var drawerPanel: NotchPanel
    private var replaceDrawerBeforeOpening = false
    private var renewDrawerAfterOutsideClick = false
    private var suppressHoverUntilExit = false
    // Only mouse events participate in deduplication. A Space notification can
    // be delivered after the user has already clicked in the destination Space.
    private var lastTriggerEvent: TimeInterval = -.infinity
    // A click swallowed by the Space transition can be seen by Quartz before
    // AppKit delivers it to a window. Keep one opening intent through landing.
    private struct OpeningClick {
        let time: TimeInterval
        var needsLanding = true
        var confirmedAtNotch = false
        var lastDisplacedAt: TimeInterval?
    }
    private var pendingOpeningClick: OpeningClick?
    private var fullScreenSource: (id: CGWindowID, owner: pid_t)?
    private var nextSourceCheck: TimeInterval = 0
    private var lastTriggerProbe: TimeInterval = -.infinity
    private var previousPointer: NSPoint?
    private var lastOutsideDown: TimeInterval = -.infinity
    private var lastPolledDown: TimeInterval = -.infinity
    private var previousDownCount = CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown)
    private var presentationGeneration = 0
    private var ipcServer: NotchNotesIPCServer?
    private var hostingView: NSHostingView<NotebookView>?
    private var hotHostingView: CompactFileDropHostingView<CompactNotchView>?
    private var mousePollingTimer: Timer?
    private var globalMouseDownMonitor: Any?
    private var globalMouseDragMonitor: Any?
    private var globalMouseUpMonitor: Any?
    private(set) var isExpanded = false
    private var activeExpandedDisplayID: CGDirectDisplayID?
    private var activeHotDisplayID: CGDirectDisplayID?
    private var isRevealedForFileDrag = false
    private var fileDragTrackingState = FileDragTrackingState()
    private var activeMenuTrackingCount = 0
    private var collapseTask: DispatchWorkItem?
    private var activationRetry: DispatchWorkItem?
    private var settingsCancellables = Set<AnyCancellable>()
    private let startsEventMonitoring: Bool
    private let pointerLocationProvider: () -> NSPoint
    /// Screen frame of the menu bar status item. Current macOS hosts the menu bar
    /// outside the app process, so clicks on our own status item also reach the
    /// global mouse monitors; they must not count as clicks outside the drawer.
    /// Excluding them by position keeps this independent of whether the monitor
    /// or the status item action runs first.
    var statusItemFrameProvider: (() -> NSRect?)?
    /// The regular app the user was working in before NotchNotes took focus.
    /// As an accessory app, NotchNotes stays active with no key window after the
    /// drawer orders out, so explicit dismissals hand focus back to this app.
    private var lastActiveRegularApp: NSRunningApplication?

    /// A drawer the user opened on purpose (menu bar icon, click trigger, menu
    /// command, or a click inside a preview), as opposed to a passive hover preview.
    private var isDrawerActivated: Bool {
        isExpanded && drawerPanel.allowsKeyActivation
    }

    var appSettingsStore: AppSettingsStore {
        settingsStore
    }

    var noteStore: NoteStore {
        store
    }

    var currentDrawerFrame: NSRect {
        drawerPanel.frame
    }

    var currentHotFrame: NSRect {
        hotPanel.frame
    }

    var currentExpandedSize: NSSize {
        layout(for: activeExpandedScreen()).expandedSize
    }

    override convenience init() {
        self.init(
            store: NoteStore(),
            settingsStore: AppSettingsStore(lidDisplay: LidDisplayController()),
            fileShelfStore: FileShelfStore(),
            editorInteractionState: EditorInteractionState(),
            slashSession: SlashCommandSession(),
            startsIPCServer: true,
            ipcSocketPath: nil
        )
    }

    init(
        store: NoteStore,
        settingsStore: AppSettingsStore,
        fileShelfStore: FileShelfStore,
        editorInteractionState: EditorInteractionState = EditorInteractionState(),
        slashSession: SlashCommandSession = SlashCommandSession(),
        startsIPCServer: Bool = false,
        ipcSocketPath: String? = nil,
        startsEventMonitoring: Bool = true,
        pointerLocationProvider: @escaping () -> NSPoint = { NSEvent.mouseLocation }
    ) {
        self.store = store
        self.settingsStore = settingsStore
        self.imageStore = LocalImageStore(baseDirectoryURL: store.storageDirectoryURL)
        self.fileShelfStore = fileShelfStore
        self.editorInteractionState = editorInteractionState
        self.slashSession = slashSession
        self.startsEventMonitoring = startsEventMonitoring
        self.pointerLocationProvider = pointerLocationProvider
        hotPanel = NotchPanel(previous: nil)
        drawerPanel = NotchPanel(previous: nil)
        self.slashPopupController = SlashCommandPopupController(
            parentWindow: drawerPanel,
            store: store,
            settingsStore: settingsStore,
            editorInteractionState: editorInteractionState,
            slashSession: slashSession,
            allowsWindowPresentation: startsEventMonitoring
        )

        super.init()
        store.onStorageDirectoryChanged = { [weak imageStore] newDirectory in
            imageStore?.updateBaseDirectory(newDirectory)
        }
        slashPopupController.isDrawerExpanded = { [weak self] in
            self?.isExpanded == true
        }
        configurePanel(hotPanel)
        configurePanel(drawerPanel)
        rebuildContent()
        observePanelMouseEvents()
        observeSettingsChanges()
        if startsEventMonitoring {
            startMousePolling()
            observeScreenChanges()
            observeApplicationChanges()
            observeActiveApplications()
            observeGlobalMouseEvents()
            observeMenuTracking()
        }
        if startsIPCServer {
            ipcServer = NotchNotesIPCServer.start(
                store: store,
                fileShelfStore: fileShelfStore,
                socketPath: ipcSocketPath
            ) { [weak self] command in
                guard let self else { return false }
                return self.handlePanelCommand(command)
            }
            store.reloadFromDiskIfClean()
        }
    }

    func showDocked() {
        let screen = resolveScreen()
        let layout = layout(for: screen)
        rebuildContent(layout: layout)
        slashPopupController.hide()
        isExpanded = false
        activeExpandedDisplayID = nil
        activeHotDisplayID = screen?.displayID
        isRevealedForFileDrag = false
        drawerState.isExpanded = false
        drawerState.revealProgress = 0
        hotPanel.placeAtNotch(hotFrame(for: layout, on: screen))
        hotPanel.allowsKeyActivation = false
        if startsEventMonitoring && settingsStore.triggerMode != .menuBar {
            hotPanel.orderFrontRegardless()
        } else {
            hotPanel.orderOut(nil)
        }
        drawerPanel.placeAtNotch(drawerFrame(for: layout, on: screen))
        drawerPanel.allowsKeyActivation = false
        drawerPanel.orderOut(nil)
    }

    private var isDrawerOnCurrentSpace: Bool {
        !startsEventMonitoring || (drawerPanel.isVisible && drawerPanel.isOnActiveSpace)
    }

    func expand(animated: Bool, activate: Bool = true, on explicitScreen: NSScreen? = nil) {
        if isExpanded && !isDrawerOnCurrentSpace { retireDrawer() }
        prepareDrawerIfNeeded()
        presentationGeneration += 1
        let generation = presentationGeneration
        if isExpanded {
            finishFileDragRevealIfNeeded()
            if activate {
                if editorInteractionState.hasKeyboardFocus(requireActiveKeyWindow: startsEventMonitoring) {
                    drawerPanel.allowsKeyActivation = true
                    if startsEventMonitoring {
                        drawerPanel.makeKeyAndOrderFront(nil)
                    }
                } else {
                    activateEditor()
                }
            }
            return
        }
        let screen = explicitScreen ?? resolveScreen()
        activeExpandedDisplayID = screen?.displayID
        let layout = layout(for: screen)
        fullScreenSource = startsEventMonitoring ? frontFullScreenWindow() : nil
        cancelCollapse()
        isExpanded = true
        isRevealedForFileDrag = false
        rebuildContent(layout: layout)
        drawerPanel.placeAtNotch(drawerFrame(for: layout, on: screen))
        hostingView?.layoutSubtreeIfNeeded()
        hostingView?.displayIfNeeded()
        if activate {
            activateEditor()
        } else {
            // Hover previews must remain passive. SwiftUI/AppKit descendants may
            // ask their window for first-responder status while they are rebuilt;
            // refusing key/main status here keeps that internal work from taking
            // keyboard focus away from the app the user is typing in.
            drawerPanel.allowsKeyActivation = false
            if startsEventMonitoring {
                drawerPanel.orderFrontRegardless()
            }
        }
        hotPanel.orderOut(nil)
        setDrawerExpanded(true, animated: animated)
        guard activate else { return }
        let retry = DispatchWorkItem { [weak self] in
            guard let self, self.presentationGeneration == generation, self.isDrawerActivated, self.startsEventMonitoring, self.isDrawerOnCurrentSpace,
                  !self.editorInteractionState.hasKeyboardFocus(requireActiveKeyWindow: true) else { return }
            self.activateEditor()
        }
        activationRetry = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: retry)
    }

    /// Menu bar icon behavior: close an activated drawer, otherwise open and focus it.
    /// A passive hover preview is promoted to an activated drawer instead of closing.
    func toggle(animated: Bool, on screen: NSScreen? = nil) {
        if isDrawerActivated && isDrawerOnCurrentSpace {
            collapse(animated: animated, returnFocus: true)
        } else {
            expand(animated: animated, on: screen)
        }
    }

    /// - Parameter returnFocus: Pass `true` for explicit dismissals (menu bar icon,
    ///   Escape, Hide Notes) so typing goes back to the app the user came from.
    ///   Outside clicks already activated their target and must not steal it back.
    func collapse(animated: Bool, returnFocus: Bool = false) {
        pendingOpeningClick = nil
        fullScreenSource = nil
        guard isExpanded else { return }
        cancelCollapse()
        presentationGeneration += 1
        let generation = presentationGeneration
        suppressHoverUntilExit = true
        slashSession.reset()
        slashPopupController.hide()
        if let range = editorInteractionState.currentSelectionRange() {
            store.updateSelection(for: store.activeTabID, range: range)
        }
        store.flush(waitForDisk: false)
        cancelPendingActivation()
        if returnFocus, isDrawerActivated, startsEventMonitoring, NSApp.isActive {
            returnFocusToPreviousApp()
        }
        isExpanded = false
        drawerPanel.allowsKeyActivation = false
        drawerPanel.makeFirstResponder(nil)
        isRevealedForFileDrag = false
        workspaceState.isShelfDropTargeted = false
        setDrawerExpanded(false, animated: animated)
        let delay: TimeInterval = animated ? 0.18 : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            guard !self.isExpanded, self.presentationGeneration == generation else { return }
            self.activeExpandedDisplayID = nil
            let screen = self.resolveScreen()
            let layout = self.layout(for: screen)
            self.activeHotDisplayID = screen?.displayID
            self.drawerPanel.orderOut(nil)
            self.rebuildHotContent(layout: layout)
            self.hotPanel.placeAtNotch(self.hotFrame(for: layout, on: screen))
            if self.startsEventMonitoring && self.settingsStore.triggerMode != .menuBar {
                self.hotPanel.orderFrontRegardless()
            }
        }
    }

    @discardableResult
    func handlePanelCommand(_ command: PanelCommand) -> Bool {
        switch command {
        case .open:
            expand(animated: true, activate: true)
        case .close:
            collapse(animated: true)
        case .toggle:
            if isExpanded && isDrawerOnCurrentSpace {
                collapse(animated: true)
            } else {
                expand(animated: true, activate: true)
            }
        }
        return isExpanded
    }

    @discardableResult
    func handleDrawerEscape() -> Bool {
        if editorInteractionState.hasMarkedText() {
            return false
        }
        if slashSession.isPresented {
            slashSession.dismiss()
            slashPopupController.hide()
            return true
        }
        if editorInteractionState.dismissFindBarIfVisible() {
            return true
        }
        collapse(animated: true, returnFocus: true)
        return true
    }

    func createNote() {
        if let range = editorInteractionState.currentSelectionRange() {
            store.updateSelection(for: store.activeTabID, range: range)
        }
        store.addTab()
        expand(animated: true, activate: true)
    }

    private func configurePanel(_ panel: NotchPanel) {
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllApplications, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.collectionBehavior.insert(panel === hotPanel ? .canJoinAllSpaces : .moveToActiveSpace)
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
    }

    private func rebuildContent(layout: NotchLayout? = nil) {
        let layout = layout ?? currentLayout()
        rebuildHotContent(layout: layout)
        let view = NotebookView(
            store: store,
            settingsStore: settingsStore,
            imageStore: imageStore,
            fileShelfStore: fileShelfStore,
            workspaceState: workspaceState,
            drawerState: drawerState,
            editorInteractionState: editorInteractionState,
            slashSession: slashSession,
            layout: layout
        )

        if let hostingView {
            hostingView.rootView = view
            return
        }

        let host = FirstMouseHostingView(rootView: view)
        host.translatesAutoresizingMaskIntoConstraints = false
        host.wantsLayer = true
        host.layer?.masksToBounds = true
        drawerPanel.contentView = host
        hostingView = host
    }

    private func rebuildHotContent(layout: NotchLayout) {
        let hotView = CompactNotchView(layout: layout, settingsStore: settingsStore)
        if let hotHostingView {
            hotHostingView.rootView = hotView
            configureCompactFileDropCallbacks(hotHostingView)
        } else {
            let host = CompactFileDropHostingView(rootView: hotView)
            configureCompactFileDropCallbacks(host)
            host.translatesAutoresizingMaskIntoConstraints = true
            host.autoresizingMask = [.width, .height]
            host.wantsLayer = true
            host.layer?.masksToBounds = true
            hotPanel.contentView = host
            hotHostingView = host
        }
    }

    private func configureCompactFileDropCallbacks(
        _ host: CompactFileDropHostingView<CompactNotchView>
    ) {
        host.onFileDragTargeted = { [weak self] isTargeted in
            self?.handleFileDragTargeted(isTargeted)
        }
        host.onFilesDropped = { [weak self] urls in
            self?.receiveDroppedFiles(urls) ?? false
        }
    }

    private func setDrawerExpanded(_ expanded: Bool, animated: Bool) {
        guard animated else {
            drawerState.isExpanded = expanded
            drawerState.revealProgress = expanded ? 1 : 0
            return
        }

        let animation: Animation = expanded
            ? .spring(response: 0.28, dampingFraction: 0.86)
            : .easeOut(duration: 0.16)

        withAnimation(animation) {
            drawerState.isExpanded = expanded
            drawerState.revealProgress = expanded ? 1 : 0
        }
    }

    private func startMousePolling() {
        let timer = Timer(
            timeInterval: 1.0 / 30.0,
            target: self,
            selector: #selector(mousePollingTick),
            userInfo: nil,
            repeats: true
        )
        RunLoop.main.add(timer, forMode: .common)
        mousePollingTimer = timer
    }

    private func observeScreenChanges() {
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(workspaceDidChangeSpace(_:)),
                                                         name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    private func observeApplicationChanges() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidResignActive),
            name: NSApplication.didResignActiveNotification,
            object: nil
        )
    }

    @objc private func workspaceDidChangeSpace(_ notification: Notification) {
        activeSpaceChanged(
            leftButtonDown: CGEventSource.buttonState(.combinedSessionState, button: .left),
            drawerStillOnActiveSpace: isExpanded && drawerPanel.isVisible && drawerPanel.isOnActiveSpace
        )
    }

    func activeSpaceChanged(
        leftButtonDown: Bool = false,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime,
        drawerStillOnActiveSpace: Bool = false
    ) {
        guard !isModalPanelActive else { return }
        if drawerStillOnActiveSpace && pendingOpeningClick?.needsLanding != true {
            return
        }
        let reopen = pendingOpeningClick.map {
            now >= $0.time && now - ($0.lastDisplacedAt ?? $0.time) <= 0.85 && (leftButtonDown || $0.needsLanding)
        } == true && settingsStore.triggerMode == .click
        retireDrawer()
        if reopen { expand(animated: true) }
    }

    private func retireDrawer() {
        pendingOpeningClick = nil
        drawerPanel.orderOut(nil)
        if isExpanded { collapse(animated: false) }
        // Invalidate callbacks from an in-flight close even when the flag is already false.
        presentationGeneration += 1
        cancelPendingActivation()
        cancelCollapse()
        endFileDragTracking()
        // A Space transition retires the old drawer. The destination should
        // evaluate its first pointer sample even if no exit event was observed.
        suppressHoverUntilExit = false
        drawerPanel.allowsKeyActivation = false
        setDrawerExpanded(false, animated: false)
        replaceDrawerBeforeOpening = true
        activeExpandedDisplayID = nil
        let screen = resolveScreen()
        activeHotDisplayID = screen?.displayID
        let hotLayout = layout(for: screen)
        rebuildHotContent(layout: hotLayout)
        hotPanel.placeAtNotch(hotFrame(for: hotLayout, on: screen))
        if startsEventMonitoring && settingsStore.triggerMode != .menuBar { hotPanel.orderFrontRegardless() }
    }

    private func prepareDrawerIfNeeded() {
        guard replaceDrawerBeforeOpening || (!isExpanded && renewDrawerAfterOutsideClick) else { return }
        replaceDrawerBeforeOpening = false
        renewDrawerAfterOutsideClick = false
        let old = drawerPanel
        drawerPanel = NotchPanel(previous: old)
        configurePanel(drawerPanel)
        let editor = old.contentView
        old.contentView = nil
        drawerPanel.contentView = editor
        slashPopupController.attach(to: drawerPanel)
        old.onMouseEvent = nil
        old.onEscape = nil
        old.onTriggerClick = { _ in true }
        old.close()
        observePanelMouseEvents()
    }

    private func isInTrigger(_ point: NSPoint) -> Bool {
        let screen = isExpanded ? activeExpandedScreen() : resolveScreen(for: point)
        return NotchGeometry.containsPoint(point, in: activationFrame(on: screen))
    }

    @discardableResult
    func handleTriggerClick(at point: NSPoint, timestamp: TimeInterval) -> Bool {
        guard !isModalPanelActive, settingsStore.triggerMode != .menuBar, isInTrigger(point), !isPointInStatusItem(point) else { return false }
        guard timestamp > lastTriggerEvent, abs(timestamp - lastPolledDown) > 0.03 else { return true }
        lastTriggerEvent = timestamp
        if startsEventMonitoring { retireDisplacedDrawer() }
        suppressHoverUntilExit = false
        if settingsStore.triggerMode == .click {
            toggle(animated: true, on: resolveScreen(for: point))
            pendingOpeningClick = isExpanded ? OpeningClick(time: timestamp) : nil
        } else {
            expand(animated: true, on: resolveScreen(for: point))
        }
        return true
    }

    private func observePanelMouseEvents() {
        hotPanel.onMouseEvent = { [weak self] event in
            guard let self else { return }
            switch event.type {
            case .leftMouseDown:
                let clickLocation = self.screenLocation(for: event)
                self.beginFileDragTracking(at: clickLocation)
                guard self.settingsStore.triggerMode != .menuBar else { return }
                self.handleTriggerClick(at: clickLocation, timestamp: event.timestamp)
            case .leftMouseDragged:
                self.noteFileDragMouseDragged(at: self.screenLocation(for: event))
            case .leftMouseUp:
                self.recoverTriggerPress(at: self.screenLocation(for: event), release: event.timestamp)
                self.endFileDragTracking()
            default:
                break
            }
        }

        drawerPanel.onTriggerClick = { [weak self] event in
            guard let self else { return false }
            // Consume a queued mouse-down from the outgoing drawer without activating it.
            guard event.window === self.drawerPanel, !self.replaceDrawerBeforeOpening else { return true }
            return self.handleTriggerClick(at: self.screenLocation(for: event), timestamp: event.timestamp)
        }
        drawerPanel.onMouseEvent = { [weak self] event in
            guard let self else { return }
            if event.type == .leftMouseDown {
                self.lastOutsideDown = event.timestamp
                self.pendingOpeningClick = nil
                self.beginFileDragTracking(at: self.screenLocation(for: event))
                self.drawerPanel.allowsKeyActivation = true
                self.drawerPanel.makeKeyAndOrderFront(nil)
            } else if event.type == .leftMouseDragged {
                self.noteFileDragMouseDragged(at: self.screenLocation(for: event))
            } else if event.type == .leftMouseUp {
                self.recoverTriggerPress(at: self.screenLocation(for: event), release: event.timestamp)
                self.endFileDragTracking()
                self.workspaceState.isDraggingShelfItem = false
                self.resetFileDropState()
            }
            self.editorInteractionState.handleMouseEvent(event, searchingIn: self.hostingView)
        }

        hotPanel.onEscape = { [weak self] in
            self?.collapse(animated: true, returnFocus: true)
            return true
        }
        drawerPanel.onEscape = { [weak self] in
            self?.handleDrawerEscape() ?? false
        }
    }

    private func observeGlobalMouseEvents() {
        // AppKit delivers global monitor callbacks on the main thread. Handle the
        // click sequence in delivery order, before another Space change can intervene.
        globalMouseDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            guard let self else { return }
            let location = self.screenLocation(for: event)
            self.beginFileDragTracking(at: location)
            if !self.isInTrigger(location) {
                self.lastOutsideDown = event.timestamp
                self.pendingOpeningClick = nil
                // Show Desktop translates previously visible windows even after
                // they are ordered out. Keep the editor, retire its old window.
                if self.drawerPanel.isVisible && !self.isPointInExpandedStayRegion(location)
                    && !self.isPointInStatusItem(location) {
                    self.renewDrawerAfterOutsideClick = true
                }
            }
            if self.settingsStore.triggerMode == .click {
                self.handleTriggerClick(at: location, timestamp: event.timestamp)
            }
        }

        globalMouseDragMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] event in
            guard let self else { return }
            self.noteFileDragMouseDragged(at: self.screenLocation(for: event))
            self.editorInteractionState.noteGlobalMouseDragged()
        }

        globalMouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            guard let self else { return }
            let location = self.screenLocation(for: event)
            let isCurrentClickSequence = event.timestamp >= self.lastTriggerEvent
            if isCurrentClickSequence {
                self.recoverTriggerPress(at: location, release: event.timestamp)
            }
            self.endFileDragTracking()
            self.editorInteractionState.noteGlobalMouseUp()
            self.workspaceState.isDraggingShelfItem = false
            self.resetFileDropState()
            self.finishFileDragRevealIfNeeded()
            guard isCurrentClickSequence, !self.isModalPanelActive, !self.isPointInStatusItem(location) else { return }
            if self.isExpanded,
               !self.workspaceState.isPreviewingShelfItem,
               !self.isPointInExpandedStayRegion(location) {
                self.collapse(animated: true)
            } else {
                self.handleMouseLocation(location)
            }
        }
    }

    private func observeMenuTracking() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(menuTrackingDidBegin),
            name: NSMenu.didBeginTrackingNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(menuTrackingDidEnd),
            name: NSMenu.didEndTrackingNotification,
            object: nil
        )
    }

    private func observeSettingsChanges() {
        settingsStore.onRevocationNotice = { [weak self] in
            guard let self else { return }
            self.store.flush(waitForDisk: true)
            if self.startsEventMonitoring && !self.isExpanded { self.expand(animated: false) }
        }

        settingsStore.$triggerMode
            .dropFirst()
            .sink { [weak self] mode in
                guard let self else { return }
                self.cancelCollapse()
                self.endFileDragTracking()
                self.pendingOpeningClick = nil
                if mode == .menuBar {
                    self.hotPanel.orderOut(nil)
                    self.finishFileDragRevealIfNeeded()
                } else if !self.isExpanded {
                    let screen = self.resolveScreen()
                    let layout = self.layout(for: screen)
                    self.activeHotDisplayID = screen?.displayID
                    self.rebuildHotContent(layout: layout)
                    self.hotPanel.placeAtNotch(self.hotFrame(for: layout, on: screen))
                    if self.startsEventMonitoring {
                        self.hotPanel.orderFrontRegardless()
                    }
                }
            }
            .store(in: &settingsCancellables)

        settingsStore.$selectedDisplayID
            .dropFirst()
            .sink { [weak self] selectedDisplayID in
                self?.relocatePanelsToTargetScreen(preferredDisplayID: selectedDisplayID)
            }
            .store(in: &settingsCancellables)

        settingsStore.$drawerSizePreference
            .dropFirst()
            .sink { [weak self] preference in
                self?.applyDrawerSizeChange(sizePreference: preference)
            }
            .store(in: &settingsCancellables)
    }

    private func observeActiveApplications() {
        rememberIfExternalRegularApp(NSWorkspace.shared.frontmostApplication)
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(applicationDidActivate),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
    }

    @objc private func applicationDidActivate(_ notification: Notification) {
        rememberIfExternalRegularApp(
            notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        )
    }

    private func rememberIfExternalRegularApp(_ app: NSRunningApplication?) {
        // Accessory apps (other menu bar extras, launchers) often have no key
        // window left to type into, so only regular apps are worth returning to.
        guard let app,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              app.activationPolicy == .regular else {
            return
        }
        lastActiveRegularApp = app
    }

    private func returnFocusToPreviousApp() {
        if let app = lastActiveRegularApp, !app.isTerminated {
            NSApp.yieldActivation(to: app)
            if app.activate(from: .current, options: []) { return }
        }
        if NSApp.keyWindow == nil || NSApp.keyWindow === drawerPanel {
            NSApp.deactivate()
        }
    }

    private func cancelPendingActivation() {
        activationRetry?.cancel()
        activationRetry = nil
        editorInteractionState.cancelPendingFocus()
    }

    private func relocatePanelsToTargetScreen(preferredDisplayID: CGDirectDisplayID?) {
        let selection: DisplaySelection = preferredDisplayID.map(DisplaySelection.fixed) ?? .followPointer
        let screen: NSScreen?
        switch selection {
        case .fixed:
            screen = NotchGeometry.targetScreen(
                selection: selection,
                pointerLocation: pointerLocationProvider()
            )
        case .followPointer:
            if isExpanded,
               let activeExpandedDisplayID,
               let currentScreen = NSScreen.screens.first(where: { $0.displayID == activeExpandedDisplayID }) {
                screen = currentScreen
            } else {
                screen = NotchGeometry.targetScreen(
                    selection: .followPointer,
                    pointerLocation: pointerLocationProvider()
                )
            }
        }

        let layout = layout(for: screen)
        rebuildContent(layout: layout)

        if isExpanded {
            activeExpandedDisplayID = screen?.displayID
            drawerPanel.placeAtNotch(drawerFrame(for: layout, on: screen))
            editorInteractionState.requestLayoutRefresh(searchingIn: hostingView)
            slashPopupController.sync()
        } else {
            activeHotDisplayID = screen?.displayID
            hotPanel.placeAtNotch(hotFrame(for: layout, on: screen))
            slashPopupController.hide()
        }
    }

    private func applyDrawerSizeChange(sizePreference: DrawerSizePreference) {
        let screen = isExpanded ? activeExpandedScreen() : resolveScreen()
        let layout = layout(for: screen, sizePreference: sizePreference)
        rebuildContent(layout: layout)

        let nextFrame = drawerFrame(for: layout, on: screen)
        if isExpanded {
            drawerPanel.placeAtNotch(nextFrame)
            editorInteractionState.requestLayoutRefresh(searchingIn: hostingView)
            slashPopupController.sync()
        } else {
            drawerPanel.placeAtNotch(nextFrame)
        }
    }

    @objc private func screenParametersChanged(_ notification: Notification) {
        let screen = isExpanded ? activeExpandedScreen() : resolveScreen()
        let layout = layout(for: screen)
        cancelCollapse()
        rebuildContent(layout: layout)
        if isExpanded {
            activeExpandedDisplayID = screen?.displayID
        } else {
            activeHotDisplayID = screen?.displayID
        }
        hotPanel.placeAtNotch(hotFrame(for: layout, on: screen))
        drawerPanel.placeAtNotch(drawerFrame(for: layout, on: screen))
        slashPopupController.sync()
    }

    private func windowInfo(_ id: CGWindowID) -> [String: Any]? {
        (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first
    }

    private func bounds(of info: [String: Any]) -> CGRect? {
        (info[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }
    }

    private func frontFullScreenWindow() -> (id: CGWindowID, owner: pid_t)? {
        guard let target = activeExpandedScreen(), let display = target.displayID else { return nil }
        let screen = CGDisplayBounds(display)
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        for row in windows as? [[String: Any]] ?? [] where row[kCGWindowLayer as String] as? Int == 0 {
            guard let frame = bounds(of: row), frame.contains(CGPoint(x: screen.midX, y: screen.midY)) else { continue }
            // A native full-screen app can reserve the camera/menu strip.
            let reservedTop = max(target.safeAreaInsets.top, NSStatusBar.system.thickness)
            let fillsScreen = abs(frame.minX - screen.minX) <= 1 && abs(frame.width - screen.width) <= 1
                && abs(frame.maxY - screen.maxY) <= 1 && frame.minY >= screen.minY - 1
                && frame.minY <= screen.minY + reservedTop + 1
            guard fillsScreen, let id = row[kCGWindowNumber as String] as? CGWindowID,
                  let owner = row[kCGWindowOwnerPID as String] as? pid_t else { return nil }
            return (id, owner)
        }
        return nil
    }

    private func checkFullScreenSource(at now: TimeInterval) {
        guard let source = fullScreenSource, drawerPanel.isVisible, now >= nextSourceCheck else { return }
        nextSourceCheck = now + 0.06
        // AppKit substitutes a snapshot for the primary window at the start of
        // native full-screen exit. Retire the accessory before the source Space
        // is destroyed and its windows are composited onto the desktop.
        guard windowInfo(source.id)?[kCGWindowIsOnscreen as String] as? Bool != true,
              let display = activeExpandedScreen()?.displayID, let panelBounds = presentedDrawerBounds(),
              !panelBounds.intersects(CGDisplayBounds(display)),
              let replacement = frontFullScreenWindow(), replacement.owner == source.owner,
              replacement.id != source.id else { return }
        // Leave it with the source until it has actually moved off screen.
        // The workspace notification will finish closing it and honor any
        // click during the transition. A replacement snapshot disappearing
        // under a correctly positioned new drawer must not dismiss that drawer.
        drawerPanel.orderOut(nil)
        fullScreenSource = nil
    }

    func presentedDrawerBounds() -> CGRect? {
        guard drawerPanel.windowNumber > 0,
              let windowID = CGWindowID(exactly: drawerPanel.windowNumber) else {
            return nil
        }
        return windowInfo(windowID).flatMap(bounds(of:))
    }

    private func confirmOpeningPresentation(at now: TimeInterval) {
        guard let click = pendingOpeningClick, !click.confirmedAtNotch,
              drawerPanel.isVisible,
              let rect = presentedDrawerBounds() else { return }
        // A normal click that was already presented at the notch belongs to
        // the source page, even if the user immediately starts switching.
        let arrived = abs(rect.midX - drawerPanel.frame.midX) <= 1 && drawerPanel.isOnActiveSpace
        // Quartz can put the new window at its destination several frames
        // before AppKit announces the landing. Keep that click across the
        // notification, but remember an off-screen presentation immediately.
        recordOpeningPresentation(atNotch: arrived, timestamp: click.time, sampledAt: now)
    }

    func recordOpeningPresentation(atNotch: Bool, timestamp: TimeInterval, sampledAt: TimeInterval) {
        guard let click = pendingOpeningClick, click.time == timestamp, !click.confirmedAtNotch else { return }
        if !atNotch {
            pendingOpeningClick?.lastDisplacedAt = sampledAt
            pendingOpeningClick?.needsLanding = true
        } else if sampledAt - (click.lastDisplacedAt ?? click.time) >= 0.12 {
            pendingOpeningClick?.confirmedAtNotch = true
            pendingOpeningClick?.needsLanding = false
        }
    }

    private func retireDisplacedDrawer() {
        guard drawerPanel.isVisible, let display = activeExpandedScreen()?.displayID,
              let rect = presentedDrawerBounds(),
              abs(rect.minY - CGDisplayBounds(display).minY + currentLayout().expandedTopOffset) > 2 else { return }
        // Show Desktop can translate a live panel while NSWindow.frame still
        // reports the notch position. Reuse its editor in a new physical window.
        retireDrawer()
    }

    @objc private func mousePollingTick(_ timer: Timer) {
        let point = pointerLocationProvider()
        let now = ProcessInfo.processInfo.systemUptime
        confirmOpeningPresentation(at: now)
        checkFullScreenSource(at: now)
        if settingsStore.triggerMode == .hover, isInTrigger(point), now - lastTriggerProbe >= 0.1 {
            lastTriggerProbe = now
            retireDisplacedDrawer()
        }
        let count = CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown)
        defer {
            previousDownCount = count
            previousPointer = point
        }
        if count != previousDownCount {
            recoverTriggerPress(at: point)
        }
        handleMouseLocation(point)
    }

    private func recoverTriggerPress(at point: NSPoint, release: TimeInterval? = nil) {
        guard settingsStore.triggerMode == .click, isInTrigger(point) else { return }
        let source = CGEventSourceStateID.combinedSessionState
        let now = ProcessInfo.processInfo.systemUptime
        let age = CGEventSource.secondsSinceLastEventType(source, eventType: .leftMouseDown)
        let timestamp = now - age
        guard age < 0.35, timestamp > max(lastOutsideDown, lastTriggerEvent) + 0.03,
              CGEventSource.secondsSinceLastEventType(source, eventType: .leftMouseDragged) >= age else { return }
        if let release {
            // This up was delivered at the notch, with no drag since this down.
            guard release + 0.03 >= timestamp else { return }
        } else {
            let moveAge = CGEventSource.secondsSinceLastEventType(source, eventType: .mouseMoved)
            let upAge = CGEventSource.secondsSinceLastEventType(source, eventType: .leftMouseUp)
            // WindowServer can send a mouseMoved while the button is down at
            // the same position during landing. Only motion after release can
            // place an unrelated completed click under the current pointer.
            guard previousPointer == point || moveAge >= min(upAge, age)
                    || CGEventSource.buttonState(source, button: .left) else { return }
        }
        if handleTriggerClick(at: point, timestamp: timestamp) { lastPolledDown = timestamp }
    }

    @objc private func menuTrackingDidBegin(_ notification: Notification) {
        activeMenuTrackingCount += 1
        cancelCollapse()
        slashPopupController.hide()
    }

    @objc private func applicationDidResignActive(_ notification: Notification) {
        cancelPendingActivation()
        slashPopupController.hide()
        if isExpanded {
            handleMouseLocation(NSEvent.mouseLocation)
        }
    }

    @objc private func menuTrackingDidEnd(_ notification: Notification) {
        activeMenuTrackingCount = max(0, activeMenuTrackingCount - 1)
        guard activeMenuTrackingCount == 0, isExpanded else { return }
        handleMouseLocation(NSEvent.mouseLocation)
    }

    func handleMouseLocation(_ point: NSPoint, pressedMouseButtons: Int = NSEvent.pressedMouseButtons) {
        guard isExpanded || settingsStore.triggerMode != .menuBar else { return }

        if suppressHoverUntilExit {
            if isInTrigger(point) { return }
            suppressHoverUntilExit = false
        }
        if !isExpanded {
            let pointerScreen = resolveScreen(for: point)
            if settingsStore.displaySelection == .followPointer {
                syncHotPanel(to: pointerScreen)
            }
            let pointerLayout = layout(for: pointerScreen)

            if isFileDrag(at: point, on: pointerScreen, layout: pointerLayout) {
                activeExpandedDisplayID = pointerScreen?.displayID
                hotPanel.placeAtNotch(fileDropFrame(for: pointerLayout, on: pointerScreen))
                hotPanel.orderFrontRegardless()
                handleFileDragTargeted(true)
                return
            }

            if settingsStore.triggerMode == .hover,
               pressedMouseButtons & 1 == 0,
               NotchGeometry.containsPoint(point, in: hotFrame(for: pointerLayout, on: pointerScreen)) {
                expand(animated: true, activate: false, on: pointerScreen)
            }
            return
        }

        if activeMenuTrackingCount > 0 || isModalPanelActive {
            cancelCollapse()
            return
        }

        if editorInteractionState.isDraggingSelection {
            cancelCollapse()
            return
        }

        if workspaceState.isDraggingShelfItem {
            cancelCollapse()
            return
        }

        if workspaceState.isPreviewingShelfItem {
            cancelCollapse()
            return
        }

        // Only passive hover previews follow the pointer. An activated drawer
        // stays until it is dismissed; keying this off editor focus instead
        // let it collapse in the ~0.35s before activateEditor() lands focus.
        if settingsStore.triggerMode != .hover || isDrawerActivated {
            cancelCollapse()
            return
        }

        if isPointInExpandedStayRegion(point) {
            cancelCollapse()
        } else {
            scheduleCollapse()
        }
    }

    private func scheduleCollapse() {
        guard collapseTask == nil else { return }
        guard activeMenuTrackingCount == 0, !isModalPanelActive else { return }

        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.collapseTask = nil
            guard self.activeMenuTrackingCount == 0, !self.isModalPanelActive else { return }
            guard !self.isDrawerActivated else { return }
            guard !self.editorInteractionState.isDraggingSelection else { return }
            guard !self.workspaceState.isDraggingShelfItem else { return }
            guard !self.isPointInExpandedStayRegion(self.pointerLocationProvider()) else { return }
            self.collapse(animated: true)
        }

        collapseTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: task)
    }

    private func cancelCollapse() {
        collapseTask?.cancel()
        collapseTask = nil
    }

    private var isModalPanelActive: Bool {
        workspaceState.isPresentingModalPanel || NSApp.modalWindow != nil
    }

    private func activationFrame(on screen: NSScreen? = nil) -> NSRect {
        let resolvedScreen = screen ?? (isExpanded ? activeExpandedScreen() : resolveScreen())
        return hotFrame(for: layout(for: resolvedScreen), on: resolvedScreen)
    }

    private func isPointInStatusItem(_ point: NSPoint) -> Bool {
        statusItemFrameProvider?()?.contains(point) == true
    }

    private func isPointInExpandedStayRegion(_ point: NSPoint) -> Bool {
        let margin: CGFloat = 10
        if NotchGeometry.containsPoint(point, in: drawerPanel.frame.insetBy(dx: -margin, dy: -margin))
            || NotchGeometry.containsPoint(point, in: activationFrame(on: activeExpandedScreen())) {
            return true
        }
        if let slashFrame = slashPopupController.visibleFrame,
           NotchGeometry.containsPoint(point, in: slashFrame.insetBy(dx: -margin, dy: -margin)) {
            return true
        }
        return false
    }

    private func receiveDroppedFiles(_ urls: [URL]) -> Bool {
        guard fileShelfStore.acceptDrop(urls) else {
            resetFileDropState()
            return false
        }

        resetFileDropState()

        // Do not replace the NSWindow that owns the active dragging destination
        // until AppKit has finished the drop callback and closed its tracking loop.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.isExpanded {
                self.finishFileDragRevealIfNeeded()
            } else {
                self.expand(animated: true, activate: false)
            }
        }
        return true
    }

    private func handleFileDragTargeted(_ isTargeted: Bool) {
        guard settingsStore.triggerMode != .menuBar else { return }

        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
            workspaceState.isShelfDropTargeted = isTargeted
        }

        if isTargeted {
            revealDrawerForFileDrag()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.finishFileDragRevealIfNeeded()
            }
        }
    }

    private func resetFileDropState() {
        workspaceState.isShelfDropTargeted = false
        guard !isExpanded else { return }
        let screen = resolveScreen()
        let layout = layout(for: screen)
        activeHotDisplayID = screen?.displayID
        hotPanel.placeAtNotch(hotFrame(for: layout, on: screen))
    }

    private func revealDrawerForFileDrag() {
        guard !isExpanded else { return }
        prepareDrawerIfNeeded()
        presentationGeneration += 1

        let screen = activeExpandedScreen() ?? resolveScreen()
        activeExpandedDisplayID = screen?.displayID
        let layout = layout(for: screen)
        cancelCollapse()
        isExpanded = true
        isRevealedForFileDrag = true
        rebuildContent(layout: layout)
        drawerPanel.placeAtNotch(drawerFrame(for: layout, on: screen))
        hostingView?.layoutSubtreeIfNeeded()
        hostingView?.displayIfNeeded()
        drawerPanel.orderFrontRegardless()
        hotPanel.orderFrontRegardless()
        setDrawerExpanded(true, animated: true)
    }

    private func finishFileDragRevealIfNeeded() {
        guard isRevealedForFileDrag else { return }
        isRevealedForFileDrag = false
        hotPanel.orderOut(nil)
        drawerPanel.orderFrontRegardless()
    }

    private func beginFileDragTracking(
        at location: NSPoint,
        pasteboardChangeCount: Int? = nil
    ) {
        fileDragTrackingState.mouseDown(
            at: location,
            pasteboardChangeCount: pasteboardChangeCount ?? NSPasteboard(name: .drag).changeCount
        )
    }

    private func noteFileDragMouseDragged(at location: NSPoint) {
        fileDragTrackingState.mouseDragged(to: location)
    }

    private func endFileDragTracking() {
        fileDragTrackingState.mouseUp()
    }

    private func screenLocation(for event: NSEvent) -> NSPoint {
        guard let window = event.window else { return event.locationInWindow }
        return window.convertToScreen(
            NSRect(origin: event.locationInWindow, size: .zero)
        ).origin
    }

    func flush() {
        ipcServer?.stop()
        ipcServer = nil
        settingsStore.prepareForTermination()
        store.flush(waitForDisk: true)
    }

    private func activateEditor() {
        drawerPanel.allowsKeyActivation = true
        guard startsEventMonitoring else { return }
        rememberIfExternalRegularApp(NSWorkspace.shared.frontmostApplication)
        drawerPanel.makeKeyAndOrderFront(nil)
        editorInteractionState.restoreSelection(
            store.selectionRange(for: store.activeTabID),
            searchingIn: hostingView
        )
        editorInteractionState.requestLayoutRefresh(searchingIn: hostingView)
        editorInteractionState.requestFocus(searchingIn: hostingView)
    }

    private func currentLayout() -> NotchLayout {
        layout(for: isExpanded ? activeExpandedScreen() : resolveScreen())
    }

    private func layout(
        for screen: NSScreen?,
        sizePreference: DrawerSizePreference? = nil
    ) -> NotchLayout {
        NotchGeometry.layout(
            for: screen,
            sizePreference: sizePreference ?? settingsStore.drawerSizePreference
        )
    }

    private func resolveScreen(for point: NSPoint? = nil) -> NSScreen? {
        NotchGeometry.targetScreen(
            selection: settingsStore.displaySelection,
            pointerLocation: point ?? pointerLocationProvider()
        )
    }

    private func activeExpandedScreen() -> NSScreen? {
        if let activeExpandedDisplayID,
           let matched = NSScreen.screens.first(where: { $0.displayID == activeExpandedDisplayID }) {
            return matched
        }
        return resolveScreen()
    }

    private func syncHotPanel(to screen: NSScreen?) {
        guard !isExpanded else { return }
        let targetID = screen?.displayID
        let targetLayout = layout(for: screen)
        let targetFrame = hotFrame(for: targetLayout, on: screen)
        guard activeHotDisplayID != targetID || hotPanel.frame != targetFrame else { return }

        activeHotDisplayID = targetID
        rebuildHotContent(layout: targetLayout)
        hotPanel.placeAtNotch(targetFrame)
        if startsEventMonitoring && settingsStore.triggerMode != .menuBar {
            hotPanel.orderFrontRegardless()
        }
    }

    private func hotFrame(for layout: NotchLayout, on screen: NSScreen? = nil) -> NSRect {
        NotchGeometry.activationFrame(for: layout, in: screenFrame(for: screen))
    }

    private func fileDropFrame(for layout: NotchLayout, on screen: NSScreen? = nil) -> NSRect {
        NotchGeometry.fileDropFrame(for: layout, in: screenFrame(for: screen))
    }

    private func drawerFrame(for layout: NotchLayout, on screen: NSScreen? = nil) -> NSRect {
        let frame = screenFrame(for: screen)
        let topY = frame.maxY + layout.expandedTopOffset
        return NotchGeometry.topCenteredFrame(
            for: layout.expandedSize,
            topY: topY,
            in: frame
        )
    }

    private func screenFrame(for screen: NSScreen?) -> NSRect {
        (screen ?? resolveScreen())?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    private func isFileDrag(at point: NSPoint, on screen: NSScreen?, layout: NotchLayout) -> Bool {
        fileDragTrackingState.shouldTreatAsFileDrag(
            at: point,
            isLeftMouseButtonDown: NSEvent.pressedMouseButtons & 1 == 1,
            pasteboard: NSPasteboard(name: .drag),
            fileDropFrame: fileDropFrame(for: layout, on: screen)
        )
    }
}
