import AppKit
import Foundation
import NotchNotesCore

@MainActor
enum SettingsDialogCoordinator {
    private static let modalWindowLevel = NSWindow.Level(
        rawValue: NSWindow.Level.statusBar.rawValue + 1
    )

    static func revealStorageLocation(in store: NoteStore) {
        store.flush(waitForDisk: true)
        let fileManager = FileManager.default
        if let archiveURL = store.archiveURL,
           fileManager.fileExists(atPath: archiveURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([archiveURL])
            return
        }
        if let directoryURL = store.storageDirectoryURL {
            if !fileManager.fileExists(atPath: directoryURL.path) {
                try? fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            }
            NSWorkspace.shared.open(directoryURL)
        }
    }

    static func chooseStorageLocation(
        store: NoteStore,
        settingsStore: AppSettingsStore,
        workspaceState: NotebookWorkspaceState? = nil
    ) {
        withModalPresentation(workspaceState: workspaceState) {
            let strings = settingsStore.strings
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            panel.directoryURL = store.storageDirectoryURL
            panel.prompt = strings.chooseStorageFolderPrompt
            panel.message = strings.chooseStorageFolderMessage
            panel.level = modalWindowLevel

            NSApp.activate(ignoringOtherApps: true)
            guard panel.runModal() == .OK, let selectedURL = panel.url else {
                return
            }

            applyStorageSwitch(
                action: { try store.switchStorageDirectory(to: selectedURL, persistAsCustom: true) },
                strings: strings
            )
        }
    }

    static func resetStorageLocation(
        store: NoteStore,
        settingsStore: AppSettingsStore,
        workspaceState: NotebookWorkspaceState? = nil
    ) {
        withModalPresentation(workspaceState: workspaceState) {
            let strings = settingsStore.strings
            applyStorageSwitch(
                action: { try store.resetStorageDirectoryToDefault() },
                strings: strings
            )
        }
    }

    static func promptCustomWindowSize(
        settingsStore: AppSettingsStore,
        currentExpandedSize: NSSize? = nil,
        workspaceState: NotebookWorkspaceState? = nil
    ) {
        withModalPresentation(workspaceState: workspaceState) {
            let strings = settingsStore.strings
            let initialWidth: CGFloat
            let initialHeight: CGFloat
            if settingsStore.drawerSizePreset == .custom {
                initialWidth = settingsStore.customDrawerWidth
                initialHeight = settingsStore.customDrawerHeight
            } else {
                initialWidth = currentExpandedSize?.width ?? settingsStore.customDrawerWidth
                initialHeight = currentExpandedSize?.height ?? settingsStore.customDrawerHeight
            }

            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = strings.customWindowSizeTitle
            alert.informativeText = strings.customWindowSizeMessage
            alert.addButton(withTitle: strings.apply)
            alert.addButton(withTitle: strings.cancel)

            let widthField = NSTextField(string: "\(Int(initialWidth.rounded()))")
            widthField.placeholderString = "\(Int(DrawerSizeBounds.minWidth))–\(Int(DrawerSizeBounds.maxWidth))"
            widthField.alignment = .right

            let heightField = NSTextField(string: "\(Int(initialHeight.rounded()))")
            heightField.placeholderString = "\(Int(DrawerSizeBounds.minHeight))–\(Int(DrawerSizeBounds.maxHeight))"
            heightField.alignment = .right

            let accessoryView = makeSizeAccessoryView(
                widthLabel: strings.widthLabel,
                heightLabel: strings.heightLabel,
                widthField: widthField,
                heightField: heightField
            )
            alert.accessoryView = accessoryView
            alert.window.level = modalWindowLevel
            alert.window.initialFirstResponder = widthField

            NSApp.activate(ignoringOtherApps: true)
            let response = alert.runModal()
            guard response == .alertFirstButtonReturn else { return }

            guard let parsedSize = DrawerSizePreference.parseCustomSize(
                widthText: widthField.stringValue,
                heightText: heightField.stringValue
            ) else {
                presentElevatedAlert(
                    style: .warning,
                    title: strings.invalidWindowSizeTitle,
                    message: strings.invalidWindowSizeMessage,
                    okTitle: strings.ok
                )
                return
            }

            settingsStore.setCustomDrawerSize(width: parsedSize.width, height: parsedSize.height)
        }
    }

    private static func applyStorageSwitch(
        action: () throws -> StorageDirectorySwitchResult,
        strings: AppStrings
    ) {
        do {
            let result = try action()
            if case let .loadedExistingNotes(directoryURL, noteCount, previousDirectoryURL) = result {
                let targetPath = (directoryURL.path as NSString).abbreviatingWithTildeInPath
                let previousPath = previousDirectoryURL.map { ($0.path as NSString).abbreviatingWithTildeInPath }
                presentElevatedAlert(
                    style: .informational,
                    title: strings.storageLocationSwitchedTitle,
                    message: strings.storageLocationLoadedExistingMessage(
                        directoryPath: targetPath,
                        noteCount: noteCount,
                        previousDirectoryPath: previousPath
                    ),
                    okTitle: strings.ok
                )
            }
        } catch let storageError as StorageDirectoryError {
            presentElevatedAlert(
                style: .warning,
                title: strings.storageLocationSwitchFailedTitle,
                message: strings.storageDirectoryErrorMessage(storageError),
                okTitle: strings.ok
            )
        } catch {
            presentElevatedAlert(
                style: .warning,
                title: strings.storageLocationSwitchFailedTitle,
                message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription,
                okTitle: strings.ok
            )
        }
    }

    private static func presentElevatedAlert(
        style: NSAlert.Style,
        title: String,
        message: String,
        okTitle: String
    ) {
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: okTitle)
        alert.window.level = modalWindowLevel
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private static func withModalPresentation(
        workspaceState: NotebookWorkspaceState?,
        body: () -> Void
    ) {
        workspaceState?.isPresentingModalPanel = true
        defer { workspaceState?.isPresentingModalPanel = false }
        body()
    }

    private static func makeSizeAccessoryView(
        widthLabel: String,
        heightLabel: String,
        widthField: NSTextField,
        heightField: NSTextField
    ) -> NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 64))

        let wLabel = NSTextField(labelWithString: "\(widthLabel):")
        wLabel.alignment = .right
        wLabel.frame = NSRect(x: 0, y: 36, width: 68, height: 22)

        widthField.frame = NSRect(x: 76, y: 36, width: 112, height: 22)

        let wUnit = NSTextField(labelWithString: "pt")
        wUnit.textColor = .secondaryLabelColor
        wUnit.frame = NSRect(x: 194, y: 36, width: 30, height: 22)

        let hLabel = NSTextField(labelWithString: "\(heightLabel):")
        hLabel.alignment = .right
        hLabel.frame = NSRect(x: 0, y: 6, width: 68, height: 22)

        heightField.frame = NSRect(x: 76, y: 6, width: 112, height: 22)

        let hUnit = NSTextField(labelWithString: "pt")
        hUnit.textColor = .secondaryLabelColor
        hUnit.frame = NSRect(x: 194, y: 6, width: 30, height: 22)

        widthField.nextKeyView = heightField
        heightField.nextKeyView = widthField

        container.addSubview(wLabel)
        container.addSubview(widthField)
        container.addSubview(wUnit)
        container.addSubview(hLabel)
        container.addSubview(heightField)
        container.addSubview(hUnit)
        return container
    }
}
