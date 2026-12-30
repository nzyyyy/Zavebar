<p align="center">
  <img src="Resources/IconDesign/Zavebar-AppIcon.png" width="96" alt="Zavebar 应用图标">
</p>

<h1 align="center">Zavebar</h1>

<p align="center"><strong>找回复制过的内容，把需要的资料留在眼前。</strong></p>
<p align="center">macOS 15.4+ · Swift 6 · AppKit &amp; SwiftUI · MIT</p>

<p align="center">
  <a href="README.md">English</a> ·
  <a href="#安装">安装</a> ·
  <a href="docs/guide.md">图文使用手册</a> ·
  <a href="docs/guide.md#快捷键">快捷键</a> ·
  <a href="docs/guide.md#常见问题">常见问题</a> ·
  <a href="https://github.com/nzyyyy/Zavebar/issues">反馈问题</a>
</p>

![Zavebar 内容库左侧可进入保险箱，中间显示置顶的剪贴板记录，右侧预览选中的图片](docs/images/library.png)

Zavebar 是一款原生 macOS 菜单栏工具，集剪贴板历史、桌面贴图、便签、待办、加密保险箱、截图录屏和翻译于一体。内容库保存在本机，无需注册；在线翻译会将原文发送给所选服务。

刚复制的链接被下一次复制覆盖了？按 **⌃⌥空格** 搜索，将鼠标移到记录右侧的时间上，点击出现的复制按钮就能重新复制。要对着截图改代码，按 **⌥1** 框选画面，再按 **⌘T** 把它贴到桌面。需要看实时变化时，可以把整个窗口放进画中画。

## 用 Zavebar 做什么

