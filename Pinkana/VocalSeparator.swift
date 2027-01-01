import Accelerate
@preconcurrency import AVFoundation
import CoreML
import CryptoKit
import Foundation
import Observation

/// 一首歌分离好的两个音轨
nonisolated struct SongStems: Sendable {
    let vocals: URL
    let backing: URL

    var exists: Bool {
        FileManager.default.fileExists(atPath: vocals.path) && FileManager.default.fileExists(atPath: backing.path)
    }
}

/// AI 消音：用 HTDemucs 把歌分成人声和伴奏，每首歌只算一次，结果存起来
@MainActor
@Observable
final class StemLibrary {
    static let shared = StemLibrary()

    enum Status: Equatable {
        case idle
        case loading            // 正在加载模型
        case working(Double)    // 0～1
        case ready
        case failed(String)
    }

    private(set) var status: Status = .idle
    @ObservationIgnored private var currentURL: URL?
    @ObservationIgnored private var separator: VocalSeparator?
    @ObservationIgnored private var worker: Task<Void, Error>?

    /// 最多留多少首歌的伴奏（每首大约十几 MB）
    private static let keepSongs = 50

    private init() {}

    // MARK: - 给练歌用的

    /// 这首歌分离好了就返回两个音轨，还没好就是 nil
    func stems(for song: URL) -> SongStems? {
        let stems = Self.location(for: song)
        return stems.exists ? stems : nil
    }

    /// 在后台分离这首歌。可以反复调用：已经在算、已经算好的不会重来
    func prepare(_ song: URL) {
        guard ModelStore.vocals.state == .installed, song != currentURL else { return }
        worker?.cancel()
        currentURL = song
        let stems = Self.location(for: song)
        guard !stems.exists else {
            status = .ready
            return
        }
        status = separator == nil ? .loading : .working(0)
        Task {
            do {
                let separator = try await self.loadSeparator()
                guard self.currentURL == song else { return }
                self.status = .working(0)
                let job = Task.detached(priority: .userInitiated) {
                    try separator.separate(song: song, into: stems) { fraction in
                        Task { @MainActor in
                            if self.currentURL == song, case .working = self.status { self.status = .working(fraction) }
                        }
                    }
                }
                self.worker = job
                try await job.value
                guard self.currentURL == song else { return }
                self.status = .ready
                Self.removeOldStems()
            } catch is CancellationError {
                return
            } catch {
                guard self.currentURL == song else { return }
                self.status = .failed(error.localizedDescription)
            }
        }
    }

    /// 上次失败了：下一次 prepare 时重新试
    func retryIfFailed() {
        if case .failed = status {
            currentURL = nil
            status = .idle
        }
    }

    private func loadSeparator() async throws -> VocalSeparator {
        if let separator { return separator }
        let source = ModelStore.vocalsModelURL
        let target = source.deletingLastPathComponent().appendingPathComponent("HTDemucs.mlmodelc", isDirectory: true)
        let fm = FileManager.default
        if !fm.fileExists(atPath: target.path) {
            // Core ML 要先把模型编译一次才能用（只编译一次）
            let temp = try await MLModel.compileModel(at: source)
            try? fm.removeItem(at: target)
            try fm.moveItem(at: temp, to: target)
        }
        let loaded = try await Task.detached(priority: .userInitiated) { try VocalSeparator(model: target) }.value
        separator = loaded
        return loaded
    }

    // MARK: - 存在哪里

    /// 放在"缓存"文件夹：硬盘不够时系统可以自动清掉，删了也只是下次重新算
    private static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pinkana/Stems", isDirectory: true)
    }

    private static func location(for song: URL) -> SongStems {
        let info = try? FileManager.default.attributesOfItem(atPath: song.path)
        let size = (info?[.size] as? NSNumber)?.int64Value ?? 0
        let date = (info?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let raw = "v1\n\(song.path)\n\(size)\n\(date)"
        let name = SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
        let place = folder.appendingPathComponent(name, isDirectory: true)
        return SongStems(vocals: place.appendingPathComponent("vocals.m4a"),
                         backing: place.appendingPathComponent("backing.m4a"))
    }

    private static func removeOldStems() {
        let fm = FileManager.default
        guard let songs = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey]),
              songs.count > keepSongs else { return }
        func created(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
        }
        for old in songs.sorted(by: { created($0) > created($1) }).dropFirst(keepSongs) {
            try? fm.removeItem(at: old)
        }
    }
}

