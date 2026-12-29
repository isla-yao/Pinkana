import SwiftUI

/// 关掉主窗口时不退出程序（桌面歌词和菜单栏图标继续工作）
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// 点程序坞里的 Pinkana 图标：主窗口关掉了就重新打开
    /// （桌面歌词也算一个窗口，所以不能只看"有没有窗口"，要看主窗口在不在）
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let mainVisible = sender.windows.contains { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible }
        if !mainVisible {
            MainActor.assumeIsolated { AppActions.showMainWindow() }
        }
        return true
    }
}

@main
struct PinkanaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var settings: LyricsSettings
    @State private var monitor: PlayerMonitor
    private let desktopLyrics = DesktopLyricsController()

    init() {
        // 设置和播放监听各只创建一份，主窗口、桌面歌词、菜单栏共用
        let settings = LyricsSettings()
        let monitor = PlayerMonitor(settings: settings)
        monitor.start()
        _settings = State(initialValue: settings)
        _monitor = State(initialValue: monitor)

        // 程序启动完成后再创建桌面歌词窗口
        let controller = desktopLyrics
        Task { @MainActor in
            controller.setUp(monitor: monitor, settings: settings)
        }
    }

    var body: some Scene {
        // 主窗口（只有一个），可以从菜单栏 ♪ 或程序坞图标唤出
        Window("Pinkana", id: "main") {
            ContentView()
                .environment(settings)
                .environment(monitor)
        }
        .defaultSize(width: 460, height: 360)
        // 开着桌面歌词时，启动不弹主窗口
        .defaultLaunchBehavior(settings.desktopEnabled ? .suppressed : .presented)

        // 编辑歌词窗口（工具栏 ✎ 按钮或菜单栏 ♪ 打开）
        Window(tr("编辑歌词", "Edit Lyrics"), id: "editor") {
            LyricsEditorView()
                .environment(monitor)
                .environment(settings)
        }
        .defaultSize(width: 560, height: 540)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        // 搜索歌词窗口：自己改歌名、歌手再搜
        Window(tr("搜索歌词", "Search Lyrics"), id: "search") {
            LyricsSearchView()
                .environment(monitor)
                .environment(settings)
        }
        .defaultSize(width: 560, height: 480)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        // 菜单 Pinkana → 设置…（⌘,）
        Settings {
            SettingsView()
                .environment(settings)
        }

        // 屏幕右上角菜单栏的 ♪ 图标
        MenuBarExtra {
            MenuBarContent()
                .environment(settings)
        } label: {
            MenuBarLabel()
        }
    }
}
