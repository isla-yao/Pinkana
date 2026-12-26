import Foundation
import CryptoKit
import Observation

/// AI 校准（实验功能）：调用电脑上 ~/PinkanaLab 里装好的 AI 工具，
/// 听歌找出每句、每个词实际唱出来的时间。全部在本机运行。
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
    /// AI 正在做什么，例如"正在分离人声…""进度 12/28"
    private(set) var progress = ""
    /// 这首歌 AI 改了几处读音
    private(set) var fixCount = 0

    private var process: Process?
    /// AI 程序输出的所有文字（出错时存成 last_error.log）
    private var log = ""

    // MARK: - PinkanaLab 在哪里

    static var labFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("PinkanaLab", isDirectory: true)
    }
    static var python: URL { labFolder.appendingPathComponent(".venv/bin/python") }
    static var script: URL { labFolder.appendingPathComponent("pinkana_align.py") }

    /// 电脑上有没有装好 PinkanaLab
    static var isInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: python.path)
            && FileManager.default.fileExists(atPath: script.path)
    }

    /// 算好的结果存在这里，同一首歌、同一份歌词只算一次
    private let cacheFolder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("Pinkana/Aligned", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    /// 原生版的结果存在这里
    private let nativeCacheFolder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("Pinkana/AlignedNative", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    // MARK: - 校准

    /// 返回校准过的歌词（每句的时间换成 AI 听到的，并带上每个词的时间）；做不了就返回 nil
    func align(song: NowPlaying, lines: [LyricLine], native: Bool = false) async -> [LyricLine]? {
        let allText = lines.map(\.text).joined()
        let lang: String
        if Furigana.isJapanese(allText) {
            lang = "ja"
        } else if Furigana.isChinese(allText) {
            lang = "zh"
        } else {
            return nil   // 目前只支持日文和中文
        }

        // 原生版和 Python 版的结果分开存，方便对比
        let folder = native ? nativeCacheFolder : cacheFolder
        let cacheURL = folder.appendingPathComponent(cacheKey(song: song, lines: lines) + ".json")

        // 1. 算过就直接用
        if let data = try? Data(contentsOf: cacheURL), let output = try? JSONDecoder().decode(AlignOutput.self, from: data) {
            status = .done
            fixCount = Self.changedCount(output)
            return apply(output, to: lines)
        }

        // 原生版：Pinkana 自己运行 ONNX 模型
        if native {
            guard NativeAligner.isModelInstalled else {
                status = .failed(tr("没找到 Core ML 模型（PinkanaLab/coreml）", "Core ML model not found (PinkanaLab/coreml)"))
                return nil
            }
            status = .running
            progress = tr("准备中…", "Starting…")
            do {
                let output = try await NativeAligner.run(song: song, lines: lines, lang: lang) { [weak self] text in
                    Task { @MainActor in self?.progress = text }
                }
                if let data = try? JSONEncoder().encode(output) { try? data.write(to: cacheURL) }
                status = .done
                fixCount = Self.changedCount(output)
                return apply(output, to: lines)
            } catch {
                status = .failed(tr("原生 AI 失败：\(error.localizedDescription)", "Native AI failed: \(error.localizedDescription)"))
                return nil
            }
        }

        guard Self.isInstalled else {
            status = .failed(tr("没找到 PinkanaLab", "PinkanaLab not found"))
            return nil
        }

        // 2. 交给 PinkanaLab 里的 AI 去算
        status = .running
        progress = tr("准备中…", "Starting…")
        // 输入、输出、日志都放在 PinkanaLab 里，出错时方便查看
        let inputURL = Self.labFolder.appendingPathComponent("last_request.json")
        let outputURL = Self.labFolder.appendingPathComponent("last_result.json")
        try? FileManager.default.removeItem(at: outputURL)

        let input = AlignInput(audio: song.fileURL.path, lang: lang,
                               lines: lines.map { AlignInput.Line(time: $0.time, text: $0.text) })
        guard let inputData = try? JSONEncoder().encode(input), (try? inputData.write(to: inputURL)) != nil else {
            status = .failed(tr("写不了临时文件", "Couldn’t write a temporary file"))
            return nil
        }

        log = ""
        let exitCode = await run(arguments: [Self.script.path, inputURL.path, outputURL.path])
        process = nil

        guard exitCode == 0,
              let data = try? Data(contentsOf: outputURL),
              let output = try? JSONDecoder().decode(AlignOutput.self, from: data)
        else {
            if status == .running {
                // 把 AI 程序的完整输出存起来，方便找原因
                try? log.write(to: Self.labFolder.appendingPathComponent("last_error.log"), atomically: true, encoding: .utf8)
                let reason = log.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
                status = .failed(exitCode == 15
                    ? tr("已取消", "Cancelled")
                    : tr("AI 校准失败（\(exitCode)）：\(reason)", "AI timing failed (\(exitCode)): \(reason)"))
            }
            return nil
        }

        try? data.write(to: cacheURL)
        status = .done
        fixCount = Self.changedCount(output)
        return apply(output, to: lines)
    }

    /// 真正改掉的读音有几处（"保持原样"的不算）
    private static func changedCount(_ output: AlignOutput) -> Int {
        output.lines.reduce(0) { $0 + ($1.fixes ?? []).filter { $0.changed ?? true }.count }
    }

    /// 换歌时停掉正在跑的分析
    func cancel() {
        process?.terminate()
        process = nil
        if status == .running { status = .idle }
    }

    /// 重新开始一首歌时，清掉上一首的状态
    func reset() {
        cancel()
        status = .idle
        progress = ""
        fixCount = 0
    }

    // MARK: - 运行 Python

    private func run(arguments: [String]) async -> Int32 {
        let process = Process()
        process.executableURL = Self.python
        process.arguments = arguments
        process.currentDirectoryURL = Self.labFolder

        // 从 App 里启动时没有终端的环境，要自己告诉它 ffmpeg 等工具在哪里
        var env = ProcessInfo.processInfo.environment
        let venvBin = Self.labFolder.appendingPathComponent(".venv/bin").path
        env["PATH"] = [venvBin, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"].joined(separator: ":")
        env["PYTHONUNBUFFERED"] = "1"
        process.environment = env

        // 读进度（脚本把进度写在 stderr）
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            let last = text.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
            Task { @MainActor in
                self?.log += text
                if !last.isEmpty { self?.progress = last }
            }
        }

        self.process = process
        return await withCheckedContinuation { continuation in
            process.terminationHandler = { finished in
                pipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(returning: finished.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                pipe.fileHandleForReading.readabilityHandler = nil
                self.log = "启动失败：\(error.localizedDescription)"
                continuation.resume(returning: -1)
            }
        }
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
        // v4：读音词表和门槛改过，以前的结果要重新算
        let raw = "v5\n" + song.fileURL.path + "\n" + lines.map { "\($0.time)\t\($0.text)" }.joined(separator: "\n")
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

/// AI 对齐的结果（Python 版和原生版格式一样，也是缓存文件的格式）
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
