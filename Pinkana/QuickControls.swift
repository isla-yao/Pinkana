import SwiftUI

/// 在程序的任何地方都能打开主窗口（桌面歌词、菜单栏都会用到）
@MainActor
enum AppActions {
    static var openMainWindow: (() -> Void)?

    static func showMainWindow() {
        openMainWindow?()
        NSApp.activate()
    }
}

/// 主窗口右上角工具栏的开关：注音 / 翻译 / 桌面歌词 / 编辑歌词 / 设置
struct LyricsToolbar: ToolbarContent {
    @Bindable var settings: LyricsSettings
    let monitor: PlayerMonitor
    @Environment(\.openWindow) private var openWindow

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Toggle(isOn: Binding(
                get: { monitor.practice.isOn },
                set: { $0 ? monitor.practice.start() : monitor.practice.stop() }
            )) {
                Label(tr("练歌", "Practice"), systemImage: "music.mic")
            }
            .help(tr("练歌模式：听一句唱一句、分段练习", "Practice mode: listen then sing, or loop a section"))
            .disabled(monitor.lyricLines.isEmpty)

            Toggle(isOn: $settings.showFurigana) {
                Label(tr("注音", "Furigana"), systemImage: "textformat")
            }
            .help(tr("显示 / 隐藏注音", "Show / hide furigana"))

            Toggle(isOn: $settings.showTranslation) {
                Label(tr("翻译", "Translation"), systemImage: "character.bubble")
            }
            .help(tr("显示 / 隐藏翻译", "Show / hide translation"))

            Toggle(isOn: $settings.desktopEnabled) {
                Label(tr("桌面歌词", "Desktop Lyrics"), systemImage: "macwindow")
            }
            .help(tr("显示 / 隐藏桌面歌词", "Show / hide desktop lyrics"))

            Button {
                openWindow(id: "search")
                NSApp.activate()
            } label: {
                Label(tr("搜索歌词", "Search Lyrics"), systemImage: "magnifyingglass")
            }
            .help(tr("自己改歌名、歌手，从网上找歌词", "Edit the title and artist, then search online"))

            Button {
                openWindow(id: "editor")
                NSApp.activate()
            } label: {
                Label(tr("编辑歌词", "Edit Lyrics"), systemImage: "square.and.pencil")
            }
            .help(tr("修改、粘贴或导入这首歌的歌词", "Edit, paste or import lyrics for this song"))

            SettingsLink {
                Label(tr("设置", "Settings"), systemImage: "gearshape")
            }
            .help(tr("注音样式、字号、颜色等设置", "Furigana style, font size, colors and more"))
        }
    }
}

/// 菜单栏的 ♪ 图标；顺便把"打开主窗口"的方法登记给桌面歌词用
struct MenuBarLabel: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: "music.note")
            .onAppear {
                AppActions.openMainWindow = { openWindow(id: "main") }
            }
    }
}

/// 点开菜单栏 ♪ 图标后的菜单
struct MenuBarContent: View {
    @Environment(LyricsSettings.self) private var settings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var settings = settings

        Button(tr("显示主窗口", "Show Main Window")) {
            AppActions.showMainWindow()
        }
        Button(tr("搜索歌词…", "Search Lyrics…")) {
            openWindow(id: "search")
            NSApp.activate()
        }
        Button(tr("编辑歌词…", "Edit Lyrics…")) {
            openWindow(id: "editor")
            NSApp.activate()
        }

        Divider()

        Toggle(tr("桌面歌词", "Desktop Lyrics"), isOn: $settings.desktopEnabled)
        Toggle(tr("注音", "Furigana"), isOn: $settings.showFurigana)
        Toggle(tr("翻译", "Translation"), isOn: $settings.showTranslation)

        Divider()

        SettingsLink {
            Text(tr("设置…", "Settings…"))
        }
        Button(tr("退出 Pinkana", "Quit Pinkana")) {
            NSApplication.shared.terminate(nil)
        }
    }
}
