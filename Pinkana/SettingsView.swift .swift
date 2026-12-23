import SwiftUI

/// 设置窗口：放不常改的东西（常用开关在主窗口工具栏和菜单栏）
struct SettingsView: View {
    @Environment(LyricsSettings.self) private var settings
    @State private var localization = Localization.shared

    var body: some View {
        @Bindable var settings = settings
        @Bindable var localization = localization

        Form {
            // 中英文都写上，不管现在是什么语言都找得到
            Section("语言 Language") {
                Picker("语言 Language", selection: $localization.language) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.title).tag(language)
                    }
                }
            }

            // MARK: 主窗口配色
            Section(tr("主窗口", "Main Window")) {
                Picker(tr("配色", "Colors"), selection: $settings.windowTheme) {
                    ForEach(WindowTheme.allCases) { theme in
                        Text(theme.title).tag(theme)
                    }
                }

                if settings.windowTheme == .custom {
                    // 和 PPT 的"背景格式"一样：先选填充方式
                    Picker(tr("填充", "Fill"), selection: $settings.customFill) {
                        ForEach(CustomFill.allCases) { fill in
                            Text(fill.title).tag(fill)
                        }
                    }
                    .pickerStyle(.segmented)

                    switch settings.customFill {
                    case .color:
                        ColorPicker(tr("背景颜色", "Background color"), selection: $settings.customTop, supportsOpacity: false)
                        ColorPicker(tr("文字颜色", "Text color"), selection: $settings.customLyric, supportsOpacity: false)

                    case .image:
                        HStack {
                            Button(tr("选择图片…", "Choose Picture…")) {
                                WallpaperSnapshot.shared.chooseImage()
                            }
                            Button(tr("截取当前壁纸", "Capture Wallpaper")) {
                                WallpaperSnapshot.shared.capture()
                            }
                        }
                        if let error = WallpaperSnapshot.shared.errorMessage {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.red)
                        } else if WallpaperSnapshot.shared.image == nil {
                            Text(tr("还没有图片：选一张图片，或者截取当前壁纸（截壁纸需要允许「屏幕录制」权限）",
                                    "No picture yet: choose one, or capture your wallpaper (needs Screen Recording permission)."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $settings.snapshotBlur, in: 0...30, step: 1) {
                            Text(tr("模糊", "Blur"))
                        }
                    }

                    Slider(value: $settings.customOpacity, in: 0.2...1) {
                        Text(tr("透明度", "Opacity"))
                    } minimumValueLabel: {
                        Text(tr("透明", "Clear"))
                    } maximumValueLabel: {
                        Text(tr("不透明", "Solid"))
                    }
                }
            }

            // MARK: 注音
            Section(tr("注音", "Furigana")) {
                Picker(tr("日文注音样式", "Japanese style"), selection: $settings.rubyStyle) {
                    ForEach(RubyStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                Text(tr("日文汉字标平假名，可以选上方小字或括号；中文汉字固定在头顶标拼音",
                        "Japanese kanji get hiragana (above or in brackets). Chinese characters always get pinyin above."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // MARK: 翻译
            Section(tr("翻译", "Translation")) {
                Picker(tr("翻译成", "Translate into"), selection: $settings.translationTarget) {
                    ForEach(TranslationTarget.allCases) { target in
                        Text(target.title).tag(target)
                    }
                }
                Text(tr("优先用双语歌词自带的翻译；没有的话用 macOS 自带翻译。自动：翻成界面语言，歌词本身就是界面语言时翻成英文",
                        "Bilingual LRC files are used first, otherwise macOS translates. Automatic: into the app language, or Chinese if the lyrics are already in it."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // MARK: 同步
            Section(tr("同步", "Timing")) {
                Slider(value: $settings.leadTime, in: 0...1.5, step: 0.1) {
                    Text(tr("歌词提前", "Show lyrics early"))
                }
                Text(tr(String(format: "每句歌词比歌声提前 %.1f 秒出现", settings.leadTime),
                        String(format: "Each line appears %.1f s before it is sung", settings.leadTime)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // MARK: AI（实验功能）
            Section(tr("AI（实验功能）", "AI (Experimental)")) {
                Toggle(tr("AI 校准歌词时间", "AI lyric timing"), isOn: $settings.aiAlign)
                Toggle(tr("卡拉 OK 逐字高亮", "Karaoke word highlight"), isOn: $settings.karaoke)
                    .disabled(!settings.aiAlign)
                Picker(tr("AI 引擎", "AI engine"), selection: $settings.aiEngine) {
                    ForEach(AIEngine.allCases) { Text($0.title).tag($0) }
                }
                .disabled(!settings.aiAlign)
                if settings.aiEngine == .native {
                    Text(NativeAligner.isModelInstalled
                         ? tr("原生引擎：Pinkana 自己运行 AI 模型。目前人声分离还要用 Python 先做一次。",
                              "Native engine: Pinkana runs the AI model itself. Vocal separation still needs one Python run for now.")
                         : tr("没找到 Core ML 模型，先在 PinkanaLab 里运行 export_coreml.py",
                              "Core ML model not found. Run export_coreml.py in PinkanaLab first"))
                        .font(.caption)
                        .foregroundStyle(NativeAligner.isModelInstalled ? Color.secondary : Color.orange)
                }
                if AIAligner.isInstalled {
                    Text(tr("AI 会在你的电脑上听歌，找出每句、每个字实际唱出来的时间。每首歌第一次播放时在后台分析 1～2 分钟，结果会保存下来。",
                            "AI listens to the song on your Mac to find when each line and word is sung. The first play of each song takes 1–2 minutes in the background; results are saved."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(tr("需要先在终端装好 PinkanaLab（~/PinkanaLab），并放入 pinkana_align.py",
                            "Requires PinkanaLab (~/PinkanaLab) set up in Terminal, with pinkana_align.py"))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            // MARK: 桌面歌词
            Section(tr("桌面歌词", "Desktop Lyrics")) {
                Text(tr("按住歌词可以拖动位置；鼠标移到歌词上，可以直接改大小和颜色",
                        "Drag the lyrics to move them. Hover over them to change size and color."))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Slider(value: $settings.fontSize, in: 18...72, step: 1) {
                    Text(tr("大小", "Size"))
                }
                ColorPicker(tr("文字颜色", "Text color"), selection: $settings.textColor)
                ColorPicker(tr("唱过的字（卡拉 OK）", "Sung words (karaoke)"), selection: $settings.karaokeColor)
                    .disabled(!settings.aiAlign || !settings.karaoke)
                ColorPicker(tr("描边颜色", "Outline color"), selection: $settings.strokeColor)

                Button(tr("重置位置（屏幕下方正中间）", "Reset Position")) {
                    settings.verticalPosition = 0.08
                    settings.horizontalOffset = 0
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
    }
}

#Preview {
    SettingsView()
        .environment(LyricsSettings())
}
