import AppKit
import Foundation
@testable import MarkdownEngine
import SwiftUI
import XCTest
@testable import NotchNotes

@MainActor
final class LocalizationTests: XCTestCase {
    func testDefaultLanguageMatchesPreferredLanguages() {
        XCTAssertEqual(AppLanguage.defaultLanguage(forPreferredLanguages: ["zh-Hans-CN", "en-US"]), .chinese)
        XCTAssertEqual(AppLanguage.defaultLanguage(forPreferredLanguages: ["zh-Hant-HK"]), .chinese)
        XCTAssertEqual(AppLanguage.defaultLanguage(forPreferredLanguages: ["en-US", "zh-Hans-CN"]), .english)
        XCTAssertEqual(AppLanguage.defaultLanguage(forPreferredLanguages: ["ko-KR", "en-US"]), .korean)
        XCTAssertEqual(AppLanguage.defaultLanguage(forPreferredLanguages: ["ko"]), .korean)
        XCTAssertEqual(AppLanguage.defaultLanguage(forPreferredLanguages: ["en-US", "ko-KR"]), .english)
        XCTAssertEqual(AppLanguage.defaultLanguage(forPreferredLanguages: ["kok-IN"]), .english)
        XCTAssertEqual(AppLanguage.defaultLanguage(forPreferredLanguages: ["ja-JP"]), .english)
        XCTAssertEqual(AppLanguage.defaultLanguage(forPreferredLanguages: []), .english)
    }

    func testAppSettingsStorePersistsLanguageAndRespectsPreferredLanguagesWhenUnset() {
        let suiteName = "NotchNotesTests.Localization.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removeTestSuiteAndPlist(named: suiteName) }

        let chineseDefaultStore = AppSettingsStore(
            defaults: defaults,
            sleepDisabledState: { false },
            preferredLanguages: ["zh-Hans-CN"]
        )
        XCTAssertEqual(chineseDefaultStore.language, .chinese)

        chineseDefaultStore.language = .english
        let persistedEnglishStore = AppSettingsStore(
            defaults: defaults,
            sleepDisabledState: { false },
            preferredLanguages: ["zh-Hans-CN"]
        )
        XCTAssertEqual(persistedEnglishStore.language, .english)

        persistedEnglishStore.language = .chinese
        let persistedChineseStore = AppSettingsStore(
            defaults: defaults,
            sleepDisabledState: { false },
            preferredLanguages: ["en-US"]
        )
        XCTAssertEqual(persistedChineseStore.language, .chinese)
    }

    func testModelAndSlashTitlesSwitchBetweenEnglishAndChinese() throws {
        XCTAssertEqual(TriggerMode.hover.title(for: .english), "Hover")
        XCTAssertEqual(TriggerMode.hover.title(for: .chinese), "悬停")
        XCTAssertEqual(TriggerMode.click.title(for: .english), "Click")
        XCTAssertEqual(TriggerMode.click.title(for: .chinese), "点击")
        XCTAssertEqual(TriggerMode.menuBar.title(for: .english), "Menu Bar Only")
        XCTAssertEqual(TriggerMode.menuBar.title(for: .chinese), "仅菜单栏")

        let suiteName = "NotchNotesTests.LocalizedTitle.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotchNotesTests-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removeTestSuiteAndPlist(named: suiteName)
            try? FileManager.default.removeItem(at: directory)
        }

        let store = NoteStore(
            defaults: defaults,
            archiveURL: directory.appendingPathComponent("notes.json")
        )
        XCTAssertEqual(store.title(for: store.activeTabID, language: .english), "Untitled 1")
        XCTAssertEqual(store.title(for: store.activeTabID, language: .chinese), "未命名 1")

        store.updateText("# Launch Plan\nBody")
        XCTAssertEqual(store.title(for: store.activeTabID, language: .english), "Launch Plan")
        XCTAssertEqual(store.title(for: store.activeTabID, language: .chinese), "Launch Plan")

