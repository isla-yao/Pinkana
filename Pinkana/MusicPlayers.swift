import AppKit
import CoreServices

/// 一个可以读取"正在播放"的播放器
@MainActor
protocol MusicPlayerBridge {
    /// 显示用的名字
    var name: String { get }
    /// 播放器有没有打开（没打开就不去问，免得 AppleScript 把它启动起来）
    var isRunning: Bool { get }
    /// 问一次：在放什么、放到哪里
    func fetchStatus() -> PlayerStatus
    /// 跳到第几秒
    func seek(to seconds: Double, in song: NowPlaying)
    /// 播放 / 暂停
    func togglePlayPause(_ song: NowPlaying)
}

/// 目前支持的播放器（都是免费的本地播放器）
@MainActor
enum MusicPlayers {
    static let all: [any MusicPlayerBridge] = [VoxPlayer(), AppleMusicPlayer(), QuickTimePlayer()]
}

// MARK: - VOX

struct VoxPlayer: MusicPlayerBridge {
    let name = "VOX"

    var isRunning: Bool { AppCheck.isRunning(bundleID: "com.coppertino.Vox", name: "vox") }

    func fetchStatus() -> PlayerStatus {
        let script = """
        tell application "VOX"
            return {track, artist, current time, total time, player state, unique ID, trackUrl}
        end tell
        """
        do {
            let list = try AppleScriptRunner.run(script, player: name)
            let title = list.string(1)
            let url = list.string(7)
            guard !url.isEmpty else { return .idle }
            guard let fileURL = AppCheck.localFile(fromURLString: url) else {
                return .notLocal(title: title)
            }
            let info = SongInfo.repaired(title: title, artist: list.string(2), fileURL: fileURL)
            return .playing(NowPlaying(
                title: info.title,
                artist: info.artist,
                currentTime: list.double(3),
                duration: list.double(4),
                isPlaying: list.int(5) == 1,     // VOX：1 = 播放中，0 = 暂停
                trackID: "vox:" + (list.string(6).isEmpty ? url : list.string(6)),
                fileURL: fileURL,
                player: name))
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

extension VoxPlayer {
    func seek(to seconds: Double, in song: NowPlaying) {
        AppleScriptRunner.runCommand("tell application \"VOX\" to set current time to \(seconds)")
    }

    func togglePlayPause(_ song: NowPlaying) {
        AppleScriptRunner.runCommand("tell application \"VOX\" to playpause")
    }
}

// MARK: - 音乐（Apple Music）

struct AppleMusicPlayer: MusicPlayerBridge {
    var name: String { tr("音乐", "Music") }

    var isRunning: Bool { AppCheck.isRunning(bundleID: "com.apple.Music", name: "music") }

    func fetchStatus() -> PlayerStatus {
        // 只有"文件歌曲"（自己导入的本地歌）才有文件位置；Apple Music 在线歌曲没有
        let script = """
        tell application "Music"
            if player state is stopped then return {"stopped"}
            set t to current track
            set loc to ""
            try
                if class of t is file track then set loc to POSIX path of (get location of t)
            end try
            return {player state as text, name of t, artist of t, player position, duration of t, persistent ID of t, loc}
        end tell
        """
        do {
            let list = try AppleScriptRunner.run(script, player: name)
            let state = list.string(1)
            guard state != "stopped" else { return .idle }
            let title = list.string(2)
            let path = list.string(7)
            guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else {
                return .notLocal(title: title)
            }
            let fileURL = URL(fileURLWithPath: path)
            let info = SongInfo.repaired(title: title, artist: list.string(3), fileURL: fileURL)
            return .playing(NowPlaying(
                title: info.title,
                artist: info.artist,
                currentTime: list.double(4),
                duration: list.double(5),
                isPlaying: state == "playing",
                trackID: "music:" + list.string(6),
                fileURL: fileURL,
                player: name))
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

extension AppleMusicPlayer {
    func seek(to seconds: Double, in song: NowPlaying) {
        AppleScriptRunner.runCommand("tell application \"Music\" to set player position to \(seconds)")
    }

    func togglePlayPause(_ song: NowPlaying) {
        AppleScriptRunner.runCommand("tell application \"Music\" to playpause")
    }
}

// MARK: - QuickTime Player

struct QuickTimePlayer: MusicPlayerBridge {
    let name = "QuickTime"

    var isRunning: Bool { AppCheck.isRunning(bundleID: "com.apple.QuickTimePlayerX", name: "quicktime player") }

    func fetchStatus() -> PlayerStatus {
        // 有好几个窗口时，优先选正在播放的那个
        let script = """
        tell application "QuickTime Player"
            if (count of documents) is 0 then return {"none"}
            set d to front document
            repeat with x in documents
                if playing of x then
                    set d to contents of x
                    exit repeat
                end if
            end repeat
            set p to ""
            try
                set p to POSIX path of (get file of d)
            end try
            return {"ok", name of d, current time of d, duration of d, playing of d, p}
        end tell
        """
        do {
            let list = try AppleScriptRunner.run(script, player: name)
            guard list.string(1) == "ok" else { return .idle }
            let path = list.string(6)
            guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else {
                return .notLocal(title: list.string(2))
            }
            let fileURL = URL(fileURLWithPath: path)
            // QuickTime 不知道歌名和歌手，从文件里读
            let info = SongInfo.read(from: fileURL)
            return .playing(NowPlaying(
                title: info.title,
                artist: info.artist,
                currentTime: list.double(3),
                duration: list.double(4),
                isPlaying: list.bool(5),
                trackID: "quicktime:" + path,
                fileURL: fileURL,
                player: name))
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

extension QuickTimePlayer {
    /// 找到放着这个文件的那个 QuickTime 窗口，再对它下命令
    private func command(_ action: String, for song: NowPlaying) {
        let path = AppleScriptRunner.quoted(song.fileURL.path(percentEncoded: false))
        AppleScriptRunner.runCommand("""
        tell application "QuickTime Player"
            repeat with x in documents
                set d to contents of x
                try
                    if POSIX path of (get file of d) is \(path) then
                        \(action)
                        exit repeat
                    end if
                end try
            end repeat
        end tell
        """)
    }

    func seek(to seconds: Double, in song: NowPlaying) {
        command("set current time of d to \(seconds)", for: song)
    }

    func togglePlayPause(_ song: NowPlaying) {
        command("if playing of d then\n pause d\n else\n play d\n end if", for: song)
    }
}

// MARK: - 工具

/// 检查播放器是否打开、把文件地址变成本地文件
@MainActor
enum AppCheck {
    static func isRunning(bundleID: String, name: String) -> Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == bundleID || $0.localizedName?.lowercased() == name
        }
    }

    /// "file:/Users/..." → 本地文件；不是本地文件（例如 http 在线歌曲）就返回 nil
    static func localFile(fromURLString string: String) -> URL? {
        guard let url = URL(string: string), url.isFileURL else { return nil }
        let path = url.path(percentEncoded: false)
        return FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
    }
}

/// 歌名和歌手：从文件读、修复乱码
@MainActor
enum SongInfo {
    private static var cache: [URL: (title: String, artist: String)] = [:]

    /// QuickTime 用：从文件里的标签读，没有就看文件名
    static func read(from url: URL) -> (title: String, artist: String) {
        if let hit = cache[url] { return hit }

        var title = ""
        var artist = ""
        if let item = MDItemCreateWithURL(nil, url as CFURL) {
            title = (MDItemCopyAttribute(item, kMDItemTitle) as? String) ?? ""
            artist = (MDItemCopyAttribute(item, kMDItemAuthors) as? [String])?.first ?? ""
        }
        let result = repaired(title: title, artist: artist, fileURL: url)
        cache[url] = result
        return result
    }

    /// 播放器给的歌名、歌手如果是空的或乱码，就改用文件名里的
    static func repaired(title: String, artist: String, fileURL: URL) -> (title: String, artist: String) {
        let titleBad = title.isEmpty || looksGarbled(title)
        let artistBad = artist.isEmpty || looksGarbled(artist)
        guard titleBad || artistBad else { return (title, artist) }

        let fromName = fromFileName(fileURL)
        return (titleBad ? fromName.title : title,
                artistBad ? fromName.artist : artist)
    }

    /// 乱码的特征：没有任何中日文字，却有一堆 ¤ Õ ¿ Ä 这类西欧字母
    /// （老的日文 / 中文 MP3 标签用 EUC-JP、Shift-JIS、GBK 存，被当成西欧编码读出来就会这样）
    static func looksGarbled(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        guard !scalars.isEmpty else { return false }
        let hasCJK = scalars.contains { (0x3040...0x9FFF).contains($0.value) || (0xFF00...0xFFEF).contains($0.value) }
        let latinHigh = scalars.filter { (0x80...0xFF).contains($0.value) }.count
        return !hasCJK && latinHigh >= 2 && Double(latinHigh) >= Double(scalars.count) * 0.3
    }

    /// 从文件名拆歌名和歌手，例如 "歌名-歌手#abc12.mp3"、"歌名 - 歌手.mp3"
    static func fromFileName(_ url: URL) -> (title: String, artist: String) {
        var base = url.deletingPathExtension().lastPathComponent
        if let hash = base.lastIndex(of: "#") { base = String(base[..<hash]) }
        let separator = base.contains(" - ") ? " - " : "-"
        let parts = base.components(separatedBy: separator)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let title = parts.first ?? base
        let artist = parts.count >= 2 ? parts[1...].joined(separator: separator) : ""
        return (title, artist)
    }
}

/// 运行 AppleScript，结果是一个列表
@MainActor
enum AppleScriptRunner {
    private static var compiled: [String: NSAppleScript] = [:]

    static func run(_ source: String, player: String) throws -> AppleScriptList {
        let script = compiled[source] ?? NSAppleScript(source: source)!
        compiled[source] = script

        var errorInfo: NSDictionary?
        let result = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let code = errorInfo[NSAppleScript.errorNumber] as? Int ?? 0
            if code == -1743 {
                throw ScriptError(message: tr(
                    "Pinkana 没有权限读取\(player)。请到 系统设置 → 隐私与安全性 → 自动化，打开 Pinkana 下面的\(player)",
                    "Pinkana isn’t allowed to read \(player). Turn it on in System Settings → Privacy & Security → Automation"))
            }
            let message = errorInfo[NSAppleScript.errorMessage] as? String ?? "AppleScript error \(code)"
            throw ScriptError(message: "\(player)：\(message)")
        }
        return AppleScriptList(descriptor: result)
    }

    /// 只下命令、不要结果（跳进度、播放暂停）。每次内容都不同，所以不缓存
    static func runCommand(_ source: String) {
        var errorInfo: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&errorInfo)
    }

    /// 把文字变成 AppleScript 里的 "..."（处理引号和反斜杠）
    static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    struct ScriptError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
}

/// AppleScript 返回的列表，按位置取值（从 1 开始）
struct AppleScriptList {
    let descriptor: NSAppleEventDescriptor

    private func item(_ index: Int) -> NSAppleEventDescriptor? {
        guard index <= descriptor.numberOfItems else { return nil }
        return descriptor.atIndex(index)
    }

    func string(_ index: Int) -> String { item(index)?.stringValue ?? "" }
    func double(_ index: Int) -> Double { item(index)?.doubleValue ?? 0 }
    func int(_ index: Int) -> Int { Int(item(index)?.int32Value ?? 0) }
    func bool(_ index: Int) -> Bool { item(index)?.booleanValue ?? false }
}