// MARK: - 真正干活的部分（在后台线程跑）

nonisolated final class VocalSeparator: @unchecked Sendable {
    private static let rate = 44100.0
    private static let chunk = 343_980               // 模型每次固定吃 7.8 秒
    private static let step = 343_980 / 4 * 3        // 相邻两段重叠 25%，接缝听不出来
    private static let vocalChannel = 6              // 模型输出 8 个声道，6、7 是人声

    private let modelURL: URL
    private var model: MLModel
    private var usingCPU = false

    init(model url: URL) throws {
        modelURL = url
        model = try Self.load(url, units: .cpuAndGPU)
    }

    private static func load(_ url: URL, units: MLComputeUnits) throws -> MLModel {
        let config = MLModelConfiguration()
        config.computeUnits = units
        return try MLModel(contentsOf: url, configuration: config)
    }

    /// 分离一首歌，写出人声和伴奏两个文件
    func separate(song: URL, into stems: SongStems, progress: @Sendable (Double) -> Void) throws {
        var mix = try Self.loadStereo(song)
        let count = mix[0].count
        guard count > 0 else { throw NativeError.message("这个音频文件是空的") }
        let n = vDSP_Length(count)

        // 整首歌先统一音量，模型才分得准；最后再还原
        var mono = [Float](repeating: 0, count: count)
        var half: Float = 0.5, mean: Float = 0, deviation: Float = 0
        vDSP_vasm(mix[0], 1, mix[1], 1, &half, &mono, 1, n)
        vDSP_normalize(mono, 1, nil, 1, &mean, &deviation, n)
        mono = []
        deviation += 1e-8
        var scale = 1 / deviation
        var offset = -mean * scale

        // 重叠的地方按三角形权重混合
        let middle = Self.chunk / 2
        let weight = (0..<Self.chunk).map { Float($0 < middle ? $0 + 1 : Self.chunk - $0) / Float(middle) }

        var vocals = [[Float]](repeating: [Float](repeating: 0, count: count), count: 2)
        var total = [Float](repeating: 0, count: count)
        let input = try MLMultiArray(shape: [1, 2, NSNumber(value: Self.chunk)], dataType: .float32)

        for start in stride(from: 0, to: count, by: Self.step) {
            try Task.checkCancellation()
            let length = min(Self.chunk, count - start)
            let m = vDSP_Length(length)
            try autoreleasepool {
                input.withUnsafeMutableBufferPointer(ofType: Float.self) { buffer, strides in
                    buffer.update(repeating: 0)
                    for c in 0..<2 {
                        mix[c].withUnsafeBufferPointer {
                            vDSP_vsmsa($0.baseAddress! + start, 1, &scale, &offset,
                                       buffer.baseAddress! + c * strides[1], vDSP_Stride(strides[2]), m)
                        }
                    }
                }
                let output = try predict(input)
                let strides = output.strides.map(\.intValue)
                output.withUnsafeBufferPointer(ofType: Float.self) { f in
                    for c in 0..<2 {
                        let source = f.baseAddress! + (Self.vocalChannel + c) * strides[1]
                        vocals[c].withUnsafeMutableBufferPointer {
                            let target = $0.baseAddress! + start
                            vDSP_vma(source, vDSP_Stride(strides[2]), weight, 1, target, 1, target, 1, m)
                        }
                    }
                }
                total.withUnsafeMutableBufferPointer {
                    let target = $0.baseAddress! + start
                    vDSP_vadd(target, 1, weight, 1, target, 1, m)
                }
            }
            progress(Double(start + length) / Double(count))
        }

        // 还原音量；伴奏 = 原曲 − 人声
        for c in 0..<2 {
            vocals[c].withUnsafeMutableBufferPointer { v in
                let voice = v.baseAddress!
                vDSP_vdiv(total, 1, voice, 1, voice, 1, n)
                vDSP_vsmul(voice, 1, &deviation, voice, 1, n)
                mix[c].withUnsafeMutableBufferPointer { x in
                    let whole = x.baseAddress!
                    vDSP_vsub(voice, 1, whole, 1, whole, 1, n)
                }
            }
        }

        // 先写到临时文件夹，两个都写完再放过去，中途退出也不会留下半个文件
        try Task.checkCancellation()
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("pinkana-stems-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        try Self.write(vocals, to: temp.appendingPathComponent(stems.vocals.lastPathComponent))
        try Self.write(mix, to: temp.appendingPathComponent(stems.backing.lastPathComponent))
        let place = stems.vocals.deletingLastPathComponent()
        try? fm.removeItem(at: place)
        try fm.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: temp, to: place)
    }

    // MARK: 模型

    /// 先用 GPU 跑；报错或者算出来的东西不对，就改用 CPU（慢一些）
    private func predict(_ input: MLMultiArray) throws -> MLMultiArray {
        if !usingCPU {
            if let output = try? run(input), Self.looksValid(output) { return output }
            model = try Self.load(modelURL, units: .cpuOnly)
            usingCPU = true
        }
        let output = try run(input)
        guard Self.looksValid(output) else { throw NativeError.message("AI 消音模型算出来的结果不对") }
        return output
    }

    private func run(_ input: MLMultiArray) throws -> MLMultiArray {
        let features = try MLDictionaryFeatureProvider(dictionary: ["mix": MLFeatureValue(multiArray: input)])
        guard let output = try model.prediction(from: features).featureValue(for: "sources")?.multiArrayValue,
              output.shape.count == 3, output.shape[1].intValue >= 8, output.dataType == .float32
        else { throw NativeError.message("AI 消音模型没有输出") }
        return output
    }

    /// 有没有算出无效的数字
    private static func looksValid(_ output: MLMultiArray) -> Bool {
        let strides = output.strides.map(\.intValue)
        let length = vDSP_Length(output.shape[2].intValue)
        return output.withUnsafeBufferPointer(ofType: Float.self) { f in
            (0..<8).allSatisfy { c in
                var energy: Float = 0
                vDSP_svesq(f.baseAddress! + c * strides[1], vDSP_Stride(strides[2]), &energy, length)
                return energy.isFinite
            }
        }
    }

    // MARK: 读写音频

    /// 读成 44.1kHz 立体声，返回左右两个声道
    private static func loadStereo(_ url: URL) throws -> [[Float]] {
        let file = try AVAudioFile(forReading: url)
        let inFormat = file.processingFormat
        let channels = min(inFormat.channelCount, 2)
        guard let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate,
                                            channels: channels, interleaved: false),
              let converter = AVAudioConverter(from: inFormat, to: outFormat),
              let inBuffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw NativeError.message("读不了这个音频文件") }
        converter.downmix = inFormat.channelCount > 2
        try file.read(into: inBuffer)

        let capacity = AVAudioFrameCount(Double(file.length) * rate / inFormat.sampleRate) + 4096
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else {
            throw NativeError.message("内存不够")
        }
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
        guard let data = outBuffer.floatChannelData else { throw NativeError.message("转换失败") }
        let length = Int(outBuffer.frameLength)
        let left = Array(UnsafeBufferPointer(start: data[0], count: length))
        // 单声道的歌：左右放一样的声音
        let right = channels > 1 ? Array(UnsafeBufferPointer(start: data[1], count: length)) : left
        return [left, right]
    }

    /// 存成 m4a（AAC 256k），一首歌两个文件大约十几 MB
    private static func write(_ samples: [[Float]], to url: URL) throws {
        try autoreleasepool {
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: rate,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 256_000,
            ])
            let block = 65536
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(block)),
                  let data = buffer.floatChannelData
            else { throw NativeError.message("写不了伴奏文件") }
            for start in stride(from: 0, to: samples[0].count, by: block) {
                let length = min(block, samples[0].count - start)
                for c in 0..<2 {
                    samples[c].withUnsafeBufferPointer { data[c].update(from: $0.baseAddress! + start, count: length) }
                }
                buffer.frameLength = AVAudioFrameCount(length)
                try file.write(from: buffer)
            }
        }
    }
}
