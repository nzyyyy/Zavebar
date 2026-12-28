# Changelog

## [0.1.3](https://github.com/nzyyyy/Zavebar/releases/tag/v0.1.3)

- Build 5 fixes overlapping Vault placeholders during Pinyin input and aligns password fields. The All records checkbox now follows the panel theme, and screenshot dimensions and annotation controls stay legible in light and dark appearances.
- Store credentials in an encrypted Vault unlocked with Touch ID or your Mac login password. Group and reorder fields. Vault copies skip history and Copy Queue. Export the vault and its backup key separately before moving to another Mac.
- Browse Clipboard, Notes, Shelf and Favorites in both panels. Search across sections with All records and pin items to the top in both views.
- Format notes, check off tasks and attach files as copies or references. Back up file originals separately when using references.
- Press L after selecting a region to capture a scrolling screenshot in either direction. Preview, copy or save the result as PNG.
- Find Exit Capture beside Copy on the screenshot toolbar. Updated action icons and keyboard focus behavior in panels and popovers.

## [0.1.2](https://github.com/nzyyyy/Zavebar/releases/tag/v0.1.2)

- Collect text and links in Copy Queue or add selected items from Library. With Input Monitoring enabled, each ⌘V advances the queue. Pause, go back or skip from the panel or floating bar.
- Filter clipboard history by source app, clipboard markers or text patterns. These filters are off by default.
- Identify and resolve global shortcut conflicts during setup and in Settings.

## [0.1.1](https://github.com/nzyyyy/Zavebar/releases/tag/v0.1.1)

- Press Enter in the translation input to translate or Shift+Enter to start a new line. Click × to clear the input.
- Removed the redundant dictionary button. Youdao still looks up words automatically.
- Drag the screenshot toolbar from any empty area.
- Fixed Swift 6.3 build issues in the quick panel and library restore code.

## [0.1.0](https://github.com/nzyyyy/Zavebar/releases/tag/v0.1.0)

First public release. The Apple silicon DMG contains an ad hoc signed app without Apple notarization. See the [installation instructions](README.md#install).

### Included

- Searchable clipboard history, favorites, file references, local image OCR and a library with batch actions.
- Desktop notes, pinned text, images and files, edge docking, stacks and window picture-in-picture.
- Screenshots, annotations and window, region or display recording with trimming and MP4, GIF and WebP export.
- Apple Translation, Youdao, DeepL and configurable model providers.
- English and Chinese project pages, an illustrated Chinese guide and contributor documentation.

### Before installing

Requires macOS 15.4 or later. Zavebar uses its own library and preferences. It does not automatically import another app's data or credentials. Review [privacy and retention](PRIVACY.md) before enabling clipboard history.
