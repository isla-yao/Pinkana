@preconcurrency import AVFoundation
import Foundation

/// 练歌「轮到你唱」时放的伴奏，按顺序选：
/// 1. AI 消音分离好的伴奏 + 一点原唱（原唱多大声可以调）
/// 2. 歌曲旁边的伴奏文件（文件名里有 off vocal、instrumental、カラオケ、伴奏 等）
/// 3. 左右声道相减，去掉正中间的人声。效果一般，AI 还没分离好时先用它顶着
@MainActor
final class AccompanimentPlayer {
    enum Source: Equatable {
        case ai                // AI 分离的伴奏
        case file(String)      // 用的是哪个伴奏文件
        case vocalRemoved      // 左右声道相减
        case unavailable       // 单声道等原因，做不出伴奏
    }

    /// 原唱留多少：0 = 纯伴奏，1 = 和原曲一样。唱的时候拖动，马上生效
    var vocalLevel: Double = 0.2 {
        didSet { vocalNode.volume = Float(vocalLevel) }
    }

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let vocalNode = AVAudioPlayerNode()

    init() {
        engine.attach(node)
        engine.attach(vocalNode)
    }

    /// 放这首歌 from 秒到 to 秒的伴奏，返回用的是哪种伴奏
    @discardableResult
    func play(song: URL, title: String, stems: SongStems?, from: Double, to: Double) -> Source {
        stop()
        if let stems,
           let backing = Self.read(stems.backing, from: from, to: to),
           let vocals = Self.read(stems.vocals, from: from, to: to) {
            return start(backing, vocals: vocals) ? .ai : .unavailable
        }
        if let file = Self.findInstrumental(for: song, title: title), let buffer = Self.read(file, from: from, to: to) {
            return start(buffer) ? .file(file.lastPathComponent) : .unavailable
        }
        guard let buffer = Self.read(song, from: from, to: to), Self.removeVocals(buffer) else { return .unavailable }
        return start(buffer) ? .vocalRemoved : .unavailable
    }

    func stop() {
        node.stop()
        vocalNode.stop()
    }

    private func start(_ backing: AVAudioPCMBuffer, vocals: AVAudioPCMBuffer? = nil) -> Bool {
        connect(node, backing)
        if let vocals { connect(vocalNode, vocals) }
        do {
            if !engine.isRunning { try engine.start() }
        } catch {
            return false
        }
        // 两个音轨约好同一时刻开始，才不会错开
        let moment = AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.05))
        node.play(at: moment)
        if vocals != nil {
            vocalNode.volume = Float(vocalLevel)
            vocalNode.play(at: moment)
        }
        return true
    }

    private func connect(_ player: AVAudioPlayerNode, _ buffer: AVAudioPCMBuffer) {
        Self.fadeEdges(buffer)
        if player.engine?.outputConnectionPoints(for: player, outputBus: 0).isEmpty != false
            || player.outputFormat(forBus: 0) != buffer.format {
            engine.disconnectNodeOutput(player)
            engine.connect(player, to: engine.mainMixerNode, format: buffer.format)
        }
        player.scheduleBuffer(buffer, at: nil)
    }

    /// 读出音频文件里 from 秒到 to 秒的那一截
    private static func read(_ url: URL, from: Double, to: Double) -> AVAudioPCMBuffer? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let rate = file.processingFormat.sampleRate
        let start = AVAudioFramePosition(max(from, 0) * rate)
        let frames = AVAudioFrameCount(max(to - from, 0) * rate)
        guard frames > 0, start < file.length,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames)
        else { return nil }
        file.framePosition = start
        do { try file.read(into: buffer, frameCount: frames) } catch { return nil }
        return buffer.frameLength > 0 ? buffer : nil
    }

    // MARK: - 找伴奏文件

    /// 同一个文件夹里，文件名带歌名、又带「伴奏」意思的词的音频文件
    private static func findInstrumental(for song: URL, title: String) -> URL? {
        let folder = song.deletingLastPathComponent()
        let keywords = ["off vocal", "off-vocal", "offvocal", "instrumental", "inst.", "(inst)", "karaoke",
                        "カラオケ", "伴奏", "纯音乐"]
        let audio = ["mp3", "m4a", "flac", "wav", "aac", "aiff", "alac"]
        let name = title.lowercased()
        guard !name.isEmpty,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        else { return nil }
        return files.first { file in
            let base = file.deletingPathExtension().lastPathComponent.lowercased()
            return file != song
                && audio.contains(file.pathExtension.lowercased())
                && base.contains(name)
                && keywords.contains { base.contains($0) }
        }
    }

    // MARK: - 自动去人声

    /// 左右声道相减去掉正中间的人声；正中间的低音（贝斯、底鼓）用低通滤波留下来补回去
    private static func removeVocals(_ buffer: AVAudioPCMBuffer) -> Bool {
        guard buffer.format.channelCount >= 2, let data = buffer.floatChannelData else { return false }
        let left = data[0], right = data[1]
        let count = Int(buffer.frameLength)
        let cutoff = 150.0
        let alpha = Float(1 - exp(-2 * Double.pi * cutoff / buffer.format.sampleRate))
        var bass: Float = 0
        for i in 0..<count {
            let mid = (left[i] + right[i]) * 0.5
            let side = (left[i] - right[i]) * 0.5
            bass += alpha * (mid - bass)
            left[i] = (side * 1.4 + bass)
            right[i] = (-side * 1.4 + bass)
        }
        return true
    }

    /// 开头结尾各淡入淡出 0.05 秒，听起来不会"啪"一声
    private static func fadeEdges(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData else { return }
        let count = Int(buffer.frameLength)
        let fade = min(Int(buffer.format.sampleRate * 0.05), count / 2)
        guard fade > 0 else { return }
        for channel in 0..<Int(buffer.format.channelCount) {
            let samples = data[channel]
            for i in 0..<fade {
                let gain = Float(i) / Float(fade)
                samples[i] *= gain
                samples[count - 1 - i] *= gain
            }
        }
    }
}

