<p align="center">
  <img src="Resources/IconDesign/Zavebar-AppIcon.png" width="96" alt="Zavebar app icon">
</p>

<h1 align="center">Zavebar</h1>

<p align="center"><strong>Find what you copied. Keep what you need in sight.</strong></p>
<p align="center">macOS 15.4+ · Swift 6 · AppKit &amp; SwiftUI · MIT</p>

<p align="center">
  <a href="README.zh-CN.md">简体中文</a> ·
  <a href="#install">Install</a> ·
  <a href="#shortcuts">Shortcuts</a> ·
  <a href="docs/guide.md">Illustrated guide (中文)</a> ·
  <a href="PRIVACY.md">Privacy</a>
</p>

![Zavebar Library with Vault in the sidebar, pinned clipboard items in the middle and a preview of the selected image on the right](docs/images/library.png)

Zavebar is a native Mac menu bar app for clipboard history, desktop pins, notes, tasks, an encrypted vault, screen capture and translation. Your library stays on your Mac, with no account required. Online translation sends text to the selected provider. The interface is available in English and Simplified Chinese; it follows your system language by default, and you can change it in **Settings → General → Language**. The [illustrated guide](docs/guide.md) is currently in Simplified Chinese.

Copied something else and lost a link? Press **⌃⌥Space**, search for part of it, then hover over the time on the right and click the Copy button. Working from a screenshot? Press **⌥1**, select a region, then press **⌘T** to keep it above your editor.

## What you can do

