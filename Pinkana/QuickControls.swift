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

/// 主窗口右上角的工具栏，按用途分成四个按钮：唱歌 / 显示 / 歌词 / 设置
struct LyricsToolbar: ToolbarContent {
    @Bindable var settings: LyricsSettings
    let monitor: PlayerMonitor
    @Environment(\.openWindow) private var openWindow

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            // 唱歌：卡拉 OK、练歌。正在用的时候图标变成实心
            Menu {
                Toggle(isOn: Binding(
                    get: { monitor.practice.isKaraoke },
                    set: { monitor.practice.setKaraoke($0) }
                )) {
                    Label(tr("卡拉 OK", "Karaoke"), systemImage: "music.mic")
                }
                Toggle(isOn: Binding(
                    get: { monitor.practice.isPractising },
                    set: { monitor.practice.setPractising($0) }
                )) {
                    Label(tr("练歌", "Practice"), systemImage: "ear")
                }
            } label: {
                Label(tr("唱歌", "Sing"),
                      systemImage: monitor.practice.isOn ? "music.mic.circle.fill" : "music.mic")
            }
            .menuIndicator(.hidden)
            .help(tr("卡拉 OK、练歌", "Karaoke and practice"))
            .disabled(monitor.lyricLines.isEmpty)

            // 显示：歌词上显示什么
            Menu {
                Toggle(tr("注音", "Furigana"), isOn: $settings.showFurigana)
                Toggle(tr("翻译", "Translation"), isOn: $settings.showTranslation)
                Divider()
                Toggle(tr("桌面歌词", "Desktop Lyrics"), isOn: $settings.desktopEnabled)
            } label: {
                Label(tr("显示", "View"), systemImage: "textformat")
            }
            .menuIndicator(.hidden)
            .help(tr("注音、翻译、桌面歌词", "Furigana, translation, desktop lyrics"))

            // 歌词：搜索、编辑
            Menu {
                Button(tr("搜索歌词…", "Search Lyrics…"), systemImage: "magnifyingglass") {
                    openWindow(id: "search")
                    NSApp.activate()
                }
                Button(tr("编辑歌词…", "Edit Lyrics…"), systemImage: "square.and.pencil") {
                    openWindow(id: "editor")
                    NSApp.activate()
                }
            } label: {
                Label(tr("歌词", "Lyrics"), systemImage: "square.and.pencil")
            }
            .menuIndicator(.hidden)
            .help(tr("搜索歌词、编辑歌词", "Search lyrics, edit lyrics"))

            SettingsLink {
                Label(tr("设置", "Settings"), systemImage: "gearshape")
            }
            .help(tr("设置", "Settings"))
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
