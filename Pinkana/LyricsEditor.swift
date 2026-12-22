import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// "编辑歌词"窗口：显示当前这首歌的 LRC 原文，可以改字、改时间、粘贴整份歌词，保存后马上生效
struct LyricsEditorView: View {
    @Environment(PlayerMonitor.self) private var monitor

    /// 正在编辑的是哪首歌（打开窗口时正在播放的那首）
    @State private var song: NowPlaying?
    @State private var text = ""
    @State private var savedText = ""
    @State private var selection: TextSelection?
    @State private var message: String?
    @State private var messageIsError = false
    @State private var confirmingDelete = false

    private var isDirty: Bool { text != savedText }
    /// 编辑中途换歌了
    private var songChanged: Bool {
        song != nil && song?.trackID != monitor.currentSong?.trackID
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            Divider()
            editor
            Divider()
            bottomBar
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
        }
        .frame(minWidth: 520, minHeight: 420)
        .onAppear { loadCurrent() }
        // 没改过的话，换歌或者歌词加载好了就自动跟上
        .onChange(of: monitor.currentSong?.trackID) { if !isDirty { loadCurrent() } }
        .onChange(of: monitor.lyricsState) { if !isDirty { loadCurrent() } }
        .confirmationDialog(tr("删掉你导入的歌词？", "Delete your imported lyrics?"),
                            isPresented: $confirmingDelete) {
            Button(tr("删除，重新在线找", "Delete and search online again"), role: .destructive) {
                if let song { monitor.removeManualLyrics(for: song) }
            }
        } message: {
            Text(tr("删除后不能恢复。", "This can’t be undone."))
        }
    }

    // MARK: - 顶部：歌名

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "music.note")
                .foregroundStyle(.secondary)
            if let song {
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).font(.headline).lineLimit(1)
                    Text(song.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            } else {
                Text(tr("没有正在播放的歌", "Nothing is playing"))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if songChanged {
                Label(tr("已经换歌了，保存仍然存给这首", "Song changed — saving still goes to this one"),
                      systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if let source = monitor.lyricsSource {
                Text(tr("来源：\(source.title)", "Source: \(source.title)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 中间：文字编辑区

    private var editor: some View {
        TextEditor(text: $text, selection: $selection)
            .font(.system(size: 13, design: .monospaced))
            .autocorrectionDisabled()
            .scrollContentBackground(.hidden)
            .padding(8)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(tr("""
                        把 LRC 歌词粘贴到这里，或者点「导入文件…」
                        每行前面要有时间，例如 [01:23.45]

                        只有歌词、没有时间？先把歌词粘贴进来，
                        然后一边播放，一边把光标放在要唱的那一行，按 ⌘↩ 打上时间
                        """, """
                        Paste LRC lyrics here, or click “Import File…”
                        Each line needs a time tag, such as [01:23.45]

                        Lyrics without times? Paste them in, then while the song plays,
                        put the cursor on the line being sung and press ⌘↩ to stamp it
                        """))
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
            }
    }

    // MARK: - 底部：按钮

    private var bottomBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    stampCurrentLine()
                } label: {
                    Label(tr("打时间 ⌘↩", "Stamp Time ⌘↩"), systemImage: "stopwatch")
                }
                .keyboardShortcut(.return, modifiers: .command)
                .help(tr("把光标这一行的时间改成现在的播放进度，然后跳到下一行",
                         "Set the cursor line’s time to the current position, then move to the next line"))

                Divider().frame(height: 18)

                Text(tr("全部", "All lines"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(tr("提前 0.1 秒", "0.1s earlier")) { shiftAll(by: -0.1) }
                    .help(tr("歌词整体早一点出现", "Show every line a bit earlier"))
                Button(tr("推后 0.1 秒", "0.1s later")) { shiftAll(by: 0.1) }
                    .help(tr("歌词整体晚一点出现（比如 live 版）", "Show every line a bit later (e.g. live versions)"))

                Spacer()

                Button(tr("导入文件…", "Import File…")) { chooseFile() }
            }

            HStack(spacing: 8) {
                if let message {
                    Label(message, systemImage: messageIsError ? "exclamationmark.triangle" : "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(messageIsError ? .red : .green)
                        .lineLimit(2)
                }

                Spacer()

                if monitor.lyricsSource == .manual, !songChanged {
                    Button(tr("删除导入的歌词", "Delete Imported Lyrics"), role: .destructive) {
                        confirmingDelete = true
                    }
                }
                Button(tr("还原", "Revert")) { loadCurrent() }
                    .disabled(!isDirty)
                Button(tr("保存", "Save")) { save() }
                    .keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(song == nil || !isDirty)
            }
        }
        .controlSize(.regular)
    }

    // MARK: - 动作

    /// 读取正在播放的这首歌和它现在的歌词
    private func loadCurrent() {
        if monitor.currentSong?.trackID != song?.trackID { message = nil }
        song = monitor.currentSong
        if case .loaded(let lyrics) = monitor.lyricsState {
            text = lyrics.text
        } else {
            text = ""
        }
        savedText = text
    }

    private func save() {
        guard let song else { return }
        if let error = monitor.saveLyrics(text, for: song) {
            show(error, isError: true)
        } else {
            savedText = text
            show(tr("已保存，马上生效", "Saved — now in use"), isError: false)
        }
    }

    /// 把光标所在行的时间改成现在的播放进度，然后光标移到下一行
    private func stampCurrentLine() {
        guard song != nil, !songChanged, let time = monitor.estimatedTime(at: .now) else {
            show(tr("要在播放这首歌的时候才能打时间", "Play this song to stamp times"), isError: true)
            return
        }

        let ns = text as NSString
        // 光标位置（没有光标就用最后）
        var cursor = ns.length
        if let selection, case .selection(let range) = selection.indices {
            cursor = range.lowerBound.utf16Offset(in: text)
        }
        cursor = min(max(cursor, 0), ns.length)

        // 找到光标这一行（不含换行符）
        let lineRange = ns.lineRange(for: NSRange(location: cursor, length: 0))
        var contentsEnd = 0
        ns.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: lineRange)
        let contentRange = NSRange(location: lineRange.location, length: contentsEnd - lineRange.location)
        let line = ns.substring(with: contentRange)

        // 去掉这一行原来的时间，换上新的
        let newLine = LRCText.stamp(time) + LRCText.removingLeadingTimes(line)
        text = ns.replacingCharacters(in: contentRange, with: newLine)

        // 光标移到下一行开头
        let newLength = (text as NSString).length
        let newlineLength = lineRange.length - contentRange.length
        let next = min(lineRange.location + (newLine as NSString).length + newlineLength, newLength)
        selection = TextSelection(insertionPoint: String.Index(utf16Offset: next, in: text))
        message = nil
    }

    /// 所有时间一起往前或往后挪
    private func shiftAll(by seconds: Double) {
        let shifted = LRCText.shiftingTimes(in: text, by: seconds)
        if shifted == text {
            show(tr("没有找到时间标签", "No time tags found"), isError: true)
        } else {
            text = shifted
            message = nil
        }
    }

    /// 选一个 LRC / TXT 文件，内容放进编辑区（点"保存"才生效）
    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "lrc"), .plainText].compactMap { $0 }
        guard panel.runModal() == .OK, let url = panel.url else { return }

        guard let data = try? Data(contentsOf: url), let content = LyricsProvider.decode(data) else {
            show(tr("读不了这个文件", "Can’t read this file"), isError: true)
            return
        }
        text = content
        show(tr("已放进编辑区，点「保存」生效", "Loaded — click Save to use it"), isError: false)
    }

    private func show(_ text: String, isError: Bool) {
        message = text
        messageIsError = isError
    }
}