| Task | How it works |
| --- | --- |
| [Store private information](docs/guide.md#保险箱) | Open **Library → Vault**. Use Touch ID or your Mac login password. Save passwords, server details, API credentials or SSH keys with optional templates and custom fields. Use **+** in the editor to add a standalone field or create a group from selected fields. Use **+** beside a group name to add fields inside it. Drag fields or whole groups to reorder them. Field hints disappear as soon as you start composing text with an input method. Vault copies skip history and Copy Queue and expire after 30 seconds unless replaced. For migration, export the encrypted **.zavevault** backup and its **.zavekey** key. Keep them separate. Library backups exclude the vault. |
| [Find clipboard history](docs/guide.md#剪贴板与文件) | The Quick Panel starts on Clipboard. Until you quit Zavebar, reopening it restores the last section, search, filters and open detail view. Switch to Notes, Tasks, Shelf or Favorites and filter by type. Select “All records” in the search field to search across sections. Deselect it to return to the previous section with the same query. Manually added files and screenshots saved directly to Favorites appear in Shelf. Pin multiple items to the top in either panel. Both lists group pinned items at the top. A star marks favorites outside the Favorites view. Click the Quick Panel’s Pinned header to expand more than three pins. Both panels count hidden pins in their totals. Use Library to batch pin, organize favorites and filter by source. Add files or create notes from the Library header or Quick Panel footer. |
| [Paste in sequence](docs/guide.md#连续复制与顺序粘贴) | Open **Copy Queue** from the menu bar, copy text or links, then select **Start Pasting**. With Input Monitoring enabled, press **⌘C** again to collect the same text twice. Each **⌘V** advances one item. Pause either stage, clear the queue while collecting, or collapse it to a bar while pasting. The pause icon switches to play to resume. Hover over truncated text to read it in full. Closing a nonempty queue asks for confirmation before clearing it. |
| [Find a screenshot by its text](docs/guide.md#图片文字搜索) | New images are indexed on device by default. Index older images on demand. Search for an error message and copy the matching line. |
| [Keep a reference nearby](docs/guide.md#桌面贴图) | Choose Pin to Desktop for clipboard records, screenshots, notes and tasks. Drag a window 80% offscreen to dock it. Stack tabs at the edge, hold **⌥7** to peek, or press **⌥3** to reopen the last closed window. Manage Desktop controls visibility, tiling, locking and click-through. |
| [Manage tasks](docs/guide.md#待办) | Press **⌥8** to capture a task. Type in place, hover over a task and click + or right-click to add subtasks up to four levels deep including the root. A purple line shows where to insert a sibling. A highlighted row accepts a subtask. Drop on the left indent or blank area below the list to move a task to the top level. Keep a task and its subtasks on the desktop. Right-click text or a note to create an independent task. Change the shortcut in Settings → General. |
| [Turn a snippet into a note](docs/guide.md#便签) | Format text, check off tasks and insert images, file copies or references. Dock notes at the screen edge. Dropping or pasting ordinary files adds compact inline references. Option-drag to copy files up to 20 MB. Folders always use references. |
| [Watch a live window](docs/guide.md#窗口画中画) | Right-click the menu bar icon and choose **Window Picture in Picture…** to follow a window in picture-in-picture. Freeze a frame to keep it. |
| [Annotate a screenshot](docs/guide.md#截图与标注) | Select a window, control or region, then add arrows, numbers, text or blur. Click the icon beside the selection dimensions to add a shadow or border. Copy, save or pin the result. To cancel, click **×** just to the left of Copy. |
| [Take a scrolling screenshot](docs/guide.md#滚动截图) | Select a region, press **L** and scroll up or down. Choose **Copy** or **Save As…** directly from the preview. |
| [Record a walkthrough](docs/guide.md#录屏与导出) | Press **G** after selecting a window or region to record it. Trim and export MP4, GIF or WebP. |
| [Compare translations](docs/guide.md#翻译) | Press Enter to translate or Shift+Enter for a new line. Use the × in the input box to clear it. Apple Translation runs on device. Online engines send text to their providers. |

## Install

The minimum supported version is **macOS 15.4**, but we haven’t tested Zavebar on a Mac running that version yet. If you encounter compatibility problems, please [open an issue](https://github.com/nzyyyy/Zavebar/issues/new/choose).

### Download for Apple silicon

Download the DMG from [GitHub Releases](https://github.com/nzyyyy/Zavebar/releases/latest), open it, drag Zavebar to Applications, then launch it from there.

> [!IMPORTANT]
> **Zavebar is ad hoc signed and has not been notarized by Apple.** macOS may block the first launch because it cannot verify the developer. Only if you trust the source and have verified the download’s integrity, go to **System Settings → Privacy & Security**, scroll down to Zavebar, click **Open Anyway**, then **Open**. If macOS says the app is damaged or will harm your Mac, stop the installation. See [Apple’s guidance](https://support.apple.com/en-us/102445).

### Build from source

Building from source requires a full installation of Xcode 26 or later. Development and testing target Apple silicon. Intel Macs are unverified.

```sh
git clone https://github.com/nzyyyy/Zavebar.git
cd Zavebar
ZAVEBAR_SIGNING_IDENTITY=- bash scripts/build.sh
open dist/Zavebar.app
```

This produces an ad hoc signed app for local use. To launch at login, quit Zavebar, move the app to Applications, reopen it there and turn on **Settings → General → Launch at Login**.

> [!IMPORTANT]
> Clipboard history can include passwords and verification codes. Settings → Privacy lets you skip marked items, toggle exclusions for individual apps and filter text locally with editable regular expressions. Text filtering is off by default. Enable it to manage four presets and add your own rules. Each rule or app has a switch on the left and actions on the right. These filters can miss secrets. The regular library has no app lock. Only [Vault](PRIVACY.md#vault) requires Touch ID or your Mac login password. Copy harmless text before enabling history. Read [what is stored and how to remove it](PRIVACY.md).

## Try it

1. Select **Enable History** on first launch or in **Settings → Permissions**, then allow clipboard access in macOS.
2. Copy `Friday design review`, then copy `Meeting notes`.
3. Press **⌃⌥Space**, type `Friday`, hover over the time on the matching row and click the Copy button. Switch to a text editor and press **⌘V**. You should get the first phrase.

If **⌃⌥Space** is unavailable, choose **Change Shortcut** during setup or try the suggested combination. You can also click the menu bar icon to open the quick panel.

Right-click the menu bar icon to open the full library (**Open Library**) or settings (**Settings…**).

## Shortcuts

| Default | Action |
| --- | --- |
| **⌃⌥Space** | Open the quick panel |
| **⌥1** | Start a screenshot or select a recording area |
| **⌥2** / **⌥3** | Pin the clipboard to the desktop / restore the last closed pin |
| **⌥4** / **⌥5** / **⌥6** | Open translation with typed, copied or selected text |
| Hold **⌥7** | Show all pins until released |

⌃ is Control, ⌥ is Option and ⌘ is Command. See the [full shortcut list](docs/guide.md#快捷键) for controls inside each panel.

## Third-party translation disclaimer

Keyless mode still uses the network. Youdao and DeepL default to this mode. Starting or refreshing a translation sends the input to the selected service. Do not submit secrets, personal information or confidential text. For on-device translation, leave only Apple Translation enabled under **Settings → Translation → Translation Engines**.

Zavebar is independent. An integration does not imply provider authorization or endorsement. Each service has its own terms and privacy practices. Access may change, be limited or stop. Verify important translations.

## Contribute

See [building and testing](CONTRIBUTING.md), [changes](CHANGELOG.md) and [third-party notices](THIRD_PARTY_NOTICES.md). [Report a bug or suggest a feature](https://github.com/nzyyyy/Zavebar/issues). For sensitive reports, follow the [security policy](SECURITY.md).

## License

[MIT](LICENSE). The bundled libwebp code retains its [upstream license](Sources/CWebP/COPYING).
