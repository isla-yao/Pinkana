import SwiftUI
import Observation

/// 注音的显示方式
enum RubyStyle: String, CaseIterable, Identifiable {
    case above    // 漢字上方小字
    case inline   // 漢字(かな)

    var id: String { rawValue }
    @MainActor
    var title: String {
        switch self {
        case .above: tr("上方小字", "Above")
        case .inline: tr("括号", "Brackets")
        }
    }
}

/// 桌面歌词的字体
enum LyricsFont: String, CaseIterable, Identifiable {
    case standard, rounded, serif

    var id: String { rawValue }
    var design: Font.Design {
        switch self {
        case .standard: .default
        case .rounded: .rounded
        case .serif: .serif
        }
    }
    @MainActor
    var title: String {
        switch self {
        case .standard: tr("标准", "Standard")
        case .rounded: tr("圆体", "Rounded")
        case .serif: tr("明朝体 / 宋体", "Mincho / Song")
        }
    }
}

/// 翻译成哪种语言：自动，或者 macOS 自带翻译支持的任何一种语言
struct TranslationTarget: RawRepresentable, Hashable, Identifiable {
    /// "auto" 或语言代码，例如 "zh-Hans"、"es"
    let rawValue: String
    var id: String { rawValue }

    static let auto = TranslationTarget(code: "auto")

    private init(code: String) { rawValue = code }

    init?(rawValue: String) {
        guard !rawValue.isEmpty else { return nil }
        // 以前存的是 chinese / english / japanese
        let legacy = ["chinese": "zh-Hans", "english": "en", "japanese": "ja"]
        self.rawValue = legacy[rawValue] ?? rawValue
    }

    /// macOS 自带翻译支持的语言（顺序：常用的在前面）
    static let languageCodes = [
        "zh-Hans", "zh-Hant", "en", "ja", "ko", "es", "fr", "de", "it", "pt-BR", "ru",
        "ar", "hi", "id", "nl", "pl", "th", "tr", "uk", "vi",
    ]

    static let allCases: [TranslationTarget] = [.auto] + languageCodes.map { TranslationTarget(code: $0) }

    /// 显示的名字：用界面语言写，后面带上这种语言自己的写法，例如「西班牙语 · Español」
    @MainActor
    var title: String {
        guard rawValue != "auto" else { return tr("自动", "Automatic") }
        let ui = Locale(identifier: Localization.shared.isEnglish ? "en" : "zh-Hans")
        let inUI = ui.localizedString(forIdentifier: rawValue) ?? rawValue
        let native = Locale(identifier: rawValue).localizedString(forIdentifier: rawValue) ?? rawValue
        return inUI == native ? inUI : "\(inUI) · \(native)"
    }

    /// 具体的语言代码。自动：翻成界面语言；歌词本身就是界面语言时，改翻成英文（英文界面则翻成中文）
    @MainActor
    func languageCode(source: String?) -> String {
        guard rawValue == "auto" else { return rawValue }
        let ui = Localization.shared.isEnglish ? "en" : "zh-Hans"
        guard ui == source else { return ui }
        return ui == "en" ? "zh-Hans" : "en"
    }
}

/// 主窗口的配色
enum WindowTheme: String, CaseIterable, Identifiable {
    case system, cover, sakura, night, mint, custom

    var id: String { rawValue }
    @MainActor
    var title: String {
        switch self {
        case .system: tr("默认", "Default")
        case .cover: tr("专辑封面", "Album Art")
        case .sakura: tr("樱花", "Sakura")
        case .night: tr("夜空", "Night Sky")
        case .mint: tr("薄荷", "Mint")
        case .custom: tr("自定义", "Custom")
        }
    }
}

/// 自定义配色的填充方式（和 PPT 的"背景格式"一样）
enum CustomFill: String, CaseIterable, Identifiable {
    case color, image

    var id: String { rawValue }
    @MainActor
    var title: String {
        switch self {
        case .color: tr("纯色", "Color")
        case .image: tr("图片", "Picture")
        }
    }
}

