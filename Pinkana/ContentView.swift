import SwiftUI

struct ContentView: View {
    @State private var monitor = PlayerMonitor()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch monitor.status {
            case .notRunning:
                Label("VOX 没有打开", systemImage: "music.note")
                    .foregroundStyle(.secondary)

            case .idle:
                Label("VOX 没有在播放", systemImage: "pause.circle")
                    .foregroundStyle(.secondary)

            case .notLocal(let title):
                Label("「\(title)」不是本地歌曲，Pinkana 只支持本地歌曲",
                      systemImage: "icloud.slash")
                    .foregroundStyle(.orange)

            case .playing(let song):
                Text(song.title).font(.title2.bold())
                Text(song.artist).foregroundStyle(.secondary)
                ProgressView(value: min(song.currentTime, song.duration),
                             total: max(song.duration, 1))
                HStack {
                    Text(timeText(song.currentTime))
                    Spacer()
                    Text(timeText(song.duration))
                }
                .font(.caption.monospacedDigit())

                Divider().padding(.vertical, 6)

                lyricsView(for: song)

            case .failed(let message):
                Label("出错了：\(message)", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            }
        }
        .padding(20)
        .frame(minWidth: 420, alignment: .leading)
        .onAppear { monitor.start() }
        .onDisappear { monitor.stop() }
    }

    @ViewBuilder
    private func lyricsView(for song: NowPlaying) -> some View {
        switch monitor.lyricsState {
        case .none:
            EmptyView()

        case .loading:
            ProgressView("正在找歌词…").controlSize(.small)

        case .notFound:
            Label("没找到这首歌的同步歌词", systemImage: "text.badge.xmark")
                .foregroundStyle(.secondary)

        case .loaded(let lyrics):
            let index = LRCParser.currentIndex(in: lyrics.lines, at: song.currentTime) ?? -1
            VStack(alignment: .leading, spacing: 10) {
                Text(lineText(lyrics.lines, index - 1))
                    .foregroundStyle(.secondary)
                Text(lineText(lyrics.lines, index))
                    .font(.title3.bold())
                Text(lineText(lyrics.lines, index + 1))
                    .foregroundStyle(.secondary)
                Text("歌词来源：\(lyrics.source.rawValue)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 4)
            }
        }
    }

    private func lineText(_ lines: [LyricLine], _ index: Int) -> String {
        lines.indices.contains(index) ? lines[index].text : " "
    }

    /// 把秒数变成 "4:29" 这种格式
    private func timeText(_ seconds: Double) -> String {
        let s = Int(seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

#Preview {
    ContentView()
}
