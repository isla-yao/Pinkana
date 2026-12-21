import Foundation

/// 歌词里的一行
struct LyricLine: Identifiable, Equatable {
    let id = UUID()
    let time: Double   // 这一行开始的时间（秒）
    let text: String
}

/// 解析 LRC 格式，例如 "[01:23.45]这一行的歌词"
enum LRCParser {
    static func parse(_ content: String) -> [LyricLine] {
        let pattern = #"\[(\d{1,2}):(\d{1,2}(?:[.:]\d{1,3})?)\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }

        var lines: [LyricLine] = []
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
                lines.append(LyricLine(time: minutes * 60 + seconds, text: text))
            }
        }
        return lines.sorted { $0.time < $1.time }
    }

    /// 找出某个时间点正在唱的那一行
    static func currentIndex(in lines: [LyricLine], at time: Double) -> Int? {
        lines.lastIndex { $0.time <= time }
    }
}
