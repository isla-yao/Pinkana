import Foundation
import Observation

/// 界面语言
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, chinese, english

    var id: String { rawValue }

    @MainActor
    var title: String {
        switch self {
        case .system: tr("跟随系统", "System")
        case .chinese: "中文"
        case .english: "English"
        }
    }
}

/// 保存界面语言的选择；界面读取它，切换语言时会马上刷新
@MainActor
@Observable
final class Localization {
    static let shared = Localization()

    var language: AppLanguage {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: "appLanguage") }
    }

    private init() {
        language = AppLanguage(rawValue: UserDefaults.standard.string(forKey: "appLanguage") ?? "") ?? .system
    }

    /// 现在是不是英文界面（"跟随系统"时：电脑是中文就用中文，其他语言都用英文）
    var isEnglish: Bool {
        switch language {
        case .english: true
        case .chinese: false
        case .system: !(Locale.preferredLanguages.first ?? "en").hasPrefix("zh")
        }
    }
}

/// 同一句话的中文和英文，按当前界面语言返回其中一个
@MainActor
func tr(_ chinese: String, _ english: String) -> String {
    Localization.shared.isEnglish ? english : chinese
}
