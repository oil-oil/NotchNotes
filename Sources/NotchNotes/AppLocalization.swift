import Foundation

public enum AppLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case chinese = "zh-Hans"
    case english = "en"

    public var id: String { rawValue }

    /// Always shown in the language's own native script so users can switch
    /// back regardless of which language is currently active.
    public var nativeDisplayName: String {
        switch self {
        case .chinese:
            return "简体中文"
        case .english:
            return "English"
        }
    }

    public var locale: Locale {
        Locale(identifier: rawValue)
    }

    public static func defaultLanguage(forPreferredLanguages preferredLanguages: [String]) -> AppLanguage {
        guard let first = preferredLanguages.first?.lowercased() else {
            return .english
        }
        return first.hasPrefix("zh") ? .chinese : .english
    }
}

struct AppStrings: Sendable {
    let language: AppLanguage

    private var isChinese: Bool {
        language == .chinese
    }

    // MARK: - Settings Menu & Trigger Modes

    var settings: String {
        isChinese ? "设置" : "Settings"
    }

    func openTriggerHeader(_ modeTitle: String) -> String {
        isChinese ? "打开方式 · \(modeTitle)" : "Open NotchNotes · \(modeTitle)"
    }

    func triggerModeTitle(_ mode: TriggerMode) -> String {
        switch mode {
        case .hover:
            return isChinese ? "悬停" : "Hover"
        case .click:
            return isChinese ? "点击" : "Click"
        case .menuBar:
            return isChinese ? "仅菜单栏" : "Menu Bar Only"
        }
    }

    var displayMenuTitle: String {
        isChinese ? "显示器" : "Display"
    }

    func displayHeader(_ displayTitle: String) -> String {
        isChinese ? "显示器 · \(displayTitle)" : "Display · \(displayTitle)"
    }

    var automaticDisplay: String {
        isChinese ? "自动（跟随鼠标）" : "Automatic (Follow Pointer)"
    }

    var builtInDisplay: String {
        isChinese ? "内建显示器" : "Built-in Display"
    }

    var disconnectedDisplay: String {
        isChinese ? "已断开的显示器" : "Disconnected Display"
    }

    // MARK: - Window Size

    var windowSizeMenuTitle: String {
        isChinese ? "窗口大小" : "Window Size"
    }

    func windowSizeHeader(_ summary: String) -> String {
        isChinese ? "窗口大小 · \(summary)" : "Window Size · \(summary)"
    }

    func drawerSizePresetTitle(_ preset: DrawerSizePreset) -> String {
        switch preset {
        case .small:
            return isChinese ? "小" : "Small"
        case .medium:
            return isChinese ? "中" : "Medium"
        case .large:
            return isChinese ? "大" : "Large"
        case .custom:
            return isChinese ? "自定义" : "Custom"
        }
    }

    func drawerSizeSummary(_ preference: DrawerSizePreference) -> String {
        switch preference.preset {
        case .small, .medium, .large:
            return drawerSizePresetTitle(preference.preset)
        case .custom:
            let w = Int(preference.customSize.width.rounded())
            let h = Int(preference.customSize.height.rounded())
            return isChinese ? "自定义 (\(w)×\(h))" : "Custom (\(w)×\(h))"
        }
    }

    func drawerSizePresetMenuItem(_ preset: DrawerSizePreset) -> String {
        let title = drawerSizePresetTitle(preset)
        guard let size = preset.referenceSize else {
            return customWindowSizeMenuItem
        }
        return "\(title) (\(Int(size.width)) × \(Int(size.height)))"
    }

    var customWindowSizeMenuItem: String {
        isChinese ? "自定义大小…" : "Custom Size…"
    }

    func customWindowSizeActiveMenuItem(width: CGFloat, height: CGFloat) -> String {
        let w = Int(width.rounded())
        let h = Int(height.rounded())
        return isChinese ? "自定义 (\(w) × \(h))…" : "Custom (\(w) × \(h))…"
    }

    var customWindowSizeTitle: String {
        isChinese ? "自定义窗口大小" : "Custom Window Size"
    }

    var customWindowSizeMessage: String {
        let minW = Int(DrawerSizeBounds.minWidth)
        let maxW = Int(DrawerSizeBounds.maxWidth)
        let minH = Int(DrawerSizeBounds.minHeight)
        let maxH = Int(DrawerSizeBounds.maxHeight)
        return isChinese
            ? "输入窗口宽度（\(minW)–\(maxW) pt）与高度（\(minH)–\(maxH) pt）。超出当前屏幕范围的尺寸会自动适配。"
            : "Enter window width (\(minW)–\(maxW) pt) and height (\(minH)–\(maxH) pt). Sizes larger than the active screen are clamped automatically."
    }

