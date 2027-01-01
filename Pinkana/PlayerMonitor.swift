import Foundation
import Observation

/// 每 0.5 秒问一次播放器（VOX / 音乐 / QuickTime）在放什么；换歌时自动找歌词、按需翻译
@MainActor
@Observable
final class PlayerMonitor {
    private(set) var status: PlayerStatus = .notRunning
    private(set) var lyricsState: LyricsState = .none
    /// 最近一次从播放器拿到进度的时间，用来在两次询问之间推算当前进度
    private(set) var fetchedAt = Date()

    /// 机器翻译（主窗口和桌面歌词共用）
    let translator = LyricsTranslator()

    /// AI 校准歌词时间
    let aligner = AIAligner()
    private var alignTask: Task<Void, Never>?

    private let settings: LyricsSettings
    /// 支持的播放器：VOX、音乐、QuickTime
    private let players = MusicPlayers.all
    /// 上一次在用的播放器，暂停时也继续跟着它
    private var activePlayer: String?
    private let lyricsProvider = LyricsProvider()
    private var timer: Timer?
    private var currentTrackID: String?
    private var lyricsTask: Task<Void, Never>?

    init(settings: LyricsSettings) {
        self.settings = settings
        observeTranslationSetting()
        observeAISetting()
        practice.monitor = self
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

    /// 歌词该显示到哪里：平时就是播放进度；练歌「轮到你唱」时，播放器暂停了，歌词照样按原唱的速度往前走
    func estimatedTime(at date: Date) -> Double? {
        if let guide = practice.guideTime(at: date) { return guide }
        return playerTime(at: date)
    }

    /// 推算某一刻播放器真正的播放进度（播放中就按经过的时间往前推）
    func playerTime(at date: Date) -> Double? {
        guard case .playing(let song) = status else { return nil }
        // 卡拉 OK：声音是 Pinkana 自己放的，看自己的进度
        if let time = practice.karaokeTime { return min(time, song.duration) }
        var time = song.currentTime
        if song.isPlaying { time += date.timeIntervalSince(fetchedAt) }
        return min(time, song.duration)
    }

    /// 某一刻应该显示第几行（已加上"提前量"）
    func currentLineIndex(at date: Date, leadTime: Double) -> Int? {
        guard let time = estimatedTime(at: date) else { return nil }
        let lines = lyricLines
        guard let index = LRCParser.currentIndex(in: lines, at: time + leadTime) else { return nil }

        // 有逐字时间时：上一句还没唱完，就先别换到下一句
        // （提前量会把快歌、拖长音的尾巴切掉），最晚在下一句真正开始时换
        if index > 0, time < lines[index].time,
           let until = lines[index - 1].sungUntil, time < until {
            return index - 1
        }
        return index
    }

    // MARK: - 控制播放器

    /// 跳到第几秒（进度条、点歌词都用这个）
    func seek(to seconds: Double) {
        if practice.karaokeOn {
            practice.karaokeSeek(to: seconds)
            showKaraokeState()
            return
        }
        guard var song = currentSong, let player = players.first(where: { $0.name == song.player }) else { return }
        let target = min(max(seconds, 0), song.duration)
        player.seek(to: target, in: song)
        // 不等下次询问，界面马上跳过去
        song.currentTime = target
        fetchedAt = Date()
        status = .playing(song)
    }

    /// 播放 / 暂停
    func togglePlayPause() {
        if practice.karaokeOn {
            practice.karaokeToggle()
            showKaraokeState()
            return
        }
        guard var song = currentSong, let player = players.first(where: { $0.name == song.player }) else { return }
        player.togglePlayPause(song)
        song.currentTime = estimatedTime(at: .now) ?? song.currentTime
        song.isPlaying.toggle()
        fetchedAt = Date()
        status = .playing(song)
    }

    // MARK: - 练歌

    /// 练歌模式（听一句唱一句、分段练习、卡拉 OK）
    let practice = PracticeSession()

    /// 卡拉 OK 时，界面上的进度、播放 / 暂停显示 Pinkana 自己放的状态
    func showKaraokeState() {
        guard var song = currentSong, let time = practice.karaokeTime else { return }
        song.currentTime = time
        song.isPlaying = practice.karaokePlaying
        fetchedAt = Date()
        status = .playing(song)
    }

    /// 卡拉 OK 结束：把歌交还给播放器，从 time 秒接着放（或停在那里）
    func takeBack(at time: Double, playing: Bool) {
        guard var song = currentSong else { return }
        song.isPlaying = false      // 卡拉 OK 时播放器一直是暂停的
        status = .playing(song)
        seek(to: time)
        setPlaying(playing)
    }

    /// 让播放器开始放 / 暂停（已经是那个状态就不动）
    func setPlaying(_ playing: Bool) {
        guard let song = currentSong, song.isPlaying != playing else { return }
        togglePlayPause()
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
        var newStatus = pickStatus()
        if practice.karaokeOn {
            if case .playing(var song) = newStatus, song.trackID == currentTrackID,
               !song.isPlaying || practice.karaokeAge < 2 {
                song.currentTime = practice.karaokeTime ?? song.currentTime
                song.isPlaying = practice.karaokePlaying
                newStatus = .playing(song)
            } else {
                // 你在播放器里又按了播放、换了歌，或者关掉了播放器：卡拉 OK 结束，听播放器的
                practice.stop(songChanged: true)
            }
        }
        fetchedAt = Date()
        if newStatus != status { status = newStatus }

        // 换歌了 → 读新的专辑封面
        if case .playing(let song) = newStatus {
            AlbumArt.shared.load(for: song.fileURL)
        } else if newStatus == .notRunning || newStatus == .idle {
            AlbumArt.shared.load(for: nil)
        }

        // 换歌了 → 重新找歌词，循环也取消
        if case .playing(let song) = newStatus, song.trackID != currentTrackID {
            currentTrackID = song.trackID
            practice.stop(songChanged: true)
            loadLyrics(for: song)
        }
    }

    /// 问每个打开着的播放器，挑出最该显示的那个
    private func pickStatus() -> PlayerStatus {
        let results = players.filter(\.isRunning).map { (name: $0.name, status: $0.fetchStatus()) }
        guard !results.isEmpty else { return .notRunning }

        func song(_ status: PlayerStatus) -> NowPlaying? {
            if case .playing(let song) = status { return song }
            return nil
        }

        // 1. 正在出声的那个
        if let hit = results.first(where: { song($0.status)?.isPlaying == true }) {
            activePlayer = hit.name
            return hit.status
        }
        // 2. 上一次在用的那个（比如暂停了）
        if let hit = results.first(where: { $0.name == activePlayer }), song(hit.status) != nil {
            return hit.status
        }
        // 3. 任何一个暂停着本地歌的
        if let hit = results.first(where: { song($0.status) != nil }) {
            activePlayer = hit.name
            return hit.status
        }
        // 4. 在线歌曲 → 出错 → 没有歌
        if let hit = results.first(where: { if case .notLocal = $0.status { return true }; return false }) {
            return hit.status
        }
        if let hit = results.first(where: { if case .failed = $0.status { return true }; return false }) {
            return hit.status
        }
        return .idle
    }

    private func loadLyrics(for song: NowPlaying) {
        lyricsTask?.cancel()
        alignTask?.cancel()
        aligner.reset()
        lyricsState = .loading
        let provider = lyricsProvider
        lyricsTask = Task {
            let result = await provider.load(for: song)
            guard !Task.isCancelled else { return }
            if let result {
                self.lyricsState = .loaded(result)
                self.requestTranslationIfNeeded()
                self.runAIAlignIfNeeded()
            } else {
                self.lyricsState = .notFound
            }
        }
    }

    // MARK: - 手动导入 / 编辑歌词

    /// 把拖进来的 LRC 文件绑定到正在播放的歌。成功返回 nil，失败返回原因
    func importLyrics(from url: URL) -> String? {
        guard let song = currentSong else {
            return tr("请先播放这首歌，再把歌词拖进来", "Play the song first, then drop the lyrics in")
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
            runAIAlignIfNeeded()
        }
        return nil
    }

    /// 自己输入歌名、歌手去网上搜歌词
    func searchLyrics(title: String, artist: String) async -> [LyricsCandidate] {
        await lyricsProvider.search(title: title, artist: artist)
    }

    /// 删掉手动歌词，重新自动找
    func removeManualLyrics(for song: NowPlaying) {
        lyricsProvider.deleteManual(for: song)
        if song.trackID == currentTrackID { loadLyrics(for: song) }
    }

    // MARK: - AI 校准

    /// 打开了 AI 校准，就在后台让 AI 听这首歌，算好以后换上更准的时间和逐字时间
    private func runAIAlignIfNeeded() {
        alignTask?.cancel()
        aligner.cancel()
        guard settings.aiAlign,
              let song = currentSong,
              case .loaded(let lyrics) = lyricsState,
              lyrics.lines.first?.words == nil   // 已经校准过
        else { return }

        let trackID = song.trackID
        alignTask = Task {
            guard let aligned = await aligner.align(song: song, lines: lyrics.lines) else { return }
            // 算的过程中换了歌、换了歌词，就不用了
            guard !Task.isCancelled,
                  self.currentTrackID == trackID,
                  case .loaded(let now) = self.lyricsState,
                  now.text == lyrics.text
            else { return }
            self.lyricsState = .loaded(LoadedLyrics(lines: aligned, source: now.source, text: now.text))
        }
    }

    /// 打开"AI 校准"开关时，马上校准当前这首歌
    private func observeAISetting() {
        withObservationTracking {
            _ = settings.aiAlign
        } onChange: {
            Task { @MainActor in
                self.runAIAlignIfNeeded()
                self.observeAISetting()
            }
        }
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
