import Foundation

/// 歌词里的一行
struct LyricLine: Identifiable, Equatable {
    let id = UUID()
    let time: Double            // 这一行开始的时间（秒）
    let text: String            // 原文
    var translation: String? = nil   // 翻译（双语歌词才有）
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
