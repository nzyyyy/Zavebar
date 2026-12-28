import AppKit
import SwiftUI
import Translation

/// 原生翻译浮窗宿主：复用 TranslationController、TranslationModel 和系统翻译会话。
@MainActor @Observable
final class NativeTranslationPanelController: NSObject {
    private weak var translation: TranslationController?
    let panel: QuickPanel
    private(set) var systemLanguages: [Locale.Language] = []
    var isComposing = false
    var editorFocused = false
    var inputTooLong = false
    enum PickerSide { case source, target }
    var languagePicker: PickerSide?
    private var recentLanguages: [String] = []
    @ObservationIgnored weak var sourceAnchor: NSView?
    @ObservationIgnored weak var targetAnchor: NSView?

    func endEditingSession() {
        focusTask?.cancel()
        languagePicker = nil
        inputTooLong = false
        if let editor = editor as? NativeTranslationTextView, editor.hasMarkedText() {
            editor.cancelComposition(restoring: translation?.model.text ?? "")
        }
    }
    @ObservationIgnored weak var editor: NSTextView?
    @ObservationIgnored private var hosting: PanelHostingView<NativeTranslationPanel>?
    @ObservationIgnored private var focusTask: Task<Void, Never>?

    init(translation: TranslationController, panel: QuickPanel) {
        self.translation = translation
        self.panel = panel
        super.init()
        let host = PanelHostingView(rootView: NativeTranslationPanel(translation: translation, host: self))
        host.sizingOptions = []
        host.themeProvider = { [weak translation] in translation?.settings.workspaceTheme ?? .native }
        let bounds = panel.contentView?.bounds ?? NSRect(x: 0, y: 0, width: 510, height: 560)
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        panel.backgroundColor = .clear
        hosting = host
        Task { @MainActor [weak self] in
            let languages = await TranslationLanguages.supported()
            guard !Task.isCancelled else { return }
            self?.systemLanguages = languages
        }
    }

    func refreshTheme() {
        hosting?.needsLayout = true
        hosting?.layoutSubtreeIfNeeded()
    }

    func close() {
        focusTask?.cancel()
        focusTask = nil
        isComposing = false
        editorFocused = false
        editor = nil
        hosting = nil
        panel.orderOut(nil)
        panel.contentView = nil
    }

    func focusSource() {
        focusTask?.cancel()
        focusTask = Task { [weak self] in
            await Task.yield()
            for _ in 0..<12 {
                guard !Task.isCancelled, let self, self.panel.isVisible else { return }
                if let editor = self.editor, editor.window != nil {
                    self.panel.makeFirstResponder(editor)
                    let length = (editor.string as NSString).length
                    editor.setSelectedRange(NSRange(location: length, length: 0))
                    return
                }
                do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
            }
        }
    }

