import AppKit
import SwiftUI

// MARK: - 桌面歌词窗口

/// 负责创建一个透明、浮在所有窗口最上层的歌词条
@MainActor
final class DesktopLyricsController {
    private var panel: NSPanel?
    private var settings: LyricsSettings?
    /// 歌词框在窗口里的位置（SwiftUI 坐标：左上角为原点）
    private var hitFrame: CGRect = .zero
    private var mouseTimer: Timer?

    func setUp(monitor: PlayerMonitor, settings: LyricsSettings) {
        guard panel == nil, let screen = NSScreen.main else { return }
        self.settings = settings

        let width = screen.visibleFrame.width
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 240),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating                 // 浮在普通窗口上面
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true         // 一开始不接收点击；鼠标移到歌词上才接收（见 updatePassThrough）
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        panel.contentView = NSHostingView(
            rootView: DesktopLyricsView(
                maxWidth: width,
                onDragChanged: { self.dragChanged() },
                onDragEnded: { self.dragEnded() },
                onHitFrame: { self.hitFrame = $0 }
            )
                .environment(monitor)
                .environment(settings)
        )

        self.panel = panel
        update()
        observeSettings()
        startMousePassThrough()
    }

    // MARK: - 只有歌词那一块能点，其他透明的地方点击直接穿过去

    /// 桌面歌词窗口是一整条很宽很高的透明窗口。
    /// 每秒检查 20 次鼠标在不在歌词框上：不在的话，窗口就不接收点击，下面的图标、窗口都能照常点
    private func startMousePassThrough() {
        mouseTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePassThrough() }
        }
    }

    private func updatePassThrough() {
        guard let panel, let content = panel.contentView else { return }
        // 正在拖动时一直接收鼠标
        if dragStartMouse != nil {
            panel.ignoresMouseEvents = false
            return
        }
        let flipped = NSRect(x: hitFrame.minX, y: content.bounds.height - hitFrame.maxY,
                             width: hitFrame.width, height: hitFrame.height)
        let onScreen = panel.convertToScreen(flipped).insetBy(dx: -8, dy: -8)
        let inside = !hitFrame.isEmpty && onScreen.contains(NSEvent.mouseLocation)
        if panel.ignoresMouseEvents == inside {
            panel.ignoresMouseEvents = !inside
            if !inside {
                // 鼠标是在窗口不接收点击时离开的，收不到"离开"的消息，主动把按钮藏起来
                NotificationCenter.default.post(name: .desktopLyricsMouseLeft, object: nil)
            }
        }
    }

    /// 按设置更新位置、高度、显示或隐藏
    private func update() {
        guard let panel, let settings, let screen = NSScreen.main else { return }
        let frame = screen.visibleFrame
        let height = settings.fontSize * 6 + 90   // 够放：工具栏 + 注音 + 两行歌词 + 翻译
        let y = frame.minY + (frame.height - height) * settings.verticalPosition
        let maxOffset = frame.width * 0.45
        let x = frame.minX + min(max(settings.horizontalOffset, -maxOffset), maxOffset)
        panel.setFrame(NSRect(x: x, y: y, width: frame.width, height: height), display: true)

        if settings.desktopEnabled {
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
    }

    // MARK: - 用鼠标拖动

    private var dragStartMouse: NSPoint?
    private var dragStartOrigin: NSPoint?

    /// 拖动中：窗口跟着鼠标走（用屏幕坐标计算，拖起来不会抖）
    func dragChanged() {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        if dragStartMouse == nil {
            dragStartMouse = mouse
            dragStartOrigin = panel.frame.origin
        }
        guard let startMouse = dragStartMouse, let startOrigin = dragStartOrigin else { return }
        panel.setFrameOrigin(NSPoint(x: startOrigin.x + mouse.x - startMouse.x,
                                     y: startOrigin.y + mouse.y - startMouse.y))
    }

    /// 松手：把新位置记进设置，下次打开还在这里
    func dragEnded() {
        dragStartMouse = nil
        dragStartOrigin = nil
        guard let panel, let settings, let screen = NSScreen.main else { return }
        let frame = screen.visibleFrame
        let range = frame.height - panel.frame.height
        settings.verticalPosition = range > 0
            ? min(max((panel.frame.minY - frame.minY) / range, 0), 1)
            : 0
        settings.horizontalOffset = panel.frame.minX - frame.minX
    }

    /// 位置、字号、开关一改，就马上更新
    private func observeSettings() {
        guard let settings else { return }
        withObservationTracking {
            _ = settings.verticalPosition
            _ = settings.horizontalOffset
            _ = settings.desktopEnabled
            _ = settings.fontSize
        } onChange: {
            Task { @MainActor in
                self.update()
                self.observeSettings()   // 这个监听只触发一次，所以每次都重新登记
            }
        }
    }
}

