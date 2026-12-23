import Foundation
import Observation
import Synchronization

enum AppLanguage: String, CaseIterable {
    case system, simplifiedChinese = "zh-Hans", english = "en"

    var title: String {
        switch self {
        case .system: uiText("跟随系统", "Follow System")
        case .simplifiedChinese: "简体中文"
        case .english: "English"
        }
    }

    private static let systemIsChinese = prefersChinese(Locale.preferredLanguages)
    static let current = LanguageState()
    static var usesChinese: Bool {
        switch current.preference {
        case .system: systemIsChinese
        case .simplifiedChinese: true
        case .english: false
        }
    }

    static func prefersChinese(_ languages: [String]) -> Bool {
        guard let first = languages.first else { return false }
        return Locale.Language(identifier: first).languageCode?.identifier == "zh"
    }
}

// SwiftUI observes reads in uiText, including labels built outside the root view.
// Localized errors can also be constructed off the main actor.
@Observable final class LanguageState: Sendable {
    private let storage = Mutex<AppLanguage>(.system)

    var preference: AppLanguage {
        get {
            access(keyPath: \.preference)
            return storage.withLock { $0 }
        }
        set {
            guard preference != newValue else { return }
            withMutation(keyPath: \.preference) { storage.withLock { $0 = newValue } }
        }
    }
}

func uiText(_ chinese: @autoclosure () -> String, _ english: @autoclosure () -> String) -> String {
    AppLanguage.usesChinese ? chinese() : english()
}

func englishCount(_ count: Int, _ singular: String) -> String {
    "\(count) \(singular)\(count == 1 ? "" : "s")"
}
