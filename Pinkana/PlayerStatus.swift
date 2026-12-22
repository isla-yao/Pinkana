import Foundation

/// 正在播放的歌
struct NowPlaying: Equatable {
    var title: String
    var artist: String
    var currentTime: Double     // 放到第几秒
    var duration: Double        // 总长度（秒）
    var isPlaying: Bool         // true = 播放中，false = 暂停
    var trackID: String         // 用来判断换歌没有
    var fileURL: URL            // 电脑上的音频文件
    var player: String          // 哪个播放器在放：VOX / 音乐 / QuickTime
}

/// 播放器现在的状态
enum PlayerStatus: Equatable {
    case notRunning                 // 一个支持的播放器都没打开
    case idle                       // 打开了，但没有歌
    case notLocal(title: String)    // 在放在线歌曲（不支持）
    case playing(NowPlaying)        // 在放（或暂停）一首本地歌
    case failed(String)             // 出错，例如没有给"自动化"权限
}