extension Notification.Name {
    static let desktopLyricsMouseLeft = Notification.Name("PinkanaDesktopLyricsMouseLeft")
}

// MARK: - 桌面歌词内容

struct DesktopLyricsView: View {
    @Environment(PlayerMonitor.self) private var monitor
    @Environment(LyricsSettings.self) private var settings
    let maxWidth: CGFloat
    let onDragChanged: () -> Void
    let onDragEnded: () -> Void
    /// 告诉窗口：歌词框现在在哪里（只有这一块接收点击）
    let onHitFrame: (CGRect) -> Void

    /// 是否显示歌词上方的按钮
    @State private var showControls = false
    /// 拖右下角圆点调整大小时，记下开始时的鼠标位置和字号
    @State private var resizeStart: (mouse: NSPoint, size: Double)?

    var body: some View {
        // 每 0.1 秒刷新一次，换行更及时
        // 卡拉 OK 时每秒刷新 30 次，颜色才会平滑地覆盖过去；平时 0.1 秒一次就够
        TimelineView(.animation(minimumInterval: settings.karaoke && settings.aiAlign ? 1.0 / 30 : 0.1)) { context in
            let line = currentLine(at: context.date)
            // 卡拉 OK：这句已经唱到第几个字（可以是小数），要在下一句开始前盖满
            let sung = settings.karaoke
                ? line?.sungProgress(at: monitor.estimatedTime(at: context.date) ?? 0,
                                     deadline: nextLineTime(after: line))
                : nil
            content(for: line, sung: sung)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .modifier(TranslationRunner(translator: monitor.translator))
        .onReceive(NotificationCenter.default.publisher(for: .desktopLyricsMouseLeft)) { _ in
            withAnimation(.easeOut(duration: 0.15)) { showControls = false }
        }
    }

    /// 下一句开始的时间
    private func nextLineTime(after line: LyricLine?) -> Double? {
        let lines = monitor.lyricLines
        guard let line, let index = lines.firstIndex(where: { $0.id == line.id }),
              lines.indices.contains(index + 1)
        else { return nil }
        return lines[index + 1].time
    }

    private func currentLine(at date: Date) -> LyricLine? {
        let lines = monitor.lyricLines
        guard let index = monitor.currentLineIndex(at: date, leadTime: settings.leadTime),
              lines.indices.contains(index)
        else { return nil }
        return lines[index]
    }

    @ViewBuilder
    private func content(for line: LyricLine?, sung: Double?) -> some View {
        if let line, !line.text.trimmingCharacters(in: .whitespaces).isEmpty {
            VStack(spacing: 8) {
                // 按钮：平时隐藏，鼠标移上来或单击歌词时出现
                DesktopEditBar(settings: settings)
                    .opacity(showControls ? 1 : 0)
                    .allowsHitTesting(showControls)

                lyricBox(for: line, sung: sung)
                    .background(
                        // 几乎透明的底，鼠标在字和字之间时也算"在歌词上"；按钮出现时稍微加深
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color.black.opacity(showControls ? 0.2 : 0.01))
                    )
                    .overlay {
                        if showControls {
                            RoundedRectangle(cornerRadius: 14)
                                .strokeBorder(Color.white.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if showControls { resizeHandle }
                    }
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.15)) { showControls.toggle() }
                    }
            }
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.15)) { showControls = hovering }
            }
            // 按住拖动：移动桌面歌词（移动超过 3 点才算拖，单击不受影响）
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { _ in onDragChanged() }
                    .onEnded { _ in onDragEnded() }
            )
            .fixedSize()   // 框的宽度跟着句子长短走
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onHitFrame($0) }
        } else {
            Color.clear   // 间奏、没有歌词时什么都不显示
                .onAppear { onHitFrame(.zero) }
        }
    }

    // MARK: - 歌词框

    private func lyricBox(for line: LyricLine, sung: Double?) -> some View {
        let style: RubyStyle? = settings.showFurigana ? settings.rubyStyle : nil
        let rows = rows(for: line.text, style: style)
        let starts = Self.rowStarts(rows, in: line.text)

        return VStack(spacing: 6) {
            ForEach(rows.indices, id: \.self) { i in
                FuriganaText(text: rows[i],
                             fontSize: settings.fontSize,
                             weight: .bold,
                             color: settings.textColor,
                             style: style,
                             design: settings.fontDesign.design,
                             // 拆成两行时，第二行要减掉第一行的字数
                             sung: sung.map { min(max($0 - Double(starts[i]), 0), Double(rows[i].count)) },
                             sungColor: settings.highlightColor,
                             // 拆成两行时，读音的位置也要减掉前面那一行的字数
                             fixes: line.readingFixes.compactMap { fix in
                                 let from = fix.from - starts[i], upTo = fix.upTo - starts[i]
                                 guard from >= 0, upTo <= rows[i].count else { return nil }
                                 return ReadingFix(from: from, upTo: upTo, reading: fix.reading)
                             })
            }
            if settings.showTranslation, let translation = monitor.translator.translation(for: line) {
                Text(translation)
                    .font(.system(size: settings.fontSize * 0.55, weight: .medium, design: settings.fontDesign.design))
                    .foregroundStyle(settings.textColor)
            }
        }
        .outlined(settings.strokeColor, width: settings.strokeWidth)
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .background {
            if settings.showBackground {
                RoundedRectangle(cornerRadius: 14).fill(settings.backgroundColor)
            }
        }
    }

    /// 每一行在整句里从第几个字开始
    private static func rowStarts(_ rows: [String], in text: String) -> [Int] {
        let chars = Array(text)
        var result: [Int] = []
        var cursor = 0
        for row in rows {
            let target = Array(row)
            var found = cursor
            while found + target.count <= chars.count, Array(chars[found..<(found + target.count)]) != target {
                found += 1
            }
            if found + target.count > chars.count { found = cursor }
            result.append(found)
            cursor = found + target.count
        }
        return result
    }

    /// 一句太长、放不下时，拆成两行
    /// 能用的宽度：桌面歌词往左或往右拖过的话，靠边那一侧会变窄，所以按离屏幕边最近的那一侧算
    private func rows(for text: String, style: RubyStyle?) -> [String] {
        let display = style == .inline && !Furigana.isChinese(text) ? FuriganaText.inlineString(text) : text
        let width = (display as NSString).size(withAttributes: [.font: measureFont(for: text)]).width
        let offset = min(abs(settings.horizontalOffset), maxWidth * 0.45)
        let available = maxWidth - 2 * offset - 120   // 留出左右的边距和描边
        return width > available ? LineSplitter.split(text) : [text]
    }

    /// 和实际显示用的字体一样宽（明朝体、圆体比系统字体宽一些）
    private func measureFont(for text: String) -> NSFont {
        let size = settings.fontSize
        let japanese = Furigana.isJapanese(text)
        let name: String?
        switch settings.fontDesign.design {
        case .serif: name = japanese ? "Hiragino Mincho ProN W6" : "Songti SC Bold"
        case .rounded: name = japanese ? "Hiragino Maru Gothic ProN W4" : "Yuanti SC Bold"
        default: name = nil
        }
        return name.flatMap { NSFont(name: $0, size: size) } ?? NSFont.systemFont(ofSize: size, weight: .bold)
    }

    // MARK: - 右下角圆点：拖动调整大小

    private var resizeHandle: some View {
        Circle()
            .fill(Color.accentColor)
            .frame(width: 14, height: 14)
            .overlay(Circle().stroke(Color.white, lineWidth: 2))
            .offset(x: 6, y: 6)
            .help(tr("拖动调整大小", "Drag to resize"))
            .highPriorityGesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { _ in
                        let mouse = NSEvent.mouseLocation
                        if resizeStart == nil { resizeStart = (mouse, settings.fontSize) }
                        guard let start = resizeStart else { return }
                        // 往右下拖变大，往左上拖变小（屏幕坐标的 y 是往上增加的）
                        let delta = (mouse.x - start.mouse.x) - (mouse.y - start.mouse.y)
                        settings.fontSize = min(max((start.size + delta / 6).rounded(), 18), 72)
                    }
                    .onEnded { _ in resizeStart = nil }
            )
    }

}

