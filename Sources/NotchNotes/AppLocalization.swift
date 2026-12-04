import Foundation

public enum AppLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case chinese = "zh-Hans"
    case english = "en"
    case korean = "ko"

    public var id: String { rawValue }

    /// Always shown in the language's own native script so users can switch
    /// back regardless of which language is currently active.
    public var nativeDisplayName: String {
        switch self {
        case .chinese:
            return "简体中文"
        case .english:
            return "English"
        case .korean:
            return "한국어"
        }
    }

    public var locale: Locale {
        Locale(identifier: rawValue)
    }

    public static func defaultLanguage(forPreferredLanguages preferredLanguages: [String]) -> AppLanguage {
        guard let first = preferredLanguages.first?.lowercased() else {
            return .english
        }
        if first.hasPrefix("zh") {
            return .chinese
        }
        if first == "ko" || first.hasPrefix("ko-") {
            return .korean
        }
        return .english
    }
}

struct AppStrings: Sendable {
    let language: AppLanguage

    /// Korean copy is optional so strings added before a Korean translation
    /// exists fall back to English instead of failing to compile.
    private func localized(zh: String, en: String, ko: String? = nil) -> String {
        switch language {
        case .chinese:
            return zh
        case .english:
            return en
        case .korean:
            return ko ?? en
        }
    }

    // MARK: - Settings Menu & Trigger Modes

    var settings: String {
        localized(zh: "设置", en: "Settings", ko: "설정")
    }

    func openTriggerHeader(_ modeTitle: String) -> String {
        localized(
            zh: "打开方式 · \(modeTitle)",
            en: "Open NotchNotes · \(modeTitle)",
            ko: "NotchNotes 열기 · \(modeTitle)"
        )
    }

    func triggerModeTitle(_ mode: TriggerMode) -> String {
        switch mode {
        case .hover:
            return localized(zh: "悬停", en: "Hover", ko: "마우스 올리기")
        case .click:
            return localized(zh: "点击", en: "Click", ko: "클릭")
        case .menuBar:
            return localized(zh: "仅菜单栏", en: "Menu Bar Only", ko: "메뉴 막대에서만")
        }
    }

    var displayMenuTitle: String {
        localized(zh: "显示器", en: "Display", ko: "디스플레이")
    }

    func displayHeader(_ displayTitle: String) -> String {
        localized(zh: "显示器 · \(displayTitle)", en: "Display · \(displayTitle)", ko: "디스플레이 · \(displayTitle)")
    }

    var automaticDisplay: String {
        localized(zh: "自动（跟随鼠标）", en: "Automatic (Follow Pointer)", ko: "자동 (포인터 따라가기)")
    }

    var builtInDisplay: String {
        localized(zh: "内建显示器", en: "Built-in Display", ko: "내장 디스플레이")
    }

    var disconnectedDisplay: String {
        localized(zh: "已断开的显示器", en: "Disconnected Display", ko: "연결 해제된 디스플레이")
    }

    // MARK: - Window Size

    var windowSizeMenuTitle: String {
        localized(zh: "窗口大小", en: "Window Size", ko: "창 크기")
    }

    func windowSizeHeader(_ summary: String) -> String {
        localized(zh: "窗口大小 · \(summary)", en: "Window Size · \(summary)", ko: "창 크기 · \(summary)")
    }

    func drawerSizePresetTitle(_ preset: DrawerSizePreset) -> String {
        switch preset {
        case .small:
            return localized(zh: "小", en: "Small", ko: "작게")
        case .medium:
            return localized(zh: "中", en: "Medium", ko: "보통")
        case .large:
            return localized(zh: "大", en: "Large", ko: "크게")
        case .custom:
            return localized(zh: "自定义", en: "Custom", ko: "사용자 지정")
        }
    }

