import SwiftUI

struct ContentView: View {
    @Environment(PlayerMonitor.self) private var monitor
    @Environment(LyricsSettings.self) private var settings
    @Environment(\.openWindow) private var openWindow
    /// 正在把文件拖到窗口上
    @State private var isDropTargeted = false
    /// 拖进来的文件导入失败的原因
    @State private var dropError: String?
    /// 正在滚动歌词
    @State private var isScrolling = false
    /// 最后一次滚动歌词的时间
    @State private var lastScrollAt: Date?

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
        .toolbar { LyricsToolbar(settings: settings, monitor: monitor) }
        // 空格键：播放 / 暂停
        .background {
            Button("") { monitor.togglePlayPause() }
                .keyboardShortcut(.space, modifiers: [])
                .opacity(0)
                .allowsHitTesting(false)
        }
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
        } else if settings.windowTheme == .cover, let image = AlbumArt.shared.image {
            // 专辑封面：放大、很模糊，再压暗，白色歌词才看得清
            Color.black
                .overlay {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 50)
                        .saturation(1.3)
                }
                .overlay(Color.black.opacity(0.42))
                .clipped()
                .ignoresSafeArea()
                .id(ObjectIdentifier(image))
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.8), value: ObjectIdentifier(image))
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
            if monitor.practice.isOn {
                PracticeBar(practice: monitor.practice,
                            accent: accent.first ?? .pink,
                            textColor: currentColor,
                            otherColor: otherColor)
                Rectangle()
                    .fill(otherColor.opacity(0.2))
                    .frame(height: 1)
            }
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
                // 有封面就显示封面，鼠标移上去才出现 ▶ / ⏸；没有封面就是彩色方块
                CoverButton(image: AlbumArt.shared.image, isPlaying: song.isPlaying, accent: accent)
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
                Text(tr("可以改一下歌名、歌手再搜，或者把 LRC 文件拖进这个窗口",
                        "Search again with a different title or artist, or drop an LRC file into this window"))
            } actions: {
                HStack {
                    Button(tr("搜索歌词…", "Search Lyrics…")) {
                        openWindow(id: "search")
                        NSApp.activate()
                    }
                    .buttonStyle(.borderedProminent)
                    Button(tr("编辑歌词…", "Edit Lyrics…")) {
                        openWindow(id: "editor")
                        NSApp.activate()
                    }
                }
            }

        case .loaded(let lyrics):
            lyricsList(lyrics)
        }
    }

    // MARK: - 可以滚动的歌词列表（像手机上的歌词）

    /// 用户最后一次滚动歌词的时间；滚动后 4 秒内不自动跟随
    private static let browseTimeout: TimeInterval = 4
    /// 换句时滚动的手感：带一点点弹性
    static let lineSpring = Animation.spring(response: 0.6, dampingFraction: 0.82)

    private func lyricsList(_ lyrics: LoadedLyrics) -> some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { context in
            let playing = monitor.currentLineIndex(at: context.date, leadTime: settings.leadTime) ?? -1
            let browsing = isScrolling
                || (lastScrollAt.map { context.date.timeIntervalSince($0) < Self.browseTimeout } ?? false)

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(spacing: 14) {
                        // 上下留空，第一句和最后一句也能停在中间
                        Color.clear.frame(height: 90)
                        ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { index, line in
                            lineRow(line, index: index, isCurrent: index == playing,
                                    karaoke: index == playing && settings.karaoke && line.words != nil,
                                    deadline: lyrics.lines.indices.contains(index + 1) ? lyrics.lines[index + 1].time : nil,
                                    // 离正在唱的那句有多远；浏览时不聚焦，每句都看得清
                                    focusDistance: settings.focusEffect && !browsing && playing >= 0
                                        ? abs(index - playing) : 0)
                                .id(index)
                        }
                        Color.clear.frame(height: 90)
                    }
                    .padding(.horizontal, 20)
                }
                .scrollIndicators(.never)
                // 用手指 / 鼠标滚动时进入"浏览"状态，不自动跟随
                .onScrollPhaseChange { _, phase in
                    switch phase {
                    case .tracking, .interacting, .decelerating:
                        isScrolling = true
                        lastScrollAt = .now
                    case .idle:
                        if isScrolling { lastScrollAt = .now }
                        isScrolling = false
                    default:
                        break
                    }
                }
                // 没在浏览时，正在唱的那句自动滚到中间
                .onChange(of: playing) {
                    guard !browsing, playing >= 0 else { return }
                    withAnimation(Self.lineSpring) { proxy.scrollTo(playing, anchor: .center) }
                }
                // 浏览结束（4 秒没动），滚回正在唱的那句
                .onChange(of: browsing) {
                    guard !browsing, playing >= 0 else { return }
                    withAnimation(Self.lineSpring) { proxy.scrollTo(playing, anchor: .center) }
                }
                .onAppear {
                    if playing >= 0 { proxy.scrollTo(playing, anchor: .center) }
                }
                .overlay(alignment: .bottom) {
                    VStack(spacing: 6) {
                        if browsing, playing >= 0 {
                            Button {
                                lastScrollAt = nil
                                withAnimation(.easeOut(duration: 0.35)) { proxy.scrollTo(playing, anchor: .center) }
                            } label: {
                                Label(tr("回到正在唱的", "Back to current line"), systemImage: "arrow.uturn.down")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(.ultraThinMaterial, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .transition(.opacity)
                        }
                        footer(lyrics)
                    }
                    .padding(.bottom, 8)
                }
            }
        }
    }

    /// 一行歌词：正在唱的大而清楚，其他小而淡。鼠标移上去，旁边出现 ▶ 从这句开始播放
    private func lineRow(_ line: LyricLine, index: Int, isCurrent: Bool, karaoke: Bool, deadline: Double?,
                         focusDistance: Int) -> some View {
        LyricRowView(line: line,
                     isCurrent: isCurrent,
                     karaoke: karaoke,
                     deadline: deadline,
                     focusDistance: focusDistance,
                     currentColor: currentColor,
                     otherColor: otherColor,
                     accent: accent.first ?? .pink,
                     inPractice: monitor.practice.range?.contains(index) ?? false,
                     practicing: monitor.practice.isPractising) {
            lastScrollAt = nil
            if monitor.practice.isOn {
                // 练歌时：从这句开始练（分段练习就练这句所在的段）
                monitor.practice.select(line: index)
            } else {
                // 从这句的开头放（稍微提前一点，第一个字不会被切掉）
                monitor.seek(to: max(line.time - 0.3, 0))
            }
        }
    }

    /// AI 校准的状态
    @ViewBuilder
    private var aiStatus: some View {
        switch monitor.aligner.status {
        case .idle:
            EmptyView()
        case .running:
            Label(tr("AI 校准中：\(monitor.aligner.progress)", "AI timing: \(monitor.aligner.progress)"),
                  systemImage: "waveform")
        case .done:
            Label(monitor.aligner.fixCount > 0
                  ? tr("AI 已校准，改了 \(monitor.aligner.fixCount) 处读音", "AI timed, \(monitor.aligner.fixCount) readings fixed")
                  : tr("AI 已校准", "AI timed"),
                  systemImage: "waveform.badge.checkmark")
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
    }

    private func footer(_ lyrics: LoadedLyrics) -> some View {
        HStack(spacing: 12) {
            if monitor.practice.finished, !monitor.practice.isOn {
                Label(monitor.practice.mode == .karaoke ? tr("唱完了 🎉", "Well sung 🎉")
                      : tr("整首练完了 🎉", "Finished the whole song 🎉"), systemImage: "mic")
                    .foregroundStyle(accent.first ?? .pink)
            }
            Label(lyrics.source.title, systemImage: "text.quote")
            if settings.aiAlign {
                aiStatus
            }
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

/// 练歌、卡拉 OK 时，顶部的控制条
struct PracticeBar: View {
    @Bindable var practice: PracticeSession
    let accent: Color
    let textColor: Color
    let otherColor: Color

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                if practice.mode == .karaoke {
                    karaokeControls
                } else {
                    Picker("", selection: $practice.mode) {
                        ForEach(PracticeSession.Mode.practiceModes) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    Spacer()
                }
                Button {
                    practice.stop()
                } label: {
                    Label(practice.mode == .karaoke ? tr("结束", "End") : tr("结束练歌", "End practice"),
                          systemImage: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(otherColor)
            }

            if practice.mode == .section {
                sectionChips
                if practice.isSectionDone {
                    // 这段唱完了，停下来让你想想唱得怎么样，再自己选
                    HStack(spacing: 10) {
                        Text(tr("这段唱完了", "Part finished"))
                            .foregroundStyle(textColor)
                        Button {
                            practice.repeatSection()
                        } label: {
                            Label(tr("再来一遍", "Again"), systemImage: "arrow.counterclockwise")
                        }
                        Button {
                            practice.continueToNextSection()
                        } label: {
                            Label(tr("继续下一段", "Next part"), systemImage: "forward.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                        Spacer()
                    }
                }
            } else if practice.mode == .listenSing {
                lineControls
                accompanimentControls
            }
        }
        .font(.callout)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    /// 听一句，唱一句：上一句 / 现在是听还是唱 / 下一句
    private var lineControls: some View {
        HStack(spacing: 10) {
            Button { practice.previous() } label: { Image(systemName: "backward.end.fill") }
                .buttonStyle(.plain)
                .help(tr("上一句", "Previous line"))

            TimelineView(.periodic(from: .now, by: 0.2)) { context in
                Group {
                    if practice.isYourTurn {
                        Label(tr("第 \(practice.line + 1) 句 · 轮到你唱了 · \(Int(practice.secondsLeft(at: context.date).rounded(.up))) 秒",
                                 "Line \(practice.line + 1) · Your turn · \(Int(practice.secondsLeft(at: context.date).rounded(.up))) s"),
                              systemImage: "mic.fill")
                            .foregroundStyle(accent)
                    } else {
                        Label(tr("第 \(practice.line + 1) 句 · 先听原唱", "Line \(practice.line + 1) · Listen"),
                              systemImage: "ear")
                            .foregroundStyle(textColor)
                    }
                }
                .monospacedDigit()
            }

            Button { practice.next() } label: { Image(systemName: "forward.end.fill") }
                .buttonStyle(.plain)
                .help(tr("下一句", "Next line"))

            Spacer()
        }
        .foregroundStyle(accent)
    }

    /// 卡拉 OK：「伴奏 / 原唱」切换，开头可以选首句导唱；伴奏还没准备好时显示进度
    @ViewBuilder
    private var karaokeControls: some View {
        if practice.karaokeOn {
            Picker("", selection: $practice.karaokeOriginal) {
                Text(tr("伴奏", "Backing")).tag(false)
                Text(tr("原唱", "Original")).tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        } else if practice.karaokeProblem {
            Label(tr("伴奏打不开，结束后再试一次", "Couldn’t open the backing track. End and try again"),
                  systemImage: "exclamationmark.triangle")
                .foregroundStyle(otherColor)
        } else {
            accompanimentStatus
                .foregroundStyle(otherColor)
        }
        // 只在开头显示：第一句唱完就用不到了
        if practice.beforeFirstLineEnds, !practice.karaokeProblem, ModelStore.vocals.state == .installed {
            Toggle(tr("首句导唱", "Guide first line"), isOn: $practice.karaokeGuide)
                .toggleStyle(.checkbox)
                .foregroundStyle(textColor)
                .disabled(practice.karaokeOriginal)
                .help(tr("第一句由原唱带着唱，唱完自动切成伴奏", "The original singer leads the first line, then it switches to the backing track"))
        }
        Spacer()
    }

    /// 原唱音量、AI 伴奏准备得怎么样了
    private var accompanimentControls: some View {
        HStack(spacing: 10) {
            if ModelStore.vocals.state == .installed {
                Text(tr("原唱", "Vocals"))
                Slider(value: $practice.vocalLevel, in: 0...1)
                    .controlSize(.mini)
                    .frame(width: 110)
                    .help(tr("伴奏里留多少原唱：最左边是纯伴奏", "How much of the original vocal to keep; far left is backing only"))
                Text("\(Int((practice.vocalLevel * 100).rounded()))%")
                    .monospacedDigit()
            }
            Spacer()
            accompanimentStatus
                .lineLimit(1)
        }
        .font(.caption)
        .foregroundStyle(otherColor)
    }

    @ViewBuilder
    private var accompanimentStatus: some View {
        switch ModelStore.vocals.state {
        case .notInstalled, .failed:
            Button(tr("下载 AI 消音模型（\(ModelStore.vocals.approximateSize)）",
                      "Download AI vocal removal (\(ModelStore.vocals.approximateSize))")) {
                ModelStore.vocals.download()
            }
            .controlSize(.small)
            .help(tr("伴奏会干净很多，还能自己调原唱留多少", "Much cleaner backing, with adjustable original vocals"))
        case .downloading(let fraction):
            Text(tr("正在下载消音模型 \(Int(fraction * 100))%", "Downloading model \(Int(fraction * 100))%"))
                .monospacedDigit()
        case .installing:
            Text(tr("正在安装消音模型…", "Installing model…"))
        case .installed:
            switch StemLibrary.shared.status {
            case .idle:
                EmptyView()
            case .loading:
                Text(tr("正在加载消音模型…", "Loading model…"))
            case .working(let fraction):
                Text(tr("AI 正在消音 \(Int(fraction * 100))%", "Removing vocals \(Int(fraction * 100))%"))
                    .monospacedDigit()
            case .ready:
                Label(tr("AI 伴奏", "AI backing"), systemImage: "checkmark.circle")
            case .failed(let message):
                Label(tr("AI 消音失败", "AI vocal removal failed"), systemImage: "exclamationmark.triangle")
                    .help(message)
            }
        }
    }

    /// 分段练习：一段一个按钮，点哪段就循环哪段
    private var sectionChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(practice.sections) { section in
                    let selected = section.id == practice.section
                    Button {
                        practice.select(section: section.id)
                    } label: {
                        Text(section.isChorus
                             ? tr("第 \(section.id + 1) 段 · 副歌", "Part \(section.id + 1) · Chorus")
                             : tr("第 \(section.id + 1) 段", "Part \(section.id + 1)"))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(selected ? accent : otherColor.opacity(0.15)))
                            .foregroundStyle(selected ? Color.white : textColor)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// 歌词列表里的一行
struct LyricRowView: View {
    @Environment(PlayerMonitor.self) private var monitor
    @Environment(LyricsSettings.self) private var settings

    let line: LyricLine
    let isCurrent: Bool
    /// 卡拉 OK：这句要不要逐字变色
    let karaoke: Bool
    /// 下一句开始的时间（这句的颜色要在这之前盖满）
    let deadline: Double?
    /// 聚焦效果：离正在唱的那句隔了几句（0 = 不模糊）
    let focusDistance: Int
    let currentColor: Color
    let otherColor: Color
    let accent: Color
    /// 这句正在练
    let inPractice: Bool
    /// 在练歌模式里（▶ 变成「从这句开始练」）
    let practicing: Bool
    let onPlay: () -> Void

    @State private var hovering = false

    var body: some View {
        Group {
            if karaoke {
                // 卡拉 OK：每秒刷新 30 次，颜色才会平滑地覆盖过去
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    lineContent(sung: line.sungProgress(at: monitor.estimatedTime(at: context.date) ?? 0,
                                                      deadline: deadline))
                }
            } else {
                lineContent(sung: nil)
            }
        }
        // 聚焦：越远越淡、越模糊；鼠标移上去就变清楚
        .blur(radius: hovering ? 0 : focusBlur)
        .opacity(hovering ? 1 : focusOpacity)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .padding(.horizontal, 36)   // 两边给时间、▶ 按钮留位置
        .background {
            RoundedRectangle(cornerRadius: 10)
                .fill(inPractice ? accent.opacity(hovering ? 0.22 : 0.14) : otherColor.opacity(hovering ? 0.1 : 0))
        }
        // 鼠标移上去：左边出现这句的时间，右边出现 ▶
        .overlay(alignment: .leading) {
            if hovering {
                Text(Self.timeText(line.time))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(otherColor)
                    .padding(.leading, 6)
            }
        }
        .overlay(alignment: .trailing) {
            if hovering {
                Button(action: onPlay) {
                    Image(systemName: practicing ? "mic.circle.fill" : "play.circle.fill")
                        .font(.title2)
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .help(practicing ? tr("从这句开始练", "Practise from this line") : tr("从这句开始播放", "Play from this line"))
                .padding(.trailing, 4)
            }
        }
        .contentShape(Rectangle())
        // 练歌时：直接点一下这句，就从这句开始练
        .onTapGesture { if practicing { onPlay() } }
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .animation(ContentView.lineSpring, value: isCurrent)
        .animation(.easeInOut(duration: 0.5), value: focusDistance)
    }

    private var focusBlur: Double {
        isCurrent || focusDistance == 0 ? 0 : min(Double(focusDistance), 4) * 0.9
    }

    private var focusOpacity: Double {
        isCurrent || focusDistance == 0 ? 1 : max(0.9 - Double(focusDistance) * 0.13, 0.35)
    }

    private static func timeText(_ seconds: Double) -> String {
        let s = Int(seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// 歌词原文 + 翻译
    private func lineContent(sung: Double?) -> some View {
        let fontSize: Double = isCurrent ? 21 : 15
        return VStack(spacing: 6) {
            FuriganaText(text: line.text.isEmpty ? "♪" : line.text,
                         fontSize: fontSize,
                         weight: isCurrent ? .bold : .regular,
                         color: isCurrent ? currentColor : otherColor.opacity(0.85),
                         style: settings.showFurigana ? settings.rubyStyle : nil,
                         design: settings.fontDesign.design,
                         sung: sung,
                         sungColor: settings.highlightColor,
                         fixes: line.readingFixes)
            if settings.showTranslation, let translation = monitor.translator.translation(for: line) {
                Text(translation)
                    .font(.system(size: fontSize * 0.62))
                    .foregroundStyle(otherColor)
            }
        }
    }
}

/// 顶部左边的小封面，同时也是播放 / 暂停按钮
struct CoverButton: View {
    let image: NSImage?
    let isPlaying: Bool
    let accent: [Color]
    @State private var hovering = false

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(colors: accent, startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            if image == nil || hovering || !isPlaying {
                Color.black.opacity(image == nil ? 0 : 0.35)
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .shadow(color: .black.opacity(image == nil ? 0 : 0.25), radius: 4, y: 2)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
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