    var widthLabel: String {
        isChinese ? "宽度" : "Width"
    }

    var heightLabel: String {
        isChinese ? "高度" : "Height"
    }

    var apply: String {
        isChinese ? "应用" : "Apply"
    }

    var cancel: String {
        isChinese ? "取消" : "Cancel"
    }

    var invalidWindowSizeTitle: String {
        isChinese ? "无效的窗口尺寸" : "Invalid Window Size"
    }

    var invalidWindowSizeMessage: String {
        let minW = Int(DrawerSizeBounds.minWidth)
        let maxW = Int(DrawerSizeBounds.maxWidth)
        let minH = Int(DrawerSizeBounds.minHeight)
        let maxH = Int(DrawerSizeBounds.maxHeight)
        return isChinese
            ? "请输入有效的正整数，宽度范围 \(minW)–\(maxW) pt，高度范围 \(minH)–\(maxH) pt。"
            : "Please enter valid positive numbers (width \(minW)–\(maxW) pt, height \(minH)–\(maxH) pt)."
    }

    // MARK: - Document Storage Location

    var storageLocationMenuTitle: String {
        isChinese ? "文档保存位置" : "Storage Location"
    }

    func storageLocationPathHeader(_ displayPath: String) -> String {
        isChinese ? "当前位置：\(displayPath)" : "Current: \(displayPath)"
    }

    var revealStorageInFinder: String {
        isChinese ? "在访达中显示" : "Show in Finder"
    }

    var changeStorageLocation: String {
        isChinese ? "更改保存位置…" : "Change Location…"
    }

    var resetStorageLocation: String {
        isChinese ? "恢复默认位置" : "Reset to Default"
    }

    var chooseStorageFolderPrompt: String {
        isChinese ? "选择" : "Choose"
    }

    var chooseStorageFolderMessage: String {
        isChinese
            ? "选择用于保存 NotchNotes 笔记文件的文件夹。"
            : "Choose a folder to store your NotchNotes notes."
    }

    var storageLocationSwitchedTitle: String {
        isChinese ? "已切换文档保存位置" : "Storage Location Updated"
    }

    func storageLocationLoadedExistingMessage(
        directoryPath: String,
        noteCount: Int,
        previousDirectoryPath: String?
    ) -> String {
        if isChinese {
            if let previousDirectoryPath, !previousDirectoryPath.isEmpty {
                return "已加载 \(directoryPath) 中现有的 \(noteCount) 篇笔记，未覆盖目标目录内容。原有笔记仍完整保留在 \(previousDirectoryPath)。"
            }
            return "已加载 \(directoryPath) 中现有的 \(noteCount) 篇笔记。"
        }
        let noteNoun = noteCount == 1 ? "note" : "notes"
        if let previousDirectoryPath, !previousDirectoryPath.isEmpty {
            return "Loaded \(noteCount) existing \(noteNoun) from \(directoryPath) without overwriting them. Your previous notes remain saved at \(previousDirectoryPath)."
        }
        return "Loaded \(noteCount) existing \(noteNoun) from \(directoryPath)."
    }

    var storageLocationSwitchFailedTitle: String {
        isChinese ? "无法更改文档保存位置" : "Couldn’t Change Storage Location"
    }

    func storageDirectoryErrorMessage(_ error: StorageDirectoryError) -> String {
        switch error {
        case let .notADirectory(path):
            return isChinese
                ? "所选路径不是文件夹：\(path)"
                : "Selected path is not a folder: \(path)"
        case let .cannotCreateDirectory(path, reason):
            return isChinese
                ? "无法创建文件夹 \(path)：\(reason)"
                : "Could not create folder \(path): \(reason)"
        case let .notWritable(path):
            return isChinese
                ? "没有该文件夹的写入权限：\(path)"
                : "Folder is not writable: \(path)"
        case let .corruptedArchive(path):
            return isChinese
                ? "目标位置已存在的笔记文件无法读取（\(path)），为避免数据丢失已取消切换。"
                : "Existing notes file at \(path) could not be read and was left untouched."
        case .defaultDirectoryUnavailable:
            return isChinese
                ? "无法定位默认的 NotchNotes 文档保存位置。"
                : "Could not resolve the default NotchNotes storage folder."
        case let .migrationFailed(reason):
            return isChinese
                ? "无法将笔记保存到目标文件夹：\(reason)"
                : "Could not save notes to the selected folder: \(reason)"
        }
    }