    func drawerSizeSummary(_ preference: DrawerSizePreference) -> String {
        switch preference.preset {
        case .small, .medium, .large:
            return drawerSizePresetTitle(preference.preset)
        case .custom:
            let w = Int(preference.customSize.width.rounded())
            let h = Int(preference.customSize.height.rounded())
            return localized(zh: "自定义 (\(w)×\(h))", en: "Custom (\(w)×\(h))", ko: "사용자 지정 (\(w)×\(h))")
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
        localized(zh: "自定义大小…", en: "Custom Size…", ko: "사용자 지정 크기…")
    }

    func customWindowSizeActiveMenuItem(width: CGFloat, height: CGFloat) -> String {
        let w = Int(width.rounded())
        let h = Int(height.rounded())
        return localized(zh: "自定义 (\(w) × \(h))…", en: "Custom (\(w) × \(h))…", ko: "사용자 지정 (\(w) × \(h))…")
    }

    var customWindowSizeTitle: String {
        localized(zh: "自定义窗口大小", en: "Custom Window Size", ko: "사용자 지정 창 크기")
    }

    var customWindowSizeMessage: String {
        let minW = Int(DrawerSizeBounds.minWidth)
        let maxW = Int(DrawerSizeBounds.maxWidth)
        let minH = Int(DrawerSizeBounds.minHeight)
        let maxH = Int(DrawerSizeBounds.maxHeight)
        return localized(
            zh: "输入窗口宽度（\(minW)–\(maxW) pt）与高度（\(minH)–\(maxH) pt）。超出当前屏幕范围的尺寸会自动适配。",
            en: "Enter window width (\(minW)–\(maxW) pt) and height (\(minH)–\(maxH) pt). Sizes larger than the active screen are clamped automatically.",
            ko: "창 너비(\(minW)–\(maxW) pt)와 높이(\(minH)–\(maxH) pt)를 입력하세요. 현재 화면보다 큰 크기는 화면에 맞게 자동으로 조정됩니다."
        )
    }

    var widthLabel: String {
        localized(zh: "宽度", en: "Width", ko: "너비")
    }

    var heightLabel: String {
        localized(zh: "高度", en: "Height", ko: "높이")
    }

    var apply: String {
        localized(zh: "应用", en: "Apply", ko: "적용")
    }

    var cancel: String {
        localized(zh: "取消", en: "Cancel", ko: "취소")
    }

    var invalidWindowSizeTitle: String {
        localized(zh: "无效的窗口尺寸", en: "Invalid Window Size", ko: "잘못된 창 크기")
    }

    var invalidWindowSizeMessage: String {
        let minW = Int(DrawerSizeBounds.minWidth)
        let maxW = Int(DrawerSizeBounds.maxWidth)
        let minH = Int(DrawerSizeBounds.minHeight)
        let maxH = Int(DrawerSizeBounds.maxHeight)
        return localized(
            zh: "请输入有效的正整数，宽度范围 \(minW)–\(maxW) pt，高度范围 \(minH)–\(maxH) pt。",
            en: "Please enter valid positive numbers (width \(minW)–\(maxW) pt, height \(minH)–\(maxH) pt).",
            ko: "올바른 양수를 입력하세요 (너비 \(minW)–\(maxW) pt, 높이 \(minH)–\(maxH) pt)."
        )
    }

    // MARK: - Document Storage Location

    var storageLocationMenuTitle: String {
        localized(zh: "文档保存位置", en: "Storage Location", ko: "저장 위치")
    }

    func storageLocationPathHeader(_ displayPath: String) -> String {
        localized(zh: "当前位置：\(displayPath)", en: "Current: \(displayPath)", ko: "현재 위치: \(displayPath)")
    }

    var revealStorageInFinder: String {
        localized(zh: "在访达中显示", en: "Show in Finder", ko: "Finder에서 보기")
    }

    var changeStorageLocation: String {
        localized(zh: "更改保存位置…", en: "Change Location…", ko: "위치 변경…")
    }

    var resetStorageLocation: String {
        localized(zh: "恢复默认位置", en: "Reset to Default", ko: "기본 위치로 재설정")
    }

    var chooseStorageFolderPrompt: String {
        localized(zh: "选择", en: "Choose", ko: "선택")
    }

    var chooseStorageFolderMessage: String {
        localized(
            zh: "选择用于保存 NotchNotes 笔记文件的文件夹。",
            en: "Choose a folder to store your NotchNotes notes.",
            ko: "NotchNotes 노트를 저장할 폴더를 선택하세요."
        )
    }

    var storageLocationSwitchedTitle: String {
        localized(zh: "已切换文档保存位置", en: "Storage Location Updated", ko: "저장 위치를 변경했습니다")
    }

    func storageLocationLoadedExistingMessage(
        directoryPath: String,
        noteCount: Int,
        previousDirectoryPath: String?
    ) -> String {
        let hasPreviousDirectory = previousDirectoryPath.map { !$0.isEmpty } ?? false
        switch language {
        case .chinese:
            if hasPreviousDirectory, let previousDirectoryPath {
                return "已加载 \(directoryPath) 中现有的 \(noteCount) 篇笔记，未覆盖目标目录内容。原有笔记仍完整保留在 \(previousDirectoryPath)。"
            }
            return "已加载 \(directoryPath) 中现有的 \(noteCount) 篇笔记。"
        case .korean:
            if hasPreviousDirectory, let previousDirectoryPath {
                return "\(directoryPath)에 있는 기존 노트 \(noteCount)개를 덮어쓰지 않고 불러왔습니다. 이전 노트는 \(previousDirectoryPath)에 그대로 남아 있습니다."
            }
            return "\(directoryPath)에 있는 기존 노트 \(noteCount)개를 불러왔습니다."
        case .english:
            break
        }
        let noteNoun = noteCount == 1 ? "note" : "notes"
        if let previousDirectoryPath, !previousDirectoryPath.isEmpty {
            return "Loaded \(noteCount) existing \(noteNoun) from \(directoryPath) without overwriting them. Your previous notes remain saved at \(previousDirectoryPath)."
        }
        return "Loaded \(noteCount) existing \(noteNoun) from \(directoryPath)."
    }

    var storageLocationSwitchFailedTitle: String {
        localized(zh: "无法更改文档保存位置", en: "Couldn’t Change Storage Location", ko: "저장 위치를 변경할 수 없음")
    }

    func storageDirectoryErrorMessage(_ error: StorageDirectoryError) -> String {
        switch error {
        case let .notADirectory(path):
            return localized(
                zh: "所选路径不是文件夹：\(path)",
                en: "Selected path is not a folder: \(path)",
                ko: "선택한 경로가 폴더가 아닙니다: \(path)"
            )
        case let .cannotCreateDirectory(path, reason):
            return localized(
                zh: "无法创建文件夹 \(path)：\(reason)",
                en: "Could not create folder \(path): \(reason)",
                ko: "\(path) 폴더를 만들 수 없습니다: \(reason)"
            )
        case let .notWritable(path):
            return localized(
                zh: "没有该文件夹的写入权限：\(path)",
                en: "Folder is not writable: \(path)",
                ko: "폴더에 쓰기 권한이 없습니다: \(path)"
            )
        case let .corruptedArchive(path):
            return localized(
                zh: "目标位置已存在的笔记文件无法读取（\(path)），为避免数据丢失已取消切换。",
                en: "Existing notes file at \(path) could not be read and was left untouched.",
                ko: "\(path)에 있는 기존 노트 파일을 읽을 수 없어, 데이터 손실을 막기 위해 변경을 취소했습니다."
            )
        case .defaultDirectoryUnavailable:
            return localized(
                zh: "无法定位默认的 NotchNotes 文档保存位置。",
                en: "Could not resolve the default NotchNotes storage folder.",
                ko: "NotchNotes 기본 저장 폴더를 찾을 수 없습니다."
            )
        case let .migrationFailed(reason):
            return localized(
                zh: "无法将笔记保存到目标文件夹：\(reason)",
                en: "Could not save notes to the selected folder: \(reason)",
                ko: "선택한 폴더에 노트를 저장할 수 없습니다: \(reason)"
            )
        }
    }

    var languageHeader: String {
        localized(
            zh: "语言 · \(language.nativeDisplayName)",
            en: "Language · \(language.nativeDisplayName)",
            ko: "언어 · \(language.nativeDisplayName)"
        )
    }

    var languageMenuTitle: String {
        localized(zh: "语言", en: "Language", ko: "언어")
    }

    var permissionSetup: String { localized(zh: "权限设置", en: "Permission Setup", ko: "권한 설정") }
    var permissionSetupIntro: String {
        localized(
            zh: "选择要启用的功能。若 macOS 需要批准，可在“登录项与扩展”中一起确认。",
            en: "Choose the features to enable. If macOS requests approval, review them together in Login Items & Extensions.",
            ko: "사용할 기능을 선택하세요. macOS에서 승인을 요청하면 ‘로그인 항목 및 확장 프로그램’에서 함께 확인할 수 있습니다."
        )
    }
    var backgroundHelper: String { localized(zh: "防休眠后台服务", en: "Keep-awake background service", ko: "잠자기 방지 백그라운드 서비스") }
    var backgroundHelperHelp: String {
        localized(
            zh: "提前登记辅助程序。之后点击咖啡杯才会开启防休眠。",
            en: "Register the helper now. Keep-awake starts when you click the coffee cup.",
            ko: "보조 프로그램을 미리 등록합니다. 잠자기 방지는 커피잔을 클릭할 때 시작됩니다."
        )
    }
    var setupReady: String { localized(zh: "已启用", en: "Enabled", ko: "활성화됨") }
    var setupPending: String { localized(zh: "等待系统批准", en: "Needs approval", ko: "승인 필요") }
    var setupApply: String { localized(zh: "应用所选设置", en: "Apply Selections", ko: "선택 항목 적용") }
    var setupLater: String { localized(zh: "稍后", en: "Later", ko: "나중에") }
    var setupResults: String { localized(zh: "本次设置结果", en: "Results for Your Selection", ko: "설정 결과") }
    var setupRetry: String { localized(zh: "重试", en: "Try Again", ko: "다시 시도") }
    var setupDone: String { localized(zh: "完成", en: "Done", ko: "완료") }
    var setupUnconfirmed: String {
        localized(
            zh: "macOS 尚未确认启用，可重试。",
            en: "macOS hasn’t confirmed this is enabled. You can try again.",
            ko: "macOS에서 아직 활성화를 확인하지 않았습니다. 다시 시도할 수 있습니다."
        )
    }
    var setupInApplications: String {
        localized(
            zh: "请把 NotchNotes 移到“应用程序”文件夹后重新打开，再设置后台服务。",
            en: "Move NotchNotes to Applications and reopen it to set up the background service.",
            ko: "백그라운드 서비스를 설정하려면 NotchNotes를 ‘응용 프로그램’ 폴더로 옮긴 후 다시 여세요."
        )
    }

    var launchAtLogin: String {
        localized(zh: "开机自启", en: "Launch at Login", ko: "로그인 시 실행")
    }

    var installCLICommand: String {
        localized(zh: "安装 CLI 命令…", en: "Install CLI Command…", ko: "CLI 명령어 설치…")
    }

    var copyAgentSkillPrompt: String {
        localized(zh: "复制 Agent Skill 安装提示词", en: "Copy Agent Skill Prompt", ko: "Agent Skill 설치 프롬프트 복사")
    }

    var quitNotchNotes: String {
        localized(zh: "退出 NotchNotes", en: "Quit NotchNotes", ko: "NotchNotes 종료")
    }

    // MARK: - Alerts & System Actions

    var openSystemSettings: String {
        localized(zh: "打开系统设置", en: "Open System Settings", ko: "시스템 설정 열기")
    }

    var ok: String {
        localized(zh: "好", en: "OK", ko: "확인")
    }

    var couldNotUpdateLaunchAtLoginTitle: String {
        localized(zh: "无法更新开机自启设置", en: "Couldn’t Update Launch at Login", ko: "로그인 시 실행 설정을 변경할 수 없음")
    }

    var cliInstalledTitle: String {
        localized(zh: "CLI 命令已安装", en: "CLI Command Installed", ko: "CLI 명령어를 설치했습니다")
    }

    var couldNotInstallCLITitle: String {
        localized(zh: "无法安装 CLI 命令", en: "Couldn’t Install CLI Command", ko: "CLI 명령어를 설치할 수 없음")
    }

    var agentSkillPromptCopiedTitle: String {
        localized(zh: "已复制 Agent 安装提示词", en: "Agent Skill Prompt Copied", ko: "Agent Skill 설치 프롬프트를 복사했습니다")
    }

    var agentSkillPromptCopiedMessage: String {
        localized(
            zh: "安装提示词已复制到剪贴板。直接粘贴发给你的 AI Agent（如 Claude Code、Codex、Cursor 等），即可自动完成 CLI 与 NotchNotes Skill 配置。",
            en: "The setup prompt has been copied to your clipboard. Paste and send it to your AI agent (Claude Code, Codex, Cursor, etc.) to install and configure the NotchNotes CLI and Skill automatically.",
            ko: "설치 프롬프트를 클립보드에 복사했습니다. AI 에이전트(Claude Code, Codex, Cursor 등)에 붙여넣어 보내면 NotchNotes CLI와 Skill이 자동으로 설치·설정됩니다."
        )
    }

    func cliInstallSuccessMessage(for result: CLIInstallResult) -> String {
        let isOnPATH = result.isInPATH || !result.usedLocalBinFallback
        switch language {
        case .english:
            return result.message
        case .chinese:
            if isOnPATH {
                return "已将 '\(CLIInstaller.binaryName)' 安装到 \(result.destinationURL.path)。可在终端运行 'notch-notes --help' 验证。"
            }
            return """
            已将 '\(CLIInstaller.binaryName)' 安装到 \(result.destinationURL.path)。

            将 ~/.local/bin 加入 PATH 后即可在任意位置运行 'notch-notes'：
            export PATH="$HOME/.local/bin:$PATH"
            """
        case .korean:
            if isOnPATH {
                return "'\(CLIInstaller.binaryName)'을(를) \(result.destinationURL.path)에 설치했습니다. 터미널에서 'notch-notes --help'를 실행해 확인할 수 있습니다."
            }
            return """
            '\(CLIInstaller.binaryName)'을(를) \(result.destinationURL.path)에 설치했습니다.

            ~/.local/bin을 PATH에 추가하면 어디서든 'notch-notes'를 실행할 수 있습니다:
            export PATH="$HOME/.local/bin:$PATH"
            """
        }
    }

    func cliInstallErrorMessage(for error: Error) -> String {
        let systemMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        guard let installerError = error as? CLIInstallerError else {
            return systemMessage
        }
        switch installerError {
        case let .bundledBinaryNotFound(path):
            return localized(
                zh: "未找到内置的 notch-notes 可执行文件：\(path)",
                en: systemMessage,
                ko: "내장된 notch-notes 실행 파일을 찾을 수 없습니다: \(path)"
            )
        case let .existingFileIsNotSymlink(path):
            return localized(
                zh: "\(path) 已存在非软链文件，请先移除或重命名该文件。",
                en: systemMessage,
                ko: "\(path)에 심볼릭 링크가 아닌 파일이 이미 있습니다. 먼저 해당 파일을 삭제하거나 이름을 바꾸세요."
            )
        case let .symlinkCreationFailed(reason):
            return localized(
                zh: "创建 notch-notes 软链失败：\(reason)",
                en: systemMessage,
                ko: "notch-notes 심볼릭 링크를 만들지 못했습니다: \(reason)"
            )
        }
    }

    // MARK: - Keep Awake & Error Copy

    var couldNotKeepMacAwakeTitle: String {
        localized(zh: "无法开启防休眠", en: "Couldn’t Keep Mac Awake", ko: "잠자기 방지를 켤 수 없음")
    }

    var changingKeepAwake: String {
        localized(zh: "正在切换防休眠模式…", en: "Changing keep-awake mode…", ko: "잠자기 방지 모드를 전환하는 중…")
    }

    var stopKeepingAwake: String {
        localized(zh: "停止防休眠", en: "Stop keeping Mac awake", ko: "잠자기 방지 끄기")
    }

    var keepMacAwake: String {
        localized(
            zh: "保持 Mac 唤醒（支持合盖不休眠）",
            en: "Keep Mac awake, even with the lid closed",
            ko: "Mac 깨어 있게 유지 (덮개를 닫아도 유지)"
        )
    }

    var accessibilityOn: String {
        localized(zh: "开启", en: "On", ko: "켬")
    }

    var accessibilityOff: String {
        localized(zh: "关闭", en: "Off", ko: "끔")
    }

    var accessibilityExternalOn: String {
        localized(zh: "开启，由其他应用管理", en: "On, managed by another app", ko: "켬 (다른 앱에서 관리 중)")
    }

    var externalKeepAwakeHelp: String {
        localized(
            zh: "其他应用正在阻止 Mac 休眠。关闭此开关不会改变该应用的设置。",
            en: "Another app is keeping Mac awake. Turning this off leaves that app’s setting unchanged.",
            ko: "다른 앱이 Mac을 깨어 있게 유지하고 있습니다. 이 스위치를 꺼도 해당 앱의 설정은 바뀌지 않습니다."
        )
    }

    func launchAtLoginErrorMessage(_ error: LaunchAtLoginError) -> String {
        switch error {
        case .approvalRequired:
            return localized(
                zh: "请在“系统设置 → 通用 → 登录项与扩展”中允许 NotchNotes，以开启开机自启。",
                en: "Allow NotchNotes in System Settings → General → Login Items & Extensions to enable Launch at Login.",
                ko: "로그인 시 실행을 켜려면 ‘시스템 설정 → 일반 → 로그인 항목 및 확장 프로그램’에서 NotchNotes를 허용하세요."
            )
        case .notPackaged:
            return localized(
                zh: "请将 NotchNotes 放入“应用程序”文件夹后运行，以启用开机自启。",
                en: "Run NotchNotes from the Applications folder to enable Launch at Login.",
                ko: "로그인 시 실행을 켜려면 ‘응용 프로그램’ 폴더에서 NotchNotes를 실행하세요."
            )
        case .registrationFailed(let message):
            if message.isEmpty {
                return localized(zh: "无法开启开机自启。", en: "Couldn’t enable Launch at Login.", ko: "로그인 시 실행을 켤 수 없습니다.")
            }
            return localized(
                zh: "无法开启开机自启。\(message)",
                en: "Couldn’t enable Launch at Login. \(message)",
                ko: "로그인 시 실행을 켤 수 없습니다. \(message)"
            )
        case .unregistrationFailed(let message):
            if message.isEmpty {
                return localized(zh: "无法关闭开机自启。", en: "Couldn’t disable Launch at Login.", ko: "로그인 시 실행을 끌 수 없습니다.")
            }
            return localized(
                zh: "无法关闭开机自启。\(message)",
                en: "Couldn’t disable Launch at Login. \(message)",
                ko: "로그인 시 실행을 끌 수 없습니다. \(message)"
            )
        }
    }

    func sleepGuardErrorMessage(_ error: SystemSleepGuardError) -> String? {
        switch error {
        case .approvalRequired:
            return localized(
                zh: "若要合盖保持唤醒，请在“系统设置 → 通用 → 登录项与扩展”中允许 NotchNotes，然后再次点击咖啡杯图标。",
                en: "To keep your Mac awake with the lid closed, allow NotchNotes in System Settings → General → Login Items & Extensions. Then click the coffee cup again.",
                ko: "덮개를 닫아도 Mac을 깨어 있게 하려면 ‘시스템 설정 → 일반 → 로그인 항목 및 확장 프로그램’에서 NotchNotes를 허용한 후 커피잔을 다시 클릭하세요."
            )
        case .helperUnreachable:
            return localized(
                zh: "防休眠后台服务未响应，请稍后再点一次咖啡杯。",
                en: "The keep-awake service did not respond. Try the coffee cup again in a moment.",
                ko: "잠자기 방지 백그라운드 서비스가 응답하지 않습니다. 잠시 후 커피잔을 다시 클릭하세요."
            )
        case .notPackaged:
            return localized(
                zh: "请从“应用程序”文件夹运行 NotchNotes 以使用合盖防休眠功能（应用包内含所需的后台辅助程序）。",
                en: "Run NotchNotes from the Applications folder to use closed-lid keep-awake mode. The packaged app includes the required background helper.",
                ko: "덮개를 닫은 상태의 잠자기 방지를 사용하려면 ‘응용 프로그램’ 폴더에서 NotchNotes를 실행하세요. 필요한 백그라운드 보조 프로그램은 앱 번들에 포함되어 있습니다."
            )
        case .helperLaunchFailed(let message):
            return message
        case .stateVerificationFailed:
            return localized(
                zh: "macOS 未能启用合盖防休眠模式，请重试。",
                en: "macOS didn’t enable closed-lid keep-awake mode. Please try again.",
                ko: "macOS에서 덮개를 닫은 상태의 잠자기 방지를 켜지 못했습니다. 다시 시도하세요."
            )
        }
    }

    var backgroundPermissionOffTitle: String { localized(zh: "后台运行权限已关闭", en: "Background Permission Turned Off", ko: "백그라운드 실행 권한이 꺼졌습니다") }
    var backgroundPermissionRestoredTitle: String { localized(zh: "后台运行权限已恢复", en: "Background Permission Restored", ko: "백그라운드 실행 권한이 복구되었습니다") }
    var keepAwakeEndedTitle: String { localized(zh: "防休眠已中断", en: "Keep-Awake Session Interrupted", ko: "잠자기 방지가 중단되었습니다") }
    var sleepRecoveryFailedTitle: String { localized(zh: "暂时无法恢复正常休眠", en: "Couldn’t Restore Normal Sleep", ko: "정상 잠자기를 복구할 수 없음") }

    var reviewRestoredPermissionTitle: String { localized(
        zh: "后台权限已恢复，是否退出便签？",
        en: "Background permission is back. Quit NotchNotes?",
        ko: "백그라운드 권한이 복구되었습니다. NotchNotes를 종료할까요?"
    ) }
    var reviewRestoredPermissionMessage: String {
        localized(
            zh: "macOS 请求退出。选择“继续使用”可保留便签，之后可重新开启咖啡杯。15 秒内未选择将保存并退出。",
            en: "macOS requested that NotchNotes quit. Choose Continue Using Notes to stay and start the coffee cup again if needed. Notes will be saved and the app will quit in 15 seconds unless you choose.",
            ko: "macOS에서 NotchNotes 종료를 요청했습니다. ‘계속 사용’을 선택하면 노트를 계속 쓸 수 있고, 필요하면 커피잔을 다시 켤 수 있습니다. 15초 안에 선택하지 않으면 노트를 저장하고 종료합니다."
        )
    }
    var continueUsingNotes: String { localized(zh: "继续使用", en: "Continue Using Notes", ko: "계속 사용") }

    var saveAndQuit: String { localized(zh: "保存并退出", en: "Save and Quit", ko: "저장 후 종료") }

    func revokedCupRequiresRelaunch(needsApproval: Bool) -> String {
        if needsApproval {
            return localized(
                zh: "后台运行权限已关闭，咖啡杯已停止。macOS 可能随后退出便签。请保存并退出；恢复后台权限后，重新打开便签即可使用咖啡杯。",
                en: "Background permission was turned off and the coffee cup stopped. macOS may close NotchNotes shortly. Save and quit, then reopen NotchNotes after restoring permission to use the cup again.",
                ko: "백그라운드 실행 권한이 꺼져 커피잔이 멈췄습니다. macOS가 곧 NotchNotes를 종료할 수 있습니다. 저장 후 종료하고, 권한을 복구한 뒤 NotchNotes를 다시 열면 커피잔을 쓸 수 있습니다."
            )
        }
        return localized(
            zh: "后台权限已恢复。macOS 仍可能请求退出；若出现确认窗口，可选择“继续使用”。也可现在保存并退出，重新打开后再启用咖啡杯。",
            en: "Background permission is back. macOS may still request that NotchNotes quit. Choose Continue Using Notes if prompted, or save and quit now and reopen to use the coffee cup.",
            ko: "백그라운드 권한이 복구되었습니다. macOS가 여전히 종료를 요청할 수 있으며, 확인 창이 나타나면 ‘계속 사용’을 선택하세요. 지금 저장 후 종료하고 다시 열어 커피잔을 사용할 수도 있습니다."
        )
    }

    var backgroundPermissionRevoked: String {
        localized(
            zh: "后台运行权限已关闭，咖啡杯已停止。便签仍可使用。若要恢复防休眠，请在“登录项与扩展”中允许 NotchNotes，然后再点咖啡杯。",
            en: "Background permission was turned off and the coffee cup stopped. You can still use your notes. To resume keep-awake, allow NotchNotes in Login Items & Extensions, then click the cup.",
            ko: "백그라운드 실행 권한이 꺼져 커피잔이 멈췄습니다. 노트는 계속 사용할 수 있습니다. 잠자기 방지를 다시 쓰려면 ‘로그인 항목 및 확장 프로그램’에서 NotchNotes를 허용한 후 커피잔을 클릭하세요."
        )
    }

    var interruptedCupPermissionRestored: String {
        localized(
            zh: "上次防休眠因后台权限关闭而中断。权限现已恢复，需要防休眠时可再次点击咖啡杯。",
            en: "Your previous keep-awake session ended when background permission was turned off. Permission is available again. Click the cup to start another session.",
            ko: "이전 잠자기 방지는 백그라운드 권한이 꺼져 중단되었습니다. 이제 권한이 복구되었으니, 필요하면 커피잔을 다시 클릭하세요."
        )
    }

    var keepAwakeDisconnectedMessage: String {
        localized(
            zh: "防休眠后台服务已断开，本次防休眠已结束并正在恢复系统正常休眠。",
            en: "The keep-awake helper disconnected. The session has ended and normal sleep is being restored.",
            ko: "잠자기 방지 백그라운드 서비스와의 연결이 끊겼습니다. 이번 잠자기 방지를 종료하고 정상 잠자기를 복구하는 중입니다."
        )
    }

    var sleepRecoveryNeedsApprovalMessage: String {
        localized(
            zh: "请在“系统设置 → 通用 → 登录项与扩展”中允许 NotchNotes，以便后台服务恢复系统正常休眠。",
            en: "Allow NotchNotes in System Settings → General → Login Items & Extensions so its helper can restore normal sleep.",
            ko: "백그라운드 서비스가 정상 잠자기를 복구할 수 있도록 ‘시스템 설정 → 일반 → 로그인 항목 및 확장 프로그램’에서 NotchNotes를 허용하세요."
        )
    }

    var sleepRecoveryRetryingMessage: String {
        localized(
            zh: "暂时无法恢复正常休眠，后台服务将继续重试。",
            en: "Normal sleep couldn’t be restored yet. The background helper will keep trying.",
            ko: "아직 정상 잠자기를 복구하지 못했습니다. 백그라운드 서비스가 계속 재시도합니다."
        )
    }

    // MARK: - Tabs, Editor & Markdown Toolbar

    var untitledNote: String {
        localized(zh: "未命名", en: "Untitled", ko: "제목 없음")
    }

    var newNote: String {
        localized(zh: "新建笔记", en: "New note", ko: "새 노트")
    }

    var deleteNote: String {
        localized(zh: "删除笔记", en: "Delete note", ko: "노트 삭제")
    }

    var deleteThisNote: String {
        localized(zh: "删除此笔记", en: "Delete This Note", ko: "이 노트 삭제")
    }

    var restoreDeletedNote: String {
        localized(zh: "恢复已删除的笔记", en: "Restore Deleted Note", ko: "삭제한 노트 복구")
    }

    func currentNoteAccessibility(_ title: String) -> String {
        localized(zh: "当前笔记：\(title)", en: "Current note: \(title)", ko: "현재 노트: \(title)")
    }

    func openNoteAccessibility(_ title: String) -> String {
        localized(zh: "打开笔记：\(title)", en: "Open note: \(title)", ko: "노트 열기: \(title)")
    }

    func deleteNoteAccessibility(_ title: String) -> String {
        localized(zh: "删除 \(title)", en: "Delete \(title)", ko: "\(title) 삭제")
    }

    var startTypingPlaceholder: String {
        localized(zh: "开始输入…", en: "Start typing…", ko: "입력을 시작하세요…")
    }

    func markdownCommandTitle(_ command: MarkdownCommand) -> String {
        switch command {
        case .bold:
            return localized(zh: "加粗", en: "Bold", ko: "굵게")
        case .italic:
            return localized(zh: "斜体", en: "Italic", ko: "기울임꼴")
        case .strikethrough:
            return localized(zh: "删除线", en: "Strikethrough", ko: "취소선")
        case .inlineCode:
            return localized(zh: "行内代码", en: "Inline Code", ko: "인라인 코드")
        case .link:
            return localized(zh: "链接", en: "Link", ko: "링크")
        case .quote:
            return localized(zh: "引用", en: "Quote", ko: "인용")
        case .unorderedList:
            return localized(zh: "无序列表", en: "Bulleted List", ko: "글머리 기호 목록")
        case .orderedList:
            return localized(zh: "有序列表", en: "Numbered List", ko: "번호 목록")
        case .todoList:
            return localized(zh: "待办清单", en: "Todo List", ko: "할 일 목록")
        }
    }

    func markdownCommandHelp(_ command: MarkdownCommand) -> String {
        switch command {
        case .bold:
            return localized(zh: "加粗", en: "Bold", ko: "굵게")
        case .italic:
            return localized(zh: "斜体", en: "Italic", ko: "기울임꼴")
        case .strikethrough:
            return localized(zh: "删除线", en: "Strikethrough", ko: "취소선")
        case .inlineCode:
            return localized(zh: "行内代码", en: "Inline code", ko: "인라인 코드")
        case .link:
            return localized(zh: "链接", en: "Link", ko: "링크")
        case .quote:
            return localized(zh: "引用", en: "Quote", ko: "인용")
        case .unorderedList:
            return localized(zh: "无序列表", en: "Bulleted list", ko: "글머리 기호 목록")
        case .orderedList:
            return localized(zh: "有序列表", en: "Numbered list", ko: "번호 목록")
        case .todoList:
            return localized(zh: "待办清单", en: "Todo list", ko: "할 일 목록")
        }
    }

    // MARK: - Slash Command Menu

    func slashItemTitle(_ item: SlashCommandItem) -> String {
        switch language {
        case .chinese:
            return item.subtitle
        case .english:
            return item.title
        case .korean:
            return item.koreanTitle ?? item.title
        }
    }

    func slashItemHelp(_ item: SlashCommandItem) -> String {
        switch language {
        case .chinese:
            return "\(item.subtitle) · \(item.title)"
        case .english:
            return "\(item.title) · \(item.subtitle)"
        case .korean:
            guard let korean = item.koreanTitle else {
                return item.title
            }
            return "\(korean) · \(item.title)"
        }
    }

    // MARK: - Temporary File Shelf

    var removeAllShelfItems: String {
        localized(zh: "清空暂存区", en: "Remove All Shelf Items", ko: "보관함 비우기")
    }

    var releaseToAdd: String {
        localized(zh: "松开以添加", en: "Release to add", ko: "놓아서 추가")
    }

    var removeFromShelfKeepDisk: String {
        localized(
            zh: "从暂存区移除（磁盘原文件保留）",
            en: "Remove from shelf (file stays on disk)",
            ko: "보관함에서 제거 (디스크의 원본 파일은 유지)"
        )
    }

    var folderKind: String {
        localized(zh: "文件夹", en: "Folder", ko: "폴더")
    }

    var fileKind: String {
        localized(zh: "文件", en: "File", ko: "파일")
    }

    func shelfItemPreviewHelp(name: String, kind: String) -> String {
        localized(
            zh: "\(name) · \(kind) · 按空格键预览",
            en: "\(name) · \(kind) · Press Space to preview",
            ko: "\(name) · \(kind) · 스페이스 바를 눌러 미리보기"
        )
    }

    func shelfItemUnavailableHelp(_ name: String) -> String {
        localized(zh: "\(name) 不可用", en: "\(name) is unavailable", ko: "\(name)을(를) 사용할 수 없음")
    }

    var openItem: String {
        localized(zh: "打开", en: "Open", ko: "열기")
    }

    var showInFinder: String {
        localized(zh: "在访达中显示", en: "Show in Finder", ko: "Finder에서 보기")
    }

    var removeFromShelf: String {
        localized(zh: "从暂存区移除", en: "Remove from Shelf", ko: "보관함에서 제거")
    }

    // MARK: - App & Menu Bar Menus

    var openNotchNotes: String {
        localized(zh: "打开 NotchNotes", en: "Open NotchNotes", ko: "NotchNotes 열기")
    }

    var newNoteMenu: String {
        localized(zh: "新建笔记", en: "New Note", ko: "새 노트")
    }

    var showNotes: String {
        localized(zh: "显示笔记", en: "Show Notes", ko: "노트 보기")
    }

    var hideNotes: String {
        localized(zh: "隐藏笔记", en: "Hide Notes", ko: "노트 숨기기")
    }

    var editMenu: String {
        localized(zh: "编辑", en: "Edit", ko: "편집")
    }

    var undo: String {
        localized(zh: "撤销", en: "Undo", ko: "실행 취소")
    }

    var redo: String {
        localized(zh: "重做", en: "Redo", ko: "실행 복귀")
    }

    var cut: String {
        localized(zh: "剪切", en: "Cut", ko: "오려두기")
    }

    var copy: String {
        localized(zh: "拷贝", en: "Copy", ko: "복사하기")
    }

    var paste: String {
        localized(zh: "粘贴", en: "Paste", ko: "붙여넣기")
    }

    var selectAll: String {
        localized(zh: "全选", en: "Select All", ko: "전체 선택")
    }

    var headingMenu: String {
        localized(zh: "标题", en: "Heading", ko: "제목")
    }

    func headingLevel(_ level: Int) -> String {
        localized(zh: "标题 \(level)", en: "Heading \(level)", ko: "제목 \(level)")
    }

    var findMenu: String {
        localized(zh: "查找", en: "Find", ko: "찾기")
    }

    var findEllipsis: String {
        localized(zh: "查找…", en: "Find…", ko: "찾기…")
    }

    var findNext: String {
        localized(zh: "查找下一个", en: "Find Next", ko: "다음 찾기")
    }

    var findPrevious: String {
        localized(zh: "查找上一个", en: "Find Previous", ko: "이전 찾기")
    }
}
