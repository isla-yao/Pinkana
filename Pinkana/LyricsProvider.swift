import Foundation

enum LyricsSource: String {
    case manual, local, cache, online, lrcApi

    @MainActor
    var title: String {
        switch self {
        case .manual: tr("手动导入", "Imported by you")
        case .local: tr("本地文件", "Local file")
        case .cache: tr("已缓存", "Cached")
        case .online: tr("LRCLIB 在线", "LRCLIB online")
        case .lrcApi: tr("LrcApi 在线（酷狗）", "LrcApi online (Kugou)")
        }
    }
}

struct LoadedLyrics: Equatable {
    let lines: [LyricLine]
    let source: LyricsSource
    /// LRC 原文，给"编辑歌词"窗口用
    let text: String
}

enum LyricsState: Equatable {
    case none
    case loading
    case notFound
    case loaded(LoadedLyrics)
}

@MainActor
final class LyricsProvider {
    /// 缓存位置：~/Library/Application Support/Pinkana/Lyrics
    private let cacheFolder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("Pinkana/Lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    /// 手动导入、编辑过的歌词：~/Library/Application Support/Pinkana/Manual（优先级最高）
    private let manualFolder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("Pinkana/Manual", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    /// 找歌词的顺序：手动导入 → 歌曲旁边的同名 .lrc → 缓存 → LRCLIB → LrcApi
    func load(for song: NowPlaying) async -> LoadedLyrics? {
        // 0. 自己拖进来或编辑过的歌词
        if let found = readLRC(at: manualURL(for: song)) {
            return LoadedLyrics(lines: found.lines, source: .manual, text: found.text)
        }

        // 1. 歌曲旁边的同名 .lrc
        let localURL = song.fileURL.deletingPathExtension().appendingPathExtension("lrc")
        if let found = readLRC(at: localURL) {
            return LoadedLyrics(lines: found.lines, source: .local, text: found.text)
        }

        // 2. 之前在线找过的缓存
        let cacheURL = cacheFolder.appendingPathComponent(cacheName(for: song))
        if let found = readLRC(at: cacheURL) {
            return LoadedLyrics(lines: found.lines, source: .cache, text: found.text)
        }

        // 3. LRCLIB（日文、英文歌比较全）
        if let text = await fetchFromLRCLIB(song) {
            let lines = LRCParser.parse(text)
            if !lines.isEmpty {
                try? text.write(to: cacheURL, atomically: true, encoding: .utf8)
                return LoadedLyrics(lines: lines, source: .online, text: text)
            }
        }

        // 4. LrcApi（背后主要是酷狗，中文歌更全）
        if let text = await fetchFromLrcApi(title: song.title, artist: song.artist) {
            let lines = LRCParser.parse(text)
            if !lines.isEmpty {
                try? text.write(to: cacheURL, atomically: true, encoding: .utf8)
                return LoadedLyrics(lines: lines, source: .lrcApi, text: text)
            }
        }

        return nil
    }

    // MARK: - 手动导入 / 编辑

    /// 保存手动歌词（绑定到这首歌：歌手 + 歌名 + 时长）
    func saveManual(_ text: String, for song: NowPlaying) throws {
        try text.write(to: manualURL(for: song), atomically: true, encoding: .utf8)
    }

    /// 删掉手动歌词，下次重新自动查找
    func deleteManual(for song: NowPlaying) {
        try? FileManager.default.removeItem(at: manualURL(for: song))
    }

    private func manualURL(for song: NowPlaying) -> URL {
        manualFolder.appendingPathComponent(cacheName(for: song))
    }

    // MARK: - 读取本地 LRC（兼容 UTF-8 和国内常见的 GBK 编码）

    private func readLRC(at url: URL) -> (lines: [LyricLine], text: String)? {
        guard let data = try? Data(contentsOf: url), let text = Self.decode(data) else { return nil }
        let lines = LRCParser.parse(text)
        return lines.isEmpty ? nil : (lines, text)
    }

    /// 把文件内容变成文字：先试 UTF-8，不行再试 GBK（GB18030）
    nonisolated static func decode(_ data: Data) -> String? {
        let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: gb18030)
    }

    /// 缓存文件名带上时长，这样专辑版和 live 版不会混在一起
    private func cacheName(for song: NowPlaying) -> String {
        let raw = "\(song.artist) - \(song.title) [\(Int(song.duration))]"
        let safe = raw
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        return safe + ".lrc"
    }

    // MARK: - LRCLIB 在线搜索（https://lrclib.net）

    private struct LRCLIBTrack: Decodable {
        let trackName: String?
        let artistName: String?
        let syncedLyrics: String?
        let duration: Double?
    }

    private func fetchFromLRCLIB(_ song: NowPlaying) async -> String? {
        // 1. 按歌名 + 歌手 + 时长精确查找
        var exact = URLComponents(string: "https://lrclib.net/api/get")!
        exact.queryItems = [
            URLQueryItem(name: "track_name", value: song.title),
            URLQueryItem(name: "artist_name", value: song.artist),
            URLQueryItem(name: "duration", value: String(Int(song.duration.rounded())))
        ]
        if let track: LRCLIBTrack = await request(exact.url!),
           let synced = track.syncedLyrics, !synced.isEmpty {
            return synced
        }

        // 2. 按歌名 + 歌手搜索（简体、繁体都试）
        let variants = Self.nameVariants(of: song)
        for (title, artist) in variants {
            if let hit = await searchLRCLIB(["track_name": title, "artist_name": artist], near: song) {
                return hit
            }
        }

        // 3. 只按歌名搜索（应对歌手名写法不同），用时长把关，避免拿到别的歌
        for title in Set(variants.map { $0.0 }) {
            if let hit = await searchLRCLIB(["q": title], near: song) {
                return hit
            }
        }
        return nil
    }

    /// 搜索并挑出时长最接近（相差 15 秒以内）的同步歌词
    private func searchLRCLIB(_ params: [String: String], near song: NowPlaying) async -> String? {
        var components = URLComponents(string: "https://lrclib.net/api/search")!
        components.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let results: [LRCLIBTrack] = await request(components.url!) else { return nil }
        return results
            .filter { !($0.syncedLyrics ?? "").isEmpty }
            .filter { abs(($0.duration ?? 0) - song.duration) < 15 }
            .min { abs(($0.duration ?? 0) - song.duration) < abs(($1.duration ?? 0) - song.duration) }?
            .syncedLyrics
    }

    /// 生成歌名、歌手的简体和繁体两种写法
    private static func nameVariants(of song: NowPlaying) -> [(String, String)] {
        let toTraditional = StringTransform("Hans-Hant")
        let title = song.title
        let artist = song.artist
        let tradTitle = title.applyingTransform(toTraditional, reverse: false) ?? title
        let tradArtist = artist.applyingTransform(toTraditional, reverse: false) ?? artist

        var list = [(title, artist)]
        if tradTitle != title || tradArtist != artist {
            list.append((tradTitle, tradArtist))
        }
        return list
    }

    private func request<T: Decodable>(_ url: URL) async -> T? {
        var request = URLRequest(url: url)
        request.setValue("Pinkana/0.1 (https://github.com/isla-yao/Pinkana)",
                         forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    // MARK: - LrcApi 在线搜索（https://github.com/HisAtri/LrcApi）

    private func fetchFromLrcApi(title: String, artist: String) async -> String? {
        var components = URLComponents(string: "https://api.lrc.cx/lyrics")!
        components.queryItems = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "artist", value: artist)
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("Pinkana/0.1 (https://github.com/isla-yao/Pinkana)",
                         forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15   // 作者说公开接口可能比较慢
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let text = String(data: data, encoding: .utf8)
        else { return nil }
        return text
    }

    // MARK: - 手动搜索（自己改歌名、歌手再搜）

    /// 用自己输入的歌名、歌手去两个歌词库搜，列出所有带时间的结果
    func search(title: String, artist: String) async -> [LyricsCandidate] {
        let title = title.trimmingCharacters(in: .whitespaces)
        let artist = artist.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return [] }

        var results: [LyricsCandidate] = []

        // LRCLIB：有歌手就按歌名 + 歌手搜，没有就只按歌名搜
        var components = URLComponents(string: "https://lrclib.net/api/search")!
        components.queryItems = artist.isEmpty
            ? [URLQueryItem(name: "q", value: title)]
            : [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]
        if let tracks: [LRCLIBTrack] = await request(components.url!) {
            for track in tracks {
                guard let synced = track.syncedLyrics, !LRCParser.parse(synced).isEmpty else { continue }
                results.append(LyricsCandidate(title: track.trackName ?? title,
                                               artist: track.artistName ?? artist,
                                               duration: track.duration,
                                               source: .online,
                                               text: synced))
            }
        }

        // LrcApi（酷狗）：只会给一个结果
        if let text = await fetchFromLrcApi(title: title, artist: artist), !LRCParser.parse(text).isEmpty {
            results.append(LyricsCandidate(title: title, artist: artist, duration: nil, source: .lrcApi, text: text))
        }
        return results
    }
}

/// 手动搜索的一个结果
struct LyricsCandidate: Identifiable {
    let id = UUID()
    let title: String
    let artist: String
    let duration: Double?
    let source: LyricsSource
    let text: String
}
