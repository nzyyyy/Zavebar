import SwiftUI

struct NativeSettingsView: View {
    let model: NativeSettingsController
    @State private var editingRule: ClipboardTextRule?
    @State private var confirmingBackfill = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var navigationStep = 0
    private var controller: AppController { model.controller }
    private var theme: WorkspaceTheme { controller.settings.workspaceTheme }
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var style: WorkspacePanelStyle {
        WorkspacePanelStyle(theme: theme, scheme: scheme, reduceTransparency: reduceTransparency)
    }

    private var dangerColor: Color { theme.dangerColor }
    private var groupRadius: CGFloat { 12 }
    private var groupBorderWidth: CGFloat { 1 }
    private var groupBorderColor: Color { style.line }

    private let settingsTabs: [(page: SettingsPage, symbol: String)] = [
        (.general, "gearshape"), (.history, "clipboard"), (.capture, "viewfinder"),
        (.translate, "character.bubble"), (.appearance, "sun.max"), (.privacy, "lock"), (.permissions, "shield"),
    ]

    private let annotationPages: [SettingsPage] = [.annotationGeneral, .tools, .style, .behavior, .palette, .shortcuts]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if model.page != .permissionSetup { sidebar.frame(width: 184) }
                rightPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .keyframeAnimator(initialValue: CGFloat.zero, trigger: navigationStep) { content, offset in
                        content.offset(x: offset)
                    } keyframes: { _ in
                        MoveKeyframe(navigationStep > 0 ? CGFloat(16) : CGFloat(-16))
                        CubicKeyframe(0, duration: 0.16)
                    }
                    .onChange(of: model.path(for: model.page).count) { old, new in
                        if !reduceMotion { navigationStep = new > old ? new : -new }
                    }
                    .clipped()
                    .background(theme.canvas, in: RoundedRectangle(cornerRadius: 15))
                    .padding([.vertical, .trailing], 7)
                    .padding(.leading, model.page == .permissionSetup ? 7 : 0)
                    .padding(.top, model.page == .permissionSetup ? 29 : 0)
            }
            if let notice = controller.store.notice(for: .settings), notice.level != .success {
                WorkspaceFeedback(controller: controller, notice: notice).padding(6)
            }
        }
        .overlay(alignment: .bottom) {
            if let notice = controller.store.toast(for: .settings) {
                WorkspaceFeedback(controller: controller, notice: notice).padding(.bottom, 12)
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(style.ink)
        .foldShell(theme, glass: controller.settings.liquidGlassEnabled && !reduceTransparency)
        .workspaceTheme(theme)
    }

    // MARK: - Chrome

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            FoldBrand().padding(.leading, 6).padding(.bottom, 18)
                .gesture(WindowDragGesture())
            ForEach(Array(settingsTabs.enumerated()), id: \.offset) { _, tab in
                let selected = model.path(for: model.page).first == tab.page
                Button {
                    try? model.setSettingsTab(tab.page)
                } label: {
                    HStack(spacing: 7) {
                        FoldIcon(tab.symbol).foregroundStyle(selected ? theme.highlight : style.ink)
                        Text(model.title(for: tab.page)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(selected ? theme.onBrand : style.ink)
                    .padding(.horizontal, 12)
                    .frame(height: 41)
                    .background(selected ? theme.brand : .clear, in: FoldShape())
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
            Button { model.returnToLibrary() } label: {
                HStack { FoldIcon("chevron.left"); Text(uiText("返回内容库", "Back to Library")) }
            }.buttonStyle(WorkspaceControlStyle())
        }
        .padding(.horizontal, 13).padding(.top, FoldBrand.topInset).padding(.bottom, 10)
    }


    @ViewBuilder private var rightPane: some View {
        if model.page.parent != nil {
            VStack(spacing: 0) {
                breadcrumb
                if let editor = model.editor {
                    pageError.padding(.horizontal, 21)
                    editorView(editor)
                } else {
                    pageScroll
                }
            }
        } else {
            pageScroll
        }
    }

    private var breadcrumb: some View {
        let path = model.path(for: model.page)
        return HStack(spacing: 8) {
            Button {
                _ = model.goBack()
            } label: {
                FoldIcon("chevron.left")
            }
            .buttonStyle(SettingsButtonStyle(iconOnly: true))
            .accessibilityLabel(uiText("返回上一级", "Back")).help(uiText("返回上一级", "Back"))
            ForEach(Array(path.enumerated()), id: \.offset) { index, item in
                if index > 0 { Text("/").foregroundStyle(style.muted) }
                if index == path.count - 1 {
                    Text(model.title(for: item)).fontWeight(.bold).lineLimit(1)
                } else {
                    Button(model.title(for: item)) {
                        try? model.setSettingsTab(item)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(style.accent)
                    .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 13))
        .padding(.leading, 14)
        .padding(.trailing, 21)
        .padding(.top, 8)
    }

    @ViewBuilder private var pageError: some View {
        if let error = model.errorMessage {
            Text(error)
                .font(.system(size: 12))
                .foregroundStyle(dangerColor)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 10)
                .accessibilityLabel(error)
        }
    }

    private var pageScroll: some View {
        PanelScrollView(margin: 21) {
            VStack(alignment: .leading, spacing: 0) {
                if model.page.parent == nil {
                    HStack {
                        Text(model.title(for: model.page)).font(pageTitleFont)
                        if model.page == .permissions {
                            Spacer()
                            Button(uiText("打开权限引导", "Open Permission Guide")) { model.navigate(.permissionSetup) }
                                .buttonStyle(SettingsButtonStyle())
                        }
                    }
                    .padding(.bottom, 10)
                }
                pageError
                pageContent
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, model.page.parent == nil ? 19 : 10)
            .padding(.bottom, 19)
        }
    }

    private var pageTitleFont: Font { theme.titleFont(26) }

    // MARK: - Pages

    @ViewBuilder private var pageContent: some View {
        switch model.page {
        case .permissionSetup, .permissions: permissionContent
        case .general: generalContent
        case .history: historyContent
        case .privacy: privacyContent
        case .imageOCR: imageOCRContent
        case .capture: captureContent
        case .translate: translateContent
        case .appearance: appearanceContent
        case .annotation: annotationDirectory
        case .annotationGeneral, .behavior, .tools, .palette, .shortcuts, .style: annotationContent
        case .engines: enginesContent
        case .engineDetail: engineDetailContent
        case .addModel, .editModel, .credentials: EmptyView()
        }
    }

    private var permissionContent: some View {
        let access = model.permissions
        return VStack(alignment: .leading, spacing: 0) {
            if model.page == .permissionSetup {
                Text(uiText("按需开启，稍后也可以在设置中管理权限。", "Enable what you need. You can change permissions later in Settings."))
                    .foregroundStyle(style.muted).padding(.bottom, 16)
            }
            settingGroup {
                permissionRow(uiText("剪贴板访问", "Clipboard Access"), uiText("开启记录会保存当前和之后复制的内容，包括密码或验证码。", "History saves current and future clipboard contents, including passwords or verification codes."), "clipboard",
                              access.clipboard, initial: uiText("开启记录", "Enable History"), action: access.requestClipboard)
                permissionRow(uiText("屏幕与系统音频录制", "Screen & System Audio Recording"), access.screen == .restart ? uiText("若已在系统中选择「稍后」，可在此重新打开 Zavebar。", "If you chose Later, reopen Zavebar here.") : uiText("截图、录屏和窗口画中画。", "For screenshots, recordings and window picture in picture."), "viewfinder",
                              access.screen, action: access.requestScreen)
                permissionRow(uiText("辅助功能", "Accessibility"), uiText("识别界面控件，读取选中文字用于划词翻译。", "Detect interface elements and read selected text for translation."), "shield",
                              access.accessibility, action: access.requestAccessibility)
                permissionRow(uiText("麦克风", "Microphone"), uiText("录屏时录制你的声音。", "Record your voice during screen recordings."), "mic", access.microphone,
                              last: true, action: access.requestMicrophone)
            }
            if let message = access.message {
                Text(message).foregroundStyle(style.muted).padding(.bottom, 10)
            }
            if model.page == .permissionSetup {
                if controller.hotKey.registeredShortcut(for: .quickPanel) == nil {
                    HStack {
                        Text(HotKeyAction.quickPanel.title).fontWeight(.semibold)
                        Spacer()
                        shortcutControl(.quickPanel)
                    }
                    .padding(.bottom, 10)
                }
                HStack(spacing: 10) {
                    if let shortcut = controller.hotKey.registeredShortcut(for: .quickPanel) {
                        Text(uiText("快捷面板  \(shortcut.label)", "Quick Panel  \(shortcut.label)")).foregroundStyle(style.muted)
                    } else {
                        Text(uiText("点击菜单栏图标打开快捷面板", "Click the menu bar icon to open Quick Panel")).foregroundStyle(style.muted)
                    }
                    Spacer()
                    Button(uiText("稍后设置", "Set Up Later")) { model.finishSetup(openPanel: false) }
                        .buttonStyle(SettingsButtonStyle())
                    Button(uiText("开始使用", "Get Started")) { model.finishSetup(openPanel: true) }
                        .buttonStyle(SettingsButtonStyle(prominent: true))
                }
            }
        }
    }

    private func permissionRow(_ title: String, _ hint: String, _ symbol: String,
                               _ status: PermissionCenter.Status, initial: String = uiText("去授权", "Allow"),
                               last: Bool = false, action: @escaping () -> Void) -> some View {
        formRow(title, hint: hint, symbol: symbol, last: last) {
            HStack(spacing: 6) {
                if status == .granted {
                    FoldIcon("checkmark.circle", size: 16).foregroundStyle(style.accent)
                }
                Text(status.title).foregroundStyle(status == .granted ? style.ink : style.muted)
                    .fixedSize()
                    .accessibilityLabel("\(title)\(uiText("，", ", "))\(status.title)")
                if status != .granted && status != .checking && status != .restricted {
                    let label = switch status {
                    case .restart: uiText("重新打开", "Reopen")
                    case .unknown: uiText("重新检查", "Check Again")
                    case .denied, .ask: uiText("前往设置", "Open Settings")
                    default: initial
                    }
                    Button(label, action: action)
                        .buttonStyle(SettingsButtonStyle())
                        .accessibilityLabel("\(title)\(uiText("，", ", "))\(label)")
                }
            }.padding(.vertical, 7)
        }
    }

    private var generalContent: some View {
        settingGroup {
            formRow(uiText("登录时启动", "Launch at Login"), last: false) {
                toggleControl(title: uiText("登录时启动", "Launch at Login"), value: controller.loginItems.enabled) { model.setLogin($0) }
            }
            if controller.loginItems.needsApproval {
                formRow(uiText("系统授权", "System permission"), last: false) {
                    Button(uiText("在系统设置中允许启动…", "Allow in System Settings…")) { model.openLoginSettings() }
                        .buttonStyle(SettingsButtonStyle())
                }
            }
            if let error = controller.loginItems.error {
                formRow(uiText("登录时启动", "Launch at Login"), last: false) {
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundStyle(dangerColor)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            formRow(uiText("界面语言", "Language"), last: false) {
                ThemedMenu(options: AppLanguage.allCases.map { ($0.rawValue, $0.title) },
                           selected: controller.settings.interfaceLanguage.rawValue, label: uiText("界面语言", "Language")) { value in
                    if let language = AppLanguage(rawValue: value) { controller.setInterfaceLanguage(language) }
                }
            }
            formRow(uiText("Dock 图标", "Dock Icon"), last: false) {
                ThemedMenu(options: DockMode.allCases.map { ($0.rawValue, $0.title) },
                           selected: controller.settings.dockMode.rawValue, label: uiText("Dock 图标", "Dock Icon")) { value in
                    if let mode = DockMode(rawValue: value) { controller.setDockMode(mode) }
                }
            }
            .help(uiText("自动模式下，打开内容库、设置、独立便签编辑器或最小化画中画时显示。", "Auto shows the icon when the library, settings or a separate note editor is open, or picture in picture is minimized."))
            formRow(uiText("快捷面板", "Quick Panel"), last: false) { shortcutControl(.quickPanel) }
            formRow(HotKeyAction.newTodo.title, last: false) { shortcutControl(.newTodo) }
            formRow(uiText("打开便签时固定快捷面板", "Keep Quick Panel open with notes"), last: false) {
                toggleControl(title: uiText("打开便签时固定快捷面板", "Keep Quick Panel open with notes"), value: controller.settings.autoPinNotes) { model.setAutoPinNotes($0) }
            }
            formRow(uiText("内容库位置", "Library Location"), last: false) {
                Button(uiText("在 Finder 中显示", "Show in Finder")) { model.revealLibrary() }
                    .help(controller.store.directory.path)
                    .buttonStyle(SettingsButtonStyle())
            }
            let canUndo = LibraryRestore(root: controller.store.directory).canUndo
            formRow(uiText("备份与恢复", "Backup & Restore"), last: !canUndo) {
                if let activity = model.backupActivity {
                    ProgressView().controlSize(.small)
                    Text(activity).font(.system(size: 12))
                } else {
                    Button(uiText("备份内容库…", "Back Up…")) { Task { await model.backupLibrary() } }
                        .buttonStyle(SettingsButtonStyle())
                    Button(uiText("恢复备份…", "Restore…")) { Task { await model.restoreLibrary() } }
                        .buttonStyle(SettingsButtonStyle())
                }
            }
            if canUndo {
                formRow(uiText("上次恢复前的内容库", "Previous Library")) {
                    Button(uiText("换回原内容库…", "Revert…")) { Task { await model.restoreLibrary(previous: true) } }
                        .buttonStyle(SettingsButtonStyle()).disabled(model.backupActivity != nil)
                }
            }
        }
    }

    @ViewBuilder private var privacyContent: some View {
        let settings = controller.settings
        settingGroup {
            markerRow(.concealed, uiText("忽略敏感内容", "Ignore sensitive items"),
                      uiText("跳过密码管理器等应用标记为机密的内容", "Skip items marked as confidential by password managers and other apps."))
            markerRow(.transient, uiText("忽略临时内容", "Ignore temporary items"),
                      uiText("跳过快捷短语、划词翻译等工具临时使用的剪贴板内容", "Skip temporary clipboard items used by text expanders and selection translation tools."))
            markerRow(.generated, uiText("忽略自动生成的内容", "Ignore auto-generated items"),
                      uiText("跳过应用标记为自动写入的内容，如自动复制的截图或译文", "Skip items marked as automatically copied, such as screenshots or translations."), last: true)
        }
        settingGroup {
            let title = uiText("文本过滤", "Text filtering")
            let filter = settings.clipboardTextFilter
            formRow(title, hint: uiText("在本机匹配正则表达式，命中任一规则就跳过整条文本。",
                                         "Skip the entire text if any enabled regular expression matches locally.")) {
                toggleControl(title: title, value: filter.enabled) { settings.clipboardTextFilter.enabled = $0 }
            }
            if filter.enabled {
                privacyList(uiText("添加规则", "Add Rule"), add: { editingRule = ClipboardTextRule() }) {
                    ForEach(filter.rules) { rule in
                        PrivacyItemRow(window: model.window, title: rule.title, enabled: rule.enabled, toggle: { enabled in
                            if let index = settings.clipboardTextFilter.rules.firstIndex(where: { $0.id == rule.id }) {
                                settings.clipboardTextFilter.rules[index].enabled = enabled
                            }
                        }, edit: { editingRule = rule }, remove: {
                            settings.clipboardTextFilter.rules.removeAll { $0.id == rule.id }
                        })
                    }
                }
            }
        }
        .sheet(item: $editingRule, onDismiss: { model.window.clearAutomaticControlFocus() }) { rule in
            ClipboardRuleEditor(settings: settings, draft: rule)
        }
        settingGroup {
            let title = uiText("排除指定应用", "Exclude apps")
            formRow(title, hint: uiText("根据来源标记和前台应用判断，快速切换或后台复制时可能不准确。",
                                         "Uses source tags and the active app. App switches and background copies may be misidentified.")) {
                toggleControl(title: title, value: settings.excludeClipboardApps) { settings.excludeClipboardApps = $0 }
            }
            if settings.excludeClipboardApps {
                privacyList(uiText("添加应用", "Add Apps"), add: model.chooseExcludedApps) {
                    ForEach(settings.excludedClipboardApps, id: \.self) { id in
                        excludedAppRow(id)
                    }
                }
            }
        }
    }

    private func privacyList<Rows: View>(_ title: String, add: @escaping () -> Void, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            rows()
            Button(action: add) {
                HStack(spacing: 6) {
                    FoldIcon("plus", size: 15)
                    Text(title).font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 6)
                .frame(height: 28)
            }
            .buttonStyle(PrivacyActionStyle())
            .padding(.leading, 4)
            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
        }
        .background(theme.surface.opacity(0.7), in: RoundedRectangle(cornerRadius: 9))
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    private func markerRow(_ marker: ClipboardMarker, _ title: String, _ hint: String, last: Bool = false) -> some View {
        let settings = controller.settings
        return formRow(title, hint: hint, last: last) {
            toggleControl(title: title, value: settings.ignoredClipboardMarkers.contains(marker)) { enabled in
                if enabled { settings.ignoredClipboardMarkers.insert(marker) }
                else { settings.ignoredClipboardMarkers.remove(marker) }
            }
        }
    }

    private func excludedAppRow(_ id: String) -> some View {
        let settings = controller.settings
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        let name = url.map { FileManager.default.displayName(atPath: $0.path) } ?? id
        return PrivacyItemRow(window: model.window, title: name, appID: id, appURL: url, enabled: !settings.disabledClipboardExclusions.contains(id),
                              toggle: { enabled in
            if enabled { settings.disabledClipboardExclusions.remove(id) }
            else { settings.disabledClipboardExclusions.insert(id) }
        }, remove: {
            settings.excludedClipboardApps.removeAll { $0 == id }
        })
    }

    private var historyContent: some View {
        let clipboard = controller.clipboard.state
        let stats = controller.store.imageOCR.stats
        return settingGroup {
            formRow(uiText("剪贴板访问", "Clipboard Access"), last: false) {
                if let label = controller.clipboard.pauseLabel {
                    chip(label)
                    Button(uiText("恢复记录", "Resume Recording")) { controller.clipboard.setPause(.none) }
                        .buttonStyle(SettingsButtonStyle())
                } else if clipboard == .running {
                    chip(uiText("记录中", "Recording"))
                } else {
                    HStack(spacing: 7) {
                        Button(clipboard == .needsConsent ? uiText("开启记录", "Enable History") : uiText("重试", "Retry")) { model.resumeClipboard() }
                            .buttonStyle(SettingsButtonStyle())
                        Button(uiText("系统设置", "System Settings")) { model.openClipboardSettings() }
                            .buttonStyle(SettingsButtonStyle())
                    }
                }
            }
            formRow(uiText("保留天数", "Days to keep"), last: false) {
                themedField(text: Binding(get: { model.historyDaysDraft }, set: { model.historyDaysDraft = $0 }),
                            width: 70, label: uiText("保留天数", "Days to keep"))
            }
            formRow(uiText("最多记录数", "Max records"), last: false) {
                themedField(text: Binding(get: { model.historyCountDraft }, set: { model.historyCountDraft = $0 }),
                            width: 70, label: uiText("最多记录数", "Max records"))
            }
            formRow(uiText("容量上限（MB）", "Capacity (MB)"), last: false) {
                themedField(text: Binding(get: { model.historyMegabytesDraft }, set: { model.historyMegabytesDraft = $0 }),
                            width: 70, label: uiText("容量上限（MB）", "Capacity (MB)"))
            }
            formRow(uiText("保留规则", "Retention"), hint: controller.store.reviewingRetention
                        ? uiText("已暂停自动清理。应用保留规则后恢复。", "Automatic cleanup is paused until you apply retention limits.")
                        : uiText("置顶、收藏和手动保存的记录长期保留。", "Pinned, favorite and manually saved records are kept indefinitely."), last: false) {
                Button(uiText("应用", "Apply")) { Task { await model.applyHistoryDrafts() } }
                    .buttonStyle(SettingsButtonStyle(prominent: model.historyChanged))
                    .disabled(!model.historyChanged)
            }
            formRow(uiText("自动识别图片文字", "Recognize image text automatically"), hint: uiText("仅在本机处理新图片。关闭后保留已有结果。", "New images are processed locally. Turning this off keeps existing results."), last: false) {
                toggleControl(title: uiText("自动识别图片文字", "Recognize image text automatically"), value: controller.settings.automaticImageOCR) { model.setAutomaticImageOCR($0) }
            }
            destinationRow(uiText("管理图片文字识别", "Manage Image Text Recognition"), hint: controller.store.imageOCR.progressLabel ?? uiText("已识别 \(stats.ready) 张图片", "Images processed: \(stats.ready)"), last: true) {
                model.navigate(.imageOCR)
            }
        }
    }

    private var imageOCRContent: some View {
        let stats = controller.store.imageOCR.stats
        return settingGroup {
            if stats.pending > 0 {
                formRow(stats.paused ? uiText("后台识别已暂停", "Background recognition paused") : uiText("正在识别", "Recognizing"), hint: uiText("剩余 \(stats.pending) 张", "Remaining: \(stats.pending)"), last: false) {
                    Button(stats.paused ? uiText("继续", "Resume") : uiText("暂停", "Pause")) { model.togglePauseImages() }
                        .buttonStyle(SettingsButtonStyle())
                }
            }
            formRow(uiText("已识别", "Recognized"), last: false) { Text(uiText("\(stats.ready) 张", "\(stats.ready)")) }
            formRow(uiText("未发现文字", "No text found"), last: false) { Text(uiText("\(stats.empty) 张", "\(stats.empty)")) }
            formRow(uiText("未识别", "Unprocessed"), last: false) {
                Text(uiText("\(stats.missing) 张", "\(stats.missing)"))
                Button(uiText("识别历史图片…", "Process Existing Images…")) { confirmingBackfill = true }
                    .buttonStyle(SettingsButtonStyle())
                    .disabled(stats.missing == 0)
                    .popover(isPresented: $confirmingBackfill) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(uiText("在本机识别 \(stats.missing) 张图片？", "Process \(englishCount(stats.missing, "image")) on this Mac?")).font(theme.titleFont(15))
                            Text(uiText("识别结果仅保存在本机。", "Results are stored only on this Mac.")).font(.system(size: 13))
                                .fixedSize(horizontal: false, vertical: true)
                            HStack {
                                Button(uiText("取消", "Cancel")) { confirmingBackfill = false }.keyboardShortcut(.cancelAction)
                                Spacer()
                                Button(uiText("开始识别", "Start Recognition")) {
                                    confirmingBackfill = false
                                    model.backfillImages(failed: false)
                                }.buttonStyle(SettingsButtonStyle(prominent: true)).disabled(stats.missing == 0)
                            }
                        }.padding(16).frame(width: 268).workspaceTheme(theme)
                        .background(PopoverFocusReset())
                        .onDisappear { model.window.clearAutomaticControlFocus() }
                    }
            }
            if stats.failed > 0 {
                formRow(uiText("识别失败", "Recognition failed"), last: false) {
                    Text(uiText("\(stats.failed) 张", "\(stats.failed)"))
                    Button(uiText("重试", "Retry")) { model.backfillImages(failed: true) }
                        .buttonStyle(SettingsButtonStyle())
                }
            }
            formRow(uiText("识别结果", "Recognized Text"), hint: uiText("清除后会关闭自动识别，原图将保留。", "Clearing disables automatic recognition and keeps original images.")) {
                Button(uiText("清除识别结果…", "Clear Results…")) { model.requestClearImageIndex() }
                    .buttonStyle(SettingsButtonStyle(destructive: true))
            }
        }
    }

    private var captureContent: some View {
        settingGroup {
            formRow(uiText("桌面悬浮球", "Floating Button"), last: false) {
                toggleControl(title: uiText("桌面悬浮球", "Floating Button"), value: controller.settings.desktopFloatingBallEnabled) {
                    model.setDesktopFloatingBall($0)
                }
            }
            formRow(uiText("智能选区", "Smart Selection"), hint: uiText("识别界面元素需要辅助功能权限", "Detecting interface elements requires Accessibility access"), last: false) {
                toggleControl(title: uiText("智能选区", "Smart Selection"), value: controller.settings.smartSelectionEnabled) {
                    model.setSmartSelection($0)
                }
            }
            formRow(uiText("开始截图", "Take Screenshot"), last: false) { shortcutControl(.screenshot) }
            formRow(uiText("将剪贴板内容贴到桌面", "Pin Clipboard to Desktop"), last: false) { shortcutControl(.pinClipboard) }
            formRow(uiText("恢复最近关闭的桌面窗口", "Restore Last Desktop Window"), last: false) { shortcutControl(.restorePin) }
            formRow(uiText("按住显示全部桌面窗口", "Hold to Show All Desktop Windows"), last: false) { shortcutControl(.peekPins) }
            destinationRow(uiText("截图标注设置", "Screenshot Markup"), hint: nil, last: false) {
                model.navigate(.annotation)
            }
            formRow(uiText("系统授权", "System permission"), last: true) {
                Button(uiText("管理权限", "Manage Permissions")) { model.openAccessibilitySettings() }
                    .buttonStyle(SettingsButtonStyle())
            }
        }
    }

    private var translateContent: some View {
        settingGroup {
            destinationRow(uiText("翻译引擎管理", "Translation Engines"), hint: translationSummary, last: false) {
                model.navigate(.engines)
            }
            formRow(uiText("输入翻译", "Translate Text"), last: false) { shortcutControl(.translateInput) }
            formRow(uiText("剪贴板翻译", "Translate Clipboard"), last: false) { shortcutControl(.translateClipboard) }
            formRow(uiText("划词翻译", "Translate Selection"), last: false) { shortcutControl(.translateSelection) }
            formRow(uiText("划词翻译授权", "Selection Translation Access"), last: true) {
                Button(uiText("系统设置…", "System Settings…")) { model.openAccessibilitySettings() }
                    .buttonStyle(SettingsButtonStyle())
            }
        }
    }

    private var translationSummary: String {
        let enabled = controller.settings.enabledTranslationEntries
        return enabled.isEmpty ? uiText("未启用", "Disabled") : enabled.map(\.shortTitle).joined(separator: uiText("、", ", "))
    }

    private var appearanceContent: some View {
        VStack(spacing: 22) {
            HStack(spacing: 9) {
                ForEach(WorkspaceTheme.Mode.allCases, id: \.self) { appearance in
                    let mode = WorkspaceTheme(mode: appearance, preset: theme.preset)
                    let selected = theme == mode
                    Button { model.setTheme(mode) } label: {
                        VStack(spacing: 6) {
                            FoldSample(mode: mode)
                            Text(appearance.title).font(.system(size: 14, weight: .medium))
                        }
                        .foregroundStyle(selected ? theme.accent : theme.ink)
                        .padding(8)
                        .background(selected ? theme.selection : .clear, in: RoundedRectangle(cornerRadius: 9))
                        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? theme.accent : theme.line) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            WorkspaceDivider()
            VStack(alignment: .leading, spacing: 10) {
                Text(uiText("主题配色", "Accent color")).font(.headline)
                HStack(spacing: 8) {
                    ForEach(WorkspaceTheme.Preset.allCases, id: \.self) { preset in
                        let sample = WorkspaceTheme(mode: theme.mode, preset: preset)
                        let selected = theme == sample
                        Button { model.setTheme(sample) } label: {
                            VStack(spacing: 6) {
                                HStack(spacing: 0) {
                                    sample.accent.frame(width: 26)
                                        .overlay {
                                            if selected {
                                                FoldIcon("checkmark").foregroundStyle(sample.onBrand)
                                            }
                                        }
                                    sample.detail.frame(width: 12)
                                }
                                .frame(height: 22).clipShape(FoldShape(radius: 5))
                                Text(preset.title).font(.system(size: 13, weight: .medium))
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 9)
                            .foregroundStyle(selected ? theme.accent : theme.ink)
                            .background(selected ? theme.selection : .clear, in: RoundedRectangle(cornerRadius: 9))
                            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? theme.accent : theme.line) }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            if #available(macOS 26.0, *) {
                WorkspaceDivider()
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(uiText("使用液态玻璃效果", "Use Liquid Glass")).font(.headline)
                        Text(reduceTransparency ? uiText("系统已开启“降低透明度”", "Reduce Transparency is on") : uiText("边栏和浮动面板使用半透明背景。", "Use translucent sidebars and floating panels."))
                            .font(.system(size: 12)).foregroundStyle(theme.muted)
                    }
                    Spacer()
                    toggleControl(title: uiText("使用液态玻璃效果", "Use Liquid Glass"), value: controller.settings.liquidGlassEnabled,
                                  action: controller.setLiquidGlass)
                }
            }
        }.padding(.top, 12)
    }

    private var annotationDirectory: some View {
        settingGroup {
            ForEach(Array(annotationPages.enumerated()), id: \.offset) { index, item in
                destinationRow(model.title(for: item), hint: nil, last: index == annotationPages.count - 1) {
                    model.navigate(item)
                }
            }
        }
    }

    @ViewBuilder private var annotationContent: some View {
        let rows = model.annotationRows
        if rows.isEmpty {
            settingGroup {
                Text(uiText("没有可配置的标注选项", "No markup options available"))
                    .font(.system(size: 12))
                    .foregroundStyle(style.muted)
                    .padding(12)
            }
        } else {
            settingGroup {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    annotationRow(row, last: index == rows.count - 1)
                }
            }
        }
    }

    @ViewBuilder private func annotationRow(_ row: CaptureAnnotationSettings.Row, last: Bool) -> some View {
        switch row.kind {
        case "toggle":
            formRow(row.title, symbol: row.tool?.icon, last: last) {
                toggleControl(title: row.title, value: row.value == "true") { enabled in
                    model.applyAnnotation(row.title, value: String(enabled))
                }
            }
        case "menu":
            formRow(row.title, last: last) {
                ThemedMenu(
                    options: row.items.enumerated().map { (String($0.offset), $0.element) },
                    selected: row.value,
                    label: row.title
                ) { value in
                    model.applyAnnotation(row.title, value: value)
                }
            }
        case "number":
            formRow(row.title, last: last) {
                AnnotationFieldRow(value: row.value, width: 70, label: row.title) { value in
                    model.applyAnnotation(row.title, value: value)
                }
            }
        case "palette":
            AnnotationPalette(title: row.title, value: row.value) { value in
                model.applyAnnotation(row.title, value: value)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        case "button":
            HStack {
                Button(row.title) { model.applyAnnotation(row.title, value: "") }
                    .buttonStyle(SettingsButtonStyle())
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(minHeight: 45)
            .overlay(alignment: .bottom) {
                if !last { Rectangle().fill(style.line).frame(height: 1) }
            }
        case "label":
            HStack {
                Text(row.title).font(.system(size: 11)).foregroundStyle(style.muted)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .overlay(alignment: .bottom) {
                if !last { Rectangle().fill(style.line).frame(height: 1) }
            }
        default:
            EmptyView()
        }
    }

    private var enginesContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text(uiText("默认使用排序最高的可用引擎", "Uses the highest-priority available engine by default")).font(.system(size: 12)).foregroundStyle(style.muted)
                Spacer(minLength: 0)
                Button { model.beginAddModel() } label: { Label { Text(uiText("添加模型", "Add Model")) } icon: { FoldIcon("plus") } }
                    .buttonStyle(SettingsButtonStyle(prominent: true))
            }
            .padding(.bottom, 14)
            let entries = model.engineEntries
            if entries.isEmpty {
                settingGroup {
                    VStack(spacing: 8) {
                        FoldIcon("sparkles", size: 24).foregroundStyle(style.muted)
                        Text(uiText("没有可管理的翻译引擎", "No translation engines available")).font(.system(size: 13, weight: .semibold))
                        Button { model.beginAddModel() } label: { Label { Text(uiText("添加模型…", "Add Model…")) } icon: { FoldIcon("plus") } }
                            .buttonStyle(SettingsButtonStyle(prominent: true))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(24)
                }
            } else {
                settingGroup {
                    EnginePriorityList(model: model, entries: entries)
                }
            }
        }
    }

    @ViewBuilder private var engineDetailContent: some View {
        if let entry = model.activeEntry {
            let hasModelRows = entry.configuration != nil
            let hasCredentialRows = entry.engine == .youdao || entry.engine == .deepL
            VStack(alignment: .leading, spacing: 0) {
                settingGroup {
                    formRow(uiText("启用此引擎", "Enable This Engine"), last: !hasModelRows && !hasCredentialRows) {
                        toggleControl(title: uiText("启用 \(entry.title)", "Enable \(entry.title)"), value: entry.enabled) { enabled in
                            try? model.setEngineEnabled(entry.id, enabled: enabled)
                        }
                    }
                    if let configuration = entry.configuration {
                        formRow(uiText("协议", "Protocol"), last: false) { chip(configuration.apiProtocol.title) }
                        formRow(uiText("服务地址", "Service URL"), last: false) {
                            Text(configuration.address)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(style.ink)
                                .multilineTextAlignment(.trailing)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        formRow(uiText("模型 ID", "Model ID"), last: !hasCredentialRows) {
                            Text(configuration.model)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(style.ink)
                                .textSelection(.enabled)
                        }
                    }
                    if hasCredentialRows {
                        formRow(uiText("官方 API", "Official API"), last: false) {
                            toggleControl(title: uiText("使用官方 API", "Use official API"), value: model.engineUsesOfficialAPI(entry)) { enabled in
                                try? model.setOfficialAPI(entry.id, enabled: enabled)
                            }
                        }
                        formRow(uiText("服务凭据", "Service Credentials"), hint: model.engineIsConfigured(entry) ? uiText("已保存", "Saved") : uiText("尚未设置", "Not set"), last: true) {
                            Button(uiText("配置…", "Configure…")) { try? model.beginCredentials(entry.id) }
                                .buttonStyle(SettingsButtonStyle())
                        }
                    }
                }
                if hasModelRows {
                    HStack(spacing: 7) {
                        Button(uiText("编辑模型…", "Edit Model…")) { try? model.beginEditModel(entry.id) }
                            .buttonStyle(SettingsButtonStyle())
                        Button(uiText("删除模型…", "Delete Model…")) { model.requestDeleteModel(entry.id) }
                            .buttonStyle(SettingsButtonStyle(destructive: true))
                        Spacer(minLength: 0)
                    }
                }
            }
        } else {
            Text(uiText("找不到对应的引擎", "Engine not found"))
                .font(.system(size: 12))
                .foregroundStyle(style.muted)
        }
    }

    @ViewBuilder private func editorView(_ editor: NativeSettingsController.Editor) -> some View {
        switch editor {
        case .addModel(let configuration):
            TranslationModelEditor(
                configuration: configuration,
                isNew: true,
                save: { draft, key in try model.saveModel(draft, key: key) },
                delete: {},
                cancelNew: { model.finishEditing() },
                changed: { model.editorChanged($0) }
            )
            .padding(.top, 10)
            .padding(.bottom, 20)
        case .editModel(let id):
            if let configuration = model.engineEntries.first(where: { $0.id == id })?.configuration {
                TranslationModelEditor(
                    configuration: configuration,
                    isNew: false,
                    save: { draft, key in try model.saveModel(draft, key: key) },
                    delete: { model.requestDeleteModel(id) },
                    cancelNew: { model.finishEditing() },
                    changed: { model.editorChanged($0) }
                )
                .padding(.top, 10)
                .padding(.bottom, 20)
            } else {
                Text(uiText("找不到对应的模型配置", "Model configuration not found"))
                    .font(.system(size: 12))
                    .foregroundStyle(style.muted)
                    .padding(20)
            }
        case .credentials(let engine):
            TranslationEngineDetail(engine: engine, settings: controller.settings) {
                model.editorChanged($0)
            }
            .padding(.top, 10)
            .padding(.bottom, 20)
        }
    }

    // MARK: - Rows and controls

    private func settingGroup<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .background(theme.canvas)
            .clipShape(RoundedRectangle(cornerRadius: groupRadius))
            .overlay {
                RoundedRectangle(cornerRadius: groupRadius)
                    .strokeBorder(groupBorderColor, lineWidth: groupBorderWidth)
                    .allowsHitTesting(false)
            }
            .padding(.bottom, 14)
    }

    private func formRow<Control: View>(
        _ title: String,
        hint: String? = nil,
        symbol: String? = nil,
        last: Bool = true,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    if let symbol {
                        FoldIcon(symbol, size: 14).foregroundStyle(style.muted)
                    }
                    Text(title).font(.system(size: 13, weight: .semibold))
                }
                if let hint, !hint.isEmpty {
                    Text(hint)
                        .font(.system(size: 11))
                        .foregroundStyle(style.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minHeight: 45)
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(style.line).frame(height: 1) }
        }
    }

    private func destinationRow(
        _ title: String,
        hint: String?,
        last: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    if let hint, !hint.isEmpty {
                        Text(hint)
                            .font(.system(size: 11))
                            .foregroundStyle(style.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                FoldIcon("chevron.right", size: 14).foregroundStyle(style.muted)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(minHeight: 45)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(DestinationRowButtonStyle())
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(style.line).frame(height: 1) }
        }
        .accessibilityLabel(hint.map { "\(title)\(uiText("，", ", "))\($0)" } ?? title)
    }

    private func toggleControl(title: String, value: Bool, action: @escaping (Bool) -> Void) -> some View {
        Toggle("", isOn: Binding(get: { value }, set: { action($0) }))
            .labelsHidden()
            .toggleStyle(FoldSwitch())
            .tint(style.accent)
            .accessibilityLabel(title)
    }

    private func shortcutControl(_ action: HotKeyAction) -> some View {
        let recording = model.recordingAction == action
        let registered = controller.hotKey.registeredShortcut(for: action)
        let label = registered?.label ?? controller.settings.shortcut(for: action).label
        return VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 6) {
                if !recording, registered == nil {
                    Text(label).font(.system(size: 12, design: .monospaced)).foregroundStyle(style.muted)
                    if action == .quickPanel, let suggestion = model.quickPanelSuggestion {
                        Button(uiText("尝试 \(suggestion.label)", "Try \(suggestion.label)")) {
                            model.tryQuickPanelSuggestion(suggestion)
                        }
                        .buttonStyle(SettingsButtonStyle())
                    }
                }
                Button(recording ? uiText("请按快捷键…", "Press shortcut…") :
                        registered == nil ? uiText("更换快捷键", "Change Shortcut") : label) {
                    model.beginRecording(action)
                }
                .font(.system(size: 12, design: .monospaced))
                .buttonStyle(SettingsButtonStyle())
                .accessibilityLabel(recording ? uiText("请按快捷键", "Press shortcut") :
                    uiText("录制\(action.title)快捷键，当前 \(label)", "Record shortcut for \(action.title), currently \(label)"))
            }
            if let message = model.shortcutWarning(for: action) {
                Text(message).font(.caption).foregroundStyle(theme.dangerColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(style.muted)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(style.control, in: RoundedRectangle(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(style.line, lineWidth: 1) }
    }

    private func themedField(text: Binding<String>, width: CGFloat?, label: String) -> some View {
        TextField("", text: text).literalInput(.zavebarSetting)
            .labelsHidden()
            .modifier(SettingsFieldStyle(width: width))
            .accessibilityLabel(label)
    }
}

private struct EnginePriorityList: View {
    let model: NativeSettingsController
    let entries: [TranslationEnginePreference]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag: EngineGrip.Drag?

    private let height: CGFloat = 60
    private var animation: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.18) }

    private func offset(for index: Int) -> CGFloat {
        guard let drag else { return 0 }
        if index == drag.source {
            return min(max(drag.dy, -CGFloat(index) * height), CGFloat(entries.count - 1 - index) * height)
        }
        if drag.source < index && index <= drag.target { return -height }
        if drag.target <= index && index < drag.source { return height }
        return 0
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                let moving = drag?.source == index
                EnginePriorityRow(model: model, entry: entry, index: index, last: index == entries.count - 1,
                                  moving: moving)
                    .frame(height: height)
                    .shadow(color: .black.opacity(moving ? 0.14 : 0), radius: 5, y: 2)
                    .offset(y: offset(for: index))
                    .animation(moving ? nil : animation, value: offset(for: index))
                    .zIndex(moving ? 1 : 0)
            }
        }
        .overlay {
            GeometryReader { list in
                EngineGrip(height: height, width: list.size.width, drag: $drag) { move in
                    guard entries.indices.contains(move.source) else { return }
                    try? model.moveEngine(entries[move.source].id, by: move.target - move.source)
                }
                .frame(width: 26, height: list.size.height)
                .help(uiText("拖动调整优先级", "Drag to reorder"))
                .accessibilityHidden(true)
            }
        }
        .animation(animation, value: entries.map(\.id))
    }
}