    func clearSource() {
        guard let editor, !editor.hasMarkedText(), panel.makeFirstResponder(editor) else { return }
        editor.insertText("", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
    }

    func setComposing(_ composing: Bool) {
        if isComposing != composing { isComposing = composing }
    }

    func setEditorFocused(_ focused: Bool) {
        if editorFocused != focused { editorFocused = focused }
    }

    @discardableResult
    func setText(_ text: String) -> Bool {
        guard let translation else { return false }
        guard text.utf8.count <= HistoryLimits.maximumItemBytes else { return false }
        if translation.model.text != text {
            translation.dismissInputIssue()
            translation.model.text = text
        }
        return true
    }

    var clipboardHint: String? {
        guard let translation else { return nil }
        switch translation.issue {
        case .selectionDenied: return nil
        case .clipboardDenied: return uiText("无法读取剪贴板，可按 ⌘V 粘贴", "Can’t read clipboard. Press ⌘V to paste")
        case .clipboardEmpty: return uiText("剪贴板中没有文本", "No text on the clipboard")
        case nil: return nil
        }
    }

    func sourceLabel() -> String {
        guard let translation else { return uiText("自动识别", "Detect Language") }
        let model = translation.model
        if let source = model.source { return TranslationLanguages.label(source) }
        if let detected = model.detectedSource { return uiText("自动 · \(TranslationLanguages.label(detected))", "Auto · \(TranslationLanguages.label(detected))") }
        return uiText("自动识别", "Detect Language")
    }

    func targetLabel() -> String {
        guard let translation else { return uiText("简体中文", "Simplified Chinese") }
        switch translation.model.target {
        case .automatic:
            return uiText("自动 · \(TranslationLanguages.label(translation.model.resolvedTarget))", "Auto · \(TranslationLanguages.label(translation.model.resolvedTarget))")
        case .language(let language):
            return TranslationLanguages.label(language)
        }
    }

    // MARK: - Language menus

    func makeSourceLanguageMenu() -> NSMenu {
        let menu = NSMenu()
        guard let translation else { return menu }
        let automatic = NSMenuItem(title: sourceAutomaticTitle(translation),
                                   action: #selector(selectSourceItem(_:)), keyEquivalent: "")
        automatic.target = self
        automatic.representedObject = ""
        automatic.state = translation.model.source == nil ? .on : .off
        menu.addItem(automatic)
        let choices = TranslationLanguages.options(
            TranslationLanguages.choices(
                for: translation.settings.enabledTranslationEngines,
                system: systemLanguages,
                isTarget: false
            ),
            including: translation.model.source
        )
        for language in choices {
            let item = NSMenuItem(title: TranslationLanguages.label(language),
                                  action: #selector(selectSourceItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = TranslationLanguages.identifier(language)
            item.state = translation.model.source.map { TranslationLanguages.identifier($0) } == item.representedObject as? String ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    func makeTargetLanguageMenu() -> NSMenu {
        let menu = NSMenu()
        guard let translation else { return menu }
        let automatic = NSMenuItem(
            title: uiText("自动 · \(TranslationLanguages.label(translation.model.resolvedTarget))", "Auto · \(TranslationLanguages.label(translation.model.resolvedTarget))"),
            action: #selector(selectTargetItem(_:)), keyEquivalent: ""
        )
        automatic.target = self
        automatic.representedObject = "auto"
        automatic.state = translation.model.target == .automatic ? .on : .off
        menu.addItem(automatic)
        let current = translation.model.target == .automatic ? nil : translation.model.resolvedTarget
        let choices = TranslationLanguages.options(
            TranslationLanguages.choices(for: translation.settings.enabledTranslationEngines, system: systemLanguages),
            including: current
        )
        for language in choices {
            let item = NSMenuItem(title: TranslationLanguages.label(language),
                                  action: #selector(selectTargetItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = TranslationLanguages.identifier(language)
            item.state = translation.model.target == .language(language) ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    func showSourceLanguageMenu() {
        let menu = makeSourceLanguageMenu()
        if menu.items.count > 12 { languagePicker = .source }
        else { popUp(menu, at: sourceAnchor) }
    }

    func showTargetLanguageMenu() {
        let menu = makeTargetLanguageMenu()
        if menu.items.count > 12 { languagePicker = .target }
        else { popUp(menu, at: targetAnchor) }
    }

    func languageItems(_ side: PickerSide, query: String) -> [NSMenuItem] {
        let items = (side == .source ? makeSourceLanguageMenu() : makeTargetLanguageMenu()).items
        guard let automatic = items.first else { return [] }
        var choices = Array(items.dropFirst())
        if !query.isEmpty {
            return items.filter { $0.title.localizedCaseInsensitiveContains(query) ||
                ($0.representedObject as? String)?.localizedCaseInsensitiveContains(query) == true }
        }
        var result = [automatic]
        for code in recentLanguages {
            if let index = choices.firstIndex(where: { $0.representedObject as? String == code }) {
                result.append(choices.remove(at: index))
            }
        }
        return result + choices
    }

    func chooseLanguage(_ item: NSMenuItem, side: PickerSide) {
        if let code = item.representedObject as? String, !code.isEmpty, code != "auto" {
            recentLanguages = [code] + recentLanguages.filter { $0 != code }.prefix(2)
        }
        if side == .source { selectSourceItem(item) } else { selectTargetItem(item) }
        languagePicker = nil
    }

    private func sourceAutomaticTitle(_ translation: TranslationController) -> String {
        if let detected = translation.model.detectedSource {
            return uiText("自动 · \(TranslationLanguages.label(detected))", "Auto · \(TranslationLanguages.label(detected))")
        }
        return uiText("自动识别", "Detect Language")
    }

    @objc private func selectSourceItem(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String else { return }
        selectSource(value.isEmpty ? nil : Locale.Language(identifier: value))
    }

    @objc private func selectTargetItem(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String else { return }
        selectTarget(value == "auto" ? .automatic : .language(Locale.Language(identifier: value)))
    }

    func selectSource(_ language: Locale.Language?) {
        translation?.model.source = language
    }

    func selectTarget(_ target: TranslationTarget) {
        translation?.model.target = target
    }

    private func popUp(_ menu: NSMenu, at anchor: NSView?) {
        guard let anchor, anchor.window != nil else { return }
        let y = anchor.isFlipped ? anchor.bounds.maxY : anchor.bounds.minY
        menu.popUp(positioning: nil, at: NSPoint(x: anchor.bounds.minX, y: y), in: anchor)
        panel.clearAutomaticControlFocus()
    }
}

private struct TranslationMenuAnchor: NSViewRepresentable {
    let register: (NSView) -> Void
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        register(view)
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

private struct LanguagePickerContent: View {
    let host: NativeTranslationPanelController
    let side: NativeTranslationPanelController.PickerSide
    @State private var query = ""

    var body: some View {
        let items = host.languageItems(side, query: query)
        VStack(alignment: .leading, spacing: 10) {
            TextField(uiText("搜索语言或代码", "Search languages or codes"), text: $query).literalInput(.zavebarSearch)
                .onSubmit { if let item = items.first { host.chooseLanguage(item, side: side) } }
                .padding(.horizontal, PanelScrollStyling.columnInset)
            if items.isEmpty {
                Text(uiText("没有匹配的语言", "No matching languages")).foregroundStyle(.secondary)
                    .padding(.horizontal, PanelScrollStyling.columnInset)
            }
            PanelScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(items, id: \.title) { item in
                        Button { host.chooseLanguage(item, side: side) } label: {
                            HStack {
                                Text(item.title).font(.system(size: 13))
                                Spacer()
                                if item.state == .on { FoldIcon("checkmark", size: 14) }
                            }.contentShape(Rectangle())
                        }.buttonStyle(WorkspaceControlStyle())
                            .accessibilityAddTraits(item.state == .on ? .isSelected : [])
                    }
                }
            }
        }.padding(.vertical, 14).frame(width: 264, height: 320)
    }
}

struct NativeTranslationPanel: View {
    let translation: TranslationController
    let host: NativeTranslationPanelController
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var theme: WorkspaceTheme { translation.settings.workspaceTheme }
    private var model: TranslationModel { translation.model }
    private var settings: AppSettings { translation.settings }
    private var style: WorkspacePanelStyle {
        WorkspacePanelStyle(theme: theme, scheme: scheme, reduceTransparency: reduceTransparency)
    }

    private var headerHeight: CGFloat { 56 }
    private var fieldShape: RoundedRectangle { RoundedRectangle(cornerRadius: fieldRadius) }
    private var fieldRadius: CGFloat { 11 }
    private var fieldFill: Color { style.canvas }
    private var fieldBorder: Color { style.line }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    sourceEditor
                    languageRow
                        .padding(.top, 6)
                        .padding(.bottom, 10)
                    if let hint = host.inputTooLong ? uiText("原文超过 20 MB，请分段翻译。", "Text exceeds 20 MB. Translate in smaller sections.") : host.clipboardHint {
                        Text(hint)
                            .font(.system(size: 11))
                            .foregroundStyle(style.muted)
                            .padding(.bottom, settings.enabledTranslationEntries.isEmpty ? 0 : 7)
                    }
                    if translation.issue == .selectionDenied {
                        HStack {
                            Text(uiText("无法读取选中文字，请粘贴原文。", "Couldn’t read selection. Paste the text instead."))
                            Button(uiText("系统设置", "System Settings"), action: TranslationController.openAccessibilitySettings)
                        }.font(.caption).padding(.bottom, 8)
                    }
                    engineList
                }
                .padding(.horizontal, 13)
                .padding(.top, 11)
                .padding(.bottom, 11)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never, axes: .vertical)
        }
        .font(.system(size: 13))
        .foregroundStyle(style.ink)
        .background(theme.canvas, in: RoundedRectangle(cornerRadius: 14))
        .padding(style.edge)
        .foldShell(theme, glass: translation.settings.liquidGlassEnabled && !reduceTransparency)
        .clipShape(RoundedRectangle(cornerRadius: theme.panelRadius))
        .workspaceTheme(theme)
        .ignoresSafeArea()
        .background(alignment: .topLeading) {
            TranslationAppleSessionHost(model: model)
                .frame(width: 1, height: 1)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    private var header: some View {
        HStack(spacing: 11) {
            HStack { FoldIcon("character.bubble", size: 21); Text(uiText("翻译", "Translate")).font(theme.titleFont(18)) }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: headerHeight)
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
            style.tool("gearshape", label: uiText("管理引擎", "Manage Engines")) {
                translation.onManageEngines?(nil)
            }
            style.tool(translation.isPinned ? "pin.fill" : "pin",
                       label: translation.isPinned ? uiText("取消置顶", "Unpin") : uiText("置顶", "Pin"),
                       selected: translation.isPinned) {
                translation.isPinned.toggle()
            }
            .help(uiText("切换到其他窗口时保持打开", "Keep open when you switch windows"))
            style.tool("xmark", label: uiText("关闭", "Close")) {
                translation.dismiss()
            }
        }
        .foregroundStyle(style.ink)
        .padding(.horizontal, 13)
        .frame(height: headerHeight)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(style.line).frame(height: 1)
        }
    }

    private var sourceEditor: some View {
        NativeTranslationSourceEditor(
            text: model.text,
            entryID: model.entryID,
            ink: NSColor(style.ink),
            accent: NSColor(style.accent),
            placeholderColor: NSColor(style.muted).withAlphaComponent(0.72),
            onRegister: { host.editor = $0 },
            onTextChange: { host.setText($0) },
            onLimitChange: { host.inputTooLong = $0 },
            onComposingChange: { host.setComposing($0) },
            onFocusChange: { host.setEditorFocused($0) }
        )
        .frame(maxWidth: .infinity)
        .padding(.trailing, 32)
        .overlay(alignment: .topTrailing) {
            if !model.text.isEmpty && !host.isComposing {
                style.tool("xmark.circle.fill", label: uiText("清空原文", "Clear input")) {
                    host.clearSource()
                }
                .foregroundStyle(style.muted)
                .padding(3)
            }
        }
        .background(fieldFill, in: fieldShape)
        .overlay {
            fieldShape.strokeBorder(fieldBorder, lineWidth: 1)
        }
        .overlay {
            if host.editorFocused {
                fieldShape.strokeBorder(style.accent, lineWidth: 2).padding(-2)
            }
        }
    }

    private var languageRow: some View {
        HStack(spacing: 5) {
            Button {
                host.showSourceLanguageMenu()
            } label: {
                HStack(spacing: 6) {
                    Text(host.sourceLabel()).lineLimit(1)
                    FoldIcon("chevron.down", size: 13).accessibilityHidden(true)
                }
            }
            .buttonStyle(TranslationControlButtonStyle(kind: .select))
            .background(TranslationMenuAnchor { host.sourceAnchor = $0 })
            .popover(isPresented: Binding(get: { host.languagePicker == .source }, set: {
                if !$0, host.languagePicker == .source { host.languagePicker = nil }
            })) {
                LanguagePickerContent(host: host, side: .source).workspaceTheme(theme)
                    .onDisappear { host.panel.clearAutomaticControlFocus() }
            }
            .help(uiText("选择源语言 · \(host.sourceLabel())", "Choose source language · \(host.sourceLabel())"))
            .accessibilityLabel(uiText("源语言", "Source language"))
            .accessibilityValue(host.sourceLabel())

            FoldIcon("arrow.right", size: 15)
                .foregroundStyle(style.ink)
                .accessibilityHidden(true)

            Button {
                host.showTargetLanguageMenu()
            } label: {
                HStack(spacing: 6) {
                    Text(host.targetLabel()).lineLimit(1)
                    FoldIcon("chevron.down", size: 13).accessibilityHidden(true)
                }
            }
            .buttonStyle(TranslationControlButtonStyle(kind: .select))
            .background(TranslationMenuAnchor { host.targetAnchor = $0 })
            .popover(isPresented: Binding(get: { host.languagePicker == .target }, set: {
                if !$0, host.languagePicker == .target { host.languagePicker = nil }
            })) {
                LanguagePickerContent(host: host, side: .target).workspaceTheme(theme)
                    .onDisappear { host.panel.clearAutomaticControlFocus() }
            }
            .help(uiText("选择目标语言 · \(host.targetLabel())", "Choose target language · \(host.targetLabel())"))
            .accessibilityLabel(uiText("目标语言", "Target language"))
            .accessibilityValue(host.targetLabel())

            Spacer(minLength: 0)
            let entries = settings.enabledTranslationEntries.filter(settings.isTranslationEngineAvailable)
            HStack(spacing: 0) {
                Button {
                    translation.submit()
                } label: {
                    Text(uiText("翻译", "Translate")).frame(minWidth: 56, minHeight: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(entries.first.map { uiText("使用 \($0.title) 翻译 · ↩", "Translate with \($0.title) · ↩") } ?? uiText("请先启用并配置翻译引擎", "Enable and configure a translation engine first"))
                Rectangle().fill(theme.onBrand.opacity(0.35)).frame(width: 1, height: 16)
                Menu {
                    ForEach(entries) { entry in
                        Button(entry.title) { translation.translate(entry.id) }
                            .disabled(model.isRunning(entry.id))
                    }
                    Divider()
                    Button(uiText("更新过期译文", "Refresh Outdated Translations")) { translation.updateOutdated() }
                        .disabled(translation.outdatedEntries.isEmpty)
                } label: {
                    Color.clear.frame(width: 30, height: 32).contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 30, height: 32)
                .overlay {
                    // AppKit renders template menu images in system ink regardless of the button background.
                    FoldIcon("chevron.down", size: 13).foregroundStyle(theme.onBrand).allowsHitTesting(false)
                }
                .accessibilityLabel(uiText("选择翻译引擎", "Choose Translation Engine"))
                .help(uiText("选择翻译引擎", "Choose Translation Engine"))
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(theme.onBrand)
            .background(theme.brand, in: FoldShape())
            .disabled(!model.canTranslate || entries.isEmpty)
            .opacity(model.canTranslate && !entries.isEmpty ? 1 : 0.54)
        }
    }

    @ViewBuilder private var engineList: some View {
        let entries = settings.enabledTranslationEntries
        if entries.isEmpty {
            VStack(spacing: 8) {
                FoldIcon("sparkles")
                    .font(.system(size: 27))
                    .foregroundStyle(style.muted)
                Text(uiText("没有启用的翻译引擎", "No engines enabled"))
                    .font(.system(size: 14, weight: .semibold))
                Button {
                    translation.onManageEngines?(nil)
                } label: {
                    HStack { FoldIcon("gearshape"); Text(uiText("管理引擎", "Manage Engines")) }
                }
                .buttonStyle(TranslationControlButtonStyle())
            }
            .frame(maxWidth: .infinity)
            .padding(22)
            .frame(minHeight: 140)
        } else {
            let expanded = Set(model.runs.filter { translation.isExpanded($0) }.map(\.id))
            VStack(spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    let isCard = expanded.contains(entry.id)
                    if !isCard && (index == 0 || !expanded.contains(entries[index - 1].id)) {
                        WorkspaceDivider()
                    } else if index > 0 {
                        Color.clear.frame(height: 8)
                    }
                    NativeTranslationEngineRow(translation: translation, entry: entry, style: style, expanded: isCard)
                }
            }
        }
    }
}

private struct NativeTranslationEngineRow: View {
    let translation: TranslationController
    let entry: TranslationEnginePreference
    let style: WorkspacePanelStyle
    let expanded: Bool
    @State private var hovered = false

    private var theme: WorkspaceTheme { translation.settings.workspaceTheme }
    private var model: TranslationModel { translation.model }
    private var run: TranslationRun? { model.run(for: entry.id) }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var available: Bool { translation.settings.isTranslationEngineAvailable(entry) }
    private var stale: Bool { model.needsUpdate(entry.id) }
    private var toggleLabel: String {
        guard available else { return uiText("去配置", "Configure") }
        guard let run else { return model.canTranslate ? uiText("翻译", "Translate") : uiText("输入原文", "Enter text") }
        if translation.shouldRefreshOnExpansion(run) { return uiText("重新翻译并展开", "Retranslate and Expand") }
        return expanded ? uiText("收起", "Collapse") : uiText("展开", "Expand")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: expanded ? 11 : 7)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button {
                    translation.toggleEngine(entry)
                } label: {
                    HStack(spacing: 8) {
                        Text(entry.title).font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(expanded ? style.accent : style.ink).lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 10)
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(entry.title) · \(toggleLabel)")
                .accessibilityHint(toggleLabel)
                .accessibilityAddTraits(expanded ? .isSelected : [])
                if run?.output != nil {
                    let copied = model.copiedEngines.contains(entry.id)
                    tool(copied ? "checkmark" : "doc.on.doc", copied ? uiText("已复制", "Copied") : stale ? uiText("复制上次译文", "Copy Previous Translation") : uiText("复制译文", "Copy Translation"),
                         color: copied ? .green : style.muted) { translation.copy(entry.id) }
                }
                action
                tool("chevron.right", toggleLabel, color: style.ink, rotated: expanded) {
                    translation.toggleEngine(entry)
                }
            }
            .padding(.trailing, 2)
            .background(expanded ? style.accent.opacity(hovered ? 0.09 : 0.055) : (hovered ? style.control : .clear))
            .onHover { hovered = $0 }
            if expanded, let run, run.output != nil || run.failure != nil {
                result(run)
                    .transition(reduceMotion ? .identity : .offset(y: -8).combined(with: .opacity))
            }
        }
        .clipShape(shape)
        .overlay {
            if expanded { shape.strokeBorder(style.line, lineWidth: 1).allowsHitTesting(false) }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: expanded)
    }

    @ViewBuilder private var action: some View {
        if !available {
            tool("gearshape", uiText("去配置", "Configure"), color: style.muted) { translation.onManageEngines?(entry.id) }
        } else if run?.isRunning == true {
            ProgressView().controlSize(.small).frame(width: 32, height: 32)
                .help(uiText("正在翻译", "Translating"))
                .accessibilityLabel(uiText("\(entry.title)，正在翻译", "\(entry.title), translating"))
        } else {
            let failed = run?.failure != nil
            let icon = run == nil ? "play.fill" : "arrow.clockwise"
            let label = failed ? uiText("重试", "Retry") : run == nil ? uiText("翻译", "Translate") : stale ? uiText("原文已修改，更新译文", "Source changed. Update translation") : uiText("重新翻译", "Translate Again")
            tool(icon, model.canTranslate ? label : uiText("输入原文", "Enter text"), color: failed ? theme.dangerColor : stale ? style.accent : style.muted,
                 dot: stale) { translation.translate(entry.id) }
        }
    }

    private func tool(_ icon: String, _ label: String, color: Color, rotated: Bool = false,
                      dot: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            FoldIcon(icon, size: 15)
                .rotationEffect(.degrees(rotated ? 90 : 0))
                .foregroundStyle(color)
                .overlay(alignment: .topTrailing) {
                    if dot { Circle().fill(style.accent).frame(width: 5, height: 5).offset(x: 3, y: -2) }
                }
        }
        .buttonStyle(WorkspaceControlStyle())
        .help(label)
        .accessibilityLabel("\(entry.title)\(uiText("，", ", "))\(label)")
    }

    @ViewBuilder private func result(_ run: TranslationRun) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let message = run.failure {
                Text(message)
                    .font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if let output = run.output {
                if let dictionary = output.dictionary {
                    dictionaryView(dictionary)
                } else {
                    Text(output.text)
                        .font(.system(size: 16)).lineSpacing(6)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if let copyError = model.copyErrors[entry.id] {
                    Text(copyError)
                        .font(.system(size: 11))
                        .foregroundStyle(style.muted)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 9)
        .padding(.bottom, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dictionaryView(_ dictionary: TranslationDictionaryEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                dictionaryHeader(dictionary, stacked: false).fixedSize(horizontal: true, vertical: false)
                dictionaryHeader(dictionary, stacked: true)
            }
            ForEach(Array(dictionary.definitions.enumerated()), id: \.offset) { index, definition in
                Text(definition)
                    .font(.system(size: 13))
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.top, index == 0 ? 4 : 0)
            }
            ForEach(Array((dictionary.forms + dictionary.phrases).enumerated()), id: \.offset) { index, item in
                dictionaryDetail(item)
                    .padding(.top, index == 0 ? 4 : 0)
            }
        }
    }

    private func dictionaryHeader(_ dictionary: TranslationDictionaryEntry, stacked: Bool) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                             : AnyLayout(HStackLayout(spacing: 7))
        return layout {
            Text(dictionary.word)
                .font(.system(size: 22, weight: .bold))
                .kerning(-0.66)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(dictionary.pronunciation.enumerated()), id: \.offset) { _, pronunciation in
                Button {
                    translation.pronounce(dictionary.word, language: pronunciation.language)
                } label: {
                    Text("\(pronunciation.label) \(pronunciation.phonetic)")
                }
                .buttonStyle(TranslationControlButtonStyle(mono: true))
                .help(pronunciation.phonetic)
                .accessibilityLabel(uiText("朗读 \(dictionary.word) \(pronunciation.label)", "Read \(dictionary.word) \(pronunciation.label) aloud"))
            }
        }
    }

    private func dictionaryDetail(_ item: TranslationDictionaryEntry.Detail) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(item.label).fontWeight(.bold)
            Text(item.text)
        }
        .font(.system(size: 12))
        .foregroundStyle(style.muted)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }
}

