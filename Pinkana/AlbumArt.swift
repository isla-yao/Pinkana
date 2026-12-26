import AppKit
import AVFoundation
import SwiftUI
import Observation

/// 正在播放的歌的专辑封面，以及从封面里取出的颜色
/// 先读音频文件里内嵌的封面；没有的话，找同一个文件夹里的 cover.jpg、folder.jpg 等图片
@MainActor
@Observable
final class AlbumArt {
    static let shared = AlbumArt()

    /// 缩小过的封面（最长边 512 像素），用来当背景和顶部小图
    private(set) var image: NSImage?
    /// 封面里最鲜艳的颜色（已调亮，放在深色背景上看得清）；封面是黑白灰时为 nil
    private(set) var color: Color?
    /// 第二种颜色，用在进度条渐变
    private(set) var secondColor: Color?

    private var loadedURL: URL?
    private var task: Task<Void, Never>?

    private init() {}

    /// 换歌时调用
    func load(for url: URL?) {
        guard url != loadedURL else { return }
        loadedURL = url
        task?.cancel()
        guard let url else {
            clear()
            return
        }
        task = Task {
            let data = await Self.artworkData(for: url)
            guard !Task.isCancelled, loadedURL == url else { return }
            if let data, let cgImage = Self.thumbnail(from: data, maxSize: 512) {
                image = NSImage(cgImage: cgImage, size: .zero)
                updateColors(from: cgImage)
            } else {
                clear()
            }
        }
    }

    private func clear() {
        image = nil
        color = nil
        secondColor = nil
    }

    // MARK: - 读取封面

    /// 封面图片的原始数据：先找文件里内嵌的，再找文件夹里的图片
    nonisolated private static func artworkData(for url: URL) async -> Data? {
        let asset = AVURLAsset(url: url)
        let common = (try? await asset.load(.commonMetadata)) ?? []
        let all = (try? await asset.load(.metadata)) ?? []
        for items in [common, all] {
            if let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierArtwork).first,
               let data = try? await item.load(.dataValue) {
                return data
            }
        }
        return folderImage(near: url)
    }

    /// 同一个文件夹里常见的封面文件名
    nonisolated private static func folderImage(near url: URL) -> Data? {
        let folder = url.deletingLastPathComponent()
        let names = ["cover", "folder", "front", "album", "artwork", url.deletingPathExtension().lastPathComponent]
        let extensions = ["jpg", "jpeg", "png", "webp"]
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        else { return nil }
        for name in names {
            if let hit = files.first(where: {
                $0.deletingPathExtension().lastPathComponent.lowercased() == name.lowercased()
                    && extensions.contains($0.pathExtension.lowercased())
            }) {
                return try? Data(contentsOf: hit)
            }
        }
        return nil
    }

    /// 把封面缩小，背景模糊起来更快
    nonisolated private static func thumbnail(from data: Data, maxSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    // MARK: - 取色

    private func updateColors(from image: CGImage) {
        let size = 32
        var raw = [UInt8](repeating: 0, count: size * size * 4)
        guard let context = CGContext(
            data: &raw, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))

        let pixels = (0..<size * size).map { i in
            RGB(r: Double(raw[i * 4]) / 255, g: Double(raw[i * 4 + 1]) / 255, b: Double(raw[i * 4 + 2]) / 255)
        }
        let vivid = RGB.vivid(pixels)
        guard vivid.saturation > 0.15 else {
            // 黑白灰的封面：没有好看的颜色可取
            color = nil
            secondColor = nil
            return
        }
        // 背景是压暗的封面，所以高亮色要亮一些、别太艳
        let hue = vivid.hue
        let saturation = min(max(vivid.saturation, 0.35), 0.6)
        color = RGB.hsb(hue, saturation, 1.0).color
        secondColor = RGB.hsb(hue, min(saturation + 0.15, 0.75), 0.85).color
    }

    /// 封面主题用的颜色：背景是压暗的封面，字都用白色
    var themeColors: ThemeColors {
        let fallback = [Color(hex: 0x5AD1FF), Color(hex: 0xB07CFF)]
        return ThemeColors(
            top: Color(hex: 0x1B1F3B), bottom: Color(hex: 0x3A2259),
            current: .white,
            other: Color.white.opacity(0.6),
            accent: color.map { [$0, secondColor ?? $0] } ?? fallback
        )
    }
}