// Keep the hit area stationary while the rows move underneath the pointer.
private struct EngineGrip: NSViewRepresentable {
    struct Drag {
        let source: Int
        let target: Int
        let dy: CGFloat
    }

    let height: CGFloat
    let width: CGFloat
    @Binding var drag: Drag?
    let commit: (Drag) -> Void

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) { view.owner = self }

    final class Handle: NSView {
        var owner: EngineGrip!
        private var start: CGPoint?
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(visibleRect, cursor: .openHand) }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            start = convert(event.locationInWindow, from: nil)
            NSCursor.closedHand.set()
        }

        private func move(_ event: NSEvent) -> Drag? {
            guard let start else { return nil }
            let point = convert(event.locationInWindow, from: nil)
            guard visibleRect.minY <= point.y, point.y < visibleRect.maxY,
                  point.x >= 0, point.x < owner.width else { return nil }
            return Drag(source: Int(start.y / owner.height), target: Int(point.y / owner.height),
                        dy: point.y - start.y)
        }

        override func mouseDragged(with event: NSEvent) {
            guard start != nil else { return }
            autoscroll(with: event)
            owner.drag = move(event)
            NSCursor.closedHand.set()
        }

        override func mouseUp(with event: NSEvent) {
            let result = move(event)
            cancelOperation(nil)
            if let result, result.source != result.target { owner.commit(result) }
        }

        override func cancelOperation(_ sender: Any?) {
            start = nil
            owner.drag = nil
            window?.invalidateCursorRects(for: self)
        }

        override func keyDown(with event: NSEvent) {
            if start != nil && event.keyCode == 53 { cancelOperation(nil) }
            else { super.keyDown(with: event) }
        }

        override func resignFirstResponder() -> Bool {
            if start != nil { cancelOperation(nil) }
            return super.resignFirstResponder()
        }
    }
}