    var languageHeader: String {
        isChinese ? "语言 · \(language.nativeDisplayName)" : "Language · \(language.nativeDisplayName)"
    }

    var languageMenuTitle: String {
        isChinese ? "语言" : "Language"
    }

    var permissionSetup: String { isChinese ? "权限设置" : "Permission Setup" }
    var permissionSetupIntro: String {
        isChinese ? "选择要启用的功能。若 macOS 需要批准，可在“登录项与扩展”中一起确认。" :
            "Choose the features to enable. If macOS requests approval, review them together in Login Items & Extensions."
    }
    var backgroundHelper: String { isChinese ? "防休眠后台服务" : "Keep-awake background service" }
    var backgroundHelperHelp: String {
        isChinese ? "提前登记辅助程序。之后点击咖啡杯才会开启防休眠。" :
            "Register the helper now. Keep-awake starts when you click the coffee cup."
    }
    var setupReady: String { isChinese ? "已启用" : "Enabled" }
    var setupPending: String { isChinese ? "等待系统批准" : "Needs approval" }
    var setupApply: String { isChinese ? "应用所选设置" : "Apply Selections" }
    var setupLater: String { isChinese ? "稍后" : "Later" }
    var setupResults: String { isChinese ? "本次设置结果" : "Results for Your Selection" }
    var setupRetry: String { isChinese ? "重试" : "Try Again" }
    var setupDone: String { isChinese ? "完成" : "Done" }
    var setupUnconfirmed: String {
        isChinese ? "macOS 尚未确认启用，可重试。" : "macOS hasn’t confirmed this is enabled. You can try again."
    }
    var setupInApplications: String {
        isChinese ? "请把 NotchNotes 移到“应用程序”文件夹后重新打开，再设置后台服务。" :
            "Move NotchNotes to Applications and reopen it to set up the background service."
    }

    var launchAtLogin: String {
        isChinese ? "开机自启" : "Launch at Login"
    }

    var installCLICommand: String {
        isChinese ? "安装 CLI 命令…" : "Install CLI Command…"
    }

    var copyAgentSkillPrompt: String {
        isChinese ? "复制 Agent Skill 安装提示词" : "Copy Agent Skill Prompt"
    }

    var quitNotchNotes: String {
        isChinese ? "退出 NotchNotes" : "Quit NotchNotes"
    }

    // MARK: - Alerts & System Actions

    var openSystemSettings: String {
        isChinese ? "打开系统设置" : "Open System Settings"
    }

    var ok: String {
        isChinese ? "好" : "OK"
    }

    var couldNotUpdateLaunchAtLoginTitle: String {
        isChinese ? "无法更新开机自启设置" : "Couldn’t Update Launch at Login"
    }

    var cliInstalledTitle: String {
        isChinese ? "CLI 命令已安装" : "CLI Command Installed"
    }

    var couldNotInstallCLITitle: String {
        isChinese ? "无法安装 CLI 命令" : "Couldn’t Install CLI Command"
    }

    var agentSkillPromptCopiedTitle: String {
        isChinese ? "已复制 Agent 安装提示词" : "Agent Skill Prompt Copied"
    }

    var agentSkillPromptCopiedMessage: String {
        isChinese
            ? "安装提示词已复制到剪贴板。直接粘贴发给你的 AI Agent（如 Claude Code、Codex、Cursor 等），即可自动完成 CLI 与 NotchNotes Skill 配置。"
            : "The setup prompt has been copied to your clipboard. Paste and send it to your AI agent (Claude Code, Codex, Cursor, etc.) to install and configure the NotchNotes CLI and Skill automatically."
    }

    func cliInstallSuccessMessage(for result: CLIInstallResult) -> String {
        guard isChinese else {
            return result.message
        }
        if result.isInPATH || !result.usedLocalBinFallback {
            return "已将 '\(CLIInstaller.binaryName)' 安装到 \(result.destinationURL.path)。可在终端运行 'notch-notes --help' 验证。"
        }
        return """
        已将 '\(CLIInstaller.binaryName)' 安装到 \(result.destinationURL.path)。

        将 ~/.local/bin 加入 PATH 后即可在任意位置运行 'notch-notes'：
        export PATH="$HOME/.local/bin:$PATH"
        """
    }

