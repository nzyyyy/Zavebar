import AppKit
import Observation
import Quartz

enum OperationOrigin: Equatable {
    case quickPanel, manager, background
}

struct DeleteRequest: Identifiable {
    let id = UUID()
    let origin: OperationOrigin
    let ids: Set<UUID>
    let permanentIDs: Set<UUID>
    var protectedCount: Int { ids.count - permanentCount }
    var permanentCount: Int { permanentIDs.count }
    let includesFiles: Bool
    var childIDs: Set<UUID> = []
    var childCount: Int { childIDs.count }
    var changed = false
    var clearing: (flag: LibraryStore.Flag, ids: Set<UUID>)?

    var title: String {
        if clearing?.flag == .pinned { return uiText("取消置顶并永久删除？", "Unpin and permanently delete?") }
        if clearing?.flag == .favorite { return uiText("取消收藏并永久删除？", "Remove from favorites and permanently delete?") }
        if permanentCount == 0 { return uiText("将 \(ids.count) 条记录移到最近删除？", "Move \(englishCount(ids.count, "record")) to Recently Deleted?") }
        return protectedCount == 0 ? uiText("永久删除 \(ids.count) 条记录？", "Permanently delete \(englishCount(ids.count, "record"))?") : uiText("删除所选的 \(ids.count) 条记录？", "Delete the \(englishCount(ids.count, "selected record"))?")
    }
    var confirmTitle: String {
        if clearing?.flag == .pinned { return uiText("取消置顶并永久删除", "Unpin and Delete Permanently") }
        if clearing?.flag == .favorite { return uiText("取消收藏并永久删除", "Unfavorite and Delete Permanently") }
        if permanentCount == 0 { return uiText("移到最近删除", "Move to Recently Deleted") }
        return protectedCount == 0 ? uiText("永久删除", "Delete Permanently") : uiText("删除 \(ids.count) 条记录", "Delete \(englishCount(ids.count, "Record"))")
    }
    var message: String {
        if let clearing {
            let selected = permanentIDs.intersection(clearing.ids).count
            return uiText("按当前保留规则，将永久删除所选记录中的 \(selected) 条和其他历史中的 \(permanentCount - selected) 条，包括对应的本地附件。原始引用文件不受影响。此操作无法撤销。", "Your retention rules will permanently delete \(englishCount(selected, "selected record")) and \(englishCount(permanentCount - selected, "other history record")), including local attachments. Original files will be kept. This cannot be undone.")
        }
        var lines: [String] = changed ? [uiText("记录或保护状态已变化，请重新确认。", "Records or protection settings changed. Please confirm again.")] : []
        if childCount > 0 { lines.append(uiText("包含 \(childCount) 条子待办。", "Includes \(englishCount(childCount, "subtask")).")) }
        if permanentCount > 0 { lines.append(uiText("\(permanentCount) 条普通历史将被永久删除，无法恢复。", "\(englishCount(permanentCount, "history record")) will be permanently deleted. This cannot be undone.")) }
        if protectedCount > 0 { lines.append(uiText("\(protectedCount) 条记录将移到最近删除，保留 \(HistoryLimits.trashDays) 天。", "\(englishCount(protectedCount, "record")) will stay in Recently Deleted for \(HistoryLimits.trashDays) days.")) }
        if includesFiles { lines.append(uiText("文件记录只删除 Zavebar 引用，不会删除原文件。", "Only Zavebar references will be removed. Original files will be kept.")) }
        return lines.joined(separator: "\n")
    }
}

