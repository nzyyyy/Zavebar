import AppKit
import Testing
@testable import ZavebarKit

@Test func interfaceUsesOnlyTheFirstPreferredLanguage() {
    for language in ["zh", "zh-Hans-CN", "zh-Hant-TW", "zh-Hant-HK", "zh-SG", "zh_TW"] {
        #expect(AppLanguage.prefersChinese([language, "en"]))
    }
    for language in ["en-US", "ja-JP", "fr", "en-CN", "zhx"] {
        #expect(!AppLanguage.prefersChinese([language, "zh-Hans"]))
    }
    #expect(!AppLanguage.prefersChinese([]))
}

@MainActor @Test func interfaceLanguageUpdatesOpenWindowsAndPersists() async throws {
    let env = try TestEnvironment()
    let controller = env.controller
    let original = AppLanguage.current.preference
    defer {
        controller.setInterfaceLanguage(original)
        env.cleanUp()
    }
    #expect(controller.settings.interfaceLanguage == .system)
    controller.showManager()
    controller.showSettings()
    let library = try #require(controller.windows.libraryHost as? NativeLibraryController)
    let settings = try #require(controller.windows.settingsHost as? NativeSettingsController)
    for window in [library.window, settings.window] {
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
    }
    library.search("unchanged")
    let systemPrompt = library.searchPrompt
    for (language, title, prompt) in [(AppLanguage.english, "Settings", "Search all records"),
                                      (.simplifiedChinese, "设置", "搜索全部记录"),
                                      (.system, uiText("设置", "Settings"), systemPrompt)] {
        controller.setInterfaceLanguage(language)
        #expect(settings.window.title == title)
        #expect(AppSettings(defaults: env.defaults).interfaceLanguage == language)
        #expect(library.searchPrompt == prompt)
        for _ in 0..<50 where library.searchField?.placeholderAttributedString?.string != prompt {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(library.searchField?.placeholderAttributedString?.string == prompt)
        #expect(controller.mainQuery == "unchanged")
        #expect(controller.windows.settingsWindow === settings.window)
    }
}
