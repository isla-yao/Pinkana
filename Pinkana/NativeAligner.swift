import Foundation
@preconcurrency import AVFoundation
import CoreML
import NaturalLanguage

/// AI 对齐：用苹果自带的 Core ML 运行对齐模型
/// 直接读原曲（不需要分离人声）
@MainActor
enum NativeAligner {
    /// 从 GitHub 下载安装好的模型
    static var modelURL: URL { ModelStore.modelURL }
    static var vocabURL: URL { ModelStore.vocabURL }

    /// Core ML 要先把模型"编译"一次才能用，编译好的放在这里（只编译一次）
    private static var compiledURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Pinkana/MMSAligner.mlmodelc", isDirectory: true)
    }

    private static func compiledModel() async throws -> URL {
        let fm = FileManager.default
        let sourceDate = (try? fm.attributesOfItem(atPath: modelURL.path)[.modificationDate] as? Date) ?? .distantPast
        let compiledDate = (try? fm.attributesOfItem(atPath: compiledURL.path)[.modificationDate] as? Date) ?? .distantPast
        if fm.fileExists(atPath: compiledURL.path), compiledDate >= sourceDate { return compiledURL }

        let temp = try await MLModel.compileModel(at: modelURL)
        try? fm.removeItem(at: compiledURL)
        try fm.createDirectory(at: compiledURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: temp, to: compiledURL)
        return compiledURL
    }

    static var isModelInstalled: Bool {
        FileManager.default.fileExists(atPath: modelURL.path)
            && FileManager.default.fileExists(atPath: vocabURL.path)
    }

    /// 模型只加载一次（1.2 GB，加载要几秒）
    private static var engine: AlignEngine?

    /// 在后台算好，返回和 Python 版一样格式的结果
    static func run(song: NowPlaying, lines: [LyricLine], lang: String,
                    progress: @escaping @Sendable (String) -> Void) async throws -> AlignOutput {
        // 测试过：不分离人声、直接用原曲对齐，和用分离好的人声几乎一样准（九成句子相差不到 0.15 秒），
        // 所以原生引擎直接读原曲，完全不需要 Python
        let job = AlignJob(vocals: song.fileURL, lang: lang, lines: prepare(lines, lang: lang),
                           report: AIAligner.labFolder.appendingPathComponent("readings_report_native.txt"))

        if engine == nil {
            progress(tr("正在加载 AI 模型（第一次要准备一两分钟）…", "Loading AI model (first time takes a minute or two)…"))
            let compiled = try await compiledModel()
            let vocab = vocabURL
            engine = try await Task.detached(priority: .userInitiated) {
                try AlignEngine(model: compiled, vocab: vocab)
            }.value
        }
        let engine = engine!
        return try await Task.detached(priority: .userInitiated) {
            try engine.run(job, progress: progress)
        }.value
    }

    // MARK: - 把歌词切成词、转成罗马字，准备好读音候选（在主线程做，因为要用 Furigana）

    private static func prepare(_ lines: [LyricLine], lang: String) -> [JobLine] {
        let timed = lines.enumerated().filter { !$0.element.text.trimmingCharacters(in: .whitespaces).isEmpty }
        // 英语、西语等：认出是哪种语言，数字才能按那种语言念（24 → twenty-four / veinticuatro）
        let wordLocale = Locale(identifier: NLLanguageRecognizer.dominantLanguage(
            for: lines.map(\.text).joined(separator: "\n"))?.rawValue ?? "en")
        return timed.enumerated().map { k, item in
            let next = k + 1 < timed.count ? timed[k + 1].element.time : nil
            let tokens = switch lang {
            case "ja": japaneseTokens(item.element.text)
            case "zh": chineseTokens(item.element.text)
            default: wordTokens(item.element.text, locale: wordLocale)
            }
            return JobLine(index: item.offset, time: item.element.time, nextTime: next, tokens: tokens)
        }
    }

    /// 英语、西语、法语、韩语、俄语……：按单词切开，转成不带符号的拉丁字母。不需要读音，只算时间
    private static func wordTokens(_ text: String, locale: Locale) -> [JobToken] {
        var words: [String] = []
        var current = ""
        let chars = Array(text)
        for (i, ch) in chars.enumerated() {
            // don't、l'amour 里的撇号算单词的一部分
            let innerApostrophe = (ch == "'" || ch == "’") && !current.isEmpty
                && i + 1 < chars.count && chars[i + 1].isLetter
            if ch.isLetter || ch.isNumber || innerApostrophe {
                current.append(ch)
            } else if !current.isEmpty {
                words.append(current)
                current = ""
            }
        }
        if !current.isEmpty { words.append(current) }

        let speller = NumberFormatter()
        speller.numberStyle = .spellOut
        speller.locale = locale
        return words.compactMap { word in
            var spoken = word
            if let number = Int(word), let spelled = speller.string(from: NSNumber(value: number)) { spoken = spelled }
            let roman = ReadingTables.latin(spoken)
            return roman.isEmpty ? nil : JobToken(text: word, roman: roman, options: [], preferred: nil)
        }
    }

    /// 中文：每个汉字一个词，读音用 Pinkana 自己标的拼音（含多音字词表）
    private static func chineseTokens(_ text: String) -> [JobToken] {
        var tokens: [JobToken] = []
        for segment in Furigana.annotate(text) {
            if let reading = segment.reading, segment.base.count == 1 {
                let roman = ReadingTables.plain(reading)
                guard !roman.isEmpty else { continue }
                var options: [ReadingOption] = []
                if let list = ReadingTables.zh[segment.base] {
                    // 只比对声音差别明显的（zh/ch、b/p 这种唱歌时听不出来）
                    options = list.map { ReadingOption(key: segment.base, shown: $0, roman: ReadingTables.plain($0)) }
                        .filter { ReadingTables.soundClass($0.roman) != ReadingTables.soundClass(roman) }
                }
                tokens.append(JobToken(text: segment.base, roman: roman, options: options, preferred: nil))
            } else {
                // 英文单词等
                for word in segment.base.split(whereSeparator: { !$0.isLetter || $0.isCJK }) {
                    let roman = ReadingTables.plain(String(word))
                    if !roman.isEmpty, !String(word).contains(where: \.isCJK) {
                        tokens.append(JobToken(text: String(word), roman: roman, options: [], preferred: nil))
                    }
                }
            }
        }
        return tokens
    }

    /// 日文：按词切开，用系统自带的日文分词取罗马字
    private static func japaneseTokens(_ text: String) -> [JobToken] {
        let ns = text as NSString
        let lookupNS = JapaneseVariants.normalize(text) as NSString   // 冰→氷 这种字形先换成日文的再查
        let tokenizer = CFStringTokenizerCreate(nil, lookupNS as CFString, CFRange(location: 0, length: ns.length),
                                                kCFStringTokenizerUnitWordBoundary, Locale(identifier: "ja") as CFLocale)
        var tokens: [JobToken] = []
        var type = CFStringTokenizerAdvanceToNextToken(tokenizer)
        while !type.isEmpty {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let surface = ns.substring(with: NSRange(location: range.location, length: range.length))
            let lookup = lookupNS.substring(with: NSRange(location: range.location, length: range.length))
            let latin = CFStringTokenizerCopyCurrentTokenAttribute(
                tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String ?? surface
            let roman = ReadingTables.plain(ReadingTables.expandMacrons(latin))
            if !roman.isEmpty {
                var options: [ReadingOption] = []
                var preferred: String?
                // 词表里的特殊读法（运命→さだめ、私→わたし…），排在最前面的是最常用的读法
                for key in ReadingTables.jaKeys where lookup.hasPrefix(key) {
                    let readings = ReadingTables.ja[key]!
                    let rest = String(lookup.dropFirst(key.count))
                    guard !rest.contains(where: \.isCJK) else { continue }
                    let shownKey = String(surface.prefix(key.count))   // 歌词里原来的字
                    options = readings.map {
                        ReadingOption(key: shownKey, shown: $0, roman: ReadingTables.kanaRoman($0 + rest))
                    }
                    preferred = readings.first
                    break
                }
                tokens.append(JobToken(text: surface, roman: roman, options: options, preferred: preferred))
            }
            type = CFStringTokenizerAdvanceToNextToken(tokenizer)
        }
        return tokens
    }
}

