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
    /// 假名夹在两个汉字中间也能分开：「辿り着く」→「辿」たど・り・「着」つ・く
    private static func split(surface: String, reading: String) -> [RubySegment] {
        // 1. 按"连续的汉字 / 连续的假名"分块
        var runs: [(text: String, isKanji: Bool)] = []
        for char in surface {
            let kanji = isKanji(char)
            if let last = runs.last, last.isKanji == kanji {
                runs[runs.count - 1].text.append(char)
            } else {
                runs.append((String(char), kanji))
            }
        }

        // 2. 假名块原样去读音里对位，汉字块就是夹在中间的那部分读音
        var pattern = "^"
        for run in runs {
            if run.isKanji {
                pattern += "(.+?)"
            } else {
                pattern += NSRegularExpression.escapedPattern(for: String(run.text.map(toHiragana)))
            }
        }
        pattern += "$"

        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: reading, range: NSRange(reading.startIndex..., in: reading)) {
            var segments: [RubySegment] = []
            var group = 1
            for run in runs {
                if run.isKanji, let range = Range(match.range(at: group), in: reading) {
                    segments.append(RubySegment(base: run.text, reading: String(reading[range])))
                    group += 1
                } else {
                    segments.append(RubySegment(base: run.text, reading: nil))
                }
            }
            return segments
        }

        // 3. 对不上（例如读音特殊）就整块标
        return simpleSplit(surface: surface, reading: reading)
    }

    /// 只去掉开头和结尾的送假名，中间整块标读音
    private static func simpleSplit(surface: String, reading: String) -> [RubySegment] {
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
        // 多音字词表查到的读音：第几个字 → 拼音
        let fixed = Polyphones.readings(for: Array(text))
        var charIndex = 0

        func appendPlain(_ piece: String) {
            charIndex += piece.count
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
                // 多音字词表优先
                if let fix = fixed[charIndex] {
                    result.append(RubySegment(base: String(char), reading: fix))
                    charIndex += 1
                    continue
                }
                // 词里取不到带声调的拼音时，改用单字读音
                if reading == nil || !hasToneMark(reading!) {
                    reading = String(char).applyingTransform(.mandarinToLatin, reverse: false) ?? reading
                }
                result.append(RubySegment(base: String(char), reading: reading))
                charIndex += 1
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

/// 常见多音字词表：系统自动转拼音容易读错的词，按词组固定读音
/// 想加新的词，照格式往下加一行就行："词": ["拼", "音"]
enum Polyphones {
    static let table: [String: [String]] = [
        // 长：zhǎng / cháng
        "长得": ["zhǎng", "de"], "长大": ["zhǎng", "dà"], "成长": ["chéng", "zhǎng"],
        "生长": ["shēng", "zhǎng"], "长出": ["zhǎng", "chū"], "长成": ["zhǎng", "chéng"],
        "长相": ["zhǎng", "xiàng"], "长辈": ["zhǎng", "bèi"], "校长": ["xiào", "zhǎng"],
        "长久": ["cháng", "jiǔ"], "漫长": ["màn", "cháng"],
        "增长": ["zēng", "zhǎng"], "家长": ["jiā", "zhǎng"], "队长": ["duì", "zhǎng"],
        "班长": ["bān", "zhǎng"], "船长": ["chuán", "zhǎng"], "首长": ["shǒu", "zhǎng"],
        "长高": ["zhǎng", "gāo"], "长满": ["zhǎng", "mǎn"], "长了": ["zhǎng", "le"],
        "长空": ["cháng", "kōng"], "长夜": ["cháng", "yè"], "长街": ["cháng", "jiē"],
        "长河": ["cháng", "hé"], "长发": ["cháng", "fà"], "长风": ["cháng", "fēng"],
        "长路": ["cháng", "lù"], "长眠": ["cháng", "mián"], "长叹": ["cháng", "tàn"],
        "悠长": ["yōu", "cháng"], "绵长": ["mián", "cháng"], "延长": ["yán", "cháng"],
        "长相思": ["cháng", "xiāng", "sī"], "天长地久": ["tiān", "cháng", "dì", "jiǔ"],
        // 觉：jué / jiào
        "觉得": ["jué", "de"], "感觉": ["gǎn", "jué"], "觉醒": ["jué", "xǐng"],
        "睡觉": ["shuì", "jiào"], "午觉": ["wǔ", "jiào"],
        // 重：chóng / zhòng
        "重新": ["chóng", "xīn"], "重来": ["chóng", "lái"], "重逢": ["chóng", "féng"],
        "重复": ["chóng", "fù"], "重生": ["chóng", "shēng"], "重叠": ["chóng", "dié"],
        "重温": ["chóng", "wēn"], "重要": ["zhòng", "yào"], "沉重": ["chén", "zhòng"],
        // 还：hái / huán
        "还是": ["hái", "shì"], "还有": ["hái", "yǒu"], "还在": ["hái", "zài"],
        "还要": ["hái", "yào"], "还会": ["hái", "huì"], "还能": ["hái", "néng"],
        "归还": ["guī", "huán"], "还给": ["huán", "gěi"], "偿还": ["cháng", "huán"],
        // 得：dé / de / děi
        "得到": ["dé", "dào"], "记得": ["jì", "de"], "懂得": ["dǒng", "de"],
        "值得": ["zhí", "de"], "舍得": ["shě", "de"], "晓得": ["xiǎo", "de"],
        // 了：le / liǎo
        "了解": ["liǎo", "jiě"], "了不起": ["liǎo", "bù", "qǐ"], "受不了": ["shòu", "bù", "liǎo"],
        "忘不了": ["wàng", "bù", "liǎo"], "少不了": ["shǎo", "bù", "liǎo"], "为了": ["wèi", "le"],
        // 为：wèi / wéi
        "因为": ["yīn", "wèi"], "为什么": ["wèi", "shén", "me"], "为你": ["wèi", "nǐ"],
        "为我": ["wèi", "wǒ"], "成为": ["chéng", "wéi"], "以为": ["yǐ", "wéi"],
        "认为": ["rèn", "wéi"], "作为": ["zuò", "wéi"], "化为": ["huà", "wéi"],
        // 着：zhe / zháo / zhuó
        "着急": ["zháo", "jí"], "睡着": ["shuì", "zháo"], "着迷": ["zháo", "mí"],
        "着火": ["zháo", "huǒ"], "执着": ["zhí", "zhuó"],
        // 的：de / dí / dì
        "的确": ["dí", "què"], "目的": ["mù", "dì"],
        // 其他
        "曾经": ["céng", "jīng"], "不曾": ["bù", "céng"], "未曾": ["wèi", "céng"],
        "朝阳": ["zhāo", "yáng"], "朝着": ["cháo", "zhe"],
        "无数": ["wú", "shù"], "数不清": ["shǔ", "bù", "qīng"],
        "空白": ["kòng", "bái"], "差不多": ["chà", "bu", "duō"], "差点": ["chà", "diǎn"],
        "倒影": ["dào", "yǐng"], "倒下": ["dǎo", "xià"],
        "爱好": ["ài", "hào"], "好奇": ["hào", "qí"],
        "种下": ["zhòng", "xià"], "播种": ["bō", "zhǒng"],
        "快乐": ["kuài", "lè"], "音乐": ["yīn", "yuè"],
        "头发": ["tóu", "fa"], "白发": ["bái", "fà"],
        "单薄": ["dān", "bó"], "降落": ["jiàng", "luò"],
    ]

    /// 不在词表里时，这些字的默认读音（系统对它们的判断很不稳定）
    static let defaults: [Character: String] = [
        "长": "cháng",
    ]

    private static let longest = table.keys.map(\.count).max() ?? 1

    /// 在一句歌词里找词表里的词（优先最长的词），返回：第几个字 → 拼音
    static func readings(for chars: [Character]) -> [Int: String] {
        var result: [Int: String] = [:]
        var i = 0
        while i < chars.count {
            var matched = 0
            for length in stride(from: min(longest, chars.count - i), through: 2, by: -1) {
                let word = String(chars[i..<(i + length)])
                if let pinyin = table[word], pinyin.count == length {
                    for (offset, syllable) in pinyin.enumerated() { result[i + offset] = syllable }
                    matched = length
                    break
                }
            }
            if matched == 0, let fallback = defaults[chars[i]] {
                result[i] = fallback
            }
            i += max(matched, 1)
        }
        return result
    }
}