/// 一套主题的具体颜色
struct ThemeColors {
    let top: Color        // 背景渐变上方
    let bottom: Color     // 背景渐变下方
    let current: Color    // 当前句、歌名
    let other: Color      // 前后句、歌手、翻译
    let accent: [Color]   // 进度条、图标
}

extension Color {
    /// 用 0xRRGGBB 写颜色，例如 Color(hex: 0xFFE4EC)
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// Pinkana 的所有设置，改动后自动保存，下次打开还在
@MainActor
@Observable
final class LyricsSettings {

    // MARK: - 常用开关

    /// 是否显示注音
    var showFurigana: Bool {
        didSet { UserDefaults.standard.set(showFurigana, forKey: "showFurigana") }
    }

    /// 注音样式（打开注音后才用到）
    var rubyStyle: RubyStyle {
        didSet { UserDefaults.standard.set(rubyStyle.rawValue, forKey: "rubyStyle") }
    }

    /// 是否显示翻译
    var showTranslation: Bool {
        didSet { UserDefaults.standard.set(showTranslation, forKey: "showTranslation") }
    }

    /// 翻译成哪种语言
    var translationTarget: TranslationTarget {
        didSet { UserDefaults.standard.set(translationTarget.rawValue, forKey: "translationTarget") }
    }

    /// 是否显示桌面歌词
    var desktopEnabled: Bool {
        didSet { UserDefaults.standard.set(desktopEnabled, forKey: "desktopEnabled") }
    }

    /// 锁定桌面歌词：锁定时只显示歌词、可以拖动；解锁后出现编辑栏，可以改字号、字体、颜色和大小
    var desktopLocked: Bool {
        didSet { UserDefaults.standard.set(desktopLocked, forKey: "desktopLocked") }
    }

    // MARK: - 主窗口主题

    var windowTheme: WindowTheme {
        didSet { UserDefaults.standard.set(windowTheme.rawValue, forKey: "windowTheme") }
    }

    /// 自定义：填充方式（纯色 / 图片）
    var customFill: CustomFill {
        didSet { UserDefaults.standard.set(customFill.rawValue, forKey: "customFill") }
    }

    /// 自定义：透明度（1 = 不透明；调低会透出后面的桌面）
    var customOpacity: Double {
        didSet { UserDefaults.standard.set(customOpacity, forKey: "customOpacity") }
    }

    /// 自定义图片的模糊程度
    var snapshotBlur: Double {
        didSet { UserDefaults.standard.set(snapshotBlur, forKey: "snapshotBlur") }
    }

    var customTop: Color {
        didSet { Self.save(customTop, key: "customTop") }
    }

    var customBottom: Color {
        didSet { Self.save(customBottom, key: "customBottom") }
    }

    var customLyric: Color {
        didSet { Self.save(customLyric, key: "customLyric") }
    }

    /// 当前主题的颜色；"默认"时为 nil，用系统颜色
    var themeColors: ThemeColors? {
        switch windowTheme {
        case .system:
            return nil
        case .cover:
            return AlbumArt.shared.themeColors
        case .sakura:
            return ThemeColors(top: Color(hex: 0xFFE6EE), bottom: Color(hex: 0xEED9F7),
                               current: Color(hex: 0xB0245B), other: Color(hex: 0x8E6A7A),
                               accent: [Color(hex: 0xF0628E), Color(hex: 0xA66CE0)])
        case .night:
            return ThemeColors(top: Color(hex: 0x1B1F3B), bottom: Color(hex: 0x3A2259),
                               current: .white, other: Color.white.opacity(0.55),
                               accent: [Color(hex: 0x5AD1FF), Color(hex: 0xB07CFF)])
        case .mint:
            return ThemeColors(top: Color(hex: 0xE3F7EF), bottom: Color(hex: 0xCDEBF5),
                               current: Color(hex: 0x11665A), other: Color(hex: 0x5A8F88),
                               accent: [Color(hex: 0x2EC4A0), Color(hex: 0x3A9BDC)])
        case .custom:
            if customFill == .image {
                return WallpaperSnapshot.shared.colors   // 还没有图片时为 nil，用系统颜色
            }
            return ThemeColors(top: customTop, bottom: customTop,
                               current: customLyric, other: customLyric.opacity(0.6),
                               accent: [customLyric.opacity(0.6), customLyric])
        }
    }