@MainActor @Observable
final class AppController: NSResponder, NSWindowDelegate, @preconcurrency QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let statusIcon: NSImage? = {
        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size)
        for name in ["Zavebar-MenuBar", "Zavebar-MenuBar@2x"] {
            guard let url = Bundle.module.url(forResource: name, withExtension: "png"),
                  let data = try? Data(contentsOf: url),
                  let representation = NSBitmapImageRep(data: data) else { continue }
            representation.size = size
            image.addRepresentation(representation)
        }
        guard !image.representations.isEmpty else {
            return FoldIcon.image("square.stack.3d.up", size: 16)
        }
        image.isTemplate = true
        image.accessibilityDescription = "Zavebar"
        return image
    }()

    let store: LibraryStore
    let clipboard: ClipboardMonitor
    @ObservationIgnored lazy var pasteQueue = ClipboardQueue(clipboard: clipboard)
    let settings: AppSettings
    let loginItems: LoginItemSettings
    let hotKey = GlobalHotKey()
    let captureTools: CaptureTools
    let translation: TranslationController
    let temporaryContent: TemporaryContentStore
    let actions: RecordActionService
    @ObservationIgnored let selection = LibrarySelectionModel()
    var mainFilter: LibrarySection? {
        get { selection.mainFilter }
        set { selection.mainFilter = newValue }
    }
    var mainSelectedIDs: Set<UUID> {
        get { selection.mainSelectedIDs }
        set { selection.setSelectedIDs(newValue, visible: mainRecords) }
    }
    var mainSelection: UUID? {
        get { selection.mainSelection }
        set { selection.mainSelection = newValue }
    }
    var mainOptions: LibraryOptions {
        get { selection.mainOptions }
        set { selection.mainOptions = newValue }
    }
    var mainQuery: String {
        get { selection.mainQuery }
        set { selection.mainQuery = newValue }
    }
    var quickFilter: LibrarySection {
        get { selection.quickFilter }
        set {
            selection.quickFilter = newValue
            selection.quickKind = nil
        }
    }
    var quickQuery: String {
        get { selection.quickQuery }
        set { selection.quickQuery = newValue }
    }
    var quickSelection: UUID? {
        get { selection.quickSelection }
        set { selection.quickSelection = newValue }
    }
    var quickDetailID: UUID? {
        get { selection.quickDetailID }
        set { selection.quickDetailID = newValue }
    }
    var isPinned = false
    var pendingDeletion: DeleteRequest?
    /// 刚刚复制成功的记录，让面板在原地（行内/详情页）给出反馈，而不是只闪菜单栏图标。
    var copiedRecordID: UUID?
    private(set) var copyOrigin = OperationOrigin.manager
    @ObservationIgnored private var copyFeedbackTask: Task<Void, Never>?
    @ObservationIgnored private var copyHighlightTask: Task<Void, Never>?
    @ObservationIgnored private var panel: QuickPanel?
    @ObservationIgnored private(set) var quickHost: (any QuickPanelHost)?
    @ObservationIgnored weak var todoReorder: TodoReorder?
    @ObservationIgnored lazy var todoWindows = TodoWindows(controller: self)
    @ObservationIgnored lazy var desktopNotes = DesktopNoteManager(controller: self)
    @ObservationIgnored private var floatingBall: DesktopFloatingBall?
    @ObservationIgnored lazy var windows = WindowCoordinator(controller: self)
    @ObservationIgnored private var previousApplication: NSRunningApplication?
    @ObservationIgnored private let previousChecks = NSMapTable<NSTextView, NSNumber>.weakToStrongObjects()
    @ObservationIgnored private var localKeyMonitor: Any?
    @ObservationIgnored private var cleanupTimer: Timer?
    @ObservationIgnored private var activationObserver: NSObjectProtocol?
    @ObservationIgnored var statusItem: NSStatusItem?
    @ObservationIgnored var onLanguageChange: (() -> Void)?
    @ObservationIgnored var onRestore: ((URL, Int) -> Void)?
    @ObservationIgnored var onPermissionRestart: (() -> Void)?
    @ObservationIgnored var onDockChange: (() -> Void)?
    @ObservationIgnored var onSelectionStart: (() -> Void)?

    init(store: LibraryStore, settings: AppSettings, pasteboard: NSPasteboard = .general,
         clipboardAccess: (() -> ClipboardMonitor.AccessPolicy)? = nil,
         temporaryContent: TemporaryContentStore = TemporaryContentStore(),
         loginItems: LoginItemSettings = LoginItemSettings()) {
        self.loginItems = loginItems
        self.store = store
        self.settings = settings
        self.temporaryContent = temporaryContent
        let clipboard = ClipboardMonitor(store: store, pasteboard: pasteboard, accessPolicy: clipboardAccess)
        self.clipboard = clipboard
        actions = RecordActionService(store: store, clipboard: clipboard, temporaryContent: temporaryContent)
        captureTools = CaptureTools(store: store, clipboard: clipboard, pasteboard: pasteboard)
        translation = TranslationController(settings: settings, clipboard: clipboard)
        super.init()
        captureTools.pins.latestExternal = { [weak self] in
            guard let self else { return nil }
            return [desktopNotes.latestClosed, todoWindows.latestClosed].compactMap { $0 }.max { $0.date < $1.date }
        }
        captureTools.pins.addTextActions = { [weak self] menu, text in
            menu.desktopAction(uiText("转为便签", "Convert to Note")) { [weak self] in
                guard let self, let note = store.newNote() else { return }
                store.updateNote(note, body: text)
                showDesktopNote(note)
            }
            menu.desktopAction(uiText("添加到待办…", "Add to Tasks…")) { [weak self] in self?.todoWindows.add(text: text) }
        }
        store.onPermanentDeletion = { [weak temporaryContent] ids in temporaryContent?.purge(ids) }
        store.currentSurface = { [weak self] in
            guard let self, let window = NSApp?.keyWindow else { return .library }
            if window === panel { return .quick }
            if window.delegate === todoWindows, let surface = todoWindows.surface(for: window) { return surface }
            if let desktop = window as? DesktopNotePanel { return .desktop(desktop.state.id) }
            if window === windows.noteEditorWindow, let id = windows.noteEditorID { return .editor(id) }
            return .library
        }
        store.beforeNotesDeleted = { [weak self] ids in
            guard let self else { return true }
            if let id = quickDetailID, ids.contains(id), !finishQuickEditing() { return false }
            if let id = mainSelection, ids.contains(id), !finishLibraryDraft() { return false }
            if let id = windows.noteEditorID, ids.contains(id), !windows.finishNoteEditorEditing() { return false }
            return desktopNotes.panels.values.allSatisfy { !ids.contains($0.state.id) || $0.inputHost.finishEditing() }
        }
        store.onNotesDeleted = { [weak self] ids in
            guard let self else { return }
            for id in ids {
                desktopNotes.panels[id]?.close()
                if windows.noteEditorID == id { windows.noteEditorWindow?.close() }
            }
        }
        nextResponder = NSApp
        NotificationCenter.default.addObserver(self, selector: #selector(configureFieldEditor(_:)),
            name: NSTextView.didChangeSelectionNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refreshLiquidGlass),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        translation.onManageEngines = { [weak self] engine in self?.openTranslationSettings(engine: engine) }
        captureTools.onCaptureActivityChanged = { [weak self] in
            guard let self else { return }
            if self.captureTools.isSelecting { self.onSelectionStart?() }
            self.translation.isSelectingScreen = self.captureTools.isSelecting
            self.updateDesktopFloatingBall()
        }
        hotKey.onRelease = { [weak self] action in
            if action == .peekPins { self?.captureTools.endPinPeek() }
        }
        hotKey.onPress = { [weak self] action in
            guard let self else { return }
            if let host = windows.settingsHost as? NativeSettingsController, host.window.isKeyWindow,
               host.isRecording, let shortcut = hotKey.registeredShortcut(for: action) {
                host.recordShortcut(shortcut)
                return
            }
            performShortcut(action)
        }
        for action in HotKeyAction.allCases {
            do { try hotKey.register(action, shortcut: settings.shortcut(for: action)) }
            catch { store.notify("\(action.title)\(uiText("：", ": "))\(error.localizedDescription)") }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let consumed = MainActor.assumeIsolated {
                guard let self else { return false }
                return self.handleKey(event) == nil
            }
            return consumed ? nil : event
        }
        cleanupTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.store.cleanup() }
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            guard let processIdentifier = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier,
                  processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            MainActor.assumeIsolated {
                self?.previousApplication = NSRunningApplication(processIdentifier: processIdentifier)
                self?.captureTools.otherApplicationActivated(processIdentifier)
            }
        }
        clipboard.start()
    }

    var quickOptions: LibraryOptions { LibraryOptions(kind: selection.quickKind) }
    var quickRecords: [LibraryRecord] { store.visibleRecords(query: quickQuery, filter: quickFilter, options: quickOptions) }
    var mainRecords: [LibraryRecord] { store.visibleRecords(query: mainQuery, filter: mainFilter ?? .all, options: mainOptions) }
    var quickDetail: LibraryRecord? {
        guard let quickDetailID else { return nil }
        return store.records.first { $0.id == quickDetailID && $0.deletedAt == nil }
    }

    required init?(coder: NSCoder) { return nil }

    func finishLibraryDraft() -> Bool {
        guard let host = windows.libraryHost as? NativeLibraryController, host.hasDraft else { return true }
        return host.finishEditing()
    }

    func flushNoteEditors() -> Bool {
        guard quickHost?.finishEditing() != false,
              windows.libraryHost?.finishEditing() != false,
              windows.finishNoteEditorEditing(),
              todoWindows.finishEditing(),
              desktopNotes.panels.values.allSatisfy({ $0.inputHost.finishEditing() }) else { return false }
        return store.flush()
    }

    @objc private func configureFieldEditor(_ notification: Notification) {
        guard let editor = notification.object as? NSTextView, editor.isFieldEditor else { return }
        switch editor.contentType {
        case .zavebarSearch, .zavebarSetting, .zavebarAnnotation:
            if previousChecks.object(forKey: editor) == nil {
                previousChecks.setObject(NSNumber(value: editor.enabledTextCheckingTypes), forKey: editor)
            }
            editor.disableAutomaticEditing()
        default:
            // AppKit reuses the same field editor for search and note titles.
            if let checks = previousChecks.object(forKey: editor) {
                previousChecks.removeObject(forKey: editor)
                editor.enabledTextCheckingTypes = checks.uint64Value
            }
        }
    }

    func stop() {
        NotificationCenter.default.removeObserver(self, name: NSTextView.didChangeSelectionNotification, object: nil)
        NSWorkspace.shared.notificationCenter.removeObserver(self,
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        captureTools.pins.prepareForShutdown()
        todoWindows.stop()
        desktopNotes.stop()
        store.imageOCR.cancelAll()
        savePanelFrame()
        translation.stop()
        hotKey.stop()
        captureTools.onCaptureActivityChanged = nil
        floatingBall?.hide()
        floatingBall = nil
        captureTools.stop()
        pasteQueue.close()
        clipboard.stop()
        cleanupTimer?.invalidate()
        copyFeedbackTask?.cancel()
        copyHighlightTask?.cancel()
        temporaryContent.cleanup()
        windows.closeAll()
        quickHost?.close()
        quickHost = nil
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor) }
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
    }

    func handleKey(_ event: NSEvent) -> NSEvent? {
        if event.keyCode == 53, let todoReorder {
            todoReorder.cancelled = true
            return nil
        }
        let responder = NSApp.keyWindow?.firstResponder
        if (responder as? NSTextView)?.hasMarkedText() == true { return event }
        if translation.isKey {
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if let host = translation.nativeHost, host.languagePicker != nil {
                if event.keyCode == 53 && modifiers.isEmpty { host.languagePicker = nil; return nil }
                return event
            }
            if translation.isComposing, [36, 76, 53].contains(event.keyCode) { return event }
            if event.keyCode == 53, modifiers.isEmpty { translation.dismiss(); return nil }
            if [36, 76].contains(event.keyCode), modifiers.isEmpty, responder is NativeTranslationTextView {
                if !event.isARepeat { translation.submit() }
                return nil
            }
            return event
        }
        if event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "f", let key = NSApp.keyWindow {
            let host: (any QuickSearchHost)? = key === windows.mainWindow ? windows.libraryHost as? QuickSearchHost
                : key === panel && quickDetail == nil ? quickHost as? QuickSearchHost : nil
            if let field = host?.searchField, field.window === key {
                field.selectText(nil)
                return nil
            }
        }
        if [36, 49, 76].contains(event.keyCode), store.hasFocusedNotice { return event }
        let isEditingText = responder is NSTextView || responder is NSTextField
        if NSApp.keyWindow === windows.mainWindow, windows.libraryHost?.isEditingText == true { return event }
        if NSApp.keyWindow === panel, quickHost?.isEditingText == true { return event }
        if NSApp.keyWindow === panel {
            if (responder as? NSTextView)?.delegate is TodoEditor.Field { return event }
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if quickFilter == .todos, quickDetail == nil {
                guard !isEditingText else { return event }
                if selection.handleTodoKey(event, quick: true) { return nil }
                guard modifiers.isEmpty else { return event }
                if event.keyCode == 53 { closeQuickPanel(); return nil }
                if [36, 76].contains(event.keyCode), let id = quickSelection, selection.quickTodoIDs.contains(id),
                   let record = store.records.first(where: { $0.id == id && $0.kind == .todo && $0.deletedAt == nil }) {
                    showQuickDetail(record)
                    return nil
                }
                return event
            }
            if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "c",
               !isEditingText, quickDetail == nil, let quickHost {
                if !event.isARepeat { quickHost.withHoveredRecord { $0.copyQuickRecord($1) } }
                return nil
            }
            guard modifiers.subtracting(.shift).isEmpty else { return event }
            if isEditingText, event.keyCode == 53 {
                if let text = responder as? NoteTextView, text.isResizingImage || text.hasSelectedImage { return event }
                panel?.makeFirstResponder(nil)
                return nil
            }
            if let detail = quickDetail {
                if event.keyCode == 53 {
                    if let textView = responder as? NoteTextView, textView.isResizingImage || textView.hasSelectedImage { return event }
                    closeQuickDetail()
                    return nil
                }
                if event.keyCode == 49, !isEditingText, canPreview(detail) {
                    preview(detail, origin: .quickPanel)
                    return nil
                }
                return event
            }
            if !isEditingText, modifiers.isEmpty, let native = quickHost as? NativeQuickPanelController,
               native.navigate(event.keyCode) { return nil }
            switch event.keyCode {
            case 53: closeQuickPanel(); return nil
            case 49:
                if !isEditingText, let quickHost {
                    if !event.isARepeat { quickHost.withHoveredRecord { $0.preview($1, origin: .quickPanel) } }
                    return nil
                }
                return event
            default: return event
            }
        }
        if NSApp.keyWindow === windows.mainWindow, !isEditingText,
           let native = windows.libraryHost as? NativeLibraryController, native.handleKey(event) {
            return nil
        }
        if NSApp.keyWindow === windows.mainWindow, mainFilter != .trash, mainSelectedIDs.count == 1, event.keyCode == 49, !isEditingText,
           let record = store.records.first(where: { $0.id == mainSelection }), canPreview(record) {
            preview(record, origin: .manager)
            return nil
        }
        return event
    }

    func toggleQuickPanel() {
        if panel?.isVisible == true { closeQuickPanel(); return }
        showQuickPanel()
    }

    var shouldShowDockIcon: Bool {
        settings.dockMode.showsIcon(hasWindow: windows.hasDockWindow,
                                    hasMinimizedPreview: captureTools.hasMinimizedPreview)
    }

    func setInterfaceLanguage(_ language: AppLanguage) {
        guard language != settings.interfaceLanguage else { return }
        settings.interfaceLanguage = language
        AppLanguage.current.preference = language
        windows.settingsHost?.window.title = uiText("设置", "Settings")
        refreshStatusIcon()
        translation.refreshLanguage()
        floatingBall?.refreshLanguage()
        captureTools.refreshLanguage()
        onLanguageChange?()
    }

    func setDockMode(_ mode: DockMode) {
        settings.dockMode = mode
        onDockChange?()
    }

    func setSidebarVisible(_ visible: Bool) {
        guard visible != settings.sidebarVisible, store.flush() else { return }
        settings.sidebarVisible = visible
    }

    func setLiquidGlass(_ enabled: Bool) {
        settings.liquidGlassEnabled = enabled
        refreshLiquidGlass()
    }

    @objc private func refreshLiquidGlass() {
        captureTools.applyWorkspaceTheme()
        windows.libraryHost?.applyTheme(settings.workspaceTheme)
        windows.settingsHost?.applyTheme(settings.workspaceTheme)
        floatingBall?.applyWorkspaceTheme(settings.workspaceTheme, glass: settings.liquidGlassEnabled)
    }

    func changeWorkspaceTheme(_ theme: WorkspaceTheme) {
        guard theme != settings.workspaceTheme else { return }
        settings.workspaceTheme = theme
        windows.applyTheme(theme)
        todoWindows.apply(theme)
        for panel in desktopNotes.panels.values { theme.apply(to: panel) }
        panel?.applyWorkspaceTheme(theme)
        translation.applyWorkspaceTheme()
        captureTools.applyWorkspaceTheme()
        floatingBall?.applyWorkspaceTheme(theme, glass: settings.liquidGlassEnabled)
    }

    func showQuickPanel() {
        if panel?.isVisible == true {
            if panel?.ignoresMouseEvents == false { panel?.makeKeyAndOrderFront(nil) }
            return
        }
        let savedFrame = QuickPanel.savedFrame(in: settings.defaults)
        if let application = NSWorkspace.shared.frontmostApplication, application.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApplication = application
        }
        if panel == nil {
            let window = QuickPanel.makeWindow()
            window.delegate = self
            window.nextResponder = self
            let native = NativeQuickPanelController(controller: self, panel: window)
            quickHost = native
            native.install()
            window.applyWorkspaceTheme(settings.workspaceTheme)
            panel = window
            if savedFrame == nil { positionPanel() }
        }
        if quickDetail == nil { quickSelection = nil }
        if let panel {
            let fallback = statusItem?.button?.window?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
                ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            panel.setFrame(QuickPanel.constrainedFrame(savedFrame ?? panel.frame, visibleFrames: NSScreen.screens.map(\.visibleFrame), fallback: fallback), display: false)
        }
        quickHost?.show()
        savePanelFrame()
    }

    private func positionPanel() {
        guard let panel else { return }
        if let button = statusItem?.button, let window = button.window {
            let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
            let screen = window.screen ?? NSScreen.main
            let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let x = min(visible.maxX - panel.frame.width - 10, max(visible.minX + 10, anchor.midX - panel.frame.width / 2))
            panel.setFrameOrigin(NSPoint(x: x, y: visible.maxY - panel.frame.height - 8))
        } else { panel.center() }
    }

    func finishQuickEditing() -> Bool {
        quickHost?.finishEditing() ?? true
    }

    @discardableResult
    func closeQuickPanel(returnFocus: Bool = true) -> Bool {
        guard finishQuickEditing() else { return false }
        panel?.makeFirstResponder(nil)
        quickHost?.flushPendingNote()
        guard store.flush() else { return false }
        savePanelFrame()
        quickHost?.hide()
        if returnFocus, let previousApplication, previousApplication.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApplication.activate()
        }
        return true
    }

    func activateFromQuick(_ record: LibraryRecord) {
        if record.kind == .note { showQuickDetail(record) }
        else if copy(record, origin: .quickPanel), !isPinned {
            closeQuickPanel()
            // 面板随即关闭，只能在菜单栏补一次确认。
            flashCopyConfirmation()
        }
    }

    @discardableResult
    func copy(_ record: LibraryRecord, pathsOnly: Bool = false, origin: OperationOrigin = .manager) -> Bool {
        guard actions.copy(record, pathsOnly: pathsOnly) else { return false }
        if pathsOnly {
            store.notify(uiText("已复制路径", "Path copied"), level: .success, surface: origin == .quickPanel ? .quick : .library)
        } else { markCopied(record, origin: origin) }
        if panel?.isVisible != true && windows.mainWindow?.isVisible != true { flashCopyConfirmation() }
        return true
    }

    func copyQuickRecord(_ record: LibraryRecord) {
        copyRecordContents(record, origin: .quickPanel)
    }

    func copyRecordContents(_ record: LibraryRecord, origin: OperationOrigin) {
        guard record.deletedAt == nil else { return }
        guard record.kind == .note else {
            _ = copy(record, origin: origin)
            return
        }
        guard !record.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            store.notify(uiText("便签没有可复制的正文", "No note text to copy"), level: .warning, surface: origin == .quickPanel ? .quick : .library)
            return
        }
        do {
            try actions.copyTextWithoutHistory(record.body)
            markCopied(record, origin: origin)
        } catch { store.report(error, record: record) }
    }

    private func markCopied(_ record: LibraryRecord, origin: OperationOrigin) {
        copyOrigin = origin
        copiedRecordID = record.id
        copyHighlightTask?.cancel()
        copyHighlightTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1_200)) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.copiedRecordID = nil
        }
    }

    private static let pausedIcon: NSImage = {
        let base = statusIcon
        let image = NSImage(size: NSSize(width: 18, height: 16), flipped: false) { _ in
            base?.draw(in: NSRect(x: 0, y: 1, width: 15, height: 15))
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSBezierPath(roundedRect: NSRect(x: 9, y: -1, width: 10, height: 11), xRadius: 2, yRadius: 2).addClip()
            NSRect(x: 9, y: 0, width: 9, height: 10).fill(using: .clear)
            NSColor.black.setFill()
            for x in [CGFloat(11), 15] {
                NSBezierPath(roundedRect: NSRect(x: x, y: 0, width: 2, height: 8), xRadius: 0.6, yRadius: 0.6).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }()

    func refreshStatusIcon() {
        guard let button = statusItem?.button else { return }
        let label = clipboard.pauseLabel
        button.image = label == nil ? Self.statusIcon : Self.pausedIcon
        let shortcut = hotKey.registeredShortcut(for: .quickPanel)
        button.toolTip = label ?? (uiText("打开快捷面板", "Open Quick Panel") + (shortcut.map { " · " + $0.label } ?? ""))
        button.setAccessibilityLabel(label.map { "Zavebar · " + $0 } ?? "Zavebar")
    }

    func flashCopyConfirmation() {
        guard clipboard.pause == .none else { return }
        copyFeedbackTask?.cancel()
        guard let button = statusItem?.button else { return }
        button.image = FoldIcon.image("checkmark", size: 16)
        copyFeedbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(900)) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            refreshStatusIcon()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === panel {
            if captureTools.isSelecting || windows.notePreviewWindow?.isVisible == true { return }
            guard window.attachedSheet == nil, finishQuickEditing() else { return }
            quickHost?.flushPendingNote()
            window.makeFirstResponder(nil)
            if !isPinned, store.flush() {
                savePanelFrame()
                quickHost?.hide()
            }
        }
    }

    private func savePanelFrame() {
        guard let panel else { return }
        settings.defaults.set(NSStringFromRect(panel.frame), forKey: QuickPanel.frameKey)
    }

    func windowDidMove(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === panel, window.isVisible else { return }
        savePanelFrame()
    }

    func windowDidResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === panel, window.isVisible, !window.inLiveResize else { return }
        savePanelFrame()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === panel else { return }
        savePanelFrame()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === panel, !finishQuickEditing() { return false }
        if sender === windows.noteEditorWindow, !windows.finishNoteEditorEditing() { return false }
        if sender === windows.notePreviewWindow { return true }
        sender.makeFirstResponder(nil)
        return store.flush()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        windows.windowWillClose(window)
    }

    func showManager() {
        guard closeQuickPanel(returnFocus: false) else { return }
        windows.showManager()
    }

    func showSettings(imageOCR: Bool = false) {
        guard closeQuickPanel(returnFocus: false) else { return }
        windows.showSettings(page: imageOCR ? .imageOCR : nil)
    }

    /// 翻译引擎管理页面；模型和凭据编辑仍打开原生安全表单。
    func openTranslationSettings(engine: TranslationEngineID? = nil) {
        guard closeQuickPanel(returnFocus: false) else { return }
        windows.showSettings(page: .engines, engine: engine)
    }

    func newNote(origin: OperationOrigin = .quickPanel) {
        guard (origin == .manager ? finishLibraryDraft() : finishQuickEditing()), let record = store.newNote() else { return }
        revealNote(record, origin: origin)
    }

    func convertToNote(_ source: LibraryRecord, origin: OperationOrigin) {
        guard origin != .manager || finishLibraryDraft(), let record = store.makeNote(from: source) else { return }
        store.notify(uiText("已转为便签，原记录已保留", "Note created. Original kept."), level: .success)
        revealNote(record, origin: origin)
    }

    private func revealNote(_ record: LibraryRecord, origin: OperationOrigin) {
        switch origin {
        case .quickPanel, .background:
            quickFilter = .notes
            quickQuery = ""
            showQuickDetail(record)
        case .manager:
            _ = store.flush()
            showManager()
            mainFilter = .notes
            mainOptions = .init()
            mainQuery = ""
            mainSelection = record.id
        }
    }

    func editNote(_ record: LibraryRecord, origin: OperationOrigin) {
        switch origin {
        case .quickPanel, .background:
            showQuickDetail(record)
        case .manager:
            guard finishLibraryDraft(), store.flush() else { return }
            mainSelection = record.id
        }
    }

    func revealInLibrary(_ record: LibraryRecord) {
        guard finishLibraryDraft(), closeQuickPanel(returnFocus: false) else { return }
        let section: LibrarySection = record.kind == .note ? .notes : .todos
        if let host = windows.libraryHost as? NativeLibraryController, !host.setFilter(section) { return }
        mainFilter = section
        mainOptions = .init(todoStatus: .all)
        mainQuery = ""
        mainSelection = record.id
        windows.showManager()
    }

    func showDesktopNote(_ record: LibraryRecord) {
        guard record.kind == .note, record.deletedAt == nil else { return }
        if windows.noteEditorID == record.id {
            guard windows.finishNoteEditorEditing(), store.flush() else { return }
            windows.noteEditorWindow?.close()
        }
        guard store.flush() else { return }
        desktopNotes.show(record)
    }

    /// 富文本便签专用原生编辑器。
    func openNoteEditor(_ record: LibraryRecord) {
        guard record.kind == .note, record.deletedAt == nil else { return }
        if desktopNotes.panels[record.id] != nil {
            showDesktopNote(record)
            return
        }
        windows.openNoteEditor(record)
    }

    func reconcileMainSelection() {
        selection.reconcile(visible: mainRecords)
    }

    /// 内容库的单击/⌘/Shift 多选入口。
    func selectRecord(_ id: UUID, extending: Bool = false, toggling: Bool = false) {
        let filter = mainFilter ?? .all
        selection.select(id, extending: extending, toggling: toggling, visible: mainRecords) { id in
            store.records.contains { $0.id == id && $0.matches(mainQuery, filter: filter, options: mainOptions) }
        }
    }

    var isManagerKey: Bool { windows.mainWindow?.isKeyWindow == true }
    var isQuickPanelPresented: Bool {
        panel?.isVisible == true && panel?.ignoresMouseEvents == false && quickHost?.isPresented == true
    }

    func newNoteFromMenu() {
        newNote(origin: isManagerKey ? .manager : .quickPanel)
    }

    func addFilesFromMenu() {
        chooseFiles(origin: isManagerKey ? .manager : .background)
    }

    func showQuickDetail(_ record: LibraryRecord) {
        guard finishQuickEditing(), record.deletedAt == nil else { return }
        panel?.makeFirstResponder(nil)
        guard store.flush() else { return }
        if record.kind == .note, settings.autoPinNotes { isPinned = true }
        (quickHost as? NativeQuickPanelController)?.rememberPosition()
        quickSelection = record.id
        quickDetailID = record.id
        showQuickPanel()
    }

    func closeQuickDetail() {
        guard quickDetailID != nil else { return }
        if quickDetail != nil {
            guard finishQuickEditing() else { return }
            panel?.makeFirstResponder(nil)
            guard store.flush() else { return }
        }
        quickDetailID = nil
        quickSelection = nil
        panel?.makeFirstResponder(nil)
    }

    func changeHotKey(_ combination: HotKeyCombination, for action: HotKeyAction = .quickPanel) -> Bool {
        do {
            try hotKey.register(action, shortcut: combination)
            if action == .peekPins { captureTools.endPinPeek() }
            settings.setShortcut(combination, for: action)
            if action == .quickPanel { refreshStatusIcon() }
            NSApp?.mainMenu?.items.first?.submenu?.update()
            return true
        } catch { return false }
    }

    func performShortcut(_ action: HotKeyAction, sourceApplication: NSRunningApplication? = nil) {
        guard action == .screenshot || !captureTools.isSelecting else { return }
        switch action {
        case .newTodo: todoWindows.add()
        case .quickPanel: toggleQuickPanel()
        case .screenshot: captureTools.begin()
        case .pinClipboard: captureTools.pinClipboard()
        case .restorePin: captureTools.restoreLastPin()
        case .peekPins: captureTools.beginPinPeek()
        case .translateInput, .translateClipboard, .translateSelection:
            let frontmost = sourceApplication ?? NSWorkspace.shared.frontmostApplication
            let source = frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : frontmost
            let origin: TranslationOrigin = action == .translateInput ? .input : (action == .translateClipboard ? .clipboard : .selection)
            if panel?.isVisible == true, !closeQuickPanel(returnFocus: false) { return }
            let anchor = statusItem?.button.flatMap { button in button.window?.convertToScreen(button.convert(button.bounds, to: nil)) }
            translation.open(origin, from: source, menuAnchor: anchor)
        }
    }

    func setDesktopFloatingBallEnabled(_ enabled: Bool) {
        settings.desktopFloatingBallEnabled = enabled
        updateDesktopFloatingBall()
    }

    func updateDesktopFloatingBall() {
        guard settings.desktopFloatingBallEnabled else {
            floatingBall?.hide()
            floatingBall = nil
            return
        }
        if captureTools.isCapturing {
            floatingBall?.hide()
        } else {
            if floatingBall == nil {
                let ball = DesktopFloatingBall(defaults: settings.defaults)
                ball.applyWorkspaceTheme(settings.workspaceTheme, glass: settings.liquidGlassEnabled)
                ball.onAction = { [weak self] in self?.performShortcut($0) }
                ball.canDelayCapture = { [weak self] in self?.captureTools.isCapturing == false }
                ball.onDrop = { [weak self] in self?.captureTools.pinDrop($0) == true }
                floatingBall = ball
            }
            floatingBall?.show()
        }
    }
}