nonisolated enum NativeError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        if case .message(let text) = self { return text }
        return nil
    }
}

// MARK: - 交给后台的数据（都是纯数据，可以跨线程）

struct ReadingOption: Sendable {
    let key: String      // 要标注的汉字
    let shown: String    // 显示的读音
    let roman: String    // 换进去以后这个词的罗马字
}

struct JobToken: Sendable {
    let text: String
    let roman: String
    let options: [ReadingOption]
    /// 日文：词表里最常用的读法（AI 不确定时用它）
    let preferred: String?
}

struct JobLine: Sendable {
    let index: Int
    let time: Double
    let nextTime: Double?
    let tokens: [JobToken]
}

struct AlignJob: Sendable {
    let vocals: URL
    let lang: String
    let lines: [JobLine]
    /// 读音比对记录写到这里（方便查问题）
    let report: URL
}

// MARK: - 真正干活的部分（在后台线程跑）

nonisolated final class AlignEngine: @unchecked Sendable {
    private let model: MLModel
    private let vocab: [Character: Int]
    private let blank: Int
    private let star: Int

    static let sampleRate = 16000.0
    static let frameSeconds = 0.02     // 每帧 20 毫秒
    static let before = 0.6            // 每句往前多找几秒
    static let after = 0.8             // 下一句开始后再多找几秒
    static let margin: Float = 10      // 读音吻合度要好这么多才改（あたし 和 わたし 很像，门槛要高一些）
    static let stylisticMargin: Float = 15   // 歌词特有的读法（瞬間→とき 等），门槛更高
    static let maxClip = 25.0          // 每句最多截这么多秒（模型一次最多能处理 30 秒）

    init(model: URL, vocab vocabURL: URL) throws {
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndGPU
        self.model = try MLModel(contentsOf: model, configuration: config)

        let data = try Data(contentsOf: vocabURL)
        let raw = try JSONDecoder().decode([String: Int].self, from: data)
        var map: [Character: Int] = [:]
        var blankID = 0
        for (token, id) in raw {
            let lower = token.lowercased()
            if lower == "<blank>" || lower == "<pad>" { blankID = id }
            if lower.count == 1, let ch = lower.first { map[ch] = id }
        }
        vocab = map
        blank = blankID
        star = (raw.values.max() ?? 0) + 1   // 最后加一列"跳过"标记，概率为 1
    }

    func run(_ job: AlignJob, progress: @Sendable (String) -> Void) throws -> AlignOutput {
        progress("读取歌曲…")
        let audio = try Self.loadAudio(job.vocals)
        let total = Double(audio.count) / Self.sampleRate

        var out: [AlignOutput.Line] = []
        var prevEnd = 0.0
        var report: [String] = []
        defer {
            try? (report.isEmpty ? "这首歌没有需要比对的读音" : report.joined(separator: "\n"))
                .write(to: job.report, atomically: true, encoding: .utf8)
        }
        for (k, line) in job.lines.enumerated() {
            progress("进度 \(k + 1)/\(job.lines.count)")
            let no = line.index + 1
            let withOptions = line.tokens.filter { !$0.options.isEmpty }
            if !withOptions.isEmpty {
                report.append("第 \(no) 句  有候选读音的词：" + withOptions.map { "\($0.text)(\($0.roman))" }.joined(separator: " "))
            }
            guard !line.tokens.isEmpty else { report.append("第 \(no) 句  没有可以对齐的词"); continue }
            let next = line.nextTime ?? min(line.time + 12, total)
            let start = max(line.time - Self.before, prevEnd, 0)
            // 间奏很长时，不要把整段间奏都交给 AI（模型一次最多 30 秒）
            let end = min(next + Self.after, total, start + Self.maxClip)
            let a = Int(start * Self.sampleRate), b = min(Int(end * Self.sampleRate), audio.count)
            guard b - a > Int(Self.sampleRate / 2) else { report.append("第 \(no) 句  声音太短，跳过"); continue }

            let emissions = try logProbs(Array(audio[a..<b]))
            var romans = line.tokens.map(\.roman)
            guard let aligned = align(emissions, romans) else { report.append("第 \(no) 句  对齐失败"); continue }

            // 每个词的时间
            var words: [AlignOutput.Word] = []
            for (w, token) in line.tokens.enumerated() {
                guard let span = aligned.spans[w] else { continue }
                words.append(AlignOutput.Word(text: token.text,
                                              start: start + Double(span.lowerBound) * Self.frameSeconds,
                                              end: start + Double(span.upperBound) * Self.frameSeconds))
            }
            guard words.count == line.tokens.count else {
                let missing = line.tokens.enumerated().filter { aligned.spans[$0.offset] == nil }.map { "\($0.element.text)(\($0.element.roman))" }
                report.append("第 \(no) 句  有的词没对上，整句跳过：" + missing.joined(separator: " "))
                continue
            }

            // 读音比对：整句一起对齐，比较换上每个候选读音以后整句的吻合度
            var fixes: [AlignOutput.Fix] = []
            var baseScore = aligned.score
            for (w, token) in line.tokens.enumerated() where !token.options.isEmpty {
                var scored: [(option: ReadingOption, score: Float)] = []
                for option in token.options {
                    var trial = romans
                    trial[w] = option.roman
                    if let s = align(emissions, trial, scoreOnly: true)?.score { scored.append((option, s)) }
                }
                guard let best = scored.max(by: { $0.score < $1.score }) else {
                    report.append("第 \(no) 句  \(token.text)  候选读音都没算出分数")
                    continue
                }
                report.append("第 \(no) 句  \(token.text)  原来 \(token.roman)  候选 " +
                              scored.map { "\($0.option.shown) \(String(format: "%.1f", $0.score - baseScore))" }.joined(separator: "，"))

                if job.lang == "zh" {
                    // 中文：比 Pinkana 原来标的读音好很多才改
                    if best.score - baseScore > Self.margin {
                        fixes.append(.init(text: best.option.key, reading: best.option.shown, changed: true))
                        romans[w] = best.option.roman
                        baseScore = best.score
                    }
                } else {
                    // 日文：不确定时用词表里最常用的读法（不管系统词典原来标什么）
                    // 「瞬間→とき」这种只有歌词才会用的特殊读法，要把握更大才改
                    let key = token.options.first?.key ?? ""
                    let margin = ReadingTables.jaStylistic.contains(JapaneseVariants.normalize(key))
                        ? Self.stylisticMargin : Self.margin
                    let preferred = scored.first { $0.option.shown == token.preferred } ?? scored[0]
                    let pick = best.score - preferred.score > margin ? best : preferred
                    fixes.append(.init(text: pick.option.key, reading: pick.option.shown,
                                       changed: pick.option.roman != token.roman))
                    romans[w] = pick.option.roman
                }
            }

            out.append(AlignOutput.Line(index: line.index, words: words, fixes: fixes))
            prevEnd = min(words.last!.end, next - 0.1)
        }
        progress("完成")
        return AlignOutput(lines: out)
    }

    // MARK: 模型

    /// 跑一次模型，得到每一帧每个字母的对数概率，最后加一列"跳过"标记（概率 1）
    private func logProbs(_ samples: [Float]) throws -> [[Float]] {
        let input = try MLMultiArray(shape: [1, NSNumber(value: samples.count)], dataType: .float32)
        input.withUnsafeMutableBufferPointer(ofType: Float.self) { buffer, _ in
            for i in 0..<samples.count { buffer[i] = samples[i] }
        }
        let features = try MLDictionaryFeatureProvider(dictionary: ["audio": MLFeatureValue(multiArray: input)])
        let output = try model.prediction(from: features)
        guard let logits = output.featureValue(for: "logits")?.multiArrayValue else {
            throw NativeError.message("模型没有输出")
        }
        let shape = logits.shape.map(\.intValue)       // [1, T, C]
        let strides = logits.strides.map(\.intValue)
        let frames = shape[1], classes = shape[2]

        return logits.withUnsafeBufferPointer(ofType: Float.self) { f -> [[Float]] in
            var result: [[Float]] = []
            result.reserveCapacity(frames)
            for t in 0..<frames {
                var row = [Float](repeating: 0, count: classes)
                for c in 0..<classes { row[c] = f[t * strides[1] + c * strides[2]] }
                let m = row.max() ?? 0
                let lse = m + log(row.reduce(0) { $0 + exp($1 - m) })
                result.append(row.map { $0 - lse } + [0])   // 最后一列：跳过标记
            }
            return result
        }
    }

    // MARK: 强制对齐（CTC Viterbi）

    struct Aligned {
        let score: Float
        let spans: [Range<Int>?]   // 每个词占哪几帧
    }

    /// 把这几个词（罗马字）对到这段声音上；词和词之间插"跳过"标记，没唱歌词的声音可以跳过
    private func align(_ emissions: [[Float]], _ words: [String], stars: Bool = true, scoreOnly: Bool = false) -> Aligned? {
        var targets: [Int] = []
        var owner: [Int] = []          // 每个目标属于第几个词（-1 = 跳过标记）
        for (w, word) in words.enumerated() {
            if stars { targets.append(star); owner.append(-1) }
            for ch in word { if let id = vocab[ch] { targets.append(id); owner.append(w) } }
        }
        if stars { targets.append(star); owner.append(-1) }
        let T = emissions.count, L = targets.count, S = 2 * L + 1
        guard T > 0, L > 0 else { return nil }

        func label(_ s: Int) -> Int { s % 2 == 0 ? blank : targets[s / 2] }
        let negInf = -Float.infinity
        var prev = [Float](repeating: negInf, count: S)
        var back = [[UInt8]](repeating: [UInt8](repeating: 0, count: S), count: scoreOnly ? 0 : T)

        prev[0] = emissions[0][blank]
        if S > 1 { prev[1] = emissions[0][label(1)] }
        for t in 1..<T {
            var cur = [Float](repeating: negInf, count: S)
            let row = emissions[t]
            let lo = max(0, S - 2 * (T - t)), hi = min(S - 1, 2 * t + 1)
            for s in lo...hi {
                var best = prev[s], step: UInt8 = 0
                if s >= 1, prev[s - 1] > best { best = prev[s - 1]; step = 1 }
                if s >= 2, s % 2 == 1, label(s) != label(s - 2), prev[s - 2] > best { best = prev[s - 2]; step = 2 }
                guard best > negInf else { continue }
                cur[s] = best + row[label(s)]
                if !scoreOnly { back[t][s] = step }
            }
            prev = cur
        }

        var s = S - 1
        if S >= 2, prev[S - 2] > prev[S - 1] { s = S - 2 }
        let score = prev[s]
        guard score > negInf else { return nil }
        if scoreOnly { return Aligned(score: score, spans: []) }

        // 倒推每一帧对到哪个目标
        var spans = [Range<Int>?](repeating: nil, count: words.count)
        for t in stride(from: T - 1, through: 0, by: -1) {
            if s % 2 == 1 {
                let w = owner[s / 2]
                if w >= 0 {
                    let r = spans[w]
                    spans[w] = min(r?.lowerBound ?? t, t)..<max(r?.upperBound ?? (t + 1), t + 1)
                }
            }
            if t > 0 { s -= Int(back[t][s]) }
        }
        return Aligned(score: score, spans: spans)
    }

    // MARK: 读取音频：转成 16kHz 单声道

    private static func loadAudio(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let inFormat = file.processingFormat
        guard let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                                            channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inFormat, to: outFormat),
              let inBuffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw NativeError.message("读不了这个音频文件") }
        converter.downmix = true
        try file.read(into: inBuffer)

        let capacity = AVAudioFrameCount(Double(file.length) * sampleRate / inFormat.sampleRate) + 4096
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else {
            throw NativeError.message("内存不够")
        }
        // 整首歌一次交给转换器；第二次来要时告诉它"没有了"
        final class Feed: @unchecked Sendable {
            let buffer: AVAudioPCMBuffer
            var done = false
            init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
        }
        let feed = Feed(inBuffer)
        var error: NSError?
        converter.convert(to: outBuffer, error: &error) { _, status in
            if feed.done { status.pointee = .endOfStream; return nil }
            feed.done = true
            status.pointee = .haveData
            return feed.buffer
        }
        if let error { throw error }
        guard let channel = outBuffer.floatChannelData?[0] else { throw NativeError.message("转换失败") }
        return Array(UnsafeBufferPointer(start: channel, count: Int(outBuffer.frameLength)))
    }
}

