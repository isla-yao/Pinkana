<p align="center">
  <img src="docs/icon.png" width="128" alt="Pinkana icon">
</p>

<h1 align="center">Pinkana</h1>

<p align="center">
  <b>Pinyin + Kana</b> · A Mac lyrics app for singing along<br>
  Furigana for Japanese · Pinyin for Chinese · AI karaoke
</p>

<p align="center">
  <b>English</b> · <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <a href="../../releases/latest"><b>Download</b></a> · macOS 15+ · Free, non-commercial
</p>

---

**Pinkana = Pinyin + Kana.** Every kanji in Japanese lyrics gets hiragana, and Chinese lyrics get pinyin, so you can sing along even when you don't know every character. An on-device AI listens to the song, times every word for karaoke-style highlighting, and checks how the singer actually pronounces tricky words.

## Chinese songs: pinyin + translation

<p align="center"><img src="docs/chinese-pinyin.png" width="560" alt="Chinese lyrics with pinyin above every character and an English translation below"></p>

Every character gets pinyin, and polyphones are read correctly from the words around them. The current line is the largest and sharpest; colour sweeps across each character as it is sung, while the other lines fade and blur. Hover over any line to see its time, and click ▶ to play from there.

## Japanese songs: furigana + English translation

<p align="center"><img src="docs/japanese-english.png" width="560" alt="Japanese lyrics with hiragana readings in brackets and an English translation below"></p>

Kanji get hiragana readings, shown in brackets or above the text, with okurigana split off. The translation below comes from macOS. The AI has listened to the whole song, so the colour follows the singer word by word, and it also checks how tricky words are actually sung: here it fixed 2 readings.

## Translation into 20 languages

<p align="center"><img src="docs/translation-languages.png" width="480" alt="Translation menu listing 20 languages"></p>

Translate into any of the 20 languages macOS supports, from songs in any language; the language of the lyrics is detected automatically. Automatic translates into the app's language.

## Settings

<p align="center"><img src="docs/settings.png" width="560" alt="Settings"></p>

The interface comes in **English or Chinese**: choose it here, or let Pinkana follow your system language. Colour themes, lyrics font, translation, desktop lyrics and the AI features are all set here too.

## Features

**Singing**
- **Karaoke**: AI removes the vocals so you can sing the whole song over the backing track; switch between backing and original at any time, with an optional guide vocal for the first line
- **Practice · Listen, then sing**: plays a line, then its backing track for you to sing, and moves on by itself. Keep as much of the original vocal as you like (20% by default)
- **Practice · Sections**: splits the song into parts and stops after each one, so you can repeat it or go on

**Reading aids**
- Hiragana furigana for Japanese kanji, with okurigana split off (辿り着く gets a reading on the kanji only)
- Pinyin for Chinese, with a built-in table for common polyphones (长, 还, 觉, 重 …)

**Translation**
- Built-in macOS translation between 20 languages (Chinese, English, Japanese, Korean, Spanish, French, German …)
- Detects the language of the lyrics automatically, so English or Spanish songs can be translated too
- Translations included in bilingual LRC files are used first

**AI (runs entirely on your Mac)**
- **AI lyric timing**: listens to the original track and corrects when each line starts
- **Karaoke highlight**: colour sweeps smoothly across each word as it is sung, furigana and pinyin included. Works for Japanese, Chinese, English, Spanish, French, German and other Latin-script languages, plus Korean, Russian and Greek, in the main window and on the desktop; colour can match the theme, match the album art, or be your own
- **AI reading check**: catches readings a dictionary can't know, such as 明日 sung as あす, and keeps the common reading when unsure
- **AI vocal removal**: splits a song into vocals and backing track, once per song
- Built on Apple's Core ML; nothing is uploaded

**Lyrics**
- Finds synced lyrics online automatically ([LRCLIB](https://lrclib.net), [LrcApi](https://github.com/HisAtri/LrcApi))
- **Search lyrics** with your own title and artist when the automatic match is wrong
- Drop an `.lrc` file onto the main window to use it
- **Lyrics editor**: fix text and times, press ⌘↩ during playback to stamp a line, shift every line earlier or later
- Falls back to the file name when a song's tags are garbled

**Look**
- **Album art background**: the current song's cover, enlarged and blurred, fills the window; a small cover in the corner doubles as play / pause
- **Focus effect**: the current line is sharp, other lines fade and blur, with smooth scrolling between lines
- **Lyrics font**: Standard, Rounded, or Mincho / Song
- Colour themes, or your own picture or wallpaper

**Playback**
- Works with local songs in VOX, Music and QuickTime Player
- Scroll through the lyrics like on a phone; hover a line and click ▶ to play from it
- Drag the progress bar; press Space to play / pause
- Desktop lyrics: drag, resize, recolour, and close with ✕

## Install

1. Download the latest `Pinkana.dmg` from [Releases](../../releases), open it and drag **Pinkana** onto **Applications**.
2. The app is not notarized by Apple. If macOS blocks it on first launch: **System Settings → Privacy & Security → Open Anyway**.
3. When asked for **Automation** permission, click **Allow** so Pinkana can read the playback position.

## Turning on AI

1. **Settings → AI** → turn on **AI lyric timing**
2. Click **Download Timing model** (about 1.2 GB, once)
3. Play a song. The first analysis runs in the background for a minute or two; the result is saved, so next time it is instant

**For karaoke and AI backing tracks**: Settings → **AI Vocal Removal** → **Download Vocal removal model** (about 290 MB). Then click the microphone at the top right of the main window and choose Karaoke or Practice. Each song is processed the first time; after that it is ready straight away.

## Requirements

- macOS 15 or later
- Apple Silicon recommended for the AI features

## Privacy

- Lyrics come from public sources; AI analysis runs only on your Mac, and songs and lyrics never leave it
- No accounts, no analytics

## Licence and disclaimer

- The AI alignment model is based on [MMS forced aligner](https://huggingface.co/MahmoudAshraf/mms-300m-1130-forced-aligner) (Meta MMS), licensed **CC-BY-NC-4.0, non-commercial use only**
- The vocal removal model is [HTDemucs](https://github.com/facebookresearch/demucs) by Meta, in the [Core ML conversion by slaughters85j](https://huggingface.co/slaughters85j/htdemucs-coreml), downloaded by Pinkana directly from Hugging Face
- This project is for personal study and **may not be used commercially**
- It does not include or distribute any lyrics or music; lyrics belong to their rights holders
- Translations are generated by macOS; AI timing, readings and backing tracks are best guesses and may be wrong