        let todoItem = try XCTUnwrap(SlashCommandEngine.builtInItems.first { $0.id == "todo" })
        XCTAssertEqual(AppStrings(language: .english).slashItemTitle(todoItem), "Todo List")
        XCTAssertEqual(AppStrings(language: .chinese).slashItemTitle(todoItem), "待办清单")

        let englishStrings = AppStrings(language: .english)
        let chineseStrings = AppStrings(language: .chinese)
        XCTAssertEqual(englishStrings.accessibilityExternalOn, "On, managed by another app")
        XCTAssertEqual(chineseStrings.accessibilityExternalOn, "开启，由其他应用管理")
        XCTAssertEqual(
            englishStrings.externalKeepAwakeHelp,
            "Another app is keeping Mac awake. Turning this off leaves that app’s setting unchanged."
        )
        XCTAssertEqual(
            chineseStrings.externalKeepAwakeHelp,
            "其他应用正在阻止 Mac 休眠。关闭此开关不会改变该应用的设置。"
        )
    }

    func testAppDelegateMenusLiveSwitchBetweenEnglishAndChinese() throws {
        let suiteName = "NotchNotesTests.DelegateLocale.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removeTestSuiteAndPlist(named: suiteName) }

        let settingsStore = AppSettingsStore(
            defaults: defaults,
            sleepDisabledState: { false },
            preferredLanguages: ["en-US"]
        )
        let appDelegate = AppDelegate()
        appDelegate.settingsStoreOverrideForTesting = settingsStore

        let englishStatusMenu = appDelegate.makeStatusContextMenu()
        XCTAssertNotNil(englishStatusMenu.items.first { $0.title == "Launch at Login" })
        XCTAssertNotNil(englishStatusMenu.items.first { $0.title == "Install CLI Command…" })
        XCTAssertNotNil(englishStatusMenu.items.first { $0.title == "Copy Agent Skill Prompt" })
        let languageSubmenu = try XCTUnwrap(
            englishStatusMenu.items.first { $0.title == "Language" }?.submenu
        )
        let chineseMenuItem = try XCTUnwrap(
            languageSubmenu.items.first { $0.title == "简体中文" }
        )
        let englishEditMenu = appDelegate.makeEditMenu()
        XCTAssertNotNil(englishEditMenu.items.first { $0.title == "Heading" })
        XCTAssertNotNil(englishEditMenu.items.first { $0.title == "Todo List" })

        let englishPasteboard = NSPasteboard.withUniqueName()
        defer { englishPasteboard.releaseGlobally() }
        let copiedEnglish = appDelegate.copyAgentSkillPrompt(to: englishPasteboard)
        XCTAssertEqual(englishPasteboard.string(forType: .string), copiedEnglish)
        XCTAssertTrue(copiedEnglish.contains("Install and configure".lowercased()) || copiedEnglish.contains("Set up the `notch-notes` CLI command"))

        appDelegate.selectLanguageFromMenu(chineseMenuItem)
        XCTAssertEqual(settingsStore.language, .chinese)

        let chineseStatusMenu = appDelegate.makeStatusContextMenu()
        XCTAssertNotNil(chineseStatusMenu.items.first { $0.title == "开机自启" })
        XCTAssertNotNil(chineseStatusMenu.items.first { $0.title == "安装 CLI 命令…" })
        XCTAssertNotNil(chineseStatusMenu.items.first { $0.title == "复制 Agent Skill 安装提示词" })
        XCTAssertNotNil(chineseStatusMenu.items.first { $0.title == "新建笔记" })
        XCTAssertNotNil(chineseStatusMenu.items.first { $0.title == "语言" })
        XCTAssertNotNil(chineseStatusMenu.items.first { $0.title == "退出 NotchNotes" })

        let chinesePasteboard = NSPasteboard.withUniqueName()
        defer { chinesePasteboard.releaseGlobally() }
        let copiedChinese = appDelegate.copyAgentSkillPrompt(to: chinesePasteboard)
        XCTAssertEqual(chinesePasteboard.string(forType: .string), copiedChinese)
        XCTAssertTrue(copiedChinese.contains("配置 CLI 命令 `notch-notes`"))

        let chineseEditMenu = appDelegate.makeEditMenu()
        XCTAssertNotNil(chineseEditMenu.items.first { $0.title == "标题" })
        XCTAssertNotNil(chineseEditMenu.items.first { $0.title == "待办清单" })
        XCTAssertNotNil(chineseEditMenu.items.first { $0.title == "加粗" })
    }

    func testKoreanIsSelectableFromMenuAndLocalizesMenus() throws {
        let suiteName = "NotchNotesTests.KoreanLocale.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removeTestSuiteAndPlist(named: suiteName) }

        let settingsStore = AppSettingsStore(
            defaults: defaults,
            sleepDisabledState: { false },
            preferredLanguages: ["en-US"]
        )
        let appDelegate = AppDelegate()
        appDelegate.settingsStoreOverrideForTesting = settingsStore

        let languageSubmenu = try XCTUnwrap(
            appDelegate.makeStatusContextMenu().items.first { $0.title == "Language" }?.submenu
        )
        let koreanMenuItem = try XCTUnwrap(languageSubmenu.items.first { $0.title == "한국어" })
        appDelegate.selectLanguageFromMenu(koreanMenuItem)
        XCTAssertEqual(settingsStore.language, .korean)

        let reloadedStore = AppSettingsStore(
            defaults: defaults,
            sleepDisabledState: { false },
            preferredLanguages: ["en-US"]
        )
        XCTAssertEqual(reloadedStore.language, .korean)

        let koreanStatusMenu = appDelegate.makeStatusContextMenu()
        XCTAssertNotNil(koreanStatusMenu.items.first { $0.title == "로그인 시 실행" })
        XCTAssertNotNil(koreanStatusMenu.items.first { $0.title == "언어" })
        XCTAssertNotNil(koreanStatusMenu.items.first { $0.title == "NotchNotes 종료" })
        let koreanEditMenu = appDelegate.makeEditMenu()
        XCTAssertNotNil(koreanEditMenu.items.first { $0.title == "제목" })
        XCTAssertNotNil(koreanEditMenu.items.first { $0.title == "할 일 목록" })

        let todoItem = try XCTUnwrap(SlashCommandEngine.builtInItems.first { $0.id == "todo" })
        XCTAssertEqual(AppStrings(language: .korean).slashItemTitle(todoItem), "할 일 목록")
        XCTAssertEqual(AppStrings(language: .korean).slashItemHelp(todoItem), "할 일 목록 · Todo List")

        let koreanPasteboard = NSPasteboard.withUniqueName()
        defer { koreanPasteboard.releaseGlobally() }
        let copiedPrompt = appDelegate.copyAgentSkillPrompt(to: koreanPasteboard)
        XCTAssertTrue(copiedPrompt.contains("Set up the `notch-notes` CLI command"))
    }

    func testKoreanSlashQueriesFindCommands() {
        XCTAssertEqual(SlashCommandEngine.filterItems(query: "제목").map(\.id), ["h1", "h2", "h3"])
        XCTAssertEqual(SlashCommandEngine.filterItems(query: "링크").first?.id, "link")
        XCTAssertEqual(SlashCommandEngine.filterItems(query: "할일").first?.id, "todo")
    }

    func testSlashItemWithoutKoreanTitleFallsBackToEnglish() {
        let untranslated = SlashCommandItem(
            id: "untranslated",
            title: "Callout",
            subtitle: "提示",
            iconName: "info.circle",
            syntaxHint: ">",
            keywords: [],
            isBlockLevel: true,
            insertion: .text("> ")
        )
        let korean = AppStrings(language: .korean)
        XCTAssertEqual(korean.slashItemTitle(untranslated), "Callout")
        XCTAssertEqual(korean.slashItemHelp(untranslated), "Callout")
    }

    func testMarkdownEngineContextMenuFollowsEditorLocale() throws {
        let englishMenu = buildContextMenu(locale: .english, baseFontItemTitle: "Font")
        XCTAssertNotNil(englishMenu?.items.first { $0.title == "Format" })
        XCTAssertNotNil(englishMenu?.items.first { $0.title == "Heading" })
        XCTAssertNotNil(englishMenu?.items.first { $0.title == "Lists" })

        let chineseMenu = buildContextMenu(locale: .chinese, baseFontItemTitle: "字体")
        XCTAssertNotNil(chineseMenu?.items.first { $0.title == "格式" })
        XCTAssertNotNil(chineseMenu?.items.first { $0.title == "标题" })
        XCTAssertNotNil(chineseMenu?.items.first { $0.title == "列表" })
    }

    private func buildContextMenu(
        locale: MarkdownEditorLocale,
        baseFontItemTitle: String
    ) -> NSMenu? {
        let wrapper = NativeTextViewWrapper(
            text: .constant("Hello"),
            configuration: MarkdownEditorConfiguration(locale: locale)
        )
        let coordinator = wrapper.makeCoordinator()
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        textView.string = "Hello"
        let baseMenu = NSMenu()
        baseMenu.addItem(NSMenuItem(title: baseFontItemTitle, action: nil, keyEquivalent: ""))
        let event = NSEvent.mouseEvent(
            with: .rightMouseDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        )!
        return coordinator.textView(textView, menu: baseMenu, for: event, at: 0)
    }

    func testChangingLanguageOnStoreRefreshesAppDelegateMenusAutomatically() throws {
        _ = NSApplication.shared
        let previousMainMenu = NSApp.mainMenu
        defer { NSApp.mainMenu = previousMainMenu }

        let suiteName = "NotchNotesTests.DelegateLiveObserver.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removeTestSuiteAndPlist(named: suiteName) }

        let settingsStore = AppSettingsStore(
            defaults: defaults,
            sleepDisabledState: { false },
            preferredLanguages: ["en-US"]
        )
        let appDelegate = AppDelegate()
        appDelegate.settingsStoreOverrideForTesting = settingsStore
        appDelegate.refreshLocalizedUI()

        XCTAssertEqual(NSApp.mainMenu?.items.last?.title, "Edit")
        XCTAssertEqual(
            NSApp.mainMenu?.items.first?.submenu?.items.first?.title,
            "New Note"
        )

        // Mutate settingsStore.language directly (simulating SwiftUI settings change, not selectLanguageFromMenu)
        settingsStore.language = .chinese

        XCTAssertEqual(NSApp.mainMenu?.items.last?.title, "编辑")
        XCTAssertEqual(
            NSApp.mainMenu?.items.first?.submenu?.items.first?.title,
            "新建笔记"
        )
        let chineseStatusMenu = appDelegate.makeStatusContextMenu()
        let chineseLangItem = try XCTUnwrap(chineseStatusMenu.items.first { $0.title == "语言" }?.submenu?.items.first { $0.title == "简体中文" })
        XCTAssertEqual(chineseLangItem.state, .on)
    }

    func testWindowSizeStorageAndMultiDisplayStringsHaveCompleteEnglishAndChinesePairs() throws {
        let en = AppStrings(language: .english)
        let zh = AppStrings(language: .chinese)

        // Window size localization
        XCTAssertEqual(en.windowSizeMenuTitle, "Window Size")
        XCTAssertEqual(zh.windowSizeMenuTitle, "窗口大小")
        for preset in DrawerSizePreset.allCases {
            let enTitle = preset.title(for: .english)
            let zhTitle = preset.title(for: .chinese)
            XCTAssertFalse(enTitle.isEmpty)
            XCTAssertFalse(zhTitle.isEmpty)
            XCTAssertNotEqual(enTitle, zhTitle)
        }
        let customPref = DrawerSizePreference(preset: .custom, customSize: NSSize(width: 640, height: 480))
        XCTAssertEqual(en.drawerSizeSummary(customPref), "Custom (640×480)")
        XCTAssertEqual(zh.drawerSizeSummary(customPref), "自定义 (640×480)")
        XCTAssertNotEqual(en.customWindowSizeTitle, zh.customWindowSizeTitle)
        XCTAssertNotEqual(en.customWindowSizeMessage, zh.customWindowSizeMessage)
        XCTAssertNotEqual(en.invalidWindowSizeTitle, zh.invalidWindowSizeTitle)
        XCTAssertNotEqual(en.invalidWindowSizeMessage, zh.invalidWindowSizeMessage)
        XCTAssertNotEqual(en.widthLabel, zh.widthLabel)
        XCTAssertNotEqual(en.heightLabel, zh.heightLabel)
        XCTAssertNotEqual(en.apply, zh.apply)
        XCTAssertNotEqual(en.cancel, zh.cancel)

        // Multi-display auto-follow localization
        XCTAssertEqual(en.displayMenuTitle, "Display")
        XCTAssertEqual(zh.displayMenuTitle, "显示器")
        XCTAssertEqual(en.automaticDisplay, "Automatic (Follow Pointer)")
        XCTAssertEqual(zh.automaticDisplay, "自动（跟随鼠标）")
        XCTAssertEqual(en.disconnectedDisplay, "Disconnected Display")
        XCTAssertEqual(zh.disconnectedDisplay, "已断开的显示器")

        // Storage location localization & all error variants
        XCTAssertEqual(en.storageLocationMenuTitle, "Storage Location")
        XCTAssertEqual(zh.storageLocationMenuTitle, "文档保存位置")
        XCTAssertEqual(en.revealStorageInFinder, "Show in Finder")
        XCTAssertEqual(zh.revealStorageInFinder, "在访达中显示")
        XCTAssertEqual(zh.showInFinder, zh.revealStorageInFinder)
        XCTAssertEqual(en.showInFinder, en.revealStorageInFinder)
        XCTAssertEqual(en.changeStorageLocation, "Change Location…")
        XCTAssertEqual(zh.changeStorageLocation, "更改保存位置…")
        XCTAssertEqual(en.resetStorageLocation, "Reset to Default")
        XCTAssertEqual(zh.resetStorageLocation, "恢复默认位置")
        XCTAssertNotEqual(
            en.storageLocationLoadedExistingMessage(directoryPath: "~/Notes", noteCount: 2, previousDirectoryPath: "~/Old"),
            zh.storageLocationLoadedExistingMessage(directoryPath: "~/Notes", noteCount: 2, previousDirectoryPath: "~/Old")
        )

        let storageErrors: [StorageDirectoryError] = [
            .notADirectory("/tmp/file"),
            .cannotCreateDirectory("/tmp/dir", "Permission denied"),
            .notWritable("/tmp/ro"),
            .corruptedArchive("/tmp/notes.json"),
            .defaultDirectoryUnavailable,
            .migrationFailed("Disk full")
        ]
        for error in storageErrors {
            let enMsg = en.storageDirectoryErrorMessage(error)
            let zhMsg = zh.storageDirectoryErrorMessage(error)
            XCTAssertFalse(enMsg.isEmpty)
            XCTAssertFalse(zhMsg.isEmpty)
            XCTAssertNotEqual(enMsg, zhMsg)
        }

        // Verify AppDelegate status menu contains localized submenus in both languages.
        let suiteName = "NotchNotesTests.NewMenusLocale.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removeTestSuiteAndPlist(named: suiteName) }

        let settingsStore = AppSettingsStore(
            defaults: defaults,
            sleepDisabledState: { false },
            preferredLanguages: ["en-US"]
        )
        let appDelegate = AppDelegate()
        appDelegate.settingsStoreOverrideForTesting = settingsStore

        let enMenu = appDelegate.makeStatusContextMenu(language: .english)
        XCTAssertNotNil(enMenu.items.first { $0.title == "Window Size" })
        XCTAssertNotNil(enMenu.items.first { $0.title == "Display" })
        XCTAssertNotNil(enMenu.items.first { $0.title == "Storage Location" })

        let zhMenu = appDelegate.makeStatusContextMenu(language: .chinese)
        XCTAssertNotNil(zhMenu.items.first { $0.title == "窗口大小" })
        XCTAssertNotNil(zhMenu.items.first { $0.title == "显示器" })
        XCTAssertNotNil(zhMenu.items.first { $0.title == "文档保存位置" })
    }
}
