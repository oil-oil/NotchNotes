import AppKit
import Carbon
import Combine
import OSLog
import NotchNotesCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var panelController: NotchPanelController?
    private var permissionWindow: NSWindow?
    private var sessionIsEnding = false
    private var delayedQuitAlert: NSAlert?
    private var statusItem: NSStatusItem?
    private var statusContextMenu: NSMenu?
    private var launchAtLoginMenuItem: NSMenuItem?
    private var languageMenuItems: [NSMenuItem] = []
    private var windowSizeMenuItems: [NSMenuItem] = []
    private var customWindowSizeMenuItem: NSMenuItem?
    private var displaySubmenu: NSMenu?
    private var storagePathMenuItem: NSMenuItem?
    private var resetStorageMenuItem: NSMenuItem?
    private var languageCancellable: AnyCancellable?
    var settingsStoreOverrideForTesting: AppSettingsStore? {
        didSet {
            observeLanguageChanges()
        }
    }
    var noteStoreOverrideForTesting: NoteStore?

    private var currentLanguage: AppLanguage {
        activeSettingsStore?.language ?? .english
    }

    private var strings: AppStrings {
        AppStrings(language: currentLanguage)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(workspaceWillPowerOff),
            name: NSWorkspace.willPowerOffNotification, object: nil)
        panelController = NotchPanelController()
        panelController?.showDocked()
        buildStatusItem()
        buildMenu()
        observeLanguageChanges()
        let enableKeepAwake = CommandLine.arguments.contains("--enable-keep-awake")
        activeSettingsStore?.recoverSleepAfterLaunchIfNeeded(enableKeepAwake: enableKeepAwake)
        if !enableKeepAwake, activeSettingsStore?.shouldOfferPermissionSetup == true {
            showPermissionSetup()
        }
    }

    @objc private func showPermissionSetup() {
        guard let settings = activeSettingsStore else { return }
        if permissionWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(
                rootView: PermissionSetupView(store: settings, close: { [weak self] in self?.permissionWindow?.close() })
            ))
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            permissionWindow = window
        }
        settings.recordPermissionSetupPresented()
        permissionWindow?.title = settings.strings.permissionSetup
        NSApp.activate(ignoringOtherApps: true)
        permissionWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === permissionWindow {
            permissionWindow = nil
        }
    }

    @objc private func workspaceWillPowerOff() {
        sessionIsEnding = true
        if delayedQuitAlert != nil { NSApp.abortModal() }
    }

    static func canReviewQuit(event: NSAppleEventDescriptor?, senderIsLoginWindow: Bool, sessionIsEnding: Bool) -> Bool {
        // macOS documents no BTM-specific quit reason. A reasonless event alone
        // is insufficient: only offer the person a choice after verified reapproval.
        guard !sessionIsEnding, senderIsLoginWindow, let event,
              event.eventClass == kCoreEventClass, event.eventID == kAEQuitApplication else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(kAEQuitReason)) == nil
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if delayedQuitAlert != nil {
            sender.abortModal()
            return .terminateNow
        }
        guard let settings = activeSettingsStore,
              settings.canContinueAfterReapproval else { return .terminateNow }
        let event = NSAppleEventManager.shared().currentAppleEvent
        let pid = event?.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value ?? -1
        let source = pid > 0 ? NSRunningApplication(processIdentifier: pid) : nil
        let loginWindow = source?.bundleIdentifier == "com.apple.loginwindow" &&
            source?.executableURL?.standardizedFileURL.path == "/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow"
        let review = Self.canReviewQuit(event: event, senderIsLoginWindow: loginWindow, sessionIsEnding: sessionIsEnding)
        Logger(subsystem: "io.github.oiloil.NotchNotes", category: "Quit").info("Quit after reapproval: senderPID=\(pid), loginwindow=\(loginWindow), review=\(review)")
        guard review else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = strings.reviewRestoredPermissionTitle
        alert.informativeText = strings.reviewRestoredPermissionMessage
        alert.addButton(withTitle: strings.saveAndQuit)
        alert.addButton(withTitle: strings.continueUsingNotes)
        delayedQuitAlert = alert
        // An unattended, ambiguous request must still be able to finish.
        let expiry = Timer(timeInterval: 15, repeats: false) { _ in
            MainActor.assumeIsolated { sender.abortModal() }
        }
        RunLoop.main.add(expiry, forMode: .modalPanel)
        defer {
            expiry.invalidate()
            delayedQuitAlert = nil
        }
        sender.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertSecondButtonReturn, !sessionIsEnding,
              settings.confirmContinueAfterReapproval() else { return .terminateNow }
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        panelController?.flush()
    }

    private func observeLanguageChanges() {
        languageCancellable = nil
        guard let settingsStore = activeSettingsStore else { return }
        languageCancellable = settingsStore.$language
            .dropFirst()
            .sink { [weak self] newLanguage in
                if Thread.isMainThread {
                    MainActor.assumeIsolated {
                        self?.refreshLocalizedUI(for: newLanguage)
                    }
                } else {
                    Task { @MainActor [weak self] in
                        self?.refreshLocalizedUI(for: newLanguage)
                    }
                }
            }
    }

    func refreshLocalizedUI(for language: AppLanguage? = nil) {
        let resolvedLanguage = language ?? currentLanguage
        statusContextMenu = makeStatusContextMenu(language: resolvedLanguage)
        buildMenu(for: resolvedLanguage)
    }

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = item.button else { return }

        button.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "NotchNotes")
        button.imagePosition = .imageOnly
        button.action = #selector(statusItemButtonClicked(_:))
        button.target = self
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        // No toolTip: on macOS 27, AppKit can leave a status item tooltip stuck on
        // screen and redraw it under the pointer, far from the menu bar.
        // https://developer.apple.com/forums/thread/856187

        statusContextMenu = makeStatusContextMenu()
        statusItem = item
        panelController?.statusItemFrameProvider = { [weak button] in
            guard let button, let window = button.window else { return nil }
            return window.convertToScreen(button.convert(button.bounds, to: nil))
        }
    }

    private func buildMenu(for language: AppLanguage? = nil) {
        let resolvedStrings = AppStrings(language: language ?? currentLanguage)
        let rootItem = NSMenuItem(title: "NotchNotes", action: nil, keyEquivalent: "")
        rootItem.submenu = makeAppMenu(strings: resolvedStrings)

        let editItem = NSMenuItem(title: resolvedStrings.editMenu, action: nil, keyEquivalent: "")
        editItem.submenu = makeEditMenu(language: language ?? currentLanguage)

        let mainMenu = NSMenu()
        mainMenu.addItem(rootItem)
        mainMenu.addItem(editItem)
        let app: NSApplication? = NSApp
        app?.mainMenu = mainMenu
    }

    private func makeAppMenu(strings: AppStrings) -> NSMenu {
        let appMenu = NSMenu()
        let newItem = NSMenuItem(title: strings.newNoteMenu, action: #selector(newNote), keyEquivalent: "n")
        newItem.target = self
        appMenu.addItem(newItem)

        let showItem = NSMenuItem(title: strings.showNotes, action: #selector(showNotes), keyEquivalent: "")
        showItem.target = self
        appMenu.addItem(showItem)

        let hideItem = NSMenuItem(title: strings.hideNotes, action: #selector(hideNotes), keyEquivalent: "w")
        hideItem.target = self
        appMenu.addItem(hideItem)

        appMenu.addItem(.separator())

        let quitItem = NSMenuItem(title: strings.quitNotchNotes, action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)

        return appMenu
    }

    func makeStatusContextMenu(language: AppLanguage? = nil) -> NSMenu {
        let resolvedLanguage = language ?? currentLanguage
        let resolvedStrings = AppStrings(language: resolvedLanguage)
        let menu = NSMenu()
        menu.delegate = self

        let newItem = NSMenuItem(title: resolvedStrings.newNoteMenu, action: #selector(newNote), keyEquivalent: "n")
        newItem.target = self
        menu.addItem(newItem)

        menu.addItem(.separator())

        let setup = NSMenuItem(title: resolvedStrings.permissionSetup, action: #selector(showPermissionSetup), keyEquivalent: "")
        setup.target = self
        menu.addItem(setup)

        let launchItem = NSMenuItem(
            title: resolvedStrings.launchAtLogin,
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        launchItem.target = self
        launchItem.state = (activeSettingsStore?.isLaunchAtLoginEnabled == true) ? .on : .off
        menu.addItem(launchItem)
        launchAtLoginMenuItem = launchItem

        let installCLIItem = NSMenuItem(
            title: resolvedStrings.installCLICommand,
            action: #selector(installCLICommandFromMenu),
            keyEquivalent: ""
        )
        installCLIItem.target = self
        menu.addItem(installCLIItem)

        let copySkillPromptItem = NSMenuItem(
            title: resolvedStrings.copyAgentSkillPrompt,
            action: #selector(copyAgentSkillPromptFromMenu),
            keyEquivalent: ""
        )
        copySkillPromptItem.target = self
        menu.addItem(copySkillPromptItem)

        let windowSizeItem = NSMenuItem(title: resolvedStrings.windowSizeMenuTitle, action: nil, keyEquivalent: "")
        let windowSizeSubmenu = NSMenu(title: resolvedStrings.windowSizeMenuTitle)
        windowSizeSubmenu.delegate = self
        var builtSizeItems: [NSMenuItem] = []
        for preset in [DrawerSizePreset.small, .medium, .large] {
            let item = NSMenuItem(
                title: resolvedStrings.drawerSizePresetMenuItem(preset),
                action: #selector(selectDrawerSizePresetFromMenu(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = preset.rawValue
            item.state = (activeSettingsStore?.drawerSizePreset == preset) ? .on : .off
            windowSizeSubmenu.addItem(item)
            builtSizeItems.append(item)
        }
        windowSizeSubmenu.addItem(.separator())
        let customSizeTitle: String
        if let settingsStore = activeSettingsStore, settingsStore.drawerSizePreset == .custom {
            customSizeTitle = resolvedStrings.customWindowSizeActiveMenuItem(
                width: settingsStore.customDrawerWidth,
                height: settingsStore.customDrawerHeight
            )
        } else {
            customSizeTitle = resolvedStrings.customWindowSizeMenuItem
        }
        let customSizeItem = NSMenuItem(
            title: customSizeTitle,
            action: #selector(promptCustomWindowSizeFromMenu),
            keyEquivalent: ""
        )
        customSizeItem.target = self
        customSizeItem.state = (activeSettingsStore?.drawerSizePreset == .custom) ? .on : .off
        windowSizeSubmenu.addItem(customSizeItem)
        windowSizeMenuItems = builtSizeItems
        customWindowSizeMenuItem = customSizeItem
        windowSizeItem.submenu = windowSizeSubmenu
        menu.addItem(windowSizeItem)

        let displayItem = NSMenuItem(title: resolvedStrings.displayMenuTitle, action: nil, keyEquivalent: "")
        let builtDisplaySubmenu = NSMenu(title: resolvedStrings.displayMenuTitle)
        builtDisplaySubmenu.delegate = self
        displaySubmenu = builtDisplaySubmenu
        rebuildDisplaySubmenu(builtDisplaySubmenu, language: resolvedLanguage)
        displayItem.submenu = builtDisplaySubmenu
        menu.addItem(displayItem)

        let storageItem = NSMenuItem(title: resolvedStrings.storageLocationMenuTitle, action: nil, keyEquivalent: "")
        let storageSubmenu = NSMenu(title: resolvedStrings.storageLocationMenuTitle)
        storageSubmenu.autoenablesItems = false
        storageSubmenu.delegate = self
        let pathTitle = resolvedStrings.storageLocationPathHeader(activeNoteStore?.displayStoragePath ?? "")
        let pathItem = NSMenuItem(title: pathTitle, action: nil, keyEquivalent: "")
        pathItem.isEnabled = false
        storageSubmenu.addItem(pathItem)
        storagePathMenuItem = pathItem
        storageSubmenu.addItem(.separator())

        let revealStorageItem = NSMenuItem(
            title: resolvedStrings.revealStorageInFinder,
            action: #selector(revealStorageLocationFromMenu),
            keyEquivalent: ""
        )
        revealStorageItem.target = self
        storageSubmenu.addItem(revealStorageItem)

        let changeStorageItem = NSMenuItem(
            title: resolvedStrings.changeStorageLocation,
            action: #selector(chooseStorageLocationFromMenu),
            keyEquivalent: ""
        )
        changeStorageItem.target = self
        storageSubmenu.addItem(changeStorageItem)

        let resetStorageItem = NSMenuItem(
            title: resolvedStrings.resetStorageLocation,
            action: #selector(resetStorageLocationFromMenu),
            keyEquivalent: ""
        )
        resetStorageItem.target = self
        resetStorageItem.isEnabled = activeNoteStore?.isUsingCustomStorageDirectory == true
        storageSubmenu.addItem(resetStorageItem)
        resetStorageMenuItem = resetStorageItem
        storageItem.submenu = storageSubmenu
        menu.addItem(storageItem)

        let languageItem = NSMenuItem(title: resolvedStrings.languageMenuTitle, action: nil, keyEquivalent: "")
        let languageSubmenu = NSMenu(title: resolvedStrings.languageMenuTitle)
        var builtLanguageItems: [NSMenuItem] = []
        for option in AppLanguage.allCases {
            let item = NSMenuItem(
                title: option.nativeDisplayName,
                action: #selector(selectLanguageFromMenu(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = option.rawValue
            item.state = (option == resolvedLanguage) ? .on : .off
            languageSubmenu.addItem(item)
            builtLanguageItems.append(item)
        }
        languageMenuItems = builtLanguageItems
        languageItem.submenu = languageSubmenu
        menu.addItem(languageItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: resolvedStrings.quitNotchNotes,
            action: #selector(quit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if let launchAtLoginMenuItem,
           menu === statusContextMenu || menu.items.contains(where: { $0 === launchAtLoginMenuItem }) {
            activeSettingsStore?.refreshLaunchAtLoginState()
            launchAtLoginMenuItem.state = (activeSettingsStore?.isLaunchAtLoginEnabled == true) ? .on : .off
        }

        if let settingsStore = activeSettingsStore {
            let resolvedStrings = AppStrings(language: settingsStore.language)
            for item in windowSizeMenuItems {
                if let rawValue = item.representedObject as? String,
                   let preset = DrawerSizePreset(rawValue: rawValue) {
                    item.state = (settingsStore.drawerSizePreset == preset) ? .on : .off
                }
            }
            if let customWindowSizeMenuItem {
                customWindowSizeMenuItem.state = (settingsStore.drawerSizePreset == .custom) ? .on : .off
                customWindowSizeMenuItem.title = settingsStore.drawerSizePreset == .custom
                    ? resolvedStrings.customWindowSizeActiveMenuItem(
                        width: settingsStore.customDrawerWidth,
                        height: settingsStore.customDrawerHeight
                    )
                    : resolvedStrings.customWindowSizeMenuItem
            }
        }

        if let displaySubmenu, menu === displaySubmenu || menu === statusContextMenu {
            rebuildDisplaySubmenu(displaySubmenu, language: currentLanguage)
        }

        if let noteStore = activeNoteStore {
            let resolvedStrings = strings
            storagePathMenuItem?.title = resolvedStrings.storageLocationPathHeader(noteStore.displayStoragePath)
            resetStorageMenuItem?.isEnabled = noteStore.isUsingCustomStorageDirectory
        }

        for item in languageMenuItems {
            if let rawValue = item.representedObject as? String,
               let itemLanguage = AppLanguage(rawValue: rawValue) {
                item.state = (itemLanguage == currentLanguage) ? .on : .off
            }
        }
    }

    private func rebuildDisplaySubmenu(_ submenu: NSMenu, language: AppLanguage) {
        submenu.removeAllItems()
        let resolvedStrings = AppStrings(language: language)
        let currentSelection = activeSettingsStore?.displaySelection ?? .followPointer

        let autoItem = NSMenuItem(
            title: resolvedStrings.automaticDisplay,
            action: #selector(selectDisplayFromMenu(_:)),
            keyEquivalent: ""
        )
        autoItem.target = self
        autoItem.representedObject = nil
        autoItem.state = (currentSelection == .followPointer) ? .on : .off
        submenu.addItem(autoItem)

        let options = NotchGeometry.displayOptions(language: language)
        for display in options {
            let item = NSMenuItem(
                title: display.name,
                action: #selector(selectDisplayFromMenu(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = NSNumber(value: display.id)
            item.state = (currentSelection == .fixed(display.id)) ? .on : .off
            submenu.addItem(item)
        }

        if case let .fixed(pinnedID) = currentSelection,
           !options.contains(where: { $0.id == pinnedID }) {
            submenu.addItem(.separator())
            let disconnectedItem = NSMenuItem(
                title: resolvedStrings.disconnectedDisplay,
                action: nil,
                keyEquivalent: ""
            )
            disconnectedItem.isEnabled = false
            disconnectedItem.state = .on
            submenu.addItem(disconnectedItem)
        }
    }

    private var activeSettingsStore: AppSettingsStore? {
        settingsStoreOverrideForTesting ?? panelController?.appSettingsStore
    }

    private var activeNoteStore: NoteStore? {
        noteStoreOverrideForTesting ?? panelController?.noteStore
    }

    func makeEditMenu(language: AppLanguage? = nil) -> NSMenu {
        let resolvedStrings = AppStrings(language: language ?? currentLanguage)
        let editMenu = NSMenu(title: resolvedStrings.editMenu)

        let undoItem = NSMenuItem(title: resolvedStrings.undo, action: Selector(("undo:")), keyEquivalent: "z")
        undoItem.target = nil
        editMenu.addItem(undoItem)

        let redoItem = NSMenuItem(title: resolvedStrings.redo, action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        redoItem.target = nil
        editMenu.addItem(redoItem)

        editMenu.addItem(.separator())

        let cutItem = NSMenuItem(title: resolvedStrings.cut, action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        cutItem.target = nil
        editMenu.addItem(cutItem)

        let copyItem = NSMenuItem(title: resolvedStrings.copy, action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        copyItem.target = nil
        editMenu.addItem(copyItem)

        let pasteItem = NSMenuItem(title: resolvedStrings.paste, action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        pasteItem.target = nil
        editMenu.addItem(pasteItem)

        editMenu.addItem(.separator())

        let selectAllItem = NSMenuItem(title: resolvedStrings.selectAll, action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        selectAllItem.target = nil
        editMenu.addItem(selectAllItem)

        editMenu.addItem(.separator())

        editMenu.addItem(markdownCommandItem(command: .bold, keyEquivalent: "b", strings: resolvedStrings))
        editMenu.addItem(markdownCommandItem(command: .italic, keyEquivalent: "i", strings: resolvedStrings))
        editMenu.addItem(markdownCommandItem(
            command: .strikethrough,
            keyEquivalent: "x",
            modifiers: [.command, .shift],
            strings: resolvedStrings
        ))
        editMenu.addItem(markdownCommandItem(command: .inlineCode, keyEquivalent: "e", strings: resolvedStrings))
        editMenu.addItem(markdownCommandItem(command: .link, keyEquivalent: "k", strings: resolvedStrings))
        editMenu.addItem(markdownCommandItem(
            command: .quote,
            keyEquivalent: "'",
            modifiers: [.command, .shift],
            strings: resolvedStrings
        ))
        editMenu.addItem(markdownCommandItem(
            command: .unorderedList,
            keyEquivalent: "u",
            modifiers: [.command, .shift],
            strings: resolvedStrings
        ))
        editMenu.addItem(markdownCommandItem(
            command: .orderedList,
            keyEquivalent: "o",
            modifiers: [.command, .shift],
            strings: resolvedStrings
        ))
        editMenu.addItem(markdownCommandItem(
            command: .todoList,
            keyEquivalent: "l",
            modifiers: [.command, .shift],
            strings: resolvedStrings
        ))

        let headingMenuItem = NSMenuItem(title: resolvedStrings.headingMenu, action: nil, keyEquivalent: "")
        let headingMenu = NSMenu(title: resolvedStrings.headingMenu)
        for level in 1...3 {
            let item = NSMenuItem(
                title: resolvedStrings.headingLevel(level),
                action: #selector(performMarkdownHeadingShortcut(_:)),
                keyEquivalent: "\(level)"
            )
            item.keyEquivalentModifierMask = [.command, .option]
            item.tag = level
            item.target = self
            headingMenu.addItem(item)
        }
        headingMenuItem.submenu = headingMenu
        editMenu.addItem(headingMenuItem)

        editMenu.addItem(.separator())

        let findMenuItem = NSMenuItem(title: resolvedStrings.findMenu, action: nil, keyEquivalent: "")
        let findMenu = NSMenu(title: resolvedStrings.findMenu)
        findMenu.addItem(findCommand(
            title: resolvedStrings.findEllipsis,
            action: .showFindInterface,
            keyEquivalent: "f"
        ))
        findMenu.addItem(findCommand(
            title: resolvedStrings.findNext,
            action: .nextMatch,
            keyEquivalent: "g"
        ))
        let previousItem = findCommand(
            title: resolvedStrings.findPrevious,
            action: .previousMatch,
            keyEquivalent: "g"
        )
        previousItem.keyEquivalentModifierMask = [.command, .shift]
        findMenu.addItem(previousItem)
        findMenuItem.submenu = findMenu
        editMenu.addItem(findMenuItem)

        return editMenu
    }

    private func markdownCommandItem(
        command: MarkdownCommand,
        keyEquivalent: String,
        modifiers: NSEvent.ModifierFlags = [.command],
        strings: AppStrings
    ) -> NSMenuItem {
        let item = NSMenuItem(
            title: strings.markdownCommandTitle(command),
            action: #selector(performMarkdownCommandShortcut(_:)),
            keyEquivalent: keyEquivalent
        )
        item.keyEquivalentModifierMask = modifiers
        item.representedObject = command.id
        item.target = self
        return item
    }

    @objc private func performMarkdownCommandShortcut(_ sender: NSMenuItem) {
        guard let commandID = sender.representedObject as? String else { return }
        NotificationCenter.default.post(
            name: .notchNotesMarkdownShortcut,
            object: activeShortcutTarget,
            userInfo: [MarkdownShortcutUserInfoKey.commandID: commandID]
        )
    }

    @objc private func performMarkdownHeadingShortcut(_ sender: NSMenuItem) {
        NotificationCenter.default.post(
            name: .notchNotesMarkdownShortcut,
            object: activeShortcutTarget,
            userInfo: [MarkdownShortcutUserInfoKey.headingLevel: sender.tag]
        )
    }

    private var activeShortcutTarget: Any? {
        if let responder = NSApp.keyWindow?.firstResponder as? NSTextView {
            return responder
        }
        return NSApp.keyWindow
    }

    private func findCommand(
        title: String,
        action: NSTextFinder.Action,
        keyEquivalent: String
    ) -> NSMenuItem {
        let item = NSMenuItem(
            title: title,
            action: #selector(NSTextView.performFindPanelAction(_:)),
            keyEquivalent: keyEquivalent
        )
        item.tag = action.rawValue
        item.target = nil
        return item
    }

    @objc private func statusItemButtonClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isContextClick = event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true

        if isContextClick {
            statusContextMenu?.popUp(
                positioning: nil,
                at: NSPoint(x: sender.bounds.midX, y: sender.bounds.minY),
                in: sender
            )
        } else {
            panelController?.toggle(animated: true)
        }
    }

    @objc private func newNote() {
        panelController?.createNote()
    }

    @objc private func showNotes() {
        panelController?.expand(animated: true)
    }

    @objc private func hideNotes() {
        panelController?.collapse(animated: true, returnFocus: true)
    }

    @objc func selectLanguageFromMenu(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let language = AppLanguage(rawValue: rawValue),
              let settingsStore = activeSettingsStore else {
            return
        }
        settingsStore.language = language
        refreshLocalizedUI()
    }

    @objc func selectDrawerSizePresetFromMenu(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let preset = DrawerSizePreset(rawValue: rawValue),
              let settingsStore = activeSettingsStore else {
            return
        }
        settingsStore.drawerSizePreset = preset
    }

    @objc func promptCustomWindowSizeFromMenu() {
        guard let settingsStore = activeSettingsStore else { return }
        SettingsDialogCoordinator.promptCustomWindowSize(
            settingsStore: settingsStore,
            currentExpandedSize: panelController?.currentExpandedSize,
            workspaceState: panelController?.workspaceState
        )
    }

    @objc func selectDisplayFromMenu(_ sender: NSMenuItem) {
        guard let settingsStore = activeSettingsStore else { return }
        if let number = sender.representedObject as? NSNumber {
            settingsStore.displaySelection = .fixed(CGDirectDisplayID(number.uint32Value))
        } else {
            settingsStore.displaySelection = .followPointer
        }
    }

    @objc func revealStorageLocationFromMenu() {
        guard let noteStore = activeNoteStore else { return }
        SettingsDialogCoordinator.revealStorageLocation(in: noteStore)
    }

    @objc func chooseStorageLocationFromMenu() {
        guard let noteStore = activeNoteStore,
              let settingsStore = activeSettingsStore else {
            return
        }
        SettingsDialogCoordinator.chooseStorageLocation(
            store: noteStore,
            settingsStore: settingsStore,
            workspaceState: panelController?.workspaceState
        )
    }

    @objc func resetStorageLocationFromMenu() {
        guard let noteStore = activeNoteStore,
              let settingsStore = activeSettingsStore else {
            return
        }
        SettingsDialogCoordinator.resetStorageLocation(
            store: noteStore,
            settingsStore: settingsStore,
            workspaceState: panelController?.workspaceState
        )
    }

    @objc func toggleLaunchAtLogin() {
        guard let settingsStore = activeSettingsStore else { return }
        settingsStore.toggleLaunchAtLogin()
        launchAtLoginMenuItem?.state = settingsStore.isLaunchAtLoginEnabled ? .on : .off

        if panelController?.isExpanded != true,
           settingsStoreOverrideForTesting == nil,
           let errorMessage = settingsStore.launchAtLoginErrorMessage {
            let needsApproval = settingsStore.launchAtLoginNeedsApproval
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = strings.couldNotUpdateLaunchAtLoginTitle
            alert.informativeText = errorMessage
            if needsApproval {
                alert.addButton(withTitle: strings.openSystemSettings)
            }
            alert.addButton(withTitle: strings.ok)
            NSApp.activate(ignoringOtherApps: true)
            let response = alert.runModal()
            if needsApproval, response == .alertFirstButtonReturn {
                settingsStore.openLaunchAtLoginApprovalSettings()
            } else {
                settingsStore.dismissLaunchAtLoginError()
            }
        }
    }

    @discardableResult
    func copyAgentSkillPrompt(to pasteboard: NSPasteboard = .general) -> String {
        let prompt = AgentSkillSetup.installPrompt(isChinese: currentLanguage == .chinese)
        pasteboard.clearContents()
        pasteboard.setString(prompt, forType: .string)
        return prompt
    }

    @objc func copyAgentSkillPromptFromMenu() {
        copyAgentSkillPrompt(to: .general)
        guard settingsStoreOverrideForTesting == nil else { return }
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = strings.agentSkillPromptCopiedTitle
        alert.informativeText = strings.agentSkillPromptCopiedMessage
        alert.addButton(withTitle: strings.ok)
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc func installCLICommandFromMenu() {
        let title: String
        let message: String
        let style: NSAlert.Style
        do {
            let result = try CLIInstaller.install()
            style = .informational
            title = strings.cliInstalledTitle
            message = strings.cliInstallSuccessMessage(for: result)
        } catch {
            style = .warning
            title = strings.couldNotInstallCLITitle
            message = strings.cliInstallErrorMessage(for: error)
        }
        guard settingsStoreOverrideForTesting == nil else { return }
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: strings.ok)
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
