import Foundation

/// App language, chosen inside the app. Simplified Chinese unless the user picks English;
/// the phone's own language is deliberately not consulted.
enum AppLanguage: String, CaseIterable, Identifiable {
    case simplifiedChinese = "zh-Hans"
    case english = "en"

    static let defaultsKey = "tailremote.language"

    var id: String { rawValue }

    /// Each language is named in itself, so it can be found from the other one.
    var displayName: String {
        self == .simplifiedChinese ? "简体中文" : "English"
    }

    /// What the host's viewer page sees as `navigator.language`.
    var webTag: String {
        self == .simplifiedChinese ? "zh-CN" : "en-US"
    }

    static func saved(in defaults: UserDefaults = .standard) -> AppLanguage {
        defaults.string(forKey: defaultsKey).flatMap(AppLanguage.init) ?? .simplifiedChinese
    }

    func string(_ key: String) -> String {
        guard let path = Bundle.main.path(forResource: rawValue, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return key }
        return bundle.localizedString(forKey: key, value: nil, table: nil)
    }
}

@MainActor
final class LanguageSettings: ObservableObject {
    @Published var language: AppLanguage {
        didSet { defaults.set(language.rawValue, forKey: AppLanguage.defaultsKey) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        language = .saved(in: defaults)
    }
}

/// Localized text in the app's current language.
func L(_ key: String, _ arguments: CVarArg...) -> String {
    let format = AppLanguage.saved().string(key)
    return arguments.isEmpty ? format : String(format: format, arguments: arguments)
}
