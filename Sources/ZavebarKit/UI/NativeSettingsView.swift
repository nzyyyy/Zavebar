import SwiftUI

struct NativeSettingsView: View {
    let model: NativeSettingsController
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

    private let settingsTabs: [(page: SettingsPage, title: String, symbol: String)] = [
        (.general, "通用", "gearshape"),
        (.history, "剪贴板历史", "doc.on.clipboard"),
        (.capture, "屏幕捕获", "crop"),
        (.translate, "翻译", "character.bubble"),
        (.appearance, "外观", "sun.max"),
        (.permissions, "权限管理", "shield"),
    ]

    private let annotationPages: [(page: SettingsPage, title: String)] = [
        (.annotationGeneral, "通用"),
        (.tools, "工具栏"),
        (.style, "默认样式"),
        (.behavior, "工具行为"),
        (.palette, "色板"),
        (.shortcuts, "快捷键"),
    ]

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
                        Text(tab.title).lineLimit(1)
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
                HStack { FoldIcon("chevron.left"); Text("返回内容库") }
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
            .accessibilityLabel("返回上一级").help("返回上一级")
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
                            Button("打开权限引导") { model.navigate(.permissionSetup) }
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
                Text("按需开启，稍后也可以在设置中管理权限。")
                    .foregroundStyle(style.muted).padding(.bottom, 16)
            }
            settingGroup {
                permissionRow("剪贴板访问", "开启记录会保存当前和之后复制的内容，包括密码或验证码。", "clipboard",
                              access.clipboard, initial: "开启记录", action: access.requestClipboard)
                permissionRow("屏幕与系统音频录制", access.screen == .restart ? "若已在系统中选择「稍后」，可在此重新打开 Zavebar。" : "截图、录屏和窗口画中画。", "crop",
                              access.screen, action: access.requestScreen)
                permissionRow("辅助功能", "识别界面控件，读取选中文字用于划词翻译。", "shield",
                              access.accessibility, action: access.requestAccessibility)
                permissionRow("麦克风", "录屏时录制你的声音。", "mic", access.microphone,
                              last: true, action: access.requestMicrophone)
            }
            if let message = access.message {
                Text(message).foregroundStyle(style.muted).padding(.bottom, 10)
            }
            if model.page == .permissionSetup {
                HStack(spacing: 10) {
                    if let shortcut = controller.hotKey.registeredShortcut(for: .quickPanel) {
                        Text("快捷面板  \(shortcut.label)").foregroundStyle(style.muted)
                    } else {
                        Text("点击菜单栏图标打开快捷面板").foregroundStyle(style.muted)
                    }
                    Spacer()
                    Button("稍后设置") { model.finishSetup(openPanel: false) }
                        .buttonStyle(SettingsButtonStyle())
                    Button("开始使用") { model.finishSetup(openPanel: true) }
                        .buttonStyle(SettingsButtonStyle(prominent: true))
                }
            }
        }
    }

    private func permissionRow(_ title: String, _ hint: String, _ symbol: String,
                               _ status: PermissionCenter.Status, initial: String = "去授权",
                               last: Bool = false, action: @escaping () -> Void) -> some View {
        formRow(title, hint: hint, symbol: symbol, last: last) {
            HStack(spacing: 6) {
                if status == .granted {
                    FoldIcon("checkmark.circle", size: 16).foregroundStyle(style.accent)
                }
                Text(status.rawValue).foregroundStyle(status == .granted ? style.ink : style.muted)
                    .fixedSize()
                    .accessibilityLabel("\(title)，\(status.rawValue)")
                if status != .granted && status != .checking && status != .restricted {
                    let label = switch status {
                    case .restart: "重新打开"
                    case .unknown: "重新检查"
                    case .denied, .ask: "前往设置"
                    default: initial
                    }
                    Button(label, action: action)
                        .buttonStyle(SettingsButtonStyle())
                        .accessibilityLabel("\(title)，\(label)")
                }
            }.padding(.vertical, 7)
        }
    }

    private var generalContent: some View {
        settingGroup {
            formRow("登录时启动", last: false) {
                toggleControl(title: "登录时启动", value: controller.loginItems.enabled) { model.setLogin($0) }
            }
            if controller.loginItems.needsApproval {
                formRow("系统授权", last: false) {
                    Button("在系统设置中允许启动…") { model.openLoginSettings() }
                        .buttonStyle(SettingsButtonStyle())
                }
            }
            if let error = controller.loginItems.error {
                formRow("登录启动", last: false) {
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundStyle(dangerColor)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            formRow("Dock 图标", last: false) {
                ThemedMenu(options: DockMode.allCases.map { ($0.rawValue, $0.title) },
                           selected: controller.settings.dockMode.rawValue, label: "Dock 图标") { value in
                    if let mode = DockMode(rawValue: value) { controller.setDockMode(mode) }
                }
            }
            .help("自动模式下，打开内容库、设置、独立便签编辑器或最小化画中画时显示。")
            formRow("快捷面板", last: false) { shortcutControl(.quickPanel) }
            formRow("打开便签时固定快捷面板", last: false) {
                toggleControl(title: "打开便签时固定快捷面板", value: controller.settings.autoPinNotes) { model.setAutoPinNotes($0) }
            }
            formRow("内容库位置", last: true) {
                Button("在 Finder 中显示") { model.revealLibrary() }
                    .help(controller.store.directory.path)
                    .buttonStyle(SettingsButtonStyle())
            }
        }
    }

    private var historyContent: some View {
        let clipboard = controller.clipboard.state
        let stats = controller.store.imageOCR.stats
        return settingGroup {
            formRow("剪贴板访问", last: false) {
                if clipboard == .running {
                    chip("记录中")
                } else {
                    HStack(spacing: 7) {
                        Button(clipboard == .needsConsent ? "开启记录" : "重试") { model.resumeClipboard() }
                            .buttonStyle(SettingsButtonStyle())
                        Button("系统设置") { model.openClipboardSettings() }
                            .buttonStyle(SettingsButtonStyle())
                    }
                }
            }
            formRow("保留天数", last: false) {
                themedField(text: Binding(get: { model.historyDaysDraft }, set: { model.historyDaysDraft = $0 }),
                            width: 70, label: "保留天数")
            }
            formRow("最多记录数", last: false) {
                themedField(text: Binding(get: { model.historyCountDraft }, set: { model.historyCountDraft = $0 }),
                            width: 70, label: "最多记录数")
            }
            formRow("容量上限（MB）", last: false) {
                themedField(text: Binding(get: { model.historyMegabytesDraft }, set: { model.historyMegabytesDraft = $0 }),
                            width: 70, label: "容量上限（MB）")
            }
            formRow("保留规则", hint: "收藏和手动保存的记录长期保留。", last: false) {
                Button("应用") { Task { await model.applyHistoryDrafts() } }
                    .buttonStyle(SettingsButtonStyle(prominent: model.historyChanged))
                    .disabled(!model.historyChanged)
            }
            formRow("自动识别图片文字", hint: "仅在本机处理新图片。关闭后保留已有结果。", last: false) {
                toggleControl(title: "自动识别图片文字", value: controller.settings.automaticImageOCR) { model.setAutomaticImageOCR($0) }
            }
            destinationRow("管理图片文字识别", hint: controller.store.imageOCR.progressLabel ?? "已识别 \(stats.ready) 张图片", last: true) {
                model.navigate(.imageOCR)
            }
        }
    }

    private var imageOCRContent: some View {
        let stats = controller.store.imageOCR.stats
        return settingGroup {
            if stats.pending > 0 {
                formRow(stats.paused ? "后台识别已暂停" : "正在识别", hint: "剩余 \(stats.pending) 张", last: false) {
                    Button(stats.paused ? "继续" : "暂停") { model.togglePauseImages() }
                        .buttonStyle(SettingsButtonStyle())
                }
            }
            formRow("已识别", last: false) { Text("\(stats.ready) 张") }
            formRow("未发现文字", last: false) { Text("\(stats.empty) 张") }
            formRow("未识别", last: false) {
                Text("\(stats.missing) 张")
                Button("识别历史图片…") { confirmingBackfill = true }
                    .buttonStyle(SettingsButtonStyle())
                    .disabled(stats.missing == 0)
                    .popover(isPresented: $confirmingBackfill) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("在本机识别 \(stats.missing) 张图片？").font(theme.titleFont(15))
                            Text("识别结果仅保存在本机。").font(.system(size: 13))
                                .fixedSize(horizontal: false, vertical: true)
                            HStack {
                                Button("取消") { confirmingBackfill = false }.keyboardShortcut(.cancelAction)
                                Spacer()
                                Button("开始识别") {
                                    confirmingBackfill = false
                                    model.backfillImages(failed: false)
                                }.buttonStyle(SettingsButtonStyle(prominent: true)).disabled(stats.missing == 0)
                            }
                        }.padding(16).frame(width: 268).workspaceTheme(theme)
                    }
            }
            if stats.failed > 0 {
                formRow("识别失败", last: false) {
                    Text("\(stats.failed) 张")
                    Button("重试") { model.backfillImages(failed: true) }
                        .buttonStyle(SettingsButtonStyle())
                }
            }
            formRow("识别结果", hint: "清除后会关闭自动识别，原图将保留。") {
                Button("清除识别结果…") { model.requestClearImageIndex() }
                    .buttonStyle(SettingsButtonStyle(destructive: true))
            }
        }
    }

    private var captureContent: some View {
        settingGroup {
            formRow("桌面悬浮球", last: false) {
                toggleControl(title: "桌面悬浮球", value: controller.settings.desktopFloatingBallEnabled) {
                    model.setDesktopFloatingBall($0)
                }
            }
            formRow("智能选区", hint: "识别界面元素需要辅助功能权限", last: false) {
                toggleControl(title: "智能选区", value: controller.settings.smartSelectionEnabled) {
                    model.setSmartSelection($0)
                }
            }
            formRow("开始截图", last: false) { shortcutControl(.screenshot) }
            formRow("剪贴板贴图", last: false) { shortcutControl(.pinClipboard) }
            formRow("恢复最近贴图", last: false) { shortcutControl(.restorePin) }
            formRow("按住显示全部贴图", last: false) { shortcutControl(.peekPins) }
            destinationRow("截图标注设置", hint: nil, last: false) {
                model.navigate(.annotation)
            }
            formRow("系统授权", last: true) {
                Button("管理权限") { model.openAccessibilitySettings() }
                    .buttonStyle(SettingsButtonStyle())
            }
        }
    }

    private var translateContent: some View {
        settingGroup {
            destinationRow("翻译引擎管理", hint: translationSummary, last: false) {
                model.navigate(.engines)
            }
            formRow("输入翻译", last: false) { shortcutControl(.translateInput) }
            formRow("剪贴板翻译", last: false) { shortcutControl(.translateClipboard) }
            formRow("划词翻译", last: false) { shortcutControl(.translateSelection) }
            formRow("划词翻译授权", last: true) {
                Button("系统设置…") { model.openAccessibilitySettings() }
                    .buttonStyle(SettingsButtonStyle())
            }
        }
    }

    private var translationSummary: String {
        let enabled = controller.settings.enabledTranslationEntries
        return enabled.isEmpty ? "未启用" : enabled.map(\.shortTitle).joined(separator: "、")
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
                Text("主题配色").font(.headline)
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
            WorkspaceDivider()
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("使用液态玻璃效果").font(.headline)
                    Text(reduceTransparency ? "系统已开启“降低透明度”" : "边栏和浮动面板使用半透明背景。")
                        .font(.system(size: 12)).foregroundStyle(theme.muted)
                }
                Spacer()
                toggleControl(title: "使用液态玻璃效果", value: controller.settings.liquidGlassEnabled,
                              action: controller.setLiquidGlass)
            }
        }.padding(.top, 12)
    }

    private var annotationDirectory: some View {
        settingGroup {
            ForEach(Array(annotationPages.enumerated()), id: \.offset) { index, item in
                destinationRow(item.title, hint: nil, last: index == annotationPages.count - 1) {
                    model.navigate(item.page)
                }
            }
        }
    }

    @ViewBuilder private var annotationContent: some View {
        let rows = model.annotationRows
        if rows.isEmpty {
            settingGroup {
                Text("没有可配置的标注选项")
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
                Text("优先使用排序靠前的可用引擎").font(.system(size: 12)).foregroundStyle(style.muted)
                Spacer(minLength: 0)
                Button { model.beginAddModel() } label: { Label { Text("添加模型") } icon: { FoldIcon("plus") } }
                    .buttonStyle(SettingsButtonStyle(prominent: true))
            }
            .padding(.bottom, 14)
            let entries = model.engineEntries
            if entries.isEmpty {
                settingGroup {
                    VStack(spacing: 8) {
                        FoldIcon("sparkles").font(.system(size: 24)).foregroundStyle(style.muted)
                        Text("没有可管理的翻译引擎").font(.system(size: 13, weight: .semibold))
                        Button { model.beginAddModel() } label: { Label { Text("添加模型…") } icon: { FoldIcon("plus") } }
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
                    formRow("在浮窗中显示", last: !hasModelRows && !hasCredentialRows) {
                        toggleControl(title: "启用 \(entry.title)", value: entry.enabled) { enabled in
                            try? model.setEngineEnabled(entry.id, enabled: enabled)
                        }
                    }
                    if let configuration = entry.configuration {
                        formRow("协议", last: false) { chip(configuration.apiProtocol.title) }
                        formRow("服务地址", last: false) {
                            Text(configuration.address)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(style.ink)
                                .multilineTextAlignment(.trailing)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        formRow("模型 ID", last: !hasCredentialRows) {
                            Text(configuration.model)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(style.ink)
                                .textSelection(.enabled)
                        }
                    }
                    if hasCredentialRows {
                        formRow("官方 API", last: false) {
                            toggleControl(title: "使用官方 API", value: model.engineUsesOfficialAPI(entry)) { enabled in
                                try? model.setOfficialAPI(entry.id, enabled: enabled)
                            }
                        }
                        formRow("服务凭据", hint: model.engineIsConfigured(entry) ? "已保存" : "尚未设置", last: true) {
                            Button("配置…") { try? model.beginCredentials(entry.id) }
                                .buttonStyle(SettingsButtonStyle())
                        }
                    }
                }
                if hasModelRows {
                    HStack(spacing: 7) {
                        Button("编辑模型…") { try? model.beginEditModel(entry.id) }
                            .buttonStyle(SettingsButtonStyle())
                        Button("删除模型…") { model.requestDeleteModel(entry.id) }
                            .buttonStyle(SettingsButtonStyle(destructive: true))
                        Spacer(minLength: 0)
                    }
                }
            }
        } else {
            Text("找不到对应的引擎")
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
                Text("找不到对应的模型配置")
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
                        FoldIcon(symbol).font(.system(size: 12)).foregroundStyle(style.muted)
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
        .accessibilityLabel(hint.map { "\(title)，\($0)" } ?? title)
    }

    private func toggleControl(title: String, value: Bool, action: @escaping (Bool) -> Void) -> some View {
        Toggle("", isOn: Binding(get: { value }, set: { action($0) }))
            .labelsHidden()
            .toggleStyle(FoldSwitch())
            .tint(style.accent)
            .accessibilityLabel(title)
    }

    private func shortcutControl(_ action: HotKeyAction) -> some View {
        let label = model.recordingAction == action ? "请按快捷键…" : controller.settings.shortcut(for: action).label
        return VStack(alignment: .trailing, spacing: 4) {
            Button(label) { model.beginRecording(action) }
                .font(.system(size: 12, design: .monospaced))
                .buttonStyle(SettingsButtonStyle())
                .accessibilityLabel("录制\(action.title)快捷键，当前 \(label)")
            if let conflict = model.shortcutError, conflict.action == action {
                Text(conflict.message).font(.caption).foregroundStyle(theme.dangerColor)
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
                .help("拖动调整优先级")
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
                .accessibilityLabel("\(index + 1)，\(entry.title)，\(model.engineStatus(entry))，\(state)")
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
        let title = up ? "上移" : "下移"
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
    @Environment(\.workspaceTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            RoundedRectangle(cornerRadius: 4)
                .fill(configuration.isOn ? theme.darkInk : .white)
                .frame(width: 12, height: 12)
                .frame(width: 26, alignment: configuration.isOn ? .trailing : .leading)
                .padding(3)
                .background(configuration.isOn ? theme.detail : Color(nsColor: WorkspaceTheme.Palette.color(0x938c9c)),
                            in: RoundedRectangle(cornerRadius: 6))
                .padding(.vertical, 6)
        }.buttonStyle(.plain).accessibilityValue(configuration.isOn ? "开启" : "关闭")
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
