import AppKit
import SwiftUI
import Observation
import ScreenCaptureKit
import UniformTypeIdentifiers

/// 主窗口的背景图片：可以截一张当前壁纸，也可以自己选一张图片
/// 截壁纸时只截"画壁纸"的那一层（系统壁纸、MyWallpaper 等动态壁纸程序），不截其他窗口和桌面图标
/// 图片保存在 ~/Library/Application Support/Pinkana/background.png，重启后还在
@MainActor
@Observable
final class WallpaperSnapshot {
    static let shared = WallpaperSnapshot()

    private(set) var image: NSImage?
    /// 快照偏亮还是偏暗，用来决定盖白色还是黑色、字用深色还是白色
    private(set) var isLight = true
    private(set) var colors: ThemeColors?
    private(set) var errorMessage: String?
    private var isCapturing = false

    private let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("Pinkana", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("background.png")
    }()

    private init() {
        // 读取上次保存的背景图片
        if let saved = NSImage(contentsOf: fileURL),
           let cgImage = saved.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            use(cgImage, save: false)
        }
    }

    /// 从电脑里选一张图片当背景
    func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.message = tr("选择一张图片作为主窗口背景", "Choose a picture for the main window background")
        guard panel.runModal() == .OK,
              let url = panel.url,
              let picked = NSImage(contentsOf: url),
              let cgImage = picked.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return }
        use(cgImage, save: true)
        errorMessage = nil
    }

    /// 显示并（可选）保存这张图片
    private func use(_ cgImage: CGImage, save: Bool) {
        image = NSImage(cgImage: cgImage, size: .zero)
        updateColors(from: cgImage)
        if save {
            let png = NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:])
            try? png?.write(to: fileURL)
        }
    }

    func capture() {
        guard !isCapturing else { return }
        isCapturing = true

        Task {
            defer { isCapturing = false }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() })
                        ?? content.displays.first
                else { return }

                // 桌面层级的窗口就是画壁纸的；去掉访达（它负责桌面上的文件图标）
                let wallpaperWindows = content.windows.filter { window in
                    window.windowLayer < 0
                        && window.owningApplication?.bundleIdentifier != "com.apple.finder"
                }
                guard !wallpaperWindows.isEmpty else {
                    errorMessage = tr("没找到壁纸", "No wallpaper found")
                    return
                }

                let filter = SCContentFilter(display: display, including: wallpaperWindows)
                let config = SCStreamConfiguration()
                config.width = display.width * 2
                config.height = display.height * 2
                config.showsCursor = false

                let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                use(cgImage, save: true)
                errorMessage = nil
            } catch {
                errorMessage = tr("需要「屏幕录制」权限：系统设置 → 隐私与安全性 → 屏幕与系统录音，打开 Pinkana 后重新运行",
                                  "Screen Recording permission needed: System Settings → Privacy & Security → Screen & System Audio Recording, then reopen Pinkana")
            }
        }
    }

    /// 根据快照的明暗和颜色，决定歌词颜色
    private func updateColors(from image: CGImage) {
        let size = 16
        var raw = [UInt8](repeating: 0, count: size * size * 4)
        guard let context = CGContext(
            data: &raw, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))

        let pixels = (0..<size * size).map { i in
            RGB(r: Double(raw[i * 4]) / 255, g: Double(raw[i * 4 + 1]) / 255, b: Double(raw[i * 4 + 2]) / 255)
        }
        isLight = RGB.average(pixels).luminance > 0.5
        let hue = RGB.vivid(pixels).hue

        let current: Color = isLight ? RGB.hsb(hue, 0.6, 0.25).color : .white
        colors = ThemeColors(
            top: .clear, bottom: .clear,
            current: current,
            other: current.opacity(0.65),
            accent: isLight
                ? [RGB.hsb(hue, 0.55, 0.75).color, RGB.hsb(hue, 0.65, 0.55).color]
                : [RGB.hsb(hue, 0.45, 0.95).color, RGB.hsb(hue, 0.55, 0.85).color]
        )
    }
}
