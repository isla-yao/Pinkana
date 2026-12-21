import Foundation

/// 当前播放的一首本地歌曲
struct NowPlaying: Equatable {
    let title: String
    let artist: String
    let currentTime: Double   // 当前播放位置（秒）
    let duration: Double      // 歌曲总长（秒）
    let isPlaying: Bool       // true = 播放中，false = 暂停
    let trackID: String       // 播放器给每首歌的编号，用来判断是否换歌
    let fileURL: URL          // 本地音频文件的位置
}

/// 播放器目前的状态
enum PlayerStatus: Equatable {
    case notRunning               // 播放器没打开
    case idle                     // 打开了但没在放歌
    case notLocal(title: String)  // 正在放的不是本地文件，拒绝处理
    case playing(NowPlaying)      // 正在放本地歌曲
    case failed(String)           // 出错了，比如没给权限
}
