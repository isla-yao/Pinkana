import SwiftUI

struct ContentView: View {
    @Environment(PlayerMonitor.self) private var monitor
    @Environment(LyricsSettings.self) private var settings
    @Environment(\.openWindow) private var openWindow
    /// 正在把文件拖到窗口上
    @State private var isDropTargeted = false
    /// 拖进来的文件导入失败的原因
    @State private var dropError: String?

    /// 当前主题；"跟随系统"时为 nil
    private var theme: ThemeColors? { settings.themeColors }
    private var currentColor: Color { theme?.current ?? .primary }
    private var otherColor: Color { theme?.other ?? .secondary }
    private var accent: [Color] { theme?.accent ?? [.pink, .purple] }

    var body: some View {
        Group {
            switch monitor.status {
            case .notRunning:
                ContentUnavailableView(tr("没有打开播放器", "No player is open"), systemImage: "music.note",
                                       description: Text(tr("用 VOX、音乐或 QuickTime 播放一首本地歌曲",
                                                            "Play a song from your Mac in VOX, Music or QuickTime")))
            case .idle:
                ContentUnavailableView(tr("没有在播放", "Nothing is playing"), systemImage: "pause.circle",
                                       description: Text(tr("在 VOX、音乐或 QuickTime 里播放一首本地歌曲",
                                                            "Play a song from your Mac in VOX, Music or QuickTime")))
            case .notLocal(let title):
                ContentUnavailableView(tr("只支持本地歌曲", "Local songs only"), systemImage: "icloud.slash",
                                       description: Text(tr("「\(title)」不是电脑上的音频文件",
                                                            "“\(title)” is not an audio file on this Mac")))
            case .playing(let song):
                playingView(song)
            case .failed(let message):
                ContentUnavailableView(tr("出错了", "Something went wrong"), systemImage: "exclamationmark.triangle",
                                       description: Text(message))
            }
        }
        .foregroundStyle(currentColor)
        .frame(minWidth: 360, minHeight: 260)
        .background { themeBackground }
        // 自定义配色调低透明度时，窗口变半透明，透出后面的桌面
        .modifier(GlassWindow(enabled: settings.windowTheme == .custom && settings.customOpacity < 1))
        .toolbar { LyricsToolbar(settings: settings) }
        .toolbarBackground(settings.windowTheme == .system ? .automatic : .hidden, for: .windowToolbar)
        .modifier(TranslationRunner(translator: monitor.translator))
        // 把 LRC 文件拖进主窗口 → 绑定到正在播放的歌
        .dropDestination(for: URL.self) { urls, _ in
            handleDrop(urls)
        } isTargeted: { isDropTargeted = $0 }
        .overlay { if isDropTargeted { dropHint } }
        .alert(tr("没能导入歌词", "Couldn’t import lyrics"),
               isPresented: Binding(get: { dropError != nil }, set: { if !$0 { dropError = nil } })) {
            Button("OK") { dropError = nil }
        } message: {
            Text(dropError ?? "")
        }
    }

    private func handleDrop(_ urls: [URL]) -> Bool {
        guard let url = urls.first(where: { ["lrc", "txt"].contains($0.pathExtension.lowercased()) }) else {
            dropError = tr("只能拖入 .lrc 或 .txt 歌词文件", "Only .lrc or .txt lyrics files can be dropped")
            return false
        }
        dropError = monitor.importLyrics(from: url)
        return dropError == nil
    }

