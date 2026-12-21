import AppKit

/// 负责向 VOX 询问播放信息
@MainActor
final class VoxPlayer {
    private let script = NSAppleScript(source: """
        tell application "VOX"
            return {track, artist, current time, total time, player state, unique ID, trackUrl}
        end tell
        """)

    /// VOX 是否在运行。没运行时不发指令，否则会把 VOX 自动打开
    var isRunning: Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.localizedName?.lowercased() == "vox"
        }
    }

    func fetchStatus() -> PlayerStatus {
        guard isRunning else { return .notRunning }
        guard let script else { return .failed("脚本创建失败") }

        var errorInfo: NSDictionary?
        let result = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let message = errorInfo[NSAppleScript.errorMessage] as? String ?? "未知错误"
            return .failed(message)
        }
        guard result.numberOfItems == 7 else { return .idle }

        // AppleScript 的列表从 1 开始数
        let title    = result.atIndex(1)?.stringValue ?? ""
        let artist   = result.atIndex(2)?.stringValue ?? ""
        let current  = result.atIndex(3)?.doubleValue ?? 0
        let duration = result.atIndex(4)?.doubleValue ?? 0
        let state    = result.atIndex(5)?.int32Value ?? 0
        let trackID  = result.atIndex(6)?.stringValue ?? ""
        let urlText  = result.atIndex(7)?.stringValue ?? ""

        if title.isEmpty && urlText.isEmpty { return .idle }

        guard let fileURL = Self.localFileURL(from: urlText) else {
            return .notLocal(title: title)
        }

        return .playing(NowPlaying(
            title: title,
            artist: artist,
            currentTime: current,
            duration: duration,
            isPlaying: state == 1,
            trackID: trackID,
            fileURL: fileURL
        ))
    }

    /// 把 VOX 给的 "file:/Users/..." 转成本地文件；不是本地文件、或文件不存在就返回 nil
    static func localFileURL(from text: String) -> URL? {
        guard let url = URL(string: text), url.isFileURL else { return nil }
        let path = url.path(percentEncoded: false)   // 把 %E9%9B%A8 这类编码还原成中文
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }
}