| 场景 | 操作 |
| --- | --- |
| [保存私密信息](docs/guide.md#保险箱) | 打开「内容库 → 保险箱」，使用触控 ID 或 Mac 登录密码验证身份。使用模板或自定义字段保存密码、服务器信息、API 凭据和 SSH 密钥。点编辑区右上角「＋」添加独立字段或勾选多个字段新建分组。点组名旁的「＋」向组内添加字段，支持折叠、跨组拖动和整组排序。拼音选词时，输入框会隐藏占位提示。复制的字段跳过历史和连续复制队列，30 秒后清除未被替换的内容。换机前请分别导出 `.zavevault` 加密备份和 `.zavekey` 备份密钥并分开保管，普通内容库备份不含保险箱。 |
| [找回剪贴板历史](docs/guide.md#剪贴板与文件) | 快捷面板首次打开时显示剪贴板。退出应用前，再次打开会保留上次的分类、搜索、筛选和详情页。可切换便签、待办、收纳或收藏，按类型筛选。勾选搜索框中的「全库」可跨分类搜索，取消勾选后保留关键词并返回原分类。手动添加的文件和直接收藏的截图进入收纳。内容库支持跨分类整理和批量操作。快捷面板底部和内容库列表顶部均可添加文件、新建便签。两处列表都将置顶项分组显示在顶部，底栏统计当前范围的总数和置顶数。收藏项在「收藏」以外的列表中显示星标。快捷面板超过 3 条置顶时，点置顶标题行展开或收起。 |
| [连续复制与顺序粘贴](docs/guide.md#连续复制与顺序粘贴) | 从菜单栏打开「连续复制」，复制多段文本或链接，点「开始粘贴」。允许输入监控后，收集时可再次按 **⌘C** 加入相同文本，粘贴时每按一次 **⌘V** 推进一项。收集和粘贴均可暂停。收集时可清空队列，粘贴时可收起为悬浮条，点暂停图标后可在原位点播放图标恢复。悬停查看被截断的全文。关闭非空队列时，会先询问是否清空。 |
| [用报错信息找截图](docs/guide.md#图片文字搜索) | 新增图片默认在本机识别文字。输入图片里的一行字，定位并复制匹配内容。 |
| [管理待办](docs/guide.md#待办) | 按 **⌥8** 快速记录待办。在列表里直接输入，悬停点加号或右键添加子待办，含根待办最多四层。拖动时紫色横线表示同级排序，整行高亮表示添加为子待办。拖到左侧缩进区或列表底部空白处可移至顶层。可将整棵待办树贴到桌面。右键文字或便签可创建独立待办。在「设置 → 通用」更改快捷键。 |
| [编辑便签](docs/guide.md#便签) | 编辑富文本、勾选待办、插入图片、文件副本或引用，写完收进屏幕边缘。拖入或粘贴普通文件默认显示为行内引用标签，按住 Option 拖入可保存不超过 20 MB 的副本。文件夹始终引用。 |
| [对照多份资料](docs/guide.md#桌面贴图) | 剪贴板记录、截图、便签和待办都能「贴到桌面」。拖出屏幕 80% 后松手收纳，可跨类型堆叠。按住 **⌥7** 临时查看，按 **⌥3** 恢复最近关闭的窗口。在「桌面管理」中统一显隐、平铺、解锁和解除穿透。 |
| [盯住另一个窗口](docs/guide.md#窗口画中画) | 用小窗实时查看演示、构建进度或远程桌面，随时冻结为静态贴图。 |
| [截取并标注画面](docs/guide.md#截图与标注) | 选择窗口、控件或任意区域，画箭头、加序号、打码或提取文字。点击选区尺寸旁的图标可设置阴影和边框。点击「复制」左侧的 **×** 可退出截图。 |
| [截取滚动长图](docs/guide.md#滚动截图) | 框选后按 **L**，向上或向下滚动，在预览面板直接点「复制」或「保存到本地」。 |
| [录一段操作演示](docs/guide.md#录屏与导出) | 录制窗口、区域或整屏，裁掉首尾，导出 MP4、GIF 或 WebP。 |
| [对照不同译文](docs/guide.md#翻译) | 从选区或剪贴板带入原文，选择 Apple 翻译、在线服务或自定义模型。按 Enter 翻译，Shift+Enter 换行，点输入框内的 × 清空原文。 |

## 安装

Zavebar 最低支持 **macOS 15.4**，但尚未在该版本上进行实机验证。如果遇到兼容性问题，欢迎[提交 Issue](https://github.com/nzyyyy/Zavebar/issues/new/choose)。

### 下载安装（Apple 芯片）

从 [GitHub Releases](https://github.com/nzyyyy/Zavebar/releases/latest) 下载并打开 DMG，将 Zavebar 拖入「应用程序」，再从那里打开。

> [!IMPORTANT]
> **Zavebar 使用临时签名，未经 Apple 公证。** 首次打开时，macOS 可能因无法验证开发者而拦截应用。仅在确认下载来源可信、文件未被篡改后，前往「系统设置 → 隐私与安全性」，向下滚动找到 Zavebar，点按「仍要打开」，再点按「打开」。如果系统提示应用已损坏或会损害电脑，请停止安装。详见 [Apple 官方说明](https://support.apple.com/zh-cn/102445)。

### 从源码构建

从源码构建需要完整的 **Xcode 26 或更高版本**。项目在 Apple 芯片 Mac 上开发，Intel Mac 尚未验证。

在终端运行以下命令即可使用临时签名在本机启动，无需 Apple 开发证书。

```sh
git clone https://github.com/nzyyyy/Zavebar.git
cd Zavebar
ZAVEBAR_SIGNING_IDENTITY=- bash scripts/build.sh
open dist/Zavebar.app
```

应用支持简体中文和英文，默认跟随系统语言，可在「设置 → 通用 → 界面语言」切换。图文手册目前仅提供简体中文。启动后在屏幕顶部菜单栏找到 Zavebar。**单击**打开快捷面板，**右键**打开内容库、设置或窗口画中画。需要登录时启动，请先把 `dist/Zavebar.app` 移到「应用程序」，从那里打开，再到「设置 → 通用」开启「登录时启动」。

## 第一次使用

1. 在首次启动面板或「设置 → 权限管理」中，确认剪贴板没有敏感内容后点击「开启记录」并允许访问。
2. 依次复制 `周五设计评审` 和 `会议纪要`。按 **⌃⌥空格**，搜索「评审」。
3. 将鼠标移到结果右侧的时间上，点击出现的复制按钮，回到任意编辑器按 **⌘V**。看到「周五设计评审」就说明历史记录已生效。

如果 **⌃⌥空格** 不可用，可在首次引导中点「更换快捷键」或尝试建议组合。也可以直接点击菜单栏图标打开快捷面板。

> [!IMPORTANT]
> Zavebar 无需账号，资料库保存在本机。「设置 → 隐私」可分别忽略标记为敏感、临时或自动生成的内容，也可单独启用或停用每个应用的排除规则。「文本过滤」提供四条本地正则规则，支持添加、修改、停用和删除。规则和应用均可在行首单独启停。各项总开关默认关闭，开启后仍可能记录密码和验证码。普通内容库没有密码锁，只有[保险箱](PRIVACY.md#保险箱)需要触控 ID 或 Mac 登录密码解锁。手动删除未置顶且未收藏的普通历史后无法恢复。使用在线翻译会把原文发送给所选服务。请先了解[数据保留与删除](docs/guide.md#数据保留与删除)和[系统权限](docs/guide.md#系统权限)。

## 第三方翻译服务免责声明

**免密钥模式仍会联网。** 有道和 DeepL 默认使用免密钥模式。发起翻译或更新译文时，待译文字会发送给相应服务。请勿提交密码、个人信息或机密内容。

Zavebar 是独立开源项目。提供服务入口不代表获得服务商的授权或背书。第三方服务受各自的使用条款和隐私政策约束，可能限流、变更或停止服务。Zavebar 无法保证服务持续可用或译文准确。

如需仅在设备上翻译，请在「设置 → 翻译 → 翻译引擎管理」中只启用 Apple 翻译。详见[翻译模式与隐私](docs/guide.md#翻译模式与隐私)。

## 开发与反馈

用 Xcode 打开 [Package.swift](Package.swift)。[应用入口](Sources/Zavebar/main.swift)负责启动，[ZavebarKit](Sources/ZavebarKit/) 包含原生界面和应用逻辑。[构建脚本](scripts/build.sh) 负责组装和签名。

<details>
<summary>运行测试与构建签名</summary>

在仓库根目录运行 [Swift Testing 测试](Tests/ZavebarKitTests/)。

```sh
CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache" \
SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache" \
swift test --disable-sandbox --no-parallel --cache-path .build/cache
```

测试使用临时资料库和独立命名的剪贴板。系统授权、焦点返回、外观、文件预览和登录启动仍需在真实桌面会话中验证。

有 Apple Development 证书时可直接执行 `bash scripts/build.sh`。多个证书可用 `ZAVEBAR_SIGNING_IDENTITY` 指定完整名称或指纹。保持签名身份一致有助于沿用系统授权。

构建脚本会覆盖 `dist/Zavebar.app` 和 `dist/Zavebar.app.dSYM`。请按版本另存配套的 dSYM，用于解析崩溃日志。

</details>

遇到问题或有功能建议，欢迎[提交 Issue](https://github.com/nzyyyy/Zavebar/issues)。报告问题时请附上 macOS 版本、芯片型号、Zavebar 版本或提交号、复现步骤和实际结果。请先遮住截图里的剪贴板内容、个人路径和密钥。

可能涉及资料泄露或安全漏洞时，请先阅读[安全报告流程](SECURITY.md)，不要在公开 Issue 中附上敏感信息。

[参与贡献](CONTRIBUTING.md) · [隐私说明](PRIVACY.md) · [更新记录](CHANGELOG.md) · [第三方声明](THIRD_PARTY_NOTICES.md)

## 许可证

Zavebar 采用 [MIT 许可证](LICENSE)。随项目分发的 libwebp 遵循其[原始许可证](Sources/CWebP/COPYING)。