private struct TranslationControlButtonStyle: ButtonStyle {
    enum Kind { case mini, select }
    var kind: Kind = .mini
    var mono = false
    @Environment(\.workspaceTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    private var shape: FoldShape { FoldShape() }

    func makeBody(configuration: Configuration) -> some View {
        let background: Color = kind == .mini && (hovered || configuration.isPressed) ? theme.selection : theme.canvas
        return configuration.label
            .font(.system(size: 12,
                          weight: .medium,
                          design: mono ? .monospaced : .default))
            .lineLimit(mono ? nil : 1)
            .foregroundStyle(theme.ink)
            .padding(.horizontal, kind == .select ? 9 : 8)
            .frame(minWidth: kind == .select ? 94 : nil,
                   minHeight: kind == .select ? 32 : 28,
                   alignment: kind == .select ? .leading : .center)
            .background { if kind == .select { WorkspaceMenuHover() } }
            .background(background, in: shape)
            .overlay {
                shape.strokeBorder(theme.line, lineWidth: 1)
            }
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.54)
            .onHover { hovered = $0 }
    }
}

// MARK: - Source editor

struct NativeTranslationSourceEditor: NSViewRepresentable {
    let text: String
    let entryID: UUID
    let ink: NSColor
    let accent: NSColor
    let placeholderColor: NSColor
    let onRegister: (NSTextView) -> Void
    let onTextChange: (String) -> Bool
    let onLimitChange: (Bool) -> Void
    let onComposingChange: (Bool) -> Void
    var onFocusChange: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite,
              let view = nsView.documentView as? NSTextView,
              let layout = view.layoutManager, let container = view.textContainer else { return nil }
        // Measure only the visible text, including a final blank line after Return.
        layout.ensureLayout(forBoundingRect: CGRect(x: 0, y: 0, width: width, height: 200), in: container)
        let bottom = max(layout.usedRect(for: container).maxY, layout.extraLineFragmentRect.maxY)
        let height = ceil(bottom + 2 * view.textContainerInset.height)
        return CGSize(width: width, height: min(200, max(73, height)))
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = TranslationEditorScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        let textView = NativeTranslationTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 73))
        textView.minSize = NSSize(width: 0, height: 73)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 480, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.lineFragmentPadding = 5
        textView.textContainerInset = NSSize(width: 4, height: 8)
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.delegate = context.coordinator
        textView.onCompositionChange = { [weak coordinator = context.coordinator] composing in
            coordinator?.compositionChanged(composing)
        }
        textView.onFocusChange = { [weak coordinator = context.coordinator] focused in
            coordinator?.focusChanged(focused)
        }
        textView.setAccessibilityLabel(uiText("原文", "Source"))
        scroll.documentView = textView
        context.coordinator.attach(textView)
        context.coordinator.apply(text: text, entryID: entryID, ink: ink, accent: accent,
                                  placeholderColor: placeholderColor, force: true)
        onRegister(textView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.apply(text: text, entryID: entryID, ink: ink, accent: accent,
                                  placeholderColor: placeholderColor, force: false)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NativeTranslationSourceEditor
        private weak var textView: NSTextView?
        private var knownModelText = ""
        private var entryID: UUID?
        private var composing = false
        private var updating = false
        private let undo = UndoManager()

        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        func textView(_ view: NSTextView, shouldChangeTextIn range: NSRange,
                      replacementString replacement: String?) -> Bool {
            guard !updating, let replacement else { return true }
            let limit = HistoryLimits.maximumItemBytes
            let fits = replacement.utf8.count <= limit &&
                (view.string as NSString).replacingCharacters(in: range, with: replacement).utf8.count <= limit
            parent.onLimitChange(!fits)
            return fits
        }

        init(parent: NativeTranslationSourceEditor) {
            self.parent = parent
        }

        func attach(_ textView: NSTextView) {
            self.textView = textView
        }

        func apply(text: String, entryID: UUID, ink: NSColor, accent: NSColor,
                   placeholderColor: NSColor, force: Bool) {
            guard let textView else { return }
            textView.textColor = ink
            textView.font = .systemFont(ofSize: 14)
            textView.insertionPointColor = accent
            if let themed = textView as? NativeTranslationTextView {
                themed.placeholderColor = placeholderColor
                themed.needsDisplay = true
            }
            if entryID != self.entryID {
                self.entryID = entryID
                undo.removeAllActions()
                if composing {
                    composing = false
                    parent.onComposingChange(false)
                }
                knownModelText = text
                replaceText(in: textView, with: text)
                return
            }
            if force {
                knownModelText = text
                replaceText(in: textView, with: text)
                return
            }
            guard !composing, text != knownModelText else { return }
            knownModelText = text
            replaceText(in: textView, with: text)
        }

        private func replaceText(in textView: NSTextView, with text: String) {
            guard textView.string != text else { return }
            updating = true
            if textView.hasMarkedText() { textView.unmarkText() }
            undo.removeAllActions()
            textView.string = text
            updating = false
            textView.needsDisplay = true
            let length = (text as NSString).length
            textView.setSelectedRange(NSRange(location: length, length: 0))
        }

        func textDidChange(_ notification: Notification) {
            guard !updating, let textView else { return }
            let composingNow = textView.hasMarkedText()
            if composingNow != composing {
                composing = composingNow
                parent.onComposingChange(composingNow)
            }
            if !composingNow { commit(textView) }
            textView.needsDisplay = true
        }

        func compositionChanged(_ composing: Bool) {
            guard composing != self.composing else { return }
            self.composing = composing
            parent.onComposingChange(composing)
            if !composing, let textView { commit(textView) }
        }

        private func commit(_ textView: NSTextView) {
            guard !updating, !textView.hasMarkedText() else { return }
            let text = textView.string
            if parent.onTextChange(text) {
                knownModelText = text
                parent.onLimitChange(false)
            } else {
                replaceText(in: textView, with: knownModelText)
                parent.onLimitChange(true)
            }
        }

        func focusChanged(_ focused: Bool) {
            parent.onFocusChange(focused)
        }
    }
}