private struct EnginePriorityRow: View {
    let model: NativeSettingsController
    let entry: TranslationEnginePreference
    let index: Int
    let last: Bool
    let moving: Bool
    @Environment(\.workspaceTheme) private var theme
    @State private var hovered = false
    @State private var hoveredMove: Control?
    @FocusState private var focus: Control?
    private enum Control { case detail, up, down }

    var body: some View {
        let state = model.engineEnabledLabel(entry)
        let available = model.engineIsAvailable(entry)
        let showMoves = !moving && (hovered || focus != nil)
        HStack(spacing: 0) {
            VStack(spacing: 3) {
                ForEach(0..<3) { _ in
                    HStack(spacing: 3) {
                        Circle().frame(width: 2.5, height: 2.5)
                        Circle().frame(width: 2.5, height: 2.5)
                    }
                }
            }
            .foregroundStyle(theme.muted)
            .frame(width: 26)
            .accessibilityHidden(true)
            HStack(spacing: 9) {
                Group {
                    Text("\(index + 1)").font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(theme.muted).frame(width: 18)
                    engineIcon(model.engineTag(entry), size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title).font(.system(size: 13, weight: .semibold))
                        Text(model.engineStatus(entry)).font(.system(size: 11)).foregroundStyle(theme.muted)
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                HStack(spacing: 4) {
                    moveButton(up: true)
                    moveButton(up: false)
                }
                .opacity(showMoves ? 1 : 0)
                .allowsHitTesting(showMoves)
                Text(state)
                    .font(.system(size: 11, weight: entry.enabled && available ? .semibold : .regular))
                    .foregroundStyle(entry.enabled ? (available ? theme.accent : theme.dangerColor) : theme.muted)
                    .fixedSize()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                FoldIcon("chevron.right", size: 14).foregroundStyle(theme.muted).allowsHitTesting(false)
            }
            .padding(.trailing, 10)
            .frame(maxHeight: .infinity)
            .background {
                Button { model.openEngine(entry.id) } label: {
                    Color.clear.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($focus, equals: .detail)
                .accessibilityLabel([String(index + 1), entry.title, model.engineStatus(entry), state].joined(separator: uiText("，", ", ")))
                .accessibilitySortPriority(1)
            }
        }
        .background(hovered || moving ? theme.selection.opacity(0.7) : Color.clear)
        .background(theme.canvas)
        .overlay(alignment: .bottom) {
            if !last && !moving { Rectangle().fill(theme.line).frame(height: 1).allowsHitTesting(false) }
        }
        .onHover { hovered = $0 }
    }

    private func moveButton(up: Bool) -> some View {
        let title = up ? uiText("上移", "Move Up") : uiText("下移", "Move Down")
        let control: Control = up ? .up : .down
        let disabled = up ? index == 0 : last
        return Button { try? model.moveEngine(entry.id, up: up) } label: {
            FoldIcon(up ? "arrow.up" : "arrow.down", size: 15)
        }
        .buttonStyle(SettingsButtonStyle(iconOnly: true))
        .focused($focus, equals: control)
        .disabled(disabled)
        .overlay {
            if hoveredMove == control && !disabled {
                FoldShape().strokeBorder(theme.accent, lineWidth: 1).allowsHitTesting(false)
            }
        }
        .onHover { inside in
            if inside { hoveredMove = control }
            else if hoveredMove == control { hoveredMove = nil }
        }
        .help(title)
        .accessibilityLabel("\(title)\(entry.title)")
    }

    private func engineIcon(_ tag: String, size: CGFloat) -> some View {
        return Text(tag)
            .font(.system(size: 12, weight: .bold, design: .monospaced))
            .foregroundStyle(theme.accent)
            .frame(width: size, height: size)
            .background(theme.selection, in: FoldShape(radius: 7))
            .accessibilityHidden(true)
    }
}

private struct AnnotationFieldRow: View {
    let value: String
    let width: CGFloat?
    let label: String
    let onCommit: (String) -> Void
    @State private var text: String
    @FocusState private var focused: Bool

    init(value: String, width: CGFloat?, label: String, onCommit: @escaping (String) -> Void) {
        self.value = value
        self.width = width
        self.label = label
        self.onCommit = onCommit
        _text = State(initialValue: value)
    }

    var body: some View {
        TextField("", text: $text, axis: width == nil ? .vertical : .horizontal).literalInput(.zavebarSetting)
            .lineLimit(1...5)
            .labelsHidden()
            .focused($focused)
            .modifier(SettingsFieldStyle(width: width))
            .accessibilityLabel(label)
            .onSubmit { commit() }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { commit() }
            }
            .onChange(of: value) { _, newValue in
                if !focused, text != newValue { text = newValue }
            }
    }

    private func commit() {
        if text != value { onCommit(text) }
    }
}

private struct ThemedMenu: View {
    let options: [(id: String, title: String)]
    let selected: String
    let label: String
    let onChange: (String) -> Void
    @Environment(\.workspaceTheme) private var theme

