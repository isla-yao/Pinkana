import Foundation
import Observation

/// 每 0.5 秒问一次播放器在放什么；换歌时自动找歌词、按需翻译
@MainActor
@Observable
final class PlayerMonitor {
    private(set) var status: PlayerStatus = .notRunning
    private(set) var lyricsState: LyricsState = .none
    /// 最近一次从播放器拿到进度的时间，用来在两次询问之间推算当前进度
    private(set) var fetchedAt = Date()

    /// 机器翻译（主窗口和桌面歌词共用）
    let translator = LyricsTranslator()

    private let settings: LyricsSettings
    private let player = VoxPlayer()
    private let lyricsProvider = LyricsProvider()
    private var timer: Timer?
    private var currentTrackID: String?
    private var lyricsTask: Task<Void, Never>?

    init(settings: LyricsSettings) {
        self.settings = settings
        observeTranslationSetting()
    }

    // MARK: - 给界面用的

    /// 正在播放的歌（没有就是 nil）
    var currentSong: NowPlaying? {
        if case .playing(let song) = status { return song }
        return nil
    }

    /// 当前歌词是从哪里来的
    var lyricsSource: LyricsSource? {
        if case .loaded(let lyrics) = lyricsState { return lyrics.source }
        return nil
    }

    var lyricLines: [LyricLine] {
        if case .loaded(let lyrics) = lyricsState { return lyrics.lines }
        return []
    }

    /// 推算某一刻的播放进度（播放中就按经过的时间往前推）
    func estimatedTime(at date: Date) -> Double? {
        guard case .playing(let song) = status else { return nil }
        var time = song.currentTime
        if song.isPlaying { time += date.timeIntervalSince(fetchedAt) }
        return min(time, song.duration)
    }

    /// 某一刻应该显示第几行（已加上"提前量"）
    func currentLineIndex(at date: Date, leadTime: Double) -> Int? {
        guard let time = estimatedTime(at: date) else { return nil }
        return LRCParser.currentIndex(in: lyricLines, at: time + leadTime)
    }

    // MARK: - 定时询问

    func start() {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func refresh() {
        let newStatus = player.fetchStatus()
        fetchedAt = Date()
        if newStatus != status { status = newStatus }

        // 换歌了 → 重新找歌词
        if case .playing(let song) = newStatus, song.trackID != currentTrackID {
            currentTrackID = song.trackID
            loadLyrics(for: song)
        }
    }

    private func loadLyrics(for song: NowPlaying) {
        lyricsTask?.cancel()
        lyricsState = .loading
        let provider = lyricsProvider
        lyricsTask = Task {
            let result = await provider.load(for: song)
            guard !Task.isCancelled else { return }
            if let result {
                self.lyricsState = .loaded(result)
                self.requestTranslationIfNeeded()
            } else {
                self.lyricsState = .notFound
            }
        }
    }

    // MARK: - 手动导入 / 编辑歌词

    /// 把拖进来的 LRC 文件绑定到正在播放的歌。成功返回 nil，失败返回原因
    func importLyrics(from url: URL) -> String? {
        guard let song = currentSong else {
            return tr("请先在 VOX 里播放这首歌，再把歌词拖进来", "Play the song in VOX first, then drop the lyrics in")
        }
        guard let data = try? Data(contentsOf: url), let text = LyricsProvider.decode(data) else {
            return tr("读不了这个文件", "Can’t read this file")
        }
        return saveLyrics(text, for: song)
    }

    /// 保存编辑过的歌词，马上生效。成功返回 nil，失败返回原因
    func saveLyrics(_ text: String, for song: NowPlaying) -> String? {
        let lines = LRCParser.parse(text)
        guard !lines.isEmpty else {
            return tr("没有找到时间标签，例如 [01:23.45]", "No time tags found, such as [01:23.45]")
        }
        do {
            try lyricsProvider.saveManual(text, for: song)
        } catch {
            return error.localizedDescription
        }
        if song.trackID == currentTrackID {
            lyricsTask?.cancel()
            lyricsState = .loaded(LoadedLyrics(lines: lines, source: .manual, text: text))
            requestTranslationIfNeeded()
        }
        return nil
    }

    /// 删掉手动歌词，重新自动找
    func removeManualLyrics(for song: NowPlaying) {
        lyricsProvider.deleteManual(for: song)
        if song.trackID == currentTrackID { loadLyrics(for: song) }
    }

    // MARK: - 翻译

    private func requestTranslationIfNeeded() {
        guard settings.showTranslation, case .loaded(let lyrics) = lyricsState else { return }
        translator.request(for: lyrics.lines, target: settings.translationTarget)
    }

    /// 打开"翻译"开关时，马上翻译当前这首歌
    private func observeTranslationSetting() {
        withObservationTracking {
            _ = settings.showTranslation
            _ = settings.translationTarget
            _ = Localization.shared.language   // 换语言时重新翻译
        } onChange: {
            Task { @MainActor in
                self.requestTranslationIfNeeded()
                self.observeTranslationSetting()   // 这个监听只触发一次，所以每次都重新登记
            }
        }
    }
}