private final class TranslationEditorScrollView: NSScrollView {
    override func layout() {
        super.layout()
        guard let textView = documentView as? NSTextView else { return }
        if textView.minSize.height != contentSize.height {
            textView.minSize = NSSize(width: 0, height: contentSize.height)
        }
        if abs(textView.frame.width - contentSize.width) > 0.5 {
            var frame = textView.frame
            frame.size.width = contentSize.width
            textView.frame = frame
            invalidateIntrinsicContentSize()
        }
        if textView.frame.height < contentSize.height {
            var frame = textView.frame
            frame.size.height = contentSize.height
            textView.frame = frame
        }
    }
}

final class NativeTranslationTextView: NSTextView {
    var placeholder: String { uiText("输入原文", "Enter text") }
    var placeholderColor: NSColor = .placeholderTextColor
    var onCompositionChange: ((Bool) -> Void)?
    var onFocusChange: ((Bool) -> Void)?

    func cancelComposition(restoring text: String) {
        string = text
        inputContext?.discardMarkedText()
        unmarkText()
        undoManager?.removeAllActions()
    }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result { onFocusChange?(true) }
        return result
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result { onFocusChange?(false) }
        return result
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        onCompositionChange?(hasMarkedText())
        needsDisplay = true
    }

    override func unmarkText() {
        super.unmarkText()
        onCompositionChange?(false)
        needsDisplay = true
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
        onCompositionChange?(hasMarkedText())
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !hasMarkedText() else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 14),
            .foregroundColor: placeholderColor,
        ]
        let padding = textContainer?.lineFragmentPadding ?? 5
        let origin = NSPoint(x: textContainerInset.width + padding, y: textContainerInset.height)
        (placeholder as NSString).draw(at: origin, withAttributes: attributes)
    }
}


/// 保留系统 Apple 翻译的 `translationTask`，界面只负责展示状态和结果。
struct TranslationAppleSessionHost: View {
    @Bindable var model: TranslationModel

    var body: some View {
        Group {
            if let run = model.run(for: .builtIn(.apple)), run.isRunning {
                Color.clear
                    .frame(width: 1, height: 1)
                    .translationTask(
                        source: run.job.source,
                        target: run.job.target,
                        action: Self.translate(run.job, model: model)
                    )
                    .id(run.job.id)
                    .accessibilityHidden(true)
            }
        }
    }

    private nonisolated static func translate(_ job: TranslationJob, model: TranslationModel) -> @Sendable (TranslationSession) async -> Void {
        { session in
            guard !Task.isCancelled, await model.run(for: job.engineID)?.job == job else { return }
            do {
                let response = try await session.translate(job.text)
                await model.complete(job, output: TranslationOutput(text: response.targetText))
            } catch {
                await model.fail(job, error: error)
            }
        }
    }
}