    private var selectedTitle: String {
        options.first { $0.id == selected }?.title ?? options.first?.title ?? ""
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: theme.buttonRadius)
    }

    var body: some View {
        Menu {
            Picker(label, selection: Binding(get: { selected }, set: { onChange($0) })) {
                ForEach(options, id: \.id) { option in
                    Text(option.title).tag(option.id)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Text(selectedTitle).lineLimit(1)
                Spacer(minLength: 0)
                // The borderless menu uses the NSImage's intrinsic size, ignoring SwiftUI frames.
                if let arrow = FoldIcon.image("chevron.down", size: 13) {
                    Image(nsImage: arrow).accessibilityHidden(true)
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(theme.ink)
            .padding(.horizontal, 9)
            .frame(minWidth: 80, maxWidth: 190, minHeight: 30, alignment: .leading)
            .background(theme.canvas, in: shape)
            .overlay { shape.strokeBorder(theme.line, lineWidth: 1) }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(label)
    }
}

private struct SettingsFieldStyle: ViewModifier {
    let width: CGFloat?
    @Environment(\.workspaceTheme) private var theme

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: theme.buttonRadius)
    }

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(theme.ink)
            .padding(.horizontal, 8)
            .modifier(FieldGeometry(width: width))
            .background(theme.canvas, in: shape)
            .overlay { shape.strokeBorder(theme.line, lineWidth: 1) }
    }
}

private struct FieldGeometry: ViewModifier {
    let width: CGFloat?

