<p align="center">
  <img src="docs/icon.png" width="128" alt="Pinkana 图标">
</p>

<h1 align="center">Pinkana</h1>

<p align="center">
  给会五十音的中文用户唱日文歌用的 Mac 歌词工具：日文标假名、中文标拼音、AI 卡拉 OK
</p>

<p align="center">
  <a href="README.md">English</a> · <b>简体中文</b>
</p>

<p align="center">
  <a href="../../releases">下载</a> · macOS 15 以上 · 免费，仅供个人学习
</p>

---

**Pinkana = Pinyin + Kana。**日文歌词里的每一个汉字都标上平假名，中文歌词标上拼音。学过五十音、但不认识所有日文汉字读音的人，也能跟着唱。电脑上的 AI 会听歌，算出每个字什么时候唱，做出卡拉 OK 那样的逐字高亮，还会检查歌手实际唱的读音。

## 截图

### 主窗口

<p align="center"><img src="docs/main-window.png" width="560" alt="主窗口"></p>

正在唱的这句字最大，每个字都标上假名或拼音，下面是翻译。打开 AI 校准以后，唱到哪个字，哪个字就慢慢变色。

### 设置

<p align="center"><img src="docs/settings.png" width="560" alt="设置"></p>

切换中文 / 英文界面，选择配色主题、日文注音样式、翻译语言，以及 AI 相关的设置。

## 功能

### 注音
- 日文汉字标平假名，可以选「上方小字」或「括号」样式
- 中文汉字在头顶标拼音，内置常见多音字词表（长、还、觉、重……）

### AI（完全在你的电脑上运行）
- **AI 校准歌词时间**：AI 听歌，修正每句歌词开始的时间，常常比网上找到的歌词还准
- **卡拉 OK 逐字高亮**：唱到哪个字，颜色就从左到右慢慢盖过去，假名、拼音也一起变色。主窗口和桌面歌词都支持
- **AI 听音校对读音**：能听出词典查不到的读法，比如「明日」唱成 あす；拿不准的时候保持最常用的读音
- 用苹果自带的 Core ML 直接分析原曲：不需要 Python，不用分离人声，歌曲不会上传

### 歌词
- 自动在线查找同步歌词（[LRCLIB](https://lrclib.net)、[LrcApi](https://github.com/HisAtri/LrcApi)）
- **搜索歌词**：自动找到的不对时，可以自己改歌名、歌手再搜
- 会读取歌曲旁边同名的 `.lrc` 文件，也可以把 LRC 文件直接拖进主窗口
- **编辑歌词**：改字、改时间、粘贴整份歌词；播放时按 ⌘↩ 给一行打上时间；整体提前或推后

### 播放
- 歌词列表可以自由滚动浏览，鼠标移到某一句上点 ▶，就从这句开始放
- 拖动进度条、在 Pinkana 里播放 / 暂停
- 桌面歌词：一行显示，长句自动分成两行；可以拖动位置、改大小和颜色

### 外观
- 配色主题（默认 / 樱花 / 夜空 / 薄荷 / 自定义，自定义可以用图片或壁纸截图）
- 用 macOS 自带的翻译显示翻译
- 中英文界面、菜单栏图标

## 支持的播放器

| 播放器 | 说明 |
|---|---|
| VOX | 本地歌曲 |
| 音乐（Music） | 自己导入的本地歌曲（不支持 Apple Music 在线歌曲） |
| QuickTime Player | 本地音频文件 |

只支持电脑上的本地歌曲。

## 安装

1. 在 [Releases](../../releases) 下载最新的 `Pinkana.dmg`，打开后把 **Pinkana** 拖到 **Applications（应用程序）** 上。
2. 这个 App 没有经过苹果公证，第一次打开如果被拦住：
   **系统设置 → 隐私与安全性 → 仍要打开**。
3. 弹出「自动化」权限时请点**允许**，Pinkana 才能读取播放进度。

### 打开 AI 功能

1. **设置 → AI** → 打开 **AI 校准歌词时间**
2. 点 **下载 AI 模型**（大约 1.2 GB，只要下载一次）
3. 放一首歌。第一次会在后台分析一两分钟，结果会保存下来，下次再放就是马上出来

## 系统要求

- macOS 15 或更新版本
- AI 功能建议使用 Apple 芯片（M 系列）的 Mac

## 自己编译

1. 用 Xcode 打开 `Pinkana.xcodeproj`
2. 在 **Signing & Capabilities → Team** 选你自己的 Apple ID（免费的 Personal Team 就可以）
3. 按 ⌘R 运行

## 隐私

- 歌词由程序在你自己的电脑上从公开接口获取
- AI 分析用 Core ML 在本机运行，歌曲和歌词都不会离开你的电脑
- 没有账号、没有数据统计

## 致谢与授权

- AI 对齐模型：基于 [MMS forced aligner](https://huggingface.co/MahmoudAshraf/mms-300m-1130-forced-aligner)（Meta MMS），授权为 **CC-BY-NC-4.0，仅限非商业使用**
- 同步歌词来源：[LRCLIB](https://lrclib.net)、[LrcApi](https://github.com/HisAtri/LrcApi)

## 声明

- 本项目**仅供个人学习使用**，不能用于商业用途。
- 本项目不包含、也不分发任何歌词或音乐。歌词的版权归原作者所有。
- 翻译由 macOS 生成，仅供参考。AI 校准的时间和读音是 AI 的判断，可能会有错。
