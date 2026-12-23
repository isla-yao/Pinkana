import Foundation

/// 歌词里的一行
struct LyricLine: Identifiable, Equatable {
    let id = UUID()
    var time: Double            // 这一行开始的时间（秒）；AI 校准后会换成更准的时间
    let text: String            // 原文
    var translation: String? = nil   // 翻译（双语歌词才有）
    var words: [TimedWord]? = nil    // AI 算出的每个词的时间（逐字高亮用）
    var readingFixes: [ReadingFix] = []   // AI 听出来、和词典不一样的读音

    /// 到 time 这一刻，这句已经唱到第几个字（可以是小数：3.4 = 第 4 个字唱了 40%）
    /// 没有逐字时间就是 nil。每个字在自己唱的那段时间里，从左到右慢慢变色
    /// deadline：下一句开始的时间。AI 给的字的时间往后拖时，按比例压缩，保证下一句开始前盖满
    func sungProgress(at time: Double, deadline: Double? = nil) -> Double? {
        guard let words, !words.isEmpty else { return nil }

        // 每个词什么时候开始变色：AI 对拖长的音常常判断得太晚，
        // 所以前一个词唱完以后，最多等 0.15 秒就开始
        var begins: [Double] = []
        for (k, word) in words.enumerated() {
            var begin = word.start
            if k > 0 { begin = min(begin, words[k - 1].end + 0.15) }
            begins.append(max(begin - 0.05, k > 0 ? begins[k - 1] : -.infinity))
        }
        var lastFinish = max(words[words.count - 1].end, words[words.count - 1].start + 0.8)

        // 这句的字被算到了下一句开始之后：整句按比例压缩进 [第一个字, 下一句开始前 0.25 秒]
        if let deadline, let first = begins.first {
            let limit = deadline - 0.25
            if limit > first, lastFinish > limit {
                let span = lastFinish - first
                let scale = (limit - first) / span
                begins = begins.map { first + ($0 - first) * scale }
                lastFinish = limit
            }
        }

        var progress = 0.0
        for (k, word) in words.enumerated() {
            let begin = begins[k]
            guard time >= begin else { break }
            // 这个词唱多久：到下一个词开始为止；最后一个词按拖长音算
            let finish = k + 1 < words.count ? begins[k + 1] : lastFinish
            let duration = min(max(finish - begin, 0.08), 2.5)
            let fraction = min((time - begin) / duration, 1)
            progress = Double(word.from) + Double(word.upTo - word.from) * fraction
            if fraction < 1 { break }
        }
        return progress
    }

    /// 这句大约什么时候唱完（最后一个词拖长音也算进去）
    var sungUntil: Double? {
        guard let last = words?.last else { return nil }
        return max(last.end, last.start + 0.8) + 0.2
    }
}

/// AI 听音校对出来的读音：原文第 from 到 upTo 个字，实际唱的是 reading
struct ReadingFix: Equatable, Codable {
    let from: Int
    let upTo: Int
    let reading: String
}

/// 一个词：在原文里从第几个字到第几个字，什么时候开始、结束
struct TimedWord: Equatable, Codable {
    let from: Int       // 原文里的起始位置（第几个字符）
    let upTo: Int       // 结束位置（不含）
    let start: Double
    let end: Double
}

/// 解析 LRC 格式，例如 "[01:23.45]这一行的歌词"
enum LRCParser {
    static func parse(_ content: String) -> [LyricLine] {
        let pattern = #"\[(\d{1,2}):(\d{1,2}(?:[.:]\d{1,3})?)\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }

        // 1. 先把每一行拆成（时间, 文字）
        var entries: [(time: Double, text: String)] = []
        for raw in content.components(separatedBy: .newlines) {
            let ns = raw as NSString
            let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
            guard let last = matches.last else { continue }   // 没有时间戳的行（如 [ar:歌手]）跳过

            let text = ns.substring(from: last.range.location + last.range.length)
                .trimmingCharacters(in: .whitespaces)

            // 一行可能有多个时间戳，例如副歌重复：[00:30.00][01:45.00]歌词
            for match in matches {
                let minutes = Double(ns.substring(with: match.range(at: 1))) ?? 0
                let secondsText = ns.substring(with: match.range(at: 2))
                    .replacingOccurrences(of: ":", with: ".")
                let seconds = Double(secondsText) ?? 0
                entries.append((minutes * 60 + seconds, text))
            }
        }

        // 2. 同一个时间出现两行，就是"原文 + 翻译"的双语歌词
        var order: [Double] = []
        var groups: [Double: [String]] = [:]
        for entry in entries {
            if groups[entry.time] == nil {
                order.append(entry.time)
                groups[entry.time] = []
            }
            groups[entry.time]?.append(entry.text)
        }

        var lines: [LyricLine] = []
        for time in order {
            let texts = (groups[time] ?? []).filter { !$0.isEmpty }
            guard texts.count >= 2 else {
                lines.append(LyricLine(time: time, text: texts.first ?? ""))
                continue
            }
            // 有假名的那行是日文原文，其余的当作翻译；都没有假名就以第一行为原文
            let originalIndex = texts.firstIndex { hasKana($0) } ?? 0
            var others = texts
            let original = others.remove(at: originalIndex)
            lines.append(LyricLine(time: time, text: original, translation: others.joined(separator: " ")))
        }

        return lines.sorted { $0.time < $1.time }
    }

    /// 找出某个时间点正在唱的那一行
    static func currentIndex(in lines: [LyricLine], at time: Double) -> Int? {
        lines.lastIndex { $0.time <= time }
    }

    private static func hasKana(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) }
    }
}