    // MARK: - 同步

    /// 歌词提前多少秒出现（歌手开口前就先看到）
    var leadTime: Double {
        didSet { UserDefaults.standard.set(leadTime, forKey: "leadTime") }
    }

    // MARK: - AI（实验功能）

    /// 用 AI 听歌，校准每句歌词的时间
    var aiAlign: Bool {
        didSet { UserDefaults.standard.set(aiAlign, forKey: "aiAlign") }
    }

    /// AI 用哪个引擎跑：Python（PinkanaLab）还是 Pinkana 自己（原生，测试中）
    var aiEngine: AIEngine {
        didSet { UserDefaults.standard.set(aiEngine.rawValue, forKey: "aiEngine") }
    }

    /// 卡拉 OK：唱到哪个字，哪个字变色（需要 AI 校准）
    var karaoke: Bool {
        didSet { UserDefaults.standard.set(karaoke, forKey: "karaoke") }
    }

    // MARK: - 桌面歌词外观

    var fontDesign: LyricsFont {
        didSet { UserDefaults.standard.set(fontDesign.rawValue, forKey: "fontDesign") }
    }

    var fontSize: Double {
        didSet { UserDefaults.standard.set(fontSize, forKey: "fontSize") }
    }

    /// 在屏幕上的高度：0 = 最底部，1 = 最顶部
    var verticalPosition: Double {
        didSet { UserDefaults.standard.set(verticalPosition, forKey: "verticalPosition") }
    }

    /// 桌面歌词左右偏移（相对屏幕正中间，单位：点）
    var horizontalOffset: Double {
        didSet { UserDefaults.standard.set(horizontalOffset, forKey: "horizontalOffset") }
    }

    /// 描边粗细，0 = 不描边
    var strokeWidth: Double {
        didSet { UserDefaults.standard.set(strokeWidth, forKey: "strokeWidth") }
    }

    /// 是否显示半透明底色（背景太花时用）
    var showBackground: Bool {
        didSet { UserDefaults.standard.set(showBackground, forKey: "showBackground") }
    }

    /// 聚焦效果：正在唱的那句清楚，其他句子淡一点、模糊一点
    var focusEffect: Bool {
        didSet { UserDefaults.standard.set(focusEffect, forKey: "focusEffect") }
    }

    /// 卡拉 OK 高亮颜色用哪种：跟着主题，还是自己选
    var highlightMode: HighlightMode {
        didSet { UserDefaults.standard.set(highlightMode.rawValue, forKey: "highlightMode") }
    }

    /// 自己选的卡拉 OK 颜色（主窗口和桌面歌词共用）
    var karaokeColor: Color {
        didSet { Self.save(karaokeColor, key: "karaokeColor") }
    }

    /// 唱过的字实际用的颜色
    var highlightColor: Color {
        switch highlightMode {
        case .custom: karaokeColor
        case .cover: AlbumArt.shared.color ?? themeColors?.accent.first ?? .pink
        case .theme: themeColors?.accent.first ?? .pink
        }
    }

    var textColor: Color {
        didSet { Self.save(textColor, key: "textColor") }
    }

    var strokeColor: Color {
        didSet { Self.save(strokeColor, key: "strokeColor") }
    }

    var backgroundColor: Color {
        didSet { Self.save(backgroundColor, key: "backgroundColor") }
    }

    // MARK: - 读取保存的设置（第一次打开时用默认值）

