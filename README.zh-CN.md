<p align="center">
  <img src="docs/icon.png" width="128" alt="Pinkana icon">
</p>

<h1 align="center">Pinkana</h1>

<p align="center">
  给会五十音的中文用户唱日文歌用的 Mac 歌词工具
</p>

<p align="center">
  <a href="README.md">English</a> · <b>简体中文</b>
</p>

**Pinkana = Pinyin + Kana。**
日文歌词里的**每一个汉字**都会标上平假名，中文歌词标上拼音。学过五十音、但不认识所有日文汉字读音的人，也能跟着唱。

## 截图

### 主窗口

<p align="center"><img src="docs/main-window.png" width="560" alt="主窗口"></p>

正在唱的这句，每个日文汉字都标上平假名，上一句和下一句小字显示，每句下面是翻译。背景可以用纯色、图片，或者截一张自己的壁纸。

### 设置

<p align="center"><img src="docs/settings.png" width="560" alt="设置"></p>

切换中文 / 英文界面，选择配色主题、日文注音样式和翻译语言。

## 功能

- **注音**
  - 日文汉字标平假名，可以选「上方小字」或「括号」样式
  - 中文汉字在头顶标拼音
- **歌词**
  - 自动在线查找同步歌词（[LRCLIB](https://lrclib.net)、[LrcApi](https://github.com/HisAtri/LrcApi)）
  - 也会读取歌曲旁边同名的 `.lrc` 文件
  - 把 LRC 文件直接**拖进主窗口**，就绑定到正在播放的歌
  - **编辑歌词窗口**：改字、改时间、粘贴整份歌词；播放时按 ⌘↩ 给一行打上时间；整体提前或推后
- **翻译**：用 macOS 自带的翻译，可以选择翻译成哪种语言（双语 LRC 优先用自带的翻译）
- **桌面歌词**：一行显示，长句自动分成两行；可以拖动位置、改字号和颜色
- **播放控制**：拖动进度条、点击歌词跳到那一句、播放 / 暂停
- **外观**：配色主题（默认 / 樱花 / 夜空 / 薄荷 / 自定义，自定义可以用图片或壁纸截图）、中英文界面、菜单栏图标

## 支持的播放器

| 播放器 | 说明 |
|---|---|
| VOX | 本地歌曲 |
| 音乐（Music） | 自己导入的本地歌曲（不支持 Apple Music 在线歌曲） |
| QuickTime Player | 本地音频文件 |

只支持电脑上的本地歌曲，在线播放的歌曲不会显示歌词。

## 系统要求

macOS 15 或更新版本。

## 下载和安装

1. 在 [Releases](../../releases) 下载最新的 `Pinkana.zip`，解压后把 **Pinkana.app** 拖进「应用程序」。
2. 这个 App 没有经过苹果公证，第一次打开会被拦住：
   **系统设置 → 隐私与安全性 → 仍要打开**。
3. 用支持的播放器放歌时，如果弹出「自动化」权限，请点**允许**，Pinkana 才能读取播放进度。

## 自己编译

1. 用 Xcode 打开 `Pinkana.xcodeproj`
2. 在 **Signing & Capabilities → Team** 选你自己的 Apple ID（免费的 Personal Team 就可以）
3. 按 ⌘R 运行

## 声明

- 本项目**仅供个人学习使用**。
- 本项目不包含、也不分发任何歌词或音乐。歌词由程序在使用者自己的电脑上从公开接口获取，版权归原作者所有。
- 翻译由 macOS 生成，仅供参考。