// MARK: - 读音候选表（和 pinkana_align.py 里的一样）

nonisolated enum ReadingTables {
    static let zh: [String: [String]] = [
        "长": ["cháng", "zhǎng"], "还": ["hái", "huán"], "觉": ["jué", "jiào"],
        "重": ["zhòng", "chóng"], "着": ["zhe", "zháo", "zhuó"], "了": ["le", "liǎo"],
        "行": ["xíng", "háng"], "得": ["de", "dé", "děi"], "地": ["de", "dì"],
        "的": ["de", "dì"], "曾": ["céng", "zēng"], "朝": ["cháo", "zhāo"],
        "乐": ["lè", "yuè"], "便": ["biàn", "pián"], "传": ["chuán", "zhuàn"],
        "降": ["jiàng", "xiáng"], "弹": ["tán", "dàn"], "调": ["diào", "tiáo"],
        "藏": ["cáng", "zàng"], "角": ["jiǎo", "jué"], "薄": ["báo", "bó"],
        "落": ["luò", "là", "lào"], "血": ["xuè", "xiě"], "和": ["hé", "huo"],
        "会": ["huì", "kuài"], "差": ["chà", "chā", "chāi", "cī"],
        "说": ["shuō", "shuì"], "似": ["sì", "shì"], "露": ["lù", "lòu"],
        "削": ["xiāo", "xuē"], "壳": ["ké", "qiào"], "给": ["gěi", "jǐ"],
    ]

    /// 日文：歌词里常见的特殊读法，第一个是最常用的
    static let ja: [String: [String]] = [
        "運命": ["うんめい", "さだめ"], "宿命": ["しゅくめい", "さだめ"],
        "本気": ["ほんき", "まじ"], "地球": ["ちきゅう", "ほし"], "宇宙": ["うちゅう", "そら"],
        "未来": ["みらい", "あす", "あした"], "明日": ["あした", "あす"],
        "永遠": ["えいえん", "とわ"], "永久": ["えいきゅう", "とわ"],
        "時間": ["じかん", "とき"], "瞬間": ["しゅんかん", "とき"],
        "理由": ["りゆう", "わけ"], "現実": ["げんじつ", "りある"], "故郷": ["こきょう", "ふるさと"],
        "強敵": ["きょうてき", "とも"], "仲間": ["なかま", "とも"], "親友": ["しんゆう", "とも"],
        "記憶": ["きおく", "めもりー"], "奇跡": ["きせき", "みらくる"], "物語": ["ものがたり", "すとーりー"],
        "私": ["わたし", "わたくし", "あたし"], "何": ["なに", "なん"],
        "生命": ["せいめい", "いのち"], "本当": ["ほんとう", "ほんと"], "空": ["そら", "から"],
        "世界": ["せかい", "ほし"], "上手": ["じょうず", "うま"],
        // 心→しん、夢→む、日→にち 这种单个汉字的音读，歌里几乎不会单独这样唱，
        // 而且字母少的读音 AI 打分天生占便宜，容易误判，所以不放进来
    ]

    /// 平时就有两种读法的词（明日、私…）以外，都是歌词才会用的特殊读法：要把握更大才改
    static let jaStylistic: Set<String> = Set(ja.keys).subtracting(["明日", "私", "何", "空", "本当"])

    /// 词表的词，长的排前面（「時間」要比「時」先匹配）；字典本身的顺序每次运行都不一样
    static let jaKeys: [String] = ja.keys.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }

    /// 去掉声调、只留 a-z
    static func plain(_ text: String) -> String {
        let folded = text.lowercased().replacingOccurrences(of: "ü", with: "v")
            .folding(options: .diacriticInsensitive, locale: nil)
        return String(folded.filter { ("a"..."z").contains($0) })
    }

    /// 任何文字 → a-z：é → e，ß → ss，사랑 → salang，люблю → lyublyu
    static func latin(_ text: String) -> String {
        let cyrillic: [Character: String] = [
            "ж": "zh", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "shch", "ъ": "", "ь": "",
            "ы": "y", "э": "e", "ю": "yu", "я": "ya", "ё": "yo", "й": "y", "є": "ye", "ї": "yi",
        ]
        let mapped = text.lowercased().map { cyrillic[$0] ?? String($0) }.joined()
        let roman = mapped.applyingTransform(.toLatin, reverse: false) ?? mapped
        return plain(roman.applyingTransform(StringTransform("Latin-ASCII"), reverse: false) ?? roman)
    }

    /// 日文罗马字里的长音符号：ō → ou 等
    static func expandMacrons(_ text: String) -> String {
        var t = text.lowercased()
        for (from, to) in ["ā": "aa", "ī": "ii", "ū": "uu", "ē": "ei", "ō": "ou",
                           "â": "aa", "î": "ii", "û": "uu", "ê": "ei", "ô": "ou"] {
            t = t.replacingOccurrences(of: from, with: to)
        }
        return t
    }

    /// 平假名 → 罗马字
    static func kanaRoman(_ kana: String) -> String {
        plain(expandMacrons(kana.applyingTransform(.latinToHiragana, reverse: true) ?? kana))
    }

    /// 唱歌时听不出差别的声母归成一类
    static func soundClass(_ roman: String) -> String {
        for (a, b) in [("zh", "C"), ("ch", "C"), ("sh", "S")] where roman.hasPrefix(a) {
            return b + roman.dropFirst(a.count)
        }
        let first: [Character: String] = ["z": "C", "c": "C", "j": "C", "q": "C", "s": "S", "x": "S",
                                          "b": "B", "p": "B", "d": "D", "t": "D", "g": "G", "k": "G"]
        if let c = roman.first, let mark = first[c] { return mark + roman.dropFirst() }
        return roman
    }
}

private extension Character {
    var isCJK: Bool {
        unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) }
    }
}