    func cliInstallErrorMessage(for error: Error) -> String {
        if isChinese, let installerError = error as? CLIInstallerError {
            switch installerError {
            case let .bundledBinaryNotFound(path):
                return "未找到内置的 notch-notes 可执行文件：\(path)"
            case let .existingFileIsNotSymlink(path):
                return "\(path) 已存在非软链文件，请先移除或重命名该文件。"
            case let .symlinkCreationFailed(reason):
                return "创建 notch-notes 软链失败：\(reason)"
            }
        }
        return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    // MARK: - Keep Awake & Error Copy

    var couldNotKeepMacAwakeTitle: String {
        isChinese ? "无法开启防休眠" : "Couldn’t Keep Mac Awake"
    }

    var changingKeepAwake: String {
        isChinese ? "正在切换防休眠模式…" : "Changing keep-awake mode…"
    }

    var stopKeepingAwake: String {
        isChinese ? "停止防休眠" : "Stop keeping Mac awake"
    }

    var keepMacAwake: String {
        isChinese ? "保持 Mac 唤醒（支持合盖不休眠）" : "Keep Mac awake, even with the lid closed"
    }

    var accessibilityOn: String {
        isChinese ? "开启" : "On"
    }

    var accessibilityOff: String {
        isChinese ? "关闭" : "Off"
    }

    var accessibilityExternalOn: String {
        isChinese ? "开启，由其他应用管理" : "On, managed by another app"
    }

    var externalKeepAwakeHelp: String {
        isChinese
            ? "其他应用正在阻止 Mac 休眠。关闭此开关不会改变该应用的设置。"
            : "Another app is keeping Mac awake. Turning this off leaves that app’s setting unchanged."
    }

    func launchAtLoginErrorMessage(_ error: LaunchAtLoginError) -> String {
        switch error {
        case .approvalRequired:
            return isChinese
                ? "请在“系统设置 → 通用 → 登录项与扩展”中允许 NotchNotes，以开启开机自启。"
                : "Allow NotchNotes in System Settings → General → Login Items & Extensions to enable Launch at Login."
        case .notPackaged:
            return isChinese
                ? "请将 NotchNotes 放入“应用程序”文件夹后运行，以启用开机自启。"
                : "Run NotchNotes from the Applications folder to enable Launch at Login."
        case .registrationFailed(let message):
            if message.isEmpty {
                return isChinese ? "无法开启开机自启。" : "Couldn’t enable Launch at Login."
            }
            return isChinese
                ? "无法开启开机自启。\(message)"
                : "Couldn’t enable Launch at Login. \(message)"
        case .unregistrationFailed(let message):
            if message.isEmpty {
                return isChinese ? "无法关闭开机自启。" : "Couldn’t disable Launch at Login."
            }
            return isChinese
                ? "无法关闭开机自启。\(message)"
                : "Couldn’t disable Launch at Login. \(message)"
        }
    }

    func sleepGuardErrorMessage(_ error: SystemSleepGuardError) -> String? {
        switch error {
        case .approvalRequired:
            return isChinese
                ? "若要合盖保持唤醒，请在“系统设置 → 通用 → 登录项与扩展”中允许 NotchNotes，然后再次点击咖啡杯图标。"
                : "To keep your Mac awake with the lid closed, allow NotchNotes in System Settings → General → Login Items & Extensions. Then click the coffee cup again."
        case .helperUnreachable:
            return isChinese
                ? "防休眠后台服务未响应，请稍后再点一次咖啡杯。"
                : "The keep-awake service did not respond. Try the coffee cup again in a moment."
        case .notPackaged:
            return isChinese
                ? "请从“应用程序”文件夹运行 NotchNotes 以使用合盖防休眠功能（应用包内含所需的后台辅助程序）。"
                : "Run NotchNotes from the Applications folder to use closed-lid keep-awake mode. The packaged app includes the required background helper."
        case .helperLaunchFailed(let message):
            return message
        case .stateVerificationFailed:
            return isChinese
                ? "macOS 未能启用合盖防休眠模式，请重试。"
                : "macOS didn’t enable closed-lid keep-awake mode. Please try again."
        }
    }

    var backgroundPermissionOffTitle: String { isChinese ? "后台运行权限已关闭" : "Background Permission Turned Off" }
    var backgroundPermissionRestoredTitle: String { isChinese ? "后台运行权限已恢复" : "Background Permission Restored" }
    var keepAwakeEndedTitle: String { isChinese ? "防休眠已中断" : "Keep-Awake Session Interrupted" }
    var sleepRecoveryFailedTitle: String { isChinese ? "暂时无法恢复正常休眠" : "Couldn’t Restore Normal Sleep" }

    var reviewRestoredPermissionTitle: String { isChinese ? "后台权限已恢复，是否退出便签？" : "Background permission is back. Quit NotchNotes?" }
    var reviewRestoredPermissionMessage: String {
        isChinese ? "macOS 请求退出。选择“继续使用”可保留便签，之后可重新开启咖啡杯。15 秒内未选择将保存并退出。" :
            "macOS requested that NotchNotes quit. Choose Continue Using Notes to stay and start the coffee cup again if needed. Notes will be saved and the app will quit in 15 seconds unless you choose."
    }
    var continueUsingNotes: String { isChinese ? "继续使用" : "Continue Using Notes" }

    var saveAndQuit: String { isChinese ? "保存并退出" : "Save and Quit" }

    func revokedCupRequiresRelaunch(needsApproval: Bool) -> String {
        if needsApproval {
            return isChinese ? "后台运行权限已关闭，咖啡杯已停止。macOS 可能随后退出便签。请保存并退出；恢复后台权限后，重新打开便签即可使用咖啡杯。" :
                "Background permission was turned off and the coffee cup stopped. macOS may close NotchNotes shortly. Save and quit, then reopen NotchNotes after restoring permission to use the cup again."
        }
        return isChinese ? "后台权限已恢复。macOS 仍可能请求退出；若出现确认窗口，可选择“继续使用”。也可现在保存并退出，重新打开后再启用咖啡杯。" :
            "Background permission is back. macOS may still request that NotchNotes quit. Choose Continue Using Notes if prompted, or save and quit now and reopen to use the coffee cup."
    }

    var backgroundPermissionRevoked: String {
        isChinese ? "后台运行权限已关闭，咖啡杯已停止。便签仍可使用。若要恢复防休眠，请在“登录项与扩展”中允许 NotchNotes，然后再点咖啡杯。" :
            "Background permission was turned off and the coffee cup stopped. You can still use your notes. To resume keep-awake, allow NotchNotes in Login Items & Extensions, then click the cup."
    }

    var interruptedCupPermissionRestored: String {
        isChinese ? "上次防休眠因后台权限关闭而中断。权限现已恢复，需要防休眠时可再次点击咖啡杯。" :
            "Your previous keep-awake session ended when background permission was turned off. Permission is available again. Click the cup to start another session."
    }

    var keepAwakeDisconnectedMessage: String {
        isChinese
            ? "防休眠后台服务已断开，本次防休眠已结束并正在恢复系统正常休眠。"
            : "The keep-awake helper disconnected. The session has ended and normal sleep is being restored."
    }

    var sleepRecoveryNeedsApprovalMessage: String {
        isChinese
            ? "请在“系统设置 → 通用 → 登录项与扩展”中允许 NotchNotes，以便后台服务恢复系统正常休眠。"
            : "Allow NotchNotes in System Settings → General → Login Items & Extensions so its helper can restore normal sleep."
    }

    var sleepRecoveryRetryingMessage: String {
        isChinese
            ? "暂时无法恢复正常休眠，后台服务将继续重试。"
            : "Normal sleep couldn’t be restored yet. The background helper will keep trying."
    }

    // MARK: - Tabs, Editor & Markdown Toolbar

    var untitledNote: String {
        isChinese ? "未命名" : "Untitled"
    }

    var newNote: String {
        isChinese ? "新建笔记" : "New note"
    }

    var deleteNote: String {
        isChinese ? "删除笔记" : "Delete note"
    }

    var deleteThisNote: String {
        isChinese ? "删除此笔记" : "Delete This Note"
    }

    var restoreDeletedNote: String {
        isChinese ? "恢复已删除的笔记" : "Restore Deleted Note"
    }

    func currentNoteAccessibility(_ title: String) -> String {
        isChinese ? "当前笔记：\(title)" : "Current note: \(title)"
    }

    func openNoteAccessibility(_ title: String) -> String {
        isChinese ? "打开笔记：\(title)" : "Open note: \(title)"
    }

    func deleteNoteAccessibility(_ title: String) -> String {
        isChinese ? "删除 \(title)" : "Delete \(title)"
    }

    var startTypingPlaceholder: String {
        isChinese ? "开始输入…" : "Start typing…"
    }

    func markdownCommandTitle(_ command: MarkdownCommand) -> String {
        switch command {
        case .bold:
            return isChinese ? "加粗" : "Bold"
        case .italic:
            return isChinese ? "斜体" : "Italic"
        case .strikethrough:
            return isChinese ? "删除线" : "Strikethrough"
        case .inlineCode:
            return isChinese ? "行内代码" : "Inline Code"
        case .link:
            return isChinese ? "链接" : "Link"
        case .quote:
            return isChinese ? "引用" : "Quote"
        case .unorderedList:
            return isChinese ? "无序列表" : "Bulleted List"
        case .orderedList:
            return isChinese ? "有序列表" : "Numbered List"
        case .todoList:
            return isChinese ? "待办清单" : "Todo List"
        }
    }

    func markdownCommandHelp(_ command: MarkdownCommand) -> String {
        switch command {
        case .bold:
            return isChinese ? "加粗" : "Bold"
        case .italic:
            return isChinese ? "斜体" : "Italic"
        case .strikethrough:
            return isChinese ? "删除线" : "Strikethrough"
        case .inlineCode:
            return isChinese ? "行内代码" : "Inline code"
        case .link:
            return isChinese ? "链接" : "Link"
        case .quote:
            return isChinese ? "引用" : "Quote"
        case .unorderedList:
            return isChinese ? "无序列表" : "Bulleted list"
        case .orderedList:
            return isChinese ? "有序列表" : "Numbered list"
        case .todoList:
            return isChinese ? "待办清单" : "Todo list"
        }
    }

    // MARK: - Slash Command Menu

    func slashItemTitle(_ item: SlashCommandItem) -> String {
        isChinese ? item.subtitle : item.title
    }

    func slashItemHelp(_ item: SlashCommandItem) -> String {
        isChinese ? "\(item.subtitle) · \(item.title)" : "\(item.title) · \(item.subtitle)"
    }

    // MARK: - Temporary File Shelf

    var removeAllShelfItems: String {
        isChinese ? "清空暂存区" : "Remove All Shelf Items"
    }

    var releaseToAdd: String {
        isChinese ? "松开以添加" : "Release to add"
    }

    var removeFromShelfKeepDisk: String {
        isChinese ? "从暂存区移除（磁盘原文件保留）" : "Remove from shelf (file stays on disk)"
    }

    var folderKind: String {
        isChinese ? "文件夹" : "Folder"
    }

    var fileKind: String {
        isChinese ? "文件" : "File"
    }

    func shelfItemPreviewHelp(name: String, kind: String) -> String {
        isChinese
            ? "\(name) · \(kind) · 按空格键预览"
            : "\(name) · \(kind) · Press Space to preview"
    }

    func shelfItemUnavailableHelp(_ name: String) -> String {
        isChinese ? "\(name) 不可用" : "\(name) is unavailable"
    }

    var openItem: String {
        isChinese ? "打开" : "Open"
    }

    var showInFinder: String {
        isChinese ? "在访达中显示" : "Show in Finder"
    }

    var removeFromShelf: String {
        isChinese ? "从暂存区移除" : "Remove from Shelf"
    }

    // MARK: - App & Menu Bar Menus

    var openNotchNotes: String {
        isChinese ? "打开 NotchNotes" : "Open NotchNotes"
    }

    var newNoteMenu: String {
        isChinese ? "新建笔记" : "New Note"
    }

    var showNotes: String {
        isChinese ? "显示笔记" : "Show Notes"
    }

    var hideNotes: String {
        isChinese ? "隐藏笔记" : "Hide Notes"
    }

    var editMenu: String {
        isChinese ? "编辑" : "Edit"
    }

    var undo: String {
        isChinese ? "撤销" : "Undo"
    }

    var redo: String {
        isChinese ? "重做" : "Redo"
    }

    var cut: String {
        isChinese ? "剪切" : "Cut"
    }

    var copy: String {
        isChinese ? "拷贝" : "Copy"
    }

    var paste: String {
        isChinese ? "粘贴" : "Paste"
    }

    var selectAll: String {
        isChinese ? "全选" : "Select All"
    }

    var headingMenu: String {
        isChinese ? "标题" : "Heading"
    }

    func headingLevel(_ level: Int) -> String {
        isChinese ? "标题 \(level)" : "Heading \(level)"
    }

    var findMenu: String {
        isChinese ? "查找" : "Find"
    }

    var findEllipsis: String {
        isChinese ? "查找…" : "Find…"
    }

    var findNext: String {
        isChinese ? "查找下一个" : "Find Next"
    }

    var findPrevious: String {
        isChinese ? "查找上一个" : "Find Previous"
    }
}
