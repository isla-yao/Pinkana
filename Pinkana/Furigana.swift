import Foundation

/// 歌词里的一小段：base 是原文，reading 是要标的读音（nil = 不用标）
struct RubySegment: Hashable {
    let base: String
    let reading: String?
}

/// 给歌词注音：日文汉字标平假名，中文汉字标带声调的拼音
/// 都使用 macOS 自带的分词和读音，不需要联网
@MainActor
enum Furigana {
    /// 同一句歌词只算一次，之后直接用结果
    private static var cache: [String: [RubySegment]] = [:]

    /// 有平假名或片假名的句子当作日文
    static func isJapanese(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) }
    }

    /// 有汉字、没有假名的句子当作中文
    static func isChinese(_ text: String) -> Bool {
        !isJapanese(text) && text.contains { isKanji($0) }
    }

    static func annotate(_ text: String) -> [RubySegment] {
        if let cached = cache[text] { return cached }

        let result: [RubySegment]
        if isJapanese(text) {
            result = annotateJapanese(text)
        } else if isChinese(text) {
            result = annotateChinese(text)
        } else {
            result = [RubySegment(base: text, reading: nil)]
        }

        cache[text] = result
        return result
    }

    // MARK: - 日文：汉字标平假名

    private static func annotateJapanese(_ text: String) -> [RubySegment] {
        let ns = text as NSString
        let tokenizer = CFStringTokenizerCreate(
            nil, text as CFString, CFRange(location: 0, length: ns.length),
            kCFStringTokenizerUnitWordBoundary, Locale(identifier: "ja") as CFLocale
        )

        var result: [RubySegment] = []
        var lastEnd = 0
        var tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)

        while !tokenType.isEmpty {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)

            // 两个词之间的空格、符号原样保留
            if range.location > lastEnd {
                let gap = ns.substring(with: NSRange(location: lastEnd, length: range.location - lastEnd))
                result.append(RubySegment(base: gap, reading: nil))
            }

            let surface = ns.substring(with: NSRange(location: range.location, length: range.length))
            if containsKanji(surface),
               let latin = CFStringTokenizerCopyCurrentTokenAttribute(
                    tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String,
               let hiragana = latinToHiragana(latin) {
                result.append(contentsOf: split(surface: surface, reading: hiragana))
            } else {
                result.append(RubySegment(base: surface, reading: nil))
            }

            lastEnd = range.location + range.length
            tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
        }

        if lastEnd < ns.length {
            result.append(RubySegment(base: ns.substring(from: lastEnd), reading: nil))
        }
        return result
    }

    /// 只把读音标在汉字上，送假名不重复标
    /// 例如「隠して」读音「かくして」→「隠」标「かく」，「して」不标
    private static func split(surface: String, reading: String) -> [RubySegment] {
        let s = Array(surface)
        let r = Array(reading)

        var head = 0
        while head < s.count, head < r.count, !isKanji(s[head]), toHiragana(s[head]) == r[head] {
            head += 1
        }
        var tail = 0
        while tail < s.count - head, tail < r.count - head,
              !isKanji(s[s.count - 1 - tail]),
              toHiragana(s[s.count - 1 - tail]) == r[r.count - 1 - tail] {
            tail += 1
        }

        var segments: [RubySegment] = []
        if head > 0 {
            segments.append(RubySegment(base: String(s[..<head]), reading: nil))
        }
        let middleBase = String(s[head..<(s.count - tail)])
        let middleReading = String(r[head..<(r.count - tail)])
        if !middleBase.isEmpty {
            segments.append(RubySegment(base: middleBase, reading: middleReading.isEmpty ? nil : middleReading))
        }
        if tail > 0 {
            segments.append(RubySegment(base: String(s[(s.count - tail)...]), reading: nil))
        }
        return segments
    }

    private static func latinToHiragana(_ latin: String) -> String? {
        var text = latin.lowercased()
        let macrons = ["ā": "aa", "ī": "ii", "ū": "uu", "ē": "ei", "ō": "ou",
                       "â": "aa", "î": "ii", "û": "uu", "ê": "ei", "ô": "ou"]
        for (from, to) in macrons {
            text = text.replacingOccurrences(of: from, with: to)
        }
        guard let hiragana = text.applyingTransform(.latinToHiragana, reverse: false) else { return nil }
        if hiragana.range(of: "[a-z]", options: .regularExpression) != nil { return nil }
        return hiragana
    }

    // MARK: - 中文：每个汉字标拼音

    /// 先按"词"取拼音（多音字更准，例如"银行"的"行"读 háng），对不上时再按单字取
    private static func annotateChinese(_ text: String) -> [RubySegment] {
        let ns = text as NSString
        let tokenizer = CFStringTokenizerCreate(
            nil, text as CFString, CFRange(location: 0, length: ns.length),
            kCFStringTokenizerUnitWordBoundary, Locale(identifier: "zh-Hans") as CFLocale
        )

        var result: [RubySegment] = []

        func appendPlain(_ piece: String) {
            // 连续不用注音的字合成一段
            if let last = result.last, last.reading == nil {
                result[result.count - 1] = RubySegment(base: last.base + piece, reading: nil)
            } else {
                result.append(RubySegment(base: piece, reading: nil))
            }
        }

        var lastEnd = 0
        var tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)

        while !tokenType.isEmpty {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            if range.location > lastEnd {
                appendPlain(ns.substring(with: NSRange(location: lastEnd, length: range.location - lastEnd)))
            }

            let surface = ns.substring(with: NSRange(location: range.location, length: range.length))
            let latin = CFStringTokenizerCopyCurrentTokenAttribute(
                tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String
            let syllables = latin?.split(separator: " ").map(String.init) ?? []
            let hanCount = surface.filter { isKanji($0) }.count

            var index = 0
            for char in surface {
                guard isKanji(char) else {
                    appendPlain(String(char))
                    continue
                }
                var reading: String? = syllables.count == hanCount ? syllables[index] : nil
                index += 1
                // 词里取不到带声调的拼音时，改用单字读音
                if reading == nil || !hasToneMark(reading!) {
                    reading = String(char).applyingTransform(.mandarinToLatin, reverse: false) ?? reading
                }
                result.append(RubySegment(base: String(char), reading: reading))
            }

            lastEnd = range.location + range.length
            tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
        }

        if lastEnd < ns.length {
            appendPlain(ns.substring(from: lastEnd))
        }
        return result
    }

    private static func hasToneMark(_ syllable: String) -> Bool {
        syllable.folding(options: .diacriticInsensitive, locale: nil) != syllable
    }

    // MARK: - 小工具

    private static func isKanji(_ c: Character) -> Bool {
        c.unicodeScalars.contains {
            (0x4E00...0x9FFF).contains($0.value)      // 常用汉字
            || (0x3400...0x4DBF).contains($0.value)   // 扩展汉字
            || $0.value == 0x3005                     // 々
        }
    }

    private static func containsKanji(_ text: String) -> Bool {
        text.contains { isKanji($0) }
    }

    /// 片假名转成平假名，用来和读音比较
    private static func toHiragana(_ c: Character) -> Character {
        guard let scalar = c.unicodeScalars.first,
              (0x30A1...0x30F6).contains(scalar.value),
              let converted = Unicode.Scalar(scalar.value - 0x60)
        else { return c }
        return Character(converted)
    }
}