    func body(content: Content) -> some View {
        if let width {
            content.frame(width: width, height: 30)
        } else {
            content.frame(maxWidth: .infinity, minHeight: 30)
        }
    }
}

private struct PrivacyItemRow: View {
    let window: NSWindow
    let title: String
    var appID: String?
    var appURL: URL?
    let enabled: Bool
    let toggle: @MainActor (Bool) -> Void
    var edit: (() -> Void)?
    let remove: () -> Void
    @Environment(\.workspaceTheme) private var theme
    @State private var confirmingRemoval = false

    var body: some View {
        let removal = appID == nil ? uiText("删除规则", "Delete rule") : uiText("移除应用", "Remove app")
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(get: { enabled }, set: { toggle($0) }))
                .labelsHidden()
                .toggleStyle(FoldSwitch(compact: true))
                .accessibilityLabel(appID == nil ? title : uiText("排除 ", "Exclude ") + title)
            if let appURL {
                Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path)).resizable().frame(width: 20, height: 20)
                    .accessibilityHidden(true)
            }
            Text(title).font(.system(size: 13)).foregroundStyle(enabled ? theme.ink : theme.muted)
                .lineLimit(1).help(appID ?? title)
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                if let edit {
                    Button(action: edit) { FoldIcon("pencil", size: 16) }
                        .buttonStyle(PrivacyActionStyle())
                        .help(uiText("编辑规则", "Edit rule"))
                        .accessibilityLabel(uiText("编辑规则 ", "Edit rule ") + title)
                }
                Button {
                    if appID == nil { confirmingRemoval = true }
                    else { remove() }
                } label: { FoldIcon("trash", size: 16) }
                .buttonStyle(PrivacyActionStyle(destructive: true))
                .help(removal)
                .accessibilityLabel(removal + " " + title)
                .popover(isPresented: $confirmingRemoval) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(uiText("删除「\(title)」？", "Delete “\(title)”?"))
                            .fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Spacer()
                            Button(uiText("取消", "Cancel")) { confirmingRemoval = false }
                                .buttonStyle(SettingsButtonStyle()).keyboardShortcut(.cancelAction)
                            Button(uiText("删除", "Delete")) {
                                confirmingRemoval = false
                                remove()
                            }.buttonStyle(SettingsButtonStyle(destructive: true))
                        }
                    }.padding(14).frame(width: 244).workspaceTheme(theme)
                    .background(PopoverFocusReset())
                    .onDisappear { window.clearAutomaticControlFocus() }
                }
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(minHeight: 40)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1).padding(.horizontal, 10) }
    }
}

