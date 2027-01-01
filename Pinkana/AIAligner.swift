import Foundation
import CryptoKit
import Observation

/// AI 校准：用 Core ML 运行对齐模型，听歌找出每句、每个字实际唱出来的时间，并校对读音。全部在本机运行
@MainActor
@Observable
final class AIAligner {
    enum Status: Equatable {
        case idle
        case running
        case done
        case failed(String)
    }

    private(set) var status: Status = .idle
    /// AI 正在做什么，例如"进度 12/28"
    private(set) var progress = ""
    /// 这首歌 AI 改了几处读音
    private(set) var fixCount = 0

    /// 开发用的文件夹：存在的话，读音比对记录会写到这里（普通用户没有这个文件夹，什么都不写）
    static var labFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("PinkanaLab", isDirectory: true)
    }

    /// 算好的结果存在这里，同一首歌、同一份歌词只算一次
    private let cacheFolder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("Pinkana/AlignedNative", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    // MARK: - 校准

    /// 返回校准过的歌词（每句的时间换成 AI 听到的，并带上每个词的时间）；做不了就返回 nil
    func align(song: NowPlaying, lines: [LyricLine]) async -> [LyricLine]? {
        let allText = lines.map(\.text).joined()
        guard let lang = Self.language(of: allText) else { return nil }

        let cacheURL = cacheFolder.appendingPathComponent(cacheKey(song: song, lines: lines) + ".json")

        // 算过就直接用
        if let data = try? Data(contentsOf: cacheURL), let output = try? JSONDecoder().decode(AlignOutput.self, from: data) {
            status = .done
            fixCount = Self.changedCount(output)
            return apply(output, to: lines)
        }

        guard NativeAligner.isModelInstalled else {
            status = .failed(tr("还没有下载 AI 模型（设置 → AI）", "AI model not downloaded yet (Settings → AI)"))
            return nil
        }
        status = .running
        progress = tr("准备中…", "Starting…")
        do {
            // AIAligner 只在主线程用，可以安全地交给后台的进度回调
            let output = try await NativeAligner.run(song: song, lines: lines, lang: lang) { text in
                Task { @MainActor in self.progress = text }
            }
            if let data = try? JSONEncoder().encode(output) { try? data.write(to: cacheURL) }
            status = .done
            fixCount = Self.changedCount(output)
            return apply(output, to: lines)
        } catch {
            status = .failed(tr("AI 校准失败：\(error.localizedDescription)", "AI timing failed: \(error.localizedDescription)"))
            return nil
        }
    }

    /// 用哪种办法切词：ja 日文、zh 中文、words 按单词切（英语、西语、法语、德语、韩语、俄语……）
    /// 泰语、阿拉伯语、印地语的字是连着写的，逐字变色会把字拆坏，先不支持
    private static func language(of text: String) -> String? {
        if Furigana.isJapanese(text) { return "ja" }
        var han = 0, words = 0, other = 0
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            switch scalar.value {
            case 0x3400...0x9FFF: han += 1
            case 0x0000...0x052F, 0x1E00...0x1FFF, 0xAC00...0xD7AF: words += 1   // 拉丁、希腊、西里尔、韩文
            default: other += 1
            }
        }
        guard han + words > other else { return nil }
        // 英文歌、韩文歌里常有「作词：某某」这样几个汉字，不能因此当成中文歌
        return han * 10 > words ? "zh" : "words"
    }

    /// 真正改掉的读音有几处（"保持原样"的不算）
    private static func changedCount(_ output: AlignOutput) -> Int {
        output.lines.reduce(0) { $0 + ($1.fixes ?? []).filter { $0.changed ?? true }.count }
    }

    /// 换歌时：不再等这首歌的结果（后台算完会存进缓存，下次直接用）
    func cancel() {
        if status == .running { status = .idle }
    }

    /// 重新开始一首歌时，清掉上一首的状态
    func reset() {
        cancel()
        status = .idle
        progress = ""
        fixCount = 0
    }

    // MARK: - 把结果套回歌词

    private func apply(_ output: AlignOutput, to lines: [LyricLine]) -> [LyricLine] {
        var result = lines
        for item in output.lines where result.indices.contains(item.index) {
            var line = result[item.index]
            let chars = Array(line.text)
            var cursor = 0
            var words: [TimedWord] = []

            // 每个词在原文里按顺序找位置
            for word in item.words {
                let target = Array(word.text)
                guard !target.isEmpty, let found = Self.find(target, in: chars, from: cursor) else { continue }
                words.append(TimedWord(from: found, upTo: found + target.count, start: word.start, end: word.end))
                cursor = found + target.count
            }
            // AI 听出来的读音：在原文里找到位置
            var fixes: [ReadingFix] = []
            var fixCursor = 0
            for fix in item.fixes ?? [] {
                let target = Array(fix.text)
                guard let found = Self.find(target, in: chars, from: fixCursor) else { continue }
                fixes.append(ReadingFix(from: found, upTo: found + target.count, reading: fix.reading))
                fixCursor = found + target.count
            }
            line.readingFixes = fixes

            guard let first = words.first else {
                result[item.index] = line
                continue
            }

            // AI 听到的开始时间和原来的差得不多，才换掉（防止 AI 偶尔出错）
            if abs(first.start - line.time) < 3 {
                line.time = first.start
            }
            line.words = words
            result[item.index] = line
        }

        // 时间顺序乱了就不用 AI 的时间（只保留逐字时间）
        let times = result.map(\.time)
        if zip(times, times.dropFirst()).contains(where: { $0 > $1 }) {
            for i in result.indices { result[i].time = lines[i].time }
        }
        return result
    }

    private static func find(_ target: [Character], in chars: [Character], from start: Int) -> Int? {
        guard target.count <= chars.count else { return nil }
        var i = start
        while i + target.count <= chars.count {
            if Array(chars[i..<(i + target.count)]) == target { return i }
            i += 1
        }
        return nil
    }

    /// 同一首歌文件 + 同一份歌词 → 同一个名字
    private func cacheKey(song: NowPlaying, lines: [LyricLine]) -> String {
        // v6：繁简字形（冰→氷）也能查读音了，以前的结果要重新算
        // （加英语、西语等时没有升版本号：日文、中文歌的算法没变，不用重新算）
        let raw = "v6\n" + song.fileURL.path + "\n" + lines.map { "\($0.time)\t\($0.text)" }.joined(separator: "\n")
        return SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - 和 Python 交换的数据

private struct AlignInput: Encodable {
    struct Line: Encodable {
        let time: Double
        let text: String
    }
    let audio: String
    let lang: String
    let lines: [Line]
}

/// AI 对齐的结果（也是缓存文件的格式）
nonisolated struct AlignOutput: Codable, Sendable {
    struct Word: Codable, Sendable {
        let text: String
        let start: Double
        let end: Double
    }
    struct Fix: Codable, Sendable {
        let text: String
        let reading: String
        /// true = AI 听出来和原来不一样；false = AI 确认原来的读音没错
        let changed: Bool?
    }
    struct Line: Codable, Sendable {
        let index: Int
        let words: [Word]
        let fixes: [Fix]?
    }
    let lines: [Line]
}