    init() {
        let d = UserDefaults.standard
        showFurigana     = d.object(forKey: "showFurigana") as? Bool ?? true
        rubyStyle        = RubyStyle(rawValue: d.string(forKey: "rubyStyle") ?? "") ?? .inline
        showTranslation  = d.object(forKey: "showTranslation") as? Bool ?? false
        translationTarget = TranslationTarget(rawValue: d.string(forKey: "translationTarget") ?? "") ?? .auto
        desktopEnabled   = d.object(forKey: "desktopEnabled") as? Bool ?? true
        desktopLocked    = d.object(forKey: "desktopLocked") as? Bool ?? true
        leadTime         = d.object(forKey: "leadTime") as? Double ?? 0.5
        aiAlign          = d.object(forKey: "aiAlign") as? Bool ?? false
        karaoke          = d.object(forKey: "karaoke") as? Bool ?? true
        focusEffect      = d.object(forKey: "focusEffect") as? Bool ?? true
        // 没选过的话：装了模型就用原生，没装但有 PinkanaLab 就用 Python
        aiEngine         = AIEngine(rawValue: d.string(forKey: "aiEngine") ?? "")
                           ?? (AIAligner.isInstalled && !ModelStore.isInstalled ? .python : .native)
        windowTheme      = WindowTheme(rawValue: d.string(forKey: "windowTheme") ?? "") ?? .cover
        customFill       = CustomFill(rawValue: d.string(forKey: "customFill") ?? "") ?? .color
        customOpacity    = d.object(forKey: "customOpacity") as? Double ?? 1
        snapshotBlur     = d.object(forKey: "snapshotBlur") as? Double ?? 12
        customTop        = Self.loadColor("customTop") ?? Color(hex: 0xFFF4E0)
        customBottom     = Self.loadColor("customBottom") ?? Color(hex: 0xFFD8C2)
        customLyric      = Self.loadColor("customLyric") ?? Color(hex: 0x8A3B12)
        fontDesign       = LyricsFont(rawValue: d.string(forKey: "fontDesign") ?? "") ?? .standard
        fontSize         = d.object(forKey: "fontSize") as? Double ?? 32
        verticalPosition = d.object(forKey: "verticalPosition") as? Double ?? 0.08
        horizontalOffset = d.object(forKey: "horizontalOffset") as? Double ?? 0
        strokeWidth      = d.object(forKey: "strokeWidth") as? Double ?? 1.0
        showBackground   = d.object(forKey: "showBackground") as? Bool ?? false
        textColor        = Self.loadColor("textColor") ?? .white
        karaokeColor     = Self.loadColor("karaokeColor") ?? Color(hex: 0x4FC3F7)
        // 以前自己选过颜色的，继续用自己的颜色
        highlightMode    = HighlightMode(rawValue: d.string(forKey: "highlightMode") ?? "")
                           ?? (d.object(forKey: "karaokeColor") != nil ? .custom : .theme)
        strokeColor      = Self.loadColor("strokeColor") ?? .black
        backgroundColor  = Self.loadColor("backgroundColor") ?? Color.black.opacity(0.35)
    }

    // MARK: - 颜色的保存和读取（存成 红、绿、蓝、透明度 四个数字）

    private static func save(_ color: Color, key: String) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .white
        let parts = [ns.redComponent, ns.greenComponent, ns.blueComponent, ns.alphaComponent]
            .map { Double($0) }
        UserDefaults.standard.set(parts, forKey: key)
    }

    private static func loadColor(_ key: String) -> Color? {
        guard let c = UserDefaults.standard.array(forKey: key) as? [Double], c.count == 4 else {
            return nil
        }
        return Color(.sRGB, red: c[0], green: c[1], blue: c[2], opacity: c[3])
    }
}

/// AI 引擎
/// 卡拉 OK 高亮颜色
enum HighlightMode: String, CaseIterable, Identifiable {
    case theme, cover, custom
    var id: String { rawValue }

    @MainActor
    var title: String {
        switch self {
        case .theme: tr("跟着主题", "Match theme")
        case .cover: tr("跟着封面", "Match album art")
        case .custom: tr("自己选", "Custom")
        }
    }
}

enum AIEngine: String, CaseIterable, Identifiable {
    case python, native
    var id: String { rawValue }

    @MainActor
    var title: String {
        switch self {
        case .python: tr("Python（PinkanaLab）", "Python (PinkanaLab)")
        case .native: tr("原生（推荐）", "Native (recommended)")
        }
    }
}