private struct PrivacyActionStyle: ButtonStyle {
    var destructive = false
    @Environment(\.workspaceTheme) private var theme
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let active = hovered || configuration.isPressed
        let color = destructive ? theme.dangerColor : theme.accent
        configuration.label
            .frame(minWidth: 28, minHeight: 28)
            .foregroundStyle(active ? color : theme.muted)
            .background(color.opacity(configuration.isPressed ? 0.2 : hovered ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
    }
}

private struct ClipboardRuleEditor: View {
    let settings: AppSettings
    @State var draft: ClipboardTextRule
    @Environment(\.dismiss) private var dismiss

    private var existing: Bool { settings.clipboardTextFilter.rules.contains { $0.id == draft.id } }

    var body: some View {
        let valid = draft.expression != nil
        VStack(alignment: .leading, spacing: 12) {
            Text(existing ? uiText("编辑规则", "Edit Rule") : uiText("添加规则", "Add Rule")).font(.headline)
            TextField(uiText("规则名称", "Rule name"), text: $draft.name)
            Text(uiText("正则表达式", "Regular expression")).font(.subheadline)
            TextEditor(text: $draft.pattern)
                .font(.system(.body, design: .monospaced))
                .accessibilityLabel(uiText("正则表达式", "Regular expression"))
                .frame(height: 136)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(.secondary.opacity(0.35)))
            if !valid && !draft.pattern.isEmpty {
                Text(uiText("正则表达式无效，请检查后再保存。", "Enter a valid regular expression to save."))
                    .foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button(uiText("取消", "Cancel")) { dismiss() }
                    .buttonStyle(SettingsButtonStyle()).keyboardShortcut(.cancelAction)
                Button(uiText("保存", "Save")) {
                    draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if draft.name == ClipboardTextPreset(rawValue: draft.id)?.title { draft.name = "" }
                    if let index = settings.clipboardTextFilter.rules.firstIndex(where: { $0.id == draft.id }) {
                        settings.clipboardTextFilter.rules[index] = draft
                    } else {
                        settings.clipboardTextFilter.rules.append(draft)
                    }
                    dismiss()
                }
                .buttonStyle(SettingsButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
                .disabled(!valid || draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 450)
        .onAppear { draft.name = draft.title }
    }
}

private struct SettingsButtonStyle: ButtonStyle {
    var prominent = false
    var destructive = false
    var iconOnly = false
    @Environment(\.workspaceTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    private var dangerColor: Color { theme.dangerColor }
    private var onAccent: Color { theme.onBrand }
    private var shape: FoldShape { FoldShape() }

    func makeBody(configuration: Configuration) -> some View {
        let pressedOrHovered = configuration.isPressed || hovered
        let foreground: Color = destructive ? dangerColor : prominent ? onAccent : theme.ink
        let background: Color = prominent
            ? theme.brand
            : pressedOrHovered ? theme.selection : theme.canvas
        configuration.label
            .fixedSize(horizontal: true, vertical: false)
            .font(.system(size: 12, weight: prominent ? .semibold : .medium))
            .foregroundStyle(foreground)
            .padding(.horizontal, iconOnly ? 0 : 8)
            .frame(minWidth: iconOnly ? 28 : 30, minHeight: 28)
            .background(background, in: shape)
            .overlay {
                shape.strokeBorder(prominent ? theme.brand : theme.line, lineWidth: 1)
            }
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.45)
            .onHover { hovered = $0 }
    }
}

private struct DestinationRowButtonStyle: ButtonStyle {
    @Environment(\.workspaceTheme) private var theme
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(hovered || configuration.isPressed ? theme.selection.opacity(configuration.isPressed ? 1 : 0.7) : Color.clear)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .onHover { hovered = $0 }
    }
}

private struct FoldSwitch: ToggleStyle {
    var compact = false
    @Environment(\.workspaceTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            RoundedRectangle(cornerRadius: 4)
                .fill(configuration.isOn ? theme.darkInk : .white)
                .frame(width: compact ? 10 : 12, height: compact ? 10 : 12)
                .frame(width: compact ? 22 : 26, alignment: configuration.isOn ? .trailing : .leading)
                .padding(3)
                .background(configuration.isOn ? theme.detail : Color(nsColor: WorkspaceTheme.Palette.color(0x938c9c)),
                            in: RoundedRectangle(cornerRadius: 6))
                .padding(.vertical, 6)
        }.buttonStyle(.plain).accessibilityValue(configuration.isOn ? uiText("开启", "On") : uiText("关闭", "Off"))
    }
}

private struct FoldSample: View {
    let mode: WorkspaceTheme
    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 5).fill(mode.darkInk)
                .frame(width: 28)
                .overlay(alignment: .top) {
                    RoundedRectangle(cornerRadius: 4).fill(mode.detail).frame(height: 14)
                }
            VStack(spacing: 8) {
                ForEach(0..<4) { _ in Capsule().fill(mode.muted.opacity(0.26)).frame(height: 4) }
            }.padding(5).background(mode.canvas, in: RoundedRectangle(cornerRadius: 5))
        }
        .padding(10).frame(height: 78)
        .background {
            if mode.mode == .native {
                LinearGradient(colors: [WorkspaceTheme(mode: .light, preset: mode.preset).rail,
                                        WorkspaceTheme(mode: .dark, preset: mode.preset).rail],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            } else { mode.rail }
        }
        .clipShape(RoundedRectangle(cornerRadius: 7)).accessibilityHidden(true)
    }
}
