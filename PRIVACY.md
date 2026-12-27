# Zavebar privacy guide

[English home](README.md) · [简体中文](#隐私说明) · [Security reports](SECURITY.md)

Zavebar stores its library on your Mac. It has no sign-in, cloud library sync or built-in usage analytics. Online translation can send text outside your Mac.

## What stays on your Mac

| Feature | Data and controls |
| --- | --- |
| Clipboard history | When macOS allows access, Zavebar monitors changes while running. Enabling or retrying access can also capture the current item. Saved items can include plain text, images and file references. Settings → Privacy offers independent switches, all off by default. Three skip items marked as concealed, temporary or auto-generated. App exclusions use bundle IDs, source tags and foreground app activity. Background copies and rapid app switches can be misidentified. Each exclusion can be disabled separately. Turning exclusions off retains the list and individual settings. Text filtering runs editable regular expressions locally. It skips the entire entry on a match or filtering error. Presets cover verification messages, private keys, common API key formats and standalone 4–8 digit numbers (initially disabled). Turning filtering off retains the rules, including custom patterns, in local preferences. These rules can miss secrets or skip ordinary text. They do not erase existing records. Right-click the menu bar icon to pause recording. Resuming skips the current clipboard. Explicit actions such as clipboard translation can still read it. |
| Backups | Settings → General exports local history, OCR, notes, attachments, desktop note layout and file references. External file originals, independent pins, recordings, translation credentials and the vault are excluded. A blank password produces an unencrypted ZIP. Restore keeps one local, unencrypted pre-restore copy. |
| Files, notes and pins | Shelf stores manually added file references, dropped image data and screenshots or recognized text saved directly to Favorites. File entries store paths and bookmarks. Deleting a reference leaves the original file in place. The library may also contain note attachments, pinned content, window positions and temporary copies used for previews and dragging. |
| Image search | Automatic OCR is on by default for new images. Recognition runs locally. Text and match positions can remain searchable after disabling automatic recognition. To remove the index, use **Settings → Clipboard History → Manage Image Text Recognition → Clear Results…**. Original images are kept. |
| Capture and audio | Screen recording permission enables screenshots, picture-in-picture and recording. A recording can include system sound or microphone audio when selected. **Window Only limits the captured video, not audio:** with System Audio on, audio from other windows of the same app may also be recorded. Turn System Audio off if you don’t need app audio. Microphone audio is controlled separately. Fixed regions can include other windows. Recordings may remain locally for recovery. Check the full recording with sound before sharing or exporting. |
| Selected text | Accessibility supports smart selection and reading highlighted text. If an app does not expose the selection, Zavebar may invoke Copy, pause its own history capture and try to restore the clipboard. Other clipboard tools can observe this temporary change. |

## Vault

Zavebar stores vault entries in the encrypted file `Vault.zavevault`. macOS verifies your identity with Touch ID or your Mac login password. Zavebar retrieves the key from the login keychain and never receives your login password. The vault locks when you leave its section, close or minimize the library, lock your Mac or stay idle for five minutes.

- **Copying a field** skips Zavebar history and Copy Queue. After 30 seconds or on normal quit, Zavebar clears the clipboard only if it still holds that copy. Other apps may already have read it. Pause history before copying a secret from another app.
- **Deleting an entry** bypasses Recently Deleted. Existing backups retain their copies.
- **Moving to another Mac** requires a separate vault backup. Export the encrypted `.zavevault` file and its `.zavekey` backup key. Store them separately. Anyone with both can read the backup. Regular library backups exclude the vault.

## Retention and removal

Open **Settings → General → Library Location** to locate `~/Library/Application Support/Zavebar/`. The regular library has no password lock. Ordinary clipboard history defaults to 30 days, 1,000 items and 1,000 MB. Reaching a limit can remove older entries earlier. Change limits under **Settings → Clipboard History**.

Deleting an unpinned, unfavorited clipboard entry is permanent. Pins in the history list, favorites, notes and Shelf items normally stay until deleted, then remain in **Recently Deleted** for seven days unless permanently removed sooner. Removing a favorite can make an unpinned clipboard entry eligible for immediate cleanup. Shelf items and notes remain until deleted. Exports, separate pins, backups, the current system clipboard and copies in other apps can outlive a library entry.

## When data leaves your Mac

Opening a translation panel with typed, copied or selected text lets you review the input first. Starting a translation, refreshing a result or expanding a stale result can transmit the text and language settings. Updating several engines can send the same text to several providers.

- Apple Translation processes text on device. macOS may need to download language resources.
- Youdao and DeepL use network services even in keyless mode. Youdao can request dictionary and translation results. DeepL keyless requests include a locally generated persistent instance identifier and a session identifier. The client may contact Apple's iTunes lookup service for version information. That lookup does not include the input text.
- Official APIs and custom models send requests to the configured provider, including authentication and, for a model, its prompt and model ID. Service credentials are stored in macOS Keychain. Other settings, such as model endpoints, are stored in preferences. Keep secrets out of endpoint URLs and model names.

For local translation, enable only Apple Translation in **Settings → Translation → Translation Engines**. Check the destination before submitting text. Providers have their own terms and retention practices. Deleting a local entry cannot retract data already sent. See [DeepL's privacy policy](https://www.deepl.com/en/privacy) and the [translation disclaimer](README.md#third-party-translation-disclaimer).

## 隐私说明

资料库保存在 `~/Library/Application Support/Zavebar/`，无需注册，没有资料库云同步或内置使用统计。普通内容库没有密码锁。[保险箱](#保险箱)单独加密。

- 系统允许访问后，应用运行时会监测剪贴板变化。开启或重试授权时也可能保存当前内容。「设置 → 隐私」可按来源标记、应用或本地文本规则过滤，默认均关闭。文本过滤使用本地正则表达式，命中或匹配出错时跳过整条记录。关闭后自定义规则仍保存在本机偏好设置中。可单独停用某个应用的排除规则，关闭总开关后保留名单和各项状态。应用来源和文本判断都可能误判或漏判，不会删除已有历史。复制敏感信息前可右键菜单栏图标暂停记录，恢复时会跳过当前剪贴板。主动使用剪贴板翻译等操作仍会读取内容。
- 「设置 → 通用」可备份历史记录、OCR、便签、附件、桌面便签布局和文件引用。外部文件原件、独立贴图、录屏、翻译服务密钥和保险箱不在备份内。留空密码会生成未加密的 ZIP。恢复时会在本机保留一份未加密的恢复前副本。
- 文件记录保存路径和书签，删除引用不会删除原件。新增图片默认在本机自动识别文字，关闭自动识别会保留已有结果。请通过「管理图片文字识别」清除索引。
- 普通历史默认保留 30 天，最多 1,000 条、1,000 MB，达到任一上限时可能提前清理。手动删除未置顶且未收藏的普通历史不可恢复。收纳保存手动添加的文件引用、拖入的图片数据和直接收藏的截图或识别文字。取消收藏后，收纳内容和便签仍保留。置顶、收藏、便签和收纳内容删除后通常可在 7 天内恢复。导出文件、独立贴图、系统剪贴板和备份需分别处理。
- 截图、画中画和录屏需要屏幕录制权限。录屏可按选择包含系统声音和麦克风声音。**「仅此窗口」只限制画面，不限制声音**：开启系统声音时，同一应用其他窗口的声音也可能被录入，不需要应用声音时请关闭系统声音。麦克风另行控制。原片可能留在本机用于恢复，分享前请带声音回放检查。划词时若无法直接读取选区，应用可能临时执行复制并尝试恢复剪贴板，其他剪贴板工具可能看到该内容。
- 填入原文后可先检查。发起翻译、刷新或展开已过期的成功结果时，原文可能发送给所选服务。批量更新会涉及多个服务。有道可能同时查词和翻译。DeepL 免密钥请求包含本地生成的持久实例标识和会话标识，也可能向 Apple 查询版本，版本查询不含原文。
- 自定义模型还会收到提示词和模型 ID。服务凭据保存在 macOS 钥匙串，地址等配置保存在偏好设置中。请勿在地址或模型名中填写密钥。仅需设备端翻译时，在「设置 → 翻译 → 翻译引擎管理」中只启用 Apple 翻译。清理本地记录无法撤回已发送的数据。

### 保险箱

保险箱条目加密保存在本机的 `Vault.zavevault` 中。macOS 通过触控 ID 或 Mac 登录密码验证身份，Zavebar 从登录钥匙串读取密钥，不接收登录密码。离开保险箱、关闭或最小化内容库、锁屏或闲置 5 分钟后，保险箱会自动锁定。

- **复制字段**时，Zavebar 会跳过历史和连续复制队列。30 秒后或正常退出时，仅清除剪贴板上尚未被替换的本次复制。其他应用可能已经读取了内容。从其他应用复制密码前，请先暂停记录。
- **删除条目**会跳过「最近删除」，已有备份仍保留副本。
- **换机前**请[单独备份保险箱](docs/guide.md#单独备份保险箱)，分别导出 `.zavevault` 加密备份和 `.zavekey` 备份密钥。持有两者即可读取备份，请分开保管。普通内容库备份不包含保险箱。

[数据保留与删除](docs/guide.md#数据保留与删除) · [系统权限](docs/guide.md#系统权限) · [翻译免责声明](README.zh-CN.md#第三方翻译服务免责声明)
