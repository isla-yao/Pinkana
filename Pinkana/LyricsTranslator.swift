import SwiftUI
import Observation
import Translation
import NaturalLanguage

/// macOS 自带翻译：任何语言的歌词翻成选定的语言（同一句只翻译一次）
@MainActor
@Observable
final class LyricsTranslator {
    /// 原文 → 译文
    private(set) var translations: [String: String] = [:]
    private(set) var errorMessage: String?
    /// 翻译任务的设置；每次改动都会让翻译任务跑一次
    private(set) var config: TranslationSession.Configuration?

    private var pending: [String] = []
    /// 现在是从哪种语言翻成哪种语言，例如 "ja>zh-Hans"
    private var currentKey: String?

    /// 优先用歌词文件自带的翻译，没有再用机器翻译
    func translation(for line: LyricLine) -> String? {
        line.translation ?? translations[line.text]
    }

    func usesMachineTranslation(_ lines: [LyricLine]) -> Bool {
        lines.contains { $0.translation == nil && translations[$0.text] != nil }
    }

    /// 把没有自带翻译的句子排进待翻译列表（日文、中文歌都可以）
    func request(for lines: [LyricLine], target: TranslationTarget) {
        let source = Self.detectLanguage(lines)
        let targetCode = target.languageCode(source: source)
        guard targetCode != source else { return }   // 歌词本来就是目标语言，不用翻译

        // 语言换了，之前的译文作废
        let key = "\(source ?? "auto")>\(targetCode)"
        if key != currentKey {
            currentKey = key
            translations = [:]
            config = nil
        }

        let texts = Set(
            lines.filter { $0.translation == nil && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
                .map(\.text)
        ).filter { translations[$0] == nil }
        guard !texts.isEmpty else { return }

        pending = Array(texts)
        if config == nil {
            config = TranslationSession.Configuration(
                source: source.map { Locale.Language(identifier: $0) },
                target: Locale.Language(identifier: targetCode)
            )
        } else {
            config?.invalidate()
        }
    }

    /// 判断歌词是什么语言：有假名 → 日文；其他（中文简繁、英语、西班牙语……）用系统的语言识别
    private static func detectLanguage(_ lines: [LyricLine]) -> String? {
        let all = lines.map(\.text).joined(separator: "\n")
        if Furigana.isJapanese(all) { return "ja" }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(all)
        guard let language = recognizer.dominantLanguage, language != .undetermined else {
            return Furigana.isChinese(all) ? "zh-Hans" : nil
        }
        switch language {
        case .simplifiedChinese: return "zh-Hans"
        case .traditionalChinese: return "zh-Hant"
        case .portuguese: return "pt-BR"
        default: return language.rawValue
        }
    }

    func takePending() async -> [String] {
        defer { pending = [] }
        return pending
    }

    func store(_ pairs: [(String, String)]) async {
        for (original, translated) in pairs {
            translations[original] = translated
        }
        errorMessage = nil
    }

    func fail(_ message: String) async {
        errorMessage = message
    }
}

/// 把翻译任务挂到界面上（macOS 的翻译功能必须依附在一个界面上运行）
struct TranslationRunner: ViewModifier {
    let translator: LyricsTranslator

    func body(content: Content) -> some View {
        content.translationTask(translator.config) { session in
            let texts = await translator.takePending()
            guard !texts.isEmpty else { return }
            let requests = texts.map {
                TranslationSession.Request(sourceText: $0, clientIdentifier: $0)
            }
            do {
                let responses = try await session.translations(from: requests)
                let pairs = responses.compactMap { response in
                    response.clientIdentifier.map { ($0, response.targetText) }
                }
                await translator.store(pairs)
            } catch {
                await translator.fail(error.localizedDescription)
            }
        }
    }
}
