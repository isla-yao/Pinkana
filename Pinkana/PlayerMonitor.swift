import Foundation
import Observation

/// 每 0.5 秒问一次播放器在放什么；换歌时自动找歌词
@MainActor
@Observable
final class PlayerMonitor {
    private(set) var status: PlayerStatus = .notRunning
    private(set) var lyricsState: LyricsState = .none

    private let player = VoxPlayer()
    private let lyricsProvider = LyricsProvider()
    private var timer: Timer?
    private var currentTrackID: String?
    private var lyricsTask: Task<Void, Never>?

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
            } else {
                self.lyricsState = .notFound
            }
        }
    }
}