/// 处理 LRC 文字里的时间标签，例如 [01:23.45]
enum LRCText {
    private static let timeTag = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)\]"#)
    private static let leadingTimes = try! NSRegularExpression(pattern: #"^\s*(\[\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?\]\s*)+"#)

    /// 秒数 → "[01:23.45]"
    static func stamp(_ seconds: Double) -> String {
        let hundredths = Int((max(seconds, 0) * 100).rounded())
        let minutes = hundredths / 6000
        let secs = Double(hundredths % 6000) / 100
        return String(format: "[%02d:%05.2f]", minutes, secs)
    }

    /// 去掉一行开头的时间标签
    static func removingLeadingTimes(_ line: String) -> String {
        let ns = line as NSString
        return leadingTimes.stringByReplacingMatches(in: line, range: NSRange(location: 0, length: ns.length),
                                                     withTemplate: "")
    }

    /// 把所有时间标签加上（或减去）一段时间，最小到 0
    static func shiftingTimes(in text: String, by delta: Double) -> String {
        let ns = NSMutableString(string: text)
        let matches = timeTag.matches(in: text, range: NSRange(location: 0, length: ns.length))
        for match in matches.reversed() {
            let minutes = Double(ns.substring(with: match.range(at: 1))) ?? 0
            let secondsText = ns.substring(with: match.range(at: 2)).replacingOccurrences(of: ":", with: ".")
            let seconds = Double(secondsText) ?? 0
            ns.replaceCharacters(in: match.range, with: stamp(minutes * 60 + seconds + delta))
        }
        return ns as String
    }
}