// MARK: - 按钮栏：大小、颜色、主窗口

struct DesktopEditBar: View {
    @Bindable var settings: LyricsSettings

    var body: some View {
        HStack(spacing: 6) {
            BarButton(title: nil, icon: "textformat.size.smaller") {
                settings.fontSize = max(18, settings.fontSize - 2)
            }
            .help(tr("字变小", "Smaller"))
            BarButton(title: nil, icon: "textformat.size.larger") {
                settings.fontSize = min(72, settings.fontSize + 2)
            }
            .help(tr("字变大", "Larger"))

            ColorPicker("", selection: $settings.textColor)
                .labelsHidden()
                .help(tr("文字颜色", "Text color"))

            BarButton(title: nil, icon: "macwindow") {
                AppActions.showMainWindow()
            }
            .help(tr("主窗口", "Main window"))

            // 关掉桌面歌词（想再打开：主窗口工具栏，或者菜单栏 ♪ → 桌面歌词）
            BarButton(title: nil, icon: "xmark") {
                settings.desktopEnabled = false
            }
            .help(tr("关闭桌面歌词", "Close desktop lyrics"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: Capsule())
    }
}

/// 桌面歌词上的小按钮（title 为 nil 时只显示图标）
struct BarButton: View {
    let title: String?
    let icon: String
    var active: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let title {
                    Label(title, systemImage: icon)
                } else {
                    Image(systemName: icon)
                }
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, title == nil ? 7 : 10)
            .padding(.vertical, 5)
            .foregroundStyle(active ? Color.white : Color.primary)
            .background(active ? Color.accentColor : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 描边

extension View {
    /// 描边：在 8 个方向各放一份"描边色剪影"，再加一点柔和阴影，注音和翻译也一起描
    func outlined(_ color: Color, width: Double) -> some View {
        ZStack {
            if width > 0 {
                ForEach(0..<8, id: \.self) { i in
                    let angle = Double(i) * .pi / 4
                    self.hidden()
                        .overlay { color.mask { self } }
                        .offset(x: cos(angle) * width, y: sin(angle) * width)
                }
            }
            self
        }
        .shadow(color: .black.opacity(0.35), radius: 3, x: 0, y: 1)
    }
}

// MARK: - 太长的句子拆成两行

enum LineSplitter {
    /// 拆成两行，优先从离中间最近的空格或标点处断开
    static func split(_ text: String) -> [String] {
        let chars = Array(text)
        guard chars.count > 1 else { return [text] }

        let middle = chars.count / 2
        let spaces: Set<Character> = [" ", "　"]
        let punctuation: Set<Character> = ["，", "、", "。", "！", "？", ",", "!", "?", "…"]

        let candidates = chars.indices.filter {
            $0 > 0 && $0 < chars.count - 1 && (spaces.contains(chars[$0]) || punctuation.contains(chars[$0]))
        }
        let cut = candidates.min { abs($0 - middle) < abs($1 - middle) } ?? middle

        // 标点留在第一行末尾，空格直接去掉
        let isBreak = spaces.contains(chars[cut]) || punctuation.contains(chars[cut])
        let firstEnd = punctuation.contains(chars[cut]) ? cut + 1 : cut
        let secondStart = isBreak ? cut + 1 : cut

        let first = String(chars[..<firstEnd]).trimmingCharacters(in: .whitespaces)
        let second = String(chars[secondStart...]).trimmingCharacters(in: .whitespaces)
        return [first, second].filter { !$0.isEmpty }
    }
}
