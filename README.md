<p align="center">
  <img src="Resources/IconDesign/Zavebar-AppIcon.png" width="96" alt="Zavebar app icon">
</p>

<h1 align="center">Zavebar</h1>

<p align="center"><strong>Find what you copied. Keep what you need in sight.</strong></p>
<p align="center">macOS 26+ · Swift 6 · AppKit &amp; SwiftUI · MIT</p>

<p align="center">
  <a href="README.zh-CN.md">简体中文</a> ·
  <a href="#install">Install</a> ·
  <a href="#shortcuts">Shortcuts</a> ·
  <a href="docs/guide.md">Illustrated guide (中文)</a> ·
  <a href="PRIVACY.md">Privacy</a>
</p>

![Zavebar’s library with filters on the left, clipboard history in the middle and a preview of the quick panel on the right](docs/images/library.png)

Zavebar is a native Mac menu bar app for clipboard history, notes and screen capture. Your library stays on your Mac. No account is required. The interface and [illustrated guide](docs/guide.md) are currently in Simplified Chinese.

Copied over a link? Press **⌃⌥Space**, search for part of it and click the time on the right to copy it again. Working from a screenshot? Press **⌥1**, select a region, then press **⌘T** to keep it above your editor.

## What you can do

| Task | How it works |
| --- | --- |
| [Find a screenshot by its text](docs/guide.md#图片文字搜索) | New images are indexed on device by default. Index older images on demand. Search for an error message and copy the matching line. |
| [Keep a reference nearby](docs/guide.md#桌面贴图) | Pin text, images or files above other windows. Stack pins along a screen edge and hold **⌥7** to see them together. |
| [Turn a snippet into a note](docs/guide.md#便签) | Keep the original, add images to the note and dock it at the edge of the desktop. |
| [Watch a live window](docs/guide.md#窗口画中画) | Right-click the menu bar icon and choose 窗口画中画… to follow a window in picture-in-picture. Freeze a frame to keep it. |
| [Explain a workflow](docs/guide.md#录屏与导出) | Annotate a screenshot, or press **G** after selecting a window or region to record it. Trim and export MP4, GIF or WebP. |
| [Compare translations](docs/guide.md#翻译) | Review the input, choose an engine and compare results in one panel. Apple Translation runs on device. Online engines send text to their providers. |

## Install

Build from source on macOS 26 or later with the full Xcode 26 or later installed. Development and testing target Apple silicon. Intel Macs are unverified.

```sh
git clone https://github.com/nzyyyy/Zavebar.git
cd Zavebar
ZAVEBAR_SIGNING_IDENTITY=- bash scripts/build.sh
open dist/Zavebar.app
```

This produces an ad hoc signed app for local use. To launch at login, quit Zavebar, move the app to Applications, reopen it there and turn on 设置 → 通用 → 登录时启动.

> [!IMPORTANT]
> Clipboard history can include passwords and verification codes. Zavebar does not filter them automatically or provide an app lock. Copy harmless text before enabling history. Read [what is stored and how to remove it](PRIVACY.md).

## Try it

1. Click the menu bar icon. If prompted, select 开启记录 to enable history and allow clipboard access in macOS.
2. Copy `Friday design review`, then copy `Meeting notes`.
3. Press **⌃⌥Space**, type `Friday`, and click the time on the matching row. Switch to a text editor and press **⌘V**. You should get the first phrase.

Right-click the menu bar icon to open the full library (打开管理窗口) or settings (设置…).

## Shortcuts

| Default | Action |
| --- | --- |
| **⌃⌥Space** | Open the quick panel |
| **⌥1** | Start a screenshot or select a recording area |
| **⌥2** / **⌥3** | Pin the clipboard / restore the last closed pin |
| **⌥4** / **⌥5** / **⌥6** | Open translation with typed, copied or selected text |
| Hold **⌥7** | Show all pins until released |

⌃ is Control, ⌥ is Option and ⌘ is Command. See the [full shortcut list](docs/guide.md#快捷键) for controls inside each panel.

## Third-party translation disclaimer

Keyless mode still uses the network. Youdao and DeepL default to this mode. Starting or refreshing a translation sends the input to the selected service. Do not submit secrets, personal information or confidential text. For on-device translation, leave only Apple Translation enabled under 设置 → 翻译 → 翻译引擎管理.

Zavebar is independent. An integration does not imply provider authorization or endorsement. Each service has its own terms and privacy practices. Access may change, be limited or stop. Verify important translations.

## Contribute

See [building and testing](CONTRIBUTING.md), [changes](CHANGELOG.md) and [third-party notices](THIRD_PARTY_NOTICES.md). [Report a bug or suggest a feature](https://github.com/nzyyyy/Zavebar/issues). For sensitive reports, follow the [security policy](SECURITY.md).

## License

[MIT](LICENSE). The bundled libwebp code retains its [upstream license](Sources/CWebP/COPYING).
