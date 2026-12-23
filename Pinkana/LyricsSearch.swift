import SwiftUI

/// "搜索歌词"窗口：自己改歌名、歌手，从网上的歌词库里挑一份用
struct LyricsSearchView: View {
    @Environment(PlayerMonitor.self) private var monitor

    /// 选中的歌词存给哪首歌（打开窗口时正在播放的那首）
    @State private var song: NowPlaying?
    @State private var title = ""
    @State private var artist = ""
    @State private var results: [LyricsCandidate] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var message: String?
    @State private var usedID: UUID?

    var body: some View {
        VStack(spacing: 0) {
            form
                .padding(14)
            Divider()
            resultList
            if let message {
                Divider()
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(8)
            }
        }
        .frame(minWidth: 480, minHeight: 400)
        .onAppear { fillFromCurrentSong() }
        // 换歌时，如果还没搜过，就跟着换
        .onChange(of: monitor.currentSong?.trackID) {
            if !hasSearched { fillFromCurrentSong() }
        }
    }

    // MARK: - 上面：歌名、歌手

    private var form: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let song {
                Text(tr("找到的歌词会用在：\(song.title)", "Lyrics will be used for: \(song.title)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text(tr("先在播放器里播放一首歌", "Play a song in your player first"))
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 8) {
                TextField(tr("歌名", "Title"), text: $title)
                    .onSubmit(runSearch)
                TextField(tr("歌手（可以不填）", "Artist (optional)"), text: $artist)
                    .onSubmit(runSearch)
                Button(tr("搜索", "Search"), action: runSearch)
                    .keyboardShortcut(.return, modifiers: [])
                    .buttonStyle(.borderedProminent)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || isSearching)
            }
            .textFieldStyle(.roundedBorder)

            Text(tr("搜不到的话，试试只填歌名、改成简体 / 繁体，或者换一种写法",
                    "No luck? Try the title only, or a different spelling"))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    // MARK: - 下面：搜索结果

    @ViewBuilder
    private var resultList: some View {
        if isSearching {
            ProgressView(tr("正在搜索…", "Searching…"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if hasSearched && results.isEmpty {
            ContentUnavailableView(tr("没有找到带时间的歌词", "No synced lyrics found"),
                                   systemImage: "magnifyingglass",
                                   description: Text(tr("换个歌名或歌手再试试", "Try another title or artist")))
        } else if results.isEmpty {
            ContentUnavailableView(tr("改好歌名和歌手，点搜索", "Edit the title and artist, then search"),
                                   systemImage: "text.magnifyingglass")
        } else {
            List(results) { item in
                row(item)
            }
            .listStyle(.inset)
        }
    }

    private func row(_ item: LyricsCandidate) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.headline).lineLimit(1)
                HStack(spacing: 6) {
                    Text(item.artist.isEmpty ? "—" : item.artist)
                    Text("·")
                    Text(item.source.title)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer()
            durationBadge(item.duration)
            if usedID == item.id {
                Label(tr("已使用", "In use"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.callout)
            } else {
                Button(tr("用这个", "Use")) { use(item) }
                    .disabled(song == nil)
            }
        }
        .padding(.vertical, 4)
    }

    /// 时长：和正在放的歌差多少秒（差得多的可能是别的版本）
    @ViewBuilder
    private func durationBadge(_ duration: Double?) -> some View {
        if let duration {
            let text = Self.timeText(duration)
            if let song, song.duration > 0 {
                let diff = abs(duration - song.duration)
                Text(diff < 3 ? "\(text) ✓" : tr("\(text)（差 \(Int(diff)) 秒）", "\(text) (\(Int(diff))s off)"))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(diff < 3 ? .green : (diff < 15 ? .secondary : .orange))
            } else {
                Text(text).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 动作

    private func fillFromCurrentSong() {
        song = monitor.currentSong
        title = song?.title ?? ""
        artist = song?.artist ?? ""
        results = []
        hasSearched = false
        message = nil
        usedID = nil
    }

    private func runSearch() {
        guard !title.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if song == nil { song = monitor.currentSong }
        isSearching = true
        hasSearched = true
        message = nil
        usedID = nil
        Task {
            var found = await monitor.searchLyrics(title: title, artist: artist)
            // 时长和正在放的歌最接近的排前面
            if let target = song?.duration, target > 0 {
                found.sort { abs(($0.duration ?? 9999) - target) < abs(($1.duration ?? 9999) - target) }
            }
            results = found
            isSearching = false
        }
    }

    private func use(_ item: LyricsCandidate) {
        guard let song else { return }
        if let error = monitor.saveLyrics(item.text, for: song) {
            message = error
        } else {
            usedID = item.id
            message = tr("已经用上了，以后放这首歌会自动用这份歌词。想换回自动搜索，到「编辑歌词」里删除",
                         "Done. This song will use these lyrics from now on. To go back to automatic search, delete them in Edit Lyrics")
        }
    }

    private static func timeText(_ seconds: Double) -> String {
        let s = Int(seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
