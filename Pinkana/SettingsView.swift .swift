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

                Picker(tr("歌词字体", "Lyrics font"), selection: $settings.fontDesign) {
                    ForEach(LyricsFont.allCases) { Text($0.title).tag($0) }
                }
                Toggle(tr("聚焦正在唱的歌词", "Focus on the current line"), isOn: $settings.focusEffect)

                if settings.windowTheme == .cover {
                    Text(tr("用正在播放的歌的专辑封面当背景；没有封面时用深色背景",
                            "Uses the current song’s album art as the background, or a dark background when there is none"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
                Text(tr("优先用双语歌词自带的翻译；没有的话用 macOS 自带翻译，任何语言的歌都能翻。自动：翻成界面语言，歌词本身就是界面语言时翻成英文。第一次翻某种语言时，系统会请你下载语言包",
                        "Bilingual LRC files are used first, otherwise macOS translates songs in any language. Automatic: into the app language, or Chinese if the lyrics are already in it. macOS asks to download a language pack the first time."))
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
                Picker(tr("高亮颜色", "Highlight color"), selection: $settings.highlightMode) {
                    ForEach(HighlightMode.allCases) { Text($0.title).tag($0) }
                }
                .disabled(!settings.aiAlign || !settings.karaoke)
                if settings.highlightMode == .custom {
                    ColorPicker(tr("唱过的字", "Sung words"), selection: $settings.karaokeColor)
                        .disabled(!settings.aiAlign || !settings.karaoke)
                }
                Picker(tr("AI 引擎", "AI engine"), selection: $settings.aiEngine) {
                    ForEach(AIEngine.allCases) { Text($0.title).tag($0) }
                }
                .disabled(!settings.aiAlign)
                if settings.aiEngine == .native {
                    ModelDownloadRow()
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

/// 设置里的"AI 模型"一行：没装就显示下载按钮，下载中显示进度
struct ModelDownloadRow: View {
    private var store = ModelStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch store.state {
            case .installed:
                Label(tr("AI 模型已安装", "AI model installed"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .notInstalled where NativeAligner.isModelInstalled:
                // 开发时：用的是 PinkanaLab 里自己转换的模型
                Label(tr("正在使用 PinkanaLab 里的模型", "Using the model in PinkanaLab"), systemImage: "hammer")
                    .foregroundStyle(.secondary)
                downloadButton
            case .notInstalled:
                Text(tr("原生引擎需要先下载 AI 模型（\(ModelStore.approximateSize)），只要下载一次",
                        "The native engine needs the AI model (\(ModelStore.approximateSize)), downloaded once"))
                downloadButton
            case .downloading(let fraction):
                HStack {
                    ProgressView(value: fraction)
                    Text("\(Int(fraction * 100))%").monospacedDigit()
                    Button(tr("取消", "Cancel")) { store.cancel() }
                }
            case .installing:
                HStack {
                    ProgressView().controlSize(.small)
                    Text(tr("正在安装…", "Installing…"))
                }
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                downloadButton
            }
            Text(tr("Pinkana 用苹果自带的 Core ML 在你的电脑上运行 AI，直接分析原曲，歌曲不会上传。模型授权：CC-BY-NC-4.0（仅限非商业使用）。",
                    "Pinkana runs the AI on your Mac with Apple's Core ML, on the original track. Nothing is uploaded. Model licence: CC-BY-NC-4.0 (non-commercial)."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var downloadButton: some View {
        Button(tr("下载 AI 模型（\(ModelStore.approximateSize)）", "Download AI model (\(ModelStore.approximateSize))")) {
            store.download()
        }
    }
}
