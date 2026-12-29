@preconcurrency import AVFoundation
import Foundation

/// 练歌「轮到你唱」时放的伴奏
/// 1. 歌曲旁边有伴奏文件（文件名里有 off vocal、instrumental、カラオケ、伴奏 等），就用它，效果最好
/// 2. 没有的话，自动去掉人声：大多数歌的人声在正中间，左右声道相减就能去掉大部分人声，
///    再把低音补回来。效果一般，有的歌会残留一点人声，或者听起来有点空
@MainActor
final class AccompanimentPlayer {
    enum Source: Equatable {
        case file(String)      // 用的是哪个伴奏文件
        case vocalRemoved      // 自动去人声
        case unavailable       // 单声道等原因，做不出伴奏
    }

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var connectedFormat: AVAudioFormat?

    init() {
        engine.attach(node)
    }

    /// 放这首歌 from 秒到 to 秒的伴奏，返回用的是哪种伴奏
    @discardableResult
    func play(song: URL, title: String, from: Double, to: Double) -> Source {
        stop()
        let instrumental = Self.findInstrumental(for: song, title: title)
        guard let file = try? AVAudioFile(forReading: instrumental ?? song) else { return .unavailable }

        let rate = file.processingFormat.sampleRate
        let startFrame = AVAudioFramePosition(max(from, 0) * rate)
        let frames = AVAudioFrameCount(max(to - from, 0) * rate)
        guard frames > 0, startFrame < file.length,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames)
        else { return .unavailable }
        file.framePosition = startFrame
        do { try file.read(into: buffer, frameCount: frames) } catch { return .unavailable }

        let source: Source
        if let instrumental {
            source = .file(instrumental.lastPathComponent)
        } else {
            guard Self.removeVocals(buffer) else { return .unavailable }
            source = .vocalRemoved
        }
        Self.fadeEdges(buffer)

        if connectedFormat != buffer.format {
            engine.disconnectNodeOutput(node)
            engine.connect(node, to: engine.mainMixerNode, format: buffer.format)
            connectedFormat = buffer.format
        }
        do {
            if !engine.isRunning { try engine.start() }
        } catch {
            return .unavailable
        }
        node.scheduleBuffer(buffer, at: nil)
        node.play()
        return source
    }

    func stop() {
        if node.isPlaying { node.stop() }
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