/// 整首卡拉 OK：从头到尾放 AI 分离的伴奏，可以随时切换原唱 / 伴奏
/// VOX 这些播放器先暂停，由 Pinkana 自己放，歌词跟着这里的时间走
@MainActor
final class KaraokePlayer {
    private let engine = AVAudioEngine()
    private let backingNode = AVAudioPlayerNode()
    private let vocalNode = AVAudioPlayerNode()
    private var backing: AVAudioFile?
    private var vocals: AVAudioFile?
    /// 这次是从第几秒开始放的
    private var offset = 0.0
    private var lastTime = 0.0
    private(set) var isPlaying = false

    /// 1 = 原唱，0 = 伴奏
    var vocalLevel: Double = 0 {
        didSet { vocalNode.volume = Float(vocalLevel) }
    }

    init() {
        engine.attach(backingNode)
        engine.attach(vocalNode)
    }

    var length: Double {
        backing.map { Double($0.length) / $0.processingFormat.sampleRate } ?? 0
    }

    var isAtEnd: Bool { length > 0 && time >= length - 0.05 }

    /// 放到第几秒
    var time: Double {
        guard isPlaying, engine.isRunning,
              let rendered = backingNode.lastRenderTime,
              let played = backingNode.playerTime(forNodeTime: rendered)
        else { return lastTime }
        lastTime = min(offset + max(Double(played.sampleTime) / played.sampleRate, 0), length)
        return lastTime
    }

    func load(_ stems: SongStems) -> Bool {
        pause()
        guard let backing = try? AVAudioFile(forReading: stems.backing),
              let vocals = try? AVAudioFile(forReading: stems.vocals)
        else { return false }
        self.backing = backing
        self.vocals = vocals
        for (node, file) in [(backingNode, backing), (vocalNode, vocals)] {
            engine.disconnectNodeOutput(node)
            engine.connect(node, to: engine.mainMixerNode, format: file.processingFormat)
        }
        return true
    }

    @discardableResult
    func play(from seconds: Double) -> Bool {
        pause()
        guard let backing, let vocals else { return false }
        let start = min(max(seconds, 0), length)
        offset = start
        lastTime = start
        for (node, file) in [(backingNode, backing), (vocalNode, vocals)] {
            let frame = AVAudioFramePosition(start * file.processingFormat.sampleRate)
            guard frame < file.length else { return false }
            node.scheduleSegment(file, startingFrame: frame,
                                 frameCount: AVAudioFrameCount(file.length - frame), at: nil)
        }
        do {
            if !engine.isRunning { try engine.start() }
        } catch {
            return false
        }
        vocalNode.volume = Float(vocalLevel)
        // 两个音轨约好同一时刻开始，才不会错开
        let moment = AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.05))
        backingNode.play(at: moment)
        vocalNode.play(at: moment)
        isPlaying = true
        return true
    }

    func pause() {
        lastTime = time
        isPlaying = false
        backingNode.stop()
        vocalNode.stop()
    }

    /// 只移动位置，不开始放（暂停时拖进度条）
    func move(to seconds: Double) {
        if isPlaying {
            play(from: seconds)
        } else {
            lastTime = min(max(seconds, 0), length)
        }
    }

    /// 插拔耳机时系统会把声音停掉，从停下的地方接着放
    func recoverIfNeeded() {
        if isPlaying, !engine.isRunning { play(from: lastTime) }
    }
}