    /// 拖文件到窗口上方时的提示
    private var dropHint: some View {
        RoundedRectangle(cornerRadius: 12)
            .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
            .foregroundStyle(accent.first ?? .pink)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                Label(tr("松开，用这份歌词", "Drop to use these lyrics"), systemImage: "text.badge.plus")
                    .font(.title3.weight(.semibold))
            }
            .padding(10)
            .allowsHitTesting(false)
    }

    /// 主题背景：上下两种颜色的渐变，铺满整个窗口（包括标题栏）
    @ViewBuilder
    private var themeBackground: some View {
        if settings.windowTheme == .custom {
            switch settings.customFill {
            case .color:
                settings.customTop
                    .opacity(settings.customOpacity)
                    .ignoresSafeArea()
            case .image:
                if let image = WallpaperSnapshot.shared.image {
                    // 图片铺满窗口，按设置模糊，再盖一层淡淡的白色或黑色让歌词看得清
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: settings.snapshotBlur)
                        .overlay(WallpaperSnapshot.shared.isLight ? Color.white.opacity(0.3) : Color.black.opacity(0.25))
                        .opacity(settings.customOpacity)
                        .clipped()
                        .ignoresSafeArea()
                }
            }
        } else if let theme {
            LinearGradient(colors: [theme.top, theme.bottom], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }

    // MARK: - 正在播放

    private func playingView(_ song: NowPlaying) -> some View {
        VStack(spacing: 0) {
            header(song)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            Rectangle()
                .fill(otherColor.opacity(0.2))
                .frame(height: 1)
            lyricsArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// 顶部：歌名、歌手、进度
    private func header(_ song: NowPlaying) -> some View {
        HStack(spacing: 12) {
            // 点一下：播放 / 暂停
            Button {
                monitor.togglePlayPause()
            } label: {
                RoundedRectangle(cornerRadius: 8)
                    .fill(LinearGradient(colors: accent, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 40, height: 40)
                    .overlay {
                        Image(systemName: song.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                    }
            }
            .buttonStyle(.plain)
            .help(song.isPlaying ? tr("暂停", "Pause") : tr("播放", "Play"))

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.headline)
                            .foregroundStyle(currentColor)
                            .lineLimit(1)
                        Text(song.artist)
                            .font(.subheadline)
                            .foregroundStyle(otherColor)
                            .lineLimit(1)
                    }
                    Spacer()
                    Text("\(song.player) · \(timeText(song.currentTime)) / \(timeText(song.duration))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(otherColor)
                }
                ProgressBar(fraction: song.duration > 0 ? song.currentTime / song.duration : 0,
                            colors: accent,
                            trackColor: otherColor.opacity(0.2)) { fraction in
                    monitor.seek(to: fraction * song.duration)
                }
            }
        }
    }

    // MARK: - 歌词

    @ViewBuilder
    private var lyricsArea: some View {
        switch monitor.lyricsState {
        case .none:
            Color.clear

        case .loading:
            ProgressView(tr("正在找歌词…", "Finding lyrics…"))
                .controlSize(.small)

        case .notFound:
            ContentUnavailableView {
                Label(tr("没找到同步歌词", "No synced lyrics found"), systemImage: "text.badge.xmark")
            } description: {
                Text(tr("把 LRC 文件拖进这个窗口，或者自己粘贴、编辑歌词",
                        "Drop an LRC file into this window, or paste and edit lyrics yourself"))
            } actions: {
                Button(tr("编辑歌词…", "Edit Lyrics…")) {
                    openWindow(id: "editor")
                    NSApp.activate()
                }
            }

        case .loaded(let lyrics):
            // 每 0.1 秒刷新一次；已加上"提前量"，歌词比歌声早一点出现
            TimelineView(.periodic(from: .now, by: 0.1)) { context in
                let index = monitor.currentLineIndex(at: context.date, leadTime: settings.leadTime) ?? -1
                VStack(spacing: 16) {
                    Spacer(minLength: 0)
                    lineView(lyrics.lines, index - 1, isCurrent: false)
                    lineView(lyrics.lines, index, isCurrent: true)
                    lineView(lyrics.lines, index + 1, isCurrent: false)
                    Spacer(minLength: 0)
                    footer(lyrics)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .animation(.easeOut(duration: 0.25), value: index)
            }
        }
    }

    /// 一行歌词：当前句大而清楚，前后句小而淡；翻译在下面
    @ViewBuilder
    private func lineView(_ lines: [LyricLine], _ index: Int, isCurrent: Bool) -> some View {
        let line = lines.indices.contains(index) ? lines[index] : nil
        let fontSize: Double = isCurrent ? 21 : 14

        VStack(spacing: 6) {
            FuriganaText(text: line?.text ?? " ",
                         fontSize: fontSize,
                         weight: isCurrent ? .bold : .regular,
                         color: isCurrent ? currentColor : otherColor,
                         style: settings.showFurigana ? settings.rubyStyle : nil)
            if settings.showTranslation, let line, let translation = monitor.translator.translation(for: line) {
                Text(translation)
                    .font(.system(size: fontSize * 0.62))
                    .foregroundStyle(otherColor)
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        // 点上一句 / 下一句：跳到那句开始唱的地方
        .onTapGesture {
            if let line { monitor.seek(to: line.time) }
        }
        .help(line == nil ? "" : tr("点一下跳到这一句", "Click to jump to this line"))
    }

    private func footer(_ lyrics: LoadedLyrics) -> some View {
        HStack(spacing: 12) {
            Label(lyrics.source.title, systemImage: "text.quote")
            if settings.showTranslation, monitor.translator.usesMachineTranslation(lyrics.lines) {
                Label(tr("macOS 翻译，仅供参考", "Machine translation by macOS"), systemImage: "character.bubble")
            }
            if settings.showTranslation, let error = monitor.translator.errorMessage {
                Label(tr("翻译失败：\(error)", "Translation failed: \(error)"), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            }
        }
        .font(.caption2)
        .foregroundStyle(otherColor.opacity(0.8))
    }

    /// 把秒数变成 "4:29" 这种格式
    private func timeText(_ seconds: Double) -> String {
        let s = Int(seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// 毛玻璃：整个窗口变成半透明，透出后面的桌面
struct GlassWindow: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.containerBackground(.ultraThinMaterial, for: .window)
        } else {
            content
        }
    }
}

/// 细的圆角进度条；可以点击或拖动来跳进度
struct ProgressBar: View {
    let fraction: Double
    var colors: [Color] = [.pink, .purple]
    var trackColor: Color = .gray.opacity(0.2)
    /// 松开鼠标时调用，参数是 0~1 的位置；不传就不能拖
    var onSeek: ((Double) -> Void)? = nil

    /// 拖动中的位置（还没松手）
    @State private var dragFraction: Double?
    @State private var hovering = false

    var body: some View {
        GeometryReader { geometry in
            let shown = min(max(dragFraction ?? fraction, 0), 1)
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(trackColor)
                Capsule()
                    .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .frame(width: width * shown)
                if onSeek != nil, hovering || dragFraction != nil {
                    Circle()
                        .fill(.white)
                        .shadow(radius: 1)
                        .frame(width: 10, height: 10)
                        .offset(x: width * shown - 5)
                }
            }
            .frame(height: hovering || dragFraction != nil ? 6 : 4)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard onSeek != nil, width > 0 else { return }
                        dragFraction = value.location.x / width
                    }
                    .onEnded { value in
                        guard let onSeek, width > 0 else { return }
                        onSeek(min(max(value.location.x / width, 0), 1))
                        dragFraction = nil
                    }
            )
        }
        .frame(height: 12)   // 比看起来的粗一点，好点中
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

#Preview {
    let settings = LyricsSettings()
    ContentView()
        .environment(settings)
        .environment(PlayerMonitor(settings: settings))
}
