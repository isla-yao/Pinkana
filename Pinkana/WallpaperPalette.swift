import AppKit
import SwiftUI
import Observation

/// 从当前桌面壁纸取色，生成"跟随壁纸"主题
@MainActor
@Observable
final class WallpaperPalette {
    static let shared = WallpaperPalette()

    /// 取色结果；读不到壁纸（例如动态壁纸、文件夹轮播）时为 nil，界面会改用系统颜色
    private(set) var colors: ThemeColors?

    private init() {
        refresh()

        // 回到 Pinkana、或切换桌面空间时重新取色（换了壁纸就会跟着变）
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { WallpaperPalette.shared.refresh() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { WallpaperPalette.shared.refresh() }
        }
    }

    func refresh() {
        guard let screen = NSScreen.main,
              let url = NSWorkspace.shared.desktopImageURL(for: screen),
              let image = NSImage(contentsOf: url),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let pixels = Self.samplePixels(of: cgImage)
        else {
            colors = nil
            return
        }

        let half = pixels.count / 2
        let topPixels = Array(pixels[..<half])
        let bottomPixels = Array(pixels[half...])

        // 整体明暗：决定用浅色背景 + 深色字，还是深色背景 + 白字
        let average = RGB.average(pixels)
        let isLight = average.luminance > 0.5

        // 找出画面里最鲜艳的那部分颜色（例如绿叶），用它的色调来配色
        let vividTop = RGB.vivid(topPixels)
        let vividBottom = RGB.vivid(bottomPixels)
        let hasColor = max(vividTop.saturation, vividBottom.saturation) > 0.12

        let topHue = vividTop.hue
        let bottomHue = vividBottom.hue

        if !hasColor {
            // 壁纸基本是黑白灰：用中性色
            colors = isLight
                ? ThemeColors(top: Color(white: 0.96), bottom: Color(white: 0.9),
                              current: Color(white: 0.15), other: Color(white: 0.15).opacity(0.6),
                              accent: [Color(white: 0.45), Color(white: 0.3)])
                : ThemeColors(top: Color(white: 0.18), bottom: Color(white: 0.1),
                              current: .white, other: Color.white.opacity(0.6),
                              accent: [Color(white: 0.7), Color(white: 0.5)])
            return
        }

        if isLight {
            let current = RGB.hsb(bottomHue, 0.65, 0.32).color
            colors = ThemeColors(
                top: RGB.hsb(topHue, 0.16, 0.98).color,
                bottom: RGB.hsb(bottomHue, 0.26, 0.92).color,
                current: current,
                other: current.opacity(0.6),
                accent: [RGB.hsb(topHue, 0.55, 0.82).color, RGB.hsb(bottomHue, 0.6, 0.7).color]
            )
        } else {
            colors = ThemeColors(
                top: RGB.hsb(topHue, 0.45, 0.26).color,
                bottom: RGB.hsb(bottomHue, 0.55, 0.16).color,
                current: .white,
                other: Color.white.opacity(0.6),
                accent: [RGB.hsb(topHue, 0.5, 0.95).color, RGB.hsb(bottomHue, 0.6, 0.9).color]
            )
        }
    }

    /// 把壁纸缩成 32×32，取出每个像素的颜色（从上到下）
    private static func samplePixels(of image: CGImage) -> [RGB]? {
        let size = 32
        var raw = [UInt8](repeating: 0, count: size * size * 4)
        guard let context = CGContext(
            data: &raw, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))

        return (0..<size * size).map { i in
            RGB(r: Double(raw[i * 4]) / 255, g: Double(raw[i * 4 + 1]) / 255, b: Double(raw[i * 4 + 2]) / 255)
        }
    }
}

/// 简单的颜色计算工具
struct RGB {
    var r: Double, g: Double, b: Double

    static let white = RGB(r: 1, g: 1, b: 1)
    static let black = RGB(r: 0, g: 0, b: 0)

    /// 亮度（0 = 黑，1 = 白）
    var luminance: Double { 0.299 * r + 0.587 * g + 0.114 * b }

    /// 往另一种颜色靠近 t（0～1）
    func mixed(with other: RGB, _ t: Double) -> RGB {
        RGB(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t)
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b) }

    /// 鲜艳程度（0 = 灰，1 = 最鲜艳）
    var saturation: Double {
        let maxV = max(r, g, b), minV = min(r, g, b)
        return maxV == 0 ? 0 : (maxV - minV) / maxV
    }

    /// 色调（0～1，红→黄→绿→蓝→紫→红）
    var hue: Double {
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        NSColor(srgbRed: r, green: g, blue: b, alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        return Double(h)
    }

    /// 用 色调、鲜艳度、亮度 生成颜色
    static func hsb(_ hue: Double, _ saturation: Double, _ brightness: Double) -> RGB {
        let c = NSColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1)
            .usingColorSpace(.sRGB) ?? .gray
        return RGB(r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent))
    }

    static func average(_ pixels: [RGB]) -> RGB {
        guard !pixels.isEmpty else { return .white }
        let n = Double(pixels.count)
        return RGB(r: pixels.map(\.r).reduce(0, +) / n,
                   g: pixels.map(\.g).reduce(0, +) / n,
                   b: pixels.map(\.b).reduce(0, +) / n)
    }

    /// 最鲜艳的 15% 像素的平均颜色
    static func vivid(_ pixels: [RGB]) -> RGB {
        let sorted = pixels.sorted { $0.saturation > $1.saturation }
        let count = max(1, pixels.count * 15 / 100)
        return average(Array(sorted.prefix(count)))
    }
}
