import AppKit
import SwiftUI

final class LibraryWindow: NSWindow {
    weak var draggingGrip: VaultGrip.Handle?

    override func resignKey() {
        draggingGrip?.cancel()
        super.resignKey()
    }

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let accepted = super.makeFirstResponder(responder)
        if let host = delegate as? NativeLibraryController {
            host.searchFocused = host.searchField?.currentEditor() != nil
        }
        return accepted
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53, let draggingGrip {
            draggingGrip.cancel()
            return
        }
        if let host = delegate as? NativeLibraryController {
            host.dismissSearchIfNeeded(event)
            if host.showingVault, [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel].contains(event.type) {
                host.vault.activity()
                if event.type == .keyDown, host.vault.file != nil, host.vault.draft == nil,
                   host.vault.restoring == nil, [125, 126].contains(event.keyCode),
                   event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty,
                   (firstResponder as? NSTextView)?.hasMarkedText() != true {
                    host.vault.navigate(by: event.keyCode == 125 ? 1 : -1)
                    return
                }
            }
        }
        super.sendEvent(event)
    }
}

/// 内容库的原生宿主：管理窗口、观察资料库状态并执行内容库动作。
@MainActor @Observable
final class NativeLibraryController: NSObject, LibraryWindowHost, NSWindowDelegate, NoteDetailHost, QuickSearchHost {
    let controller: AppController
    let recordMenu = RecordMenu()
    let favoriteDrop = FavoriteDropTarget()
    let window: NSWindow
    let vault: VaultSession
    private(set) var showingVault = false

    private(set) var pinCount = 0
    private(set) var rows: [LibraryRecord] = []
    private(set) var counts: [LibrarySection: Int] = [:]
    var hovered: UUID?
    private(set) var keyboardTarget: UUID?
    @ObservationIgnored private var lastRevision = -1
    @ObservationIgnored private var lastOptions = LibraryOptions()
    private var checkingTrash = false
    var trashSelection: UUID? { currentFilter == .trash ? selectedID : nil }
    var checkedTrashIDs: Set<UUID> { currentFilter == .trash ? multiIDs : [] }
    var pendingPurge: Set<UUID>?
    var searchFocused = false
    var searchTooLong = false
    @ObservationIgnored weak var searchField: QuickInput.Field?
    @ObservationIgnored weak var titleField: QuickInput.Field?
    @ObservationIgnored weak var editor: NoteTextView?
    @ObservationIgnored weak var listScroll: NSScrollView?
    private var previousQuery = ""
    private var previousFilter = LibrarySection.all
    private var observation: ViewObservation?

    static let railGroups: [[LibrarySection]] = [
        [.clipboard, .notes, .todos, .collection], [.favorites, .all], [.trash]
    ]

    init(controller: AppController, vaultAccess: VaultAccess = .init()) {
        self.controller = controller
        vault = VaultSession(controller: controller, access: vaultAccess)
        window = LibraryWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1110, height: 594),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init()
        window.title = "Zavebar"
        window.configureFoldTitlebar()
        window.isMovableByWindowBackground = true
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.minSize = NSSize(width: 900, height: 520)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.nextResponder = controller
        applyTheme(controller.settings.workspaceTheme)
        window.center()
        install()
    }

    private func install() {
        let host = LibraryHostingView(rootView: NativeLibraryView(model: self))
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.themeProvider = { [weak controller] in controller?.settings.workspaceTheme ?? .native }
        host.registerForDraggedTypes(AppController.libraryDropTypes)
        window.contentView = host
        observation = ViewObservation(read: { [weak self] in
            guard let self else { return }
            _ = controller.store.records
            _ = controller.store.revision
            _ = controller.mainFilter
            _ = controller.mainOptions
            _ = controller.mainQuery
        }, onChange: { [weak self] in
            guard let self, window.isVisible else { return }
            refresh()
        })
        observation?.start()
    }

    // MARK: - LibraryWindowHost

    var isEditingText: Bool { showingVault } // Suppress ordinary library shortcuts in the vault.
    var currentQuery: String { controller.mainQuery }

    func show(onPresented: ((Bool) -> Void)? = nil) {
        guard !controller.captureTools.isSelecting else { onPresented?(false); return }
        refresh()
        controller.windows.willPresentDockWindow(window)
        WindowCoordinator.bringForward(window)
        window.makeFirstResponder(nil)
        onPresented?(window.isVisible)
    }

    func close() {
        vault.lock()
        observation = nil
        window.delegate = nil
        window.contentView = nil
        window.close()
    }

    func applyTheme(_ theme: WorkspaceTheme) {
        theme.applyShell(to: window, glass: controller.settings.liquidGlassEnabled)
    }

    // MARK: - Window delegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard finishEditing() else { return false }
        sender.makeFirstResponder(nil)
        return controller.store.flush()
    }

    func windowWillClose(_ notification: Notification) {
        vault.lock()
        controller.windows.windowWillClose(window)
    }

    func windowDidMiniaturize(_ notification: Notification) {
        vault.lock()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        window.clearAutomaticControlFocus()
    }

    func windowDidResignKey(_ notification: Notification) {
        if showingVault { vault.revealed = nil; return }
        _ = finishEditing()
    }

    func finishEditing() -> Bool {
        if showingVault, vault.draft != nil {
            let alert = NSAlert()
            alert.messageText = uiText("放弃未保存的保险箱修改？", "Discard unsaved vault changes?")
            alert.addButton(withTitle: uiText("继续编辑", "Keep editing"))
            alert.addButton(withTitle: uiText("放弃修改", "Discard"))
            guard alert.runModal() == .alertSecondButtonReturn else { return false }
            vault.edit(nil)
        }
        guard commitDraft(in: window) else { return false }
        return controller.store.flush()
    }

    // MARK: - State

    var currentFilter: LibrarySection { controller.mainFilter ?? .all }
    var options: LibraryOptions { controller.mainOptions }

    var selectedID: UUID? {
        controller.mainSelection
    }

    var selectedRecord: LibraryRecord? {
        guard let id = selectedID else { return nil }
        return rows.first { $0.id == id }
    }

    var multiIDs: Set<UUID> {
        let ids = controller.mainSelectedIDs
        return ids.count > 1 || (currentFilter == .trash && checkingTrash) ? ids : []
    }

    var batch: LibraryBatch? {
        let ids = multiIDs
        guard !ids.isEmpty else { return nil }
        let records = rows.filter { ids.contains($0.id) }
        guard records.count == ids.count else { return nil }
        return LibraryBatch(records, trash: currentFilter == .trash)
    }

    var allTrashChecked: Bool {
        !rows.isEmpty && rows.allSatisfy { checkedTrashIDs.contains($0.id) }
    }

    var hasScope: Bool { options.source != .all || options.favoritesOnly }

    var searchPrompt: String {
        currentFilter == .all && hasScope ? uiText("搜索筛选结果", "Search filtered records") : currentFilter.searchPrompt
    }

    func count(for filter: LibrarySection) -> Int { counts[filter] ?? 0 }

    func record(_ id: UUID) -> LibraryRecord? {
        controller.store.records.first { $0.id == id }
    }

    func active(_ id: UUID) -> LibraryRecord? {
        record(id).flatMap { $0.deletedAt == nil ? $0 : nil }
    }

    func refresh() {
        let filter = currentFilter
        let changedScope = previousQuery != controller.mainQuery || previousFilter != filter || lastOptions != options
        guard changedScope || lastRevision != controller.store.revision else { return }
        let onlyMovedTodo = !changedScope && controller.store.lastTodoMoveRevision == controller.store.revision
            && lastRevision &+ 1 == controller.store.revision
        let next = onlyMovedTodo && filter != .todos ? rows : controller.mainRecords
        if hasDraft, let id = controller.mainSelection, !next.contains(where: { $0.id == id }) {
            guard finishEditing() else { return }
        }
        lastRevision = controller.store.revision
        lastOptions = options
        pinCount = filter == .trash ? 0 : next.prefix { $0.pinnedAt != nil }.count
        rows = next
        if changedScope {
            checkingTrash = false
            controller.mainSelection = selectedID
        } else if checkingTrash && !rows.contains(where: { controller.mainSelectedIDs.contains($0.id) }) {
            checkingTrash = false
        }
        controller.selection.reconcile(visible: rows)
        if onlyMovedTodo {
            let query = controller.mainQuery
            let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
            counts[.todos] = controller.store.orderedTodos.filter {
                $0.completedAt == nil && (query.isEmpty ? $0.todoParentID == nil : $0.containsText(needle))
            }.count
        } else {
            counts = Self.filterCounts(store: controller.store, query: controller.mainQuery)
        }
        if changedScope {
            keyboardTarget = nil
            previousQuery = controller.mainQuery
            previousFilter = filter
            hovered = nil
            if let scroll = listScroll {
                let clip = scroll.contentView
                clip.scroll(to: .zero)
                scroll.reflectScrolledClipView(clip)
            }
        }
    }

    private static func filterCounts(store: LibraryStore, query: String) -> [LibrarySection: Int] {
        var result: [LibrarySection: Int] = [:]
        for record in store.searchCandidates(query) {
            if record.deletedAt != nil {
                result[.trash, default: 0] += 1
                continue
            }
            result[.all, default: 0] += 1
            if record.completedAt == nil, record.todoParentID == nil || !query.isEmpty {
                result[record.section, default: 0] += 1
            }
            if record.isFavorite { result[.favorites, default: 0] += 1 }
        }
        return result
    }

    // MARK: - Search, filters and selection

    func showVault() {
        guard !showingVault, finishEditing() else { return }
        showingVault = true
    }

    func performSearch(_ query: String) { search(query) }

    func search(_ query: String) {
        searchTooLong = query.utf8.count > 2_000
        guard !searchTooLong else { return }
        guard controller.finishLibraryDraft(), controller.store.flush() else { return }
        controller.mainQuery = query
        refresh()
    }

    @discardableResult
    func setFilter(_ filter: LibrarySection) -> Bool {
        if showingVault {
            guard finishEditing() else { return false }
            vault.lock()
            showingVault = false
        }
        guard controller.finishLibraryDraft(), controller.store.flush() else { return false }
        controller.mainOptions = .init()
        controller.mainFilter = filter
        refresh()
        return true
    }

    @discardableResult
    func setKind(_ kind: RecordKind?) -> Bool {
        var next = options
        next.kind = kind
        return applyScope(next)
    }

    @discardableResult
    func applyScope(_ options: LibraryOptions) -> Bool {
        guard controller.finishLibraryDraft(), controller.store.flush() else { return false }
        controller.mainOptions = options
        refresh()
        return true
    }

    @discardableResult
    func select(_ id: UUID, shift: Bool = false, command: Bool = false) -> Bool {
        guard finishEditing() else { return false }
        refresh()
        guard rows.contains(where: { $0.id == id }) else { return false }
        keyboardTarget = nil
        controller.selection.select(id, extending: shift, toggling: command, visible: rows) { _ in true }
        checkingTrash = currentFilter == .trash && (shift || command) && !controller.mainSelectedIDs.isEmpty
        return true
    }

    func clearSelection() {
        guard finishEditing() else { return }
        keyboardTarget = nil
        checkingTrash = false
        controller.selection.clearSelection()
    }

    func toggleTrashCheck(_ id: UUID, checked: Bool) {
        guard currentFilter == .trash, checked != checkedTrashIDs.contains(id) else { return }
        if checkedTrashIDs.isEmpty {
            guard select(id) else { return }
            checkingTrash = true
        } else {
            select(id, command: true)
        }
    }

    func selectAll() {
        guard finishEditing() else { return }
        refresh()
        guard !rows.isEmpty else { return }
        controller.selection.setSelectedIDs(Set(rows.map(\.id)), visible: rows)
        checkingTrash = currentFilter == .trash
    }

    func toggleTrashAll(_ all: Bool) {
        if all { selectAll() } else { clearSelection() }
    }

    func prepareContextMenu(for id: UUID) -> Bool {
        refresh()
        if multiIDs.contains(id) { return rows.contains { $0.id == id } }
        return select(id)
    }

    func showContextMenu(for id: UUID) {
        guard prepareContextMenu(for: id), let record = record(id) else { return }
        if let batch {
            if let command = recordMenu.chooseCommand(in: recordMenu.makeMenu(for: batch)) {
                perform(command, batch: batch)
            }
        } else if multiIDs.isEmpty {
            let deleted = record.deletedAt
            let pinnedAt = record.pinnedAt
            let favorite = record.isFavorite
            guard let command = recordMenu.chooseCommand(for: record) else { return }
            refresh()
            guard selectedID == id, multiIDs.isEmpty, let current = self.record(id),
                  current.deletedAt == deleted, current.isFavorite == favorite, current.pinnedAt == pinnedAt else { return }
            perform(command, id: id)
        }
    }

    func perform(_ command: RecordMenu.Command, batch snapshot: LibraryBatch) {
        refresh()
        guard batch == snapshot else {
            controller.store.notify(uiText("选择或记录状态已变化，请重新操作。", "Selection or record changed. Try again."), level: .warning, surface: .library)
            return
        }
        switch command {
        case .enqueue where snapshot.canQueue:
            controller.pasteQueue.show(adding: rows.filter { snapshot.ids.contains($0.id) }.map(\.body))
        case .delete: delete(snapshot.ids)
        case .pinToTop where !snapshot.trash: setPinned(snapshot.ids, snapshot.pinned != snapshot.ids)
        case .star where !snapshot.trash: toggleFavorite(snapshot.ids)
        case .restore where snapshot.trash: restore(snapshot.ids)
        default: break
        }
    }

    // MARK: - Actions

    func copy(_ id: UUID) {
        guard multiIDs.isEmpty, let record = active(id) else { return }
        controller.copyRecordContents(record, origin: .manager)
    }

    func copySelected() {
        guard multiIDs.isEmpty, let id = selectedID, let record = active(id) else { return }
        controller.copyRecordContents(record, origin: .manager)
    }

    private func setPinned(_ ids: Set<UUID>, _ value: Bool) {
        guard controller.finishLibraryDraft() else { return }
        controller.setFlag(.pinned, ids: ids, value: value, origin: .manager)
        refresh()
    }

    func toggleFavorite(_ ids: Set<UUID>) {
        guard controller.finishLibraryDraft() else { return }
        defer { refresh() }
        if ids.count == 1, let id = ids.first, let record = active(id) {
            controller.setFavorite([record.id], !record.isFavorite, origin: .manager)
            return
        }
        let targets = controller.store.records.filter { ids.contains($0.id) && $0.deletedAt == nil }
        guard !targets.isEmpty else { return }
        controller.setFavorite(Set(targets.map(\.id)), !targets.allSatisfy(\.isFavorite), origin: .manager)
    }

    func delete(_ ids: Set<UUID>) {
        guard finishEditing() else { return }
        let targets = controller.store.records.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return }
        if currentFilter == .trash || targets.allSatisfy({ $0.deletedAt != nil }) {
            let trashed = Set(targets.filter { $0.deletedAt != nil }.map(\.id))
            guard !trashed.isEmpty else { return }
            pendingPurge = trashed
        } else {
            controller.requestDeletion(of: targets.filter { $0.deletedAt == nil }, origin: .manager)
        }
    }

    func confirmPendingDeletion() {
        controller.confirmPendingDeletion()
        controller.reconcileMainSelection()
        refresh()
    }

    func confirmPurge() {
        guard let ids = pendingPurge else { return }
        pendingPurge = nil
        guard controller.store.permanentlyDeleteTrashed(ids) else { return }
        checkingTrash = !checkedTrashIDs.subtracting(ids).isEmpty
        controller.reconcileMainSelection()
        refresh()
    }

    func restore(_ ids: Set<UUID>) {
        guard controller.store.restore(ids) else { return }
        checkingTrash = !checkedTrashIDs.subtracting(ids).isEmpty
        controller.reconcileMainSelection()
        refresh()
    }

    func retry(_ notice: LibraryNotice) { controller.handleNotice(notice) }

    func perform(_ command: RecordMenu.Command, id: UUID) {
        guard let record = record(id) else { return }
        switch command {
        case .restore: restore([id])
        case .delete: delete([id])
        case .enqueue: controller.pasteQueue.show(adding: [record.body])
        case .copy: controller.copyRecordContents(record, origin: .manager)
        case .preview: controller.preview(record, origin: .manager)
        case .pin:
            do { try controller.pinRecord(record) }
            catch { controller.store.report(error, record: record) }
        case .pinToTop: setPinned([id], record.pinnedAt == nil)
        case .star: toggleFavorite([id])
        case .newTodo: controller.todoWindows.add(source: record)
        case .convert: controller.convertToNote(record, origin: .manager)
        case .save: controller.saveImage(record, origin: .manager)
        case .index:
            if record.kind == .image, record.deletedAt == nil { controller.store.imageOCR.enqueue(id, source: .manual) }
        case .open: controller.openFile(record)
        case .reveal: controller.revealFile(record)
        case .path: _ = controller.copy(record, pathsOnly: true)
        case .edit: if finishEditing() { controller.openNoteEditor(record) }
        case .desktop: if finishEditing() { controller.showDesktopNote(record) }
        }
    }

    func handleKey(_ event: NSEvent) -> Bool {
        if showingVault { return false }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if currentFilter == .todos {
            return controller.selection.handleTodoKey(event, quick: false)
        }
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "a" {
            if !event.isARepeat { selectAll() }
            return true
        }
        if modifiers.isEmpty, !multiIDs.isEmpty {
            if event.keyCode == 53 {
                if let selectedID { select(selectedID) }
                return true
            }
            if [36, 76, 49].contains(event.keyCode) { return false }
        }
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "c" {
            if !event.isARepeat { copySelected() }
            return true
        }
        guard modifiers.subtracting(.shift).isEmpty else { return false }
        switch event.keyCode {
        case 125, 126:
            guard !rows.isEmpty else { return false }
            guard controller.finishLibraryDraft() else { return true }
            let current = rows.firstIndex { $0.id == selectedID }
            let delta = event.keyCode == 125 ? 1 : -1
            let target = max(0, min(rows.count - 1, (current ?? (delta > 0 ? -1 : rows.count)) + delta))
            let id = rows[target].id
            if select(id, shift: modifiers.contains(.shift)) { keyboardTarget = id }
            return true
        case 36, 76:
            guard selectedID != nil, active(selectedID ?? UUID()) != nil else { return false }
            if !event.isARepeat { copySelected() }
            return true
        default: return false
        }
    }

}

// MARK: - View

struct NativeLibraryView: View {
    let model: NativeLibraryController
    @State private var preferredListWidth: CGFloat?
    @GestureState private var dragOffset: CGFloat = 0
    @State private var showScope = false
    @State private var draftSource: LibraryOptions.Source = .all
    @State private var draftFavorites = false

    private var controller: AppController { model.controller }
    private var theme: WorkspaceTheme { controller.settings.workspaceTheme }
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var style: WorkspacePanelStyle {
        WorkspacePanelStyle(theme: theme, scheme: scheme, reduceTransparency: reduceTransparency)
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let visible = controller.settings.sidebarVisible
                let split = !model.showingVault || (model.vault.file != nil && model.vault.restoring == nil)
                let remaining = proxy.size.width - (visible ? 191 : 14)
                let initial = preferredListWidth ?? remaining * (visible ? 0.32 : 0.36)
                let base = Self.listWidth(initial, available: remaining)
                let width = Self.listWidth(base + dragOffset, available: remaining)
                HStack(spacing: 0) {
                    if visible { rail.frame(width: 184) }
                    HStack(spacing: 0) {
                        if model.showingVault {
                            VaultView(session: model.vault, style: style, width: width, sidebar: visible) {
                                controller.setSidebarVisible(!visible)
                            }
                        } else {
                            listPane(collapsed: !visible)
                                .frame(width: width)
                            detailPane.frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .overlay(alignment: .leading) {
                        // Keep the drag target clear of the list scroller.
                        Rectangle().fill(style.line).frame(width: 1)
                            .padding(.leading, 1).padding(.trailing, 7)
                            .contentShape(Rectangle())
                            .pointerStyle(.columnResize)
                            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                                .updating($dragOffset) { value, offset, _ in offset = value.translation.width }
                                .onEnded { value in
                                    preferredListWidth = Self.listWidth(base + value.translation.width, available: remaining)
                                })
                            .accessibilityElement()
                            .accessibilityLabel(uiText("列表宽度", "List width"))
                            .accessibilityValue(uiText("\(Int(width)) 点", "\(Int(width)) points"))
                            .accessibilityAdjustableAction { direction in
                                preferredListWidth = Self.listWidth(base + (direction == .increment ? 20 : -20), available: remaining)
                            }
                            .offset(x: width - 2)
                            .opacity(split ? 1 : 0).allowsHitTesting(split).accessibilityHidden(!split)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 15))
                    .padding([.vertical, .trailing], 7).padding(.leading, visible ? 0 : 7)
                }
            }
            if !model.showingVault { statusBar }
        }
        .font(.system(size: 13)).foregroundStyle(style.ink)
        .foldShell(theme, glass: controller.settings.liquidGlassEnabled && !reduceTransparency)
        .workspaceTheme(theme)
        .alert(controller.pendingDeletion?.title ?? uiText("删除记录？", "Delete record?"), isPresented: Binding(
            get: { controller.pendingDeletion?.origin == .manager },
            set: { if !$0, controller.pendingDeletion?.origin == .manager { controller.pendingDeletion = nil } }
        ), presenting: controller.pendingDeletion) { request in
            Button(request.confirmTitle, role: .destructive) {
                guard controller.pendingDeletion?.id == request.id else { return }
                model.confirmPendingDeletion()
            }
            Button(uiText("取消", "Cancel"), role: .cancel) {}
        } message: { request in
            Text(request.message)
        }
    }

    static func listWidth(_ proposed: CGFloat, available: CGFloat) -> CGFloat {
        // Preserve the detail width at the smallest three-column window.
        max(285, min(proposed, available - 424))
    }

    private var divider: some View {
        Rectangle().fill(style.line).frame(width: 1).allowsHitTesting(false)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Button { controller.setSidebarVisible(!controller.settings.sidebarVisible) } label: {
                FoldIcon("sidebar.left")
            }
            .buttonStyle(WorkspaceControlStyle())
            .keyboardShortcut("s", modifiers: [.control, .command])
            .help(controller.settings.sidebarVisible ? uiText("收起边栏", "Hide Sidebar") : uiText("展开边栏", "Show Sidebar"))
            .accessibilityLabel(uiText("切换边栏", "Toggle Sidebar"))
            if let batch = model.batch {
                multiBar(batch).transition(.opacity)
            } else {
                Text(model.currentFilter.label)
                    .font(theme.titleFont(18)).lineLimit(1).minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle()).gesture(WindowDragGesture())
                if !controller.settings.sidebarVisible {
                    style.tool("gearshape", label: uiText("设置", "Settings")) { controller.showSettings() }
                }
                if model.currentFilter == .todos {
                    style.tool("desktop.pin", label: uiText("放到桌面", "Show on Desktop")) { controller.todoWindows.show(nil) }
                    style.tool("plus", label: HotKeyAction.newTodo.title) {
                        controller.selection.todoCommand = (UUID(), false, .root)
                    }
                } else {
                    style.tool("doc.badge.plus", label: uiText("添加文件", "Add Files")) { controller.chooseFiles(origin: .manager) }
                    style.tool("note.badge.plus", label: uiText("新建便签", "New Note")) { controller.newNote(origin: .manager) }
                }
            }
        }
        .padding(.horizontal, PanelScrollStyling.columnInset)
        .frame(height: controller.settings.sidebarVisible ? 61 : 52)
        .padding(.top, controller.settings.sidebarVisible ? 0 : 35)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: model.multiIDs.isEmpty)
        .alert(uiText("永久删除 \(model.pendingPurge?.count ?? 0) 条记录？", "Permanently delete \(englishCount(model.pendingPurge?.count ?? 0, "record"))?"), isPresented: Binding(
            get: { model.pendingPurge != nil },
            set: { if !$0 { model.pendingPurge = nil } }
        )) {
            Button(uiText("永久删除", "Delete Permanently"), role: .destructive) { model.confirmPurge() }
            Button(uiText("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(purgeMessage)
        }
    }

    private var rail: some View {
        VStack(alignment: .leading, spacing: 4) {
            FoldBrand().padding(.leading, 19).padding(.top, FoldBrand.topInset)
                .padding(.bottom, 18)
                .gesture(WindowDragGesture())
            PanelScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(NativeLibraryController.railGroups.enumerated()), id: \.offset) { index, group in
                        if index > 0 { WorkspaceDivider().padding(.vertical, 12) }
                        ForEach(group) { filter in
                            let selected = !model.showingVault && filter == model.currentFilter
                            Button { model.setFilter(filter) } label: {
                                HStack(spacing: 0) {
                                    FoldIcon(filter.symbol).foregroundStyle(selected ? theme.highlight : style.ink)
                                        .padding(.trailing, 11)
                                    Text(filter.label).lineLimit(2).minimumScaleFactor(0.85)
                                    Spacer(minLength: 11)
                                    Text("\(model.count(for: filter))").font(.custom("Menlo", size: 12)).foregroundStyle(selected ? theme.onBrand : style.muted).fixedSize()
                                }
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(selected ? theme.onBrand : style.ink)
                                .padding(.horizontal, 12).frame(height: 42)
                                .background(selected ? theme.brand : .clear, in: FoldShape())
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .background {
                                if filter == .favorites { FavoriteDropAnchor(target: model.favoriteDrop) }
                            }
                        }
                        if index == 0 {
                            Button { model.showVault() } label: {
                                HStack(spacing: 11) {
                                    FoldIcon("lock").foregroundStyle(model.showingVault ? theme.highlight : style.ink)
                                    Text(uiText("保险箱", "Vault")).font(.system(size: 14, weight: .medium))
                                    Spacer()
                                }
                                .foregroundStyle(model.showingVault ? theme.onBrand : style.ink)
                                .padding(.horizontal, 12).frame(height: 42)
                                .background(model.showingVault ? theme.brand : .clear, in: FoldShape())
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(model.showingVault ? .isSelected : [])
                        }
                    }
                }
                .padding(.bottom, 10)
            }
            HStack(spacing: 4) {
                style.tool("gear", label: uiText("设置", "Settings")) { controller.showSettings() }
                Spacer(minLength: 0)
            }.frame(height: 42).padding(.horizontal, PanelScrollStyling.columnInset).padding(.bottom, 16)
        }
    }

    private func listPane(collapsed: Bool) -> some View {
        let filter = model.currentFilter
        let progress = controller.mainQuery.isEmpty ? "" : (controller.store.imageOCR.progressLabel.map { " · " + $0 } ?? "")
        return VStack(spacing: 0) {
            header
            if collapsed {
                style.categories(LibrarySection.allCases,
                    favoriteDrop: model.favoriteDrop, selection: Binding(get: { model.currentFilter }, set: { model.setFilter($0) }))
                    .padding(.horizontal, PanelScrollStyling.columnInset)
            }
            HStack(spacing: 8) {
                style.search(model.searchPrompt, query: Binding(get: { controller.mainQuery }, set: { model.search($0) }),
                             host: model, origin: .manager)
                if filter != .trash {
                    Button {
                        let current = controller.mainOptions
                        draftSource = current.source
                        draftFavorites = current.favoritesOnly
                        showScope = true
                    } label: {
                        FoldIcon("slider.horizontal.3").frame(width: 30, height: 30)
                    }
                    .buttonStyle(WorkspaceControlStyle()).accessibilityLabel(uiText("筛选", "Filter")).help(uiText("筛选", "Filter"))
                    .popover(isPresented: $showScope, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(uiText("筛选记录", "Filter Records")).font(theme.titleFont(16))
                            if filter.isAggregate {
                                Picker(uiText("来源", "Source"), selection: $draftSource) {
                                    Text(uiText("全部来源", "All Sources")).tag(LibraryOptions.Source.all)
                                    Text(uiText("剪贴板", "Clipboard")).tag(LibraryOptions.Source.clipboard)
                                    Text(uiText("手动添加", "Manual")).tag(LibraryOptions.Source.manual)
                                }.pickerStyle(.radioGroup)
                            }
                            if filter != .favorites {
                                Toggle(uiText("仅显示收藏", "Favorites only"), isOn: $draftFavorites)
                            }
                            HStack {
                                Button(uiText("重置", "Reset")) { draftSource = .all; draftFavorites = false }
                                Spacer()
                                Button(uiText("应用", "Apply")) {
                                    if model.applyScope(LibraryOptions(source: draftSource, favoritesOnly: draftFavorites, kind: model.options.kind)) {
                                        showScope = false
                                    }
                                }.buttonStyle(WorkspaceControlStyle(primary: true))
                            }
                        }
                        .padding(16).frame(width: 256).tint(theme.accent).workspaceTheme(theme)
                        .background(PopoverFocusReset())
                    }
                    .onChange(of: showScope) { _, shown in
                        if !shown { model.window.clearAutomaticControlFocus() }
                    }
                }
            }
            .padding(.horizontal, PanelScrollStyling.columnInset).padding(.top, collapsed ? 10 : 0).padding(.bottom, 12)
            if !filter.kinds.isEmpty {
                style.kindFilters(filter.kinds, selected: model.options.kind) { model.setKind($0) }
                    .padding(.horizontal, PanelScrollStyling.columnInset).padding(.bottom, 8)
            }
            if filter != .trash && model.hasScope { scopeTags }
            if filter == .todos {
                TodoList(controller: controller, library: true)
            } else {
                GeometryReader { viewport in
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: style.metrics.gap) {
                                if model.rows.isEmpty {
                                    if controller.mainQuery.isEmpty {
                                        emptyView.padding(.top, 28)
                                    } else {
                                        style.emptySearch(scoped: filter != .all || model.hasScope || model.options.kind != nil, searchAll: {
                                            model.setFilter(.all)
                                        }, clear: { model.search("") }).padding(.top, 28)
                                    }
                                } else {
                                    if model.pinCount > 0 {
                                        style.pinnedHeading(model.pinCount)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .frame(height: 24)
                                        libraryRows(model.rows.prefix(model.pinCount))
                                        if model.rows.count > model.pinCount {
                                            WorkspaceDivider().frame(height: 7)
                                        }
                                    }
                                    libraryRows(model.rows.dropFirst(model.pinCount))
                                }
                            }
                            .panelColumn(width: viewport.size.width).padding(.bottom, 7)
                            .frame(maxWidth: .infinity, minHeight: viewport.size.height, alignment: .top)
                            .background(LibraryBlankArea(model: model))
                        }
                        .onChange(of: model.keyboardTarget) { _, id in
                            if let id { proxy.scrollTo(id) }
                        }
                    }
                }
            }
            HStack {
                if let notice = controller.store.toast(for: .library) {
                    WorkspaceFeedback(controller: controller, notice: notice)
                } else {
                    Text(style.recordCount(model.rows.count, pinned: model.pinCount) + progress)
                }
                Spacer()
                if filter == .trash && !model.rows.isEmpty {
                    Toggle(uiText("全选", "Select All"), isOn: Binding(get: { model.allTrashChecked }, set: { model.toggleTrashAll($0) }))
                        .toggleStyle(.checkbox)
                }
            }.font(.system(size: 12)).foregroundStyle(style.muted)
                .padding(.horizontal, PanelScrollStyling.columnInset).frame(height: 40)
                .overlay(alignment: .top) { divider.frame(height: 1) }
        }
        .background(theme.surface)
    }

    private func libraryRows(_ rows: ArraySlice<LibraryRecord>) -> some View {
        ForEach(rows, id: \.id) { record in
            LibraryRowView(model: model, record: record, style: style)
                .padding(.leading, -PanelScrollStyling.rowLeadingInset)
        }
    }

    private var scopeTags: some View {
        let options = controller.mainOptions
        return HStack(spacing: 6) {
            if options.source != .all {
                scopeTag(sourceTitle(options.source)) {
                    model.applyScope(LibraryOptions(source: .all, favoritesOnly: options.favoritesOnly, kind: options.kind))
                }
            }
            if options.favoritesOnly {
                scopeTag(uiText("仅收藏", "Favorites only")) {
                    model.applyScope(LibraryOptions(source: options.source, favoritesOnly: false, kind: options.kind))
                }
            }
            if options.source != .all && options.favoritesOnly {
                Button(uiText("清除全部", "Clear All")) { model.applyScope(.init()) }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(style.accent)
                    .accessibilityLabel(uiText("清除全部筛选", "Clear All Filters"))
            }
        }
        .padding(.horizontal, PanelScrollStyling.columnInset).padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func scopeTag(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).lineLimit(1)
                FoldIcon("xmark", size: 12)
            }
            .font(.system(size: 11)).padding(.horizontal, 6).frame(height: 24)
            .background(style.control, in: RoundedRectangle(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(style.line) }
        }
        .buttonStyle(.plain).accessibilityLabel(uiText("移除筛选，\(title)", "Remove filter, \(title)"))
    }

    private func sourceTitle(_ source: LibraryOptions.Source) -> String {
        switch source {
        case .all: uiText("全部来源", "All Sources")
        case .clipboard: uiText("剪贴板", "Clipboard")
        case .manual: uiText("手动添加", "Manual")
        }
    }

    private var emptyView: some View {
        let filter = model.currentFilter
        let title: String
        let body: String
        let buttons: [(String, () -> Void)]
        if !model.hasScope && filter == .clipboard && model.options.kind == .image {
            title = uiText("暂无图片", "No images"); body = uiText("复制图片后可在本机识别图中文字。", "Copy an image to recognize its text on this Mac.")
            buttons = [(uiText("图片文字搜索设置", "Image Text Search Settings"), { controller.showSettings(imageOCR: true) })]
        } else if model.hasScope || model.options.kind != nil {
            title = uiText("没有符合筛选条件的记录", "No records match these filters"); body = ""
            buttons = [(uiText("清除筛选", "Clear Filters"), { model.applyScope(.init()) })]
        } else {
            title = filter == .trash ? uiText("最近删除为空", "Recently Deleted is empty") : uiText("暂无记录", "No records")
            body = filter == .all ? uiText("添加文件、复制内容或新建便签。", "Add files, copy content or create a note.") : ""
            if filter == .notes {
                buttons = [(uiText("新建便签", "New Note"), { controller.newNote(origin: .manager) })]
            } else if filter == .collection {
                buttons = [(uiText("添加文件", "Add Files"), { controller.chooseFiles(origin: .manager) })]
            } else if filter != .all && filter != .trash {
                buttons = [(uiText("查看全部", "View All"), { model.setFilter(.all) })]
            } else {
                buttons = []
            }
        }
        return VStack(spacing: 8) {
            FoldIcon("square.stack.3d.up", size: 26).foregroundStyle(style.muted)
                .accessibilityHidden(true)
            Text(title).font(.system(size: 13, weight: .semibold))
            if !body.isEmpty { Text(body).font(.system(size: 11)).foregroundStyle(style.muted).multilineTextAlignment(.center) }
            if !buttons.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(buttons.enumerated()), id: \.offset) { _, item in
                        Button(item.0, action: item.1).buttonStyle(WorkspaceControlStyle()).font(.system(size: 12))
                    }
                }.padding(.top, 4)
            }
        }
        .padding(12).frame(maxWidth: .infinity)
        .background(style.control, in: RoundedRectangle(cornerRadius: theme.buttonRadius))
        .accessibilityElement(children: .contain)
    }

    private var detailPane: some View {
        VStack(spacing: 0) {
            if let batch = model.batch {
                selectionSummary(batch)
            } else if let record = model.selectedRecord {
                RecordDetailView(record: record, controller: controller, origin: .manager, inputHost: model)
                    .id(record.id)
            } else {
                VStack(spacing: 8) {
                    FoldIcon("rectangle.split.2x1", size: 26).foregroundStyle(style.muted)
                    Text(uiText("选择一条记录", "Select a record")).font(.system(size: 13, weight: .semibold))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(theme.canvas)
    }

    private func multiBar(_ batch: LibraryBatch) -> some View {
        let compact = !controller.settings.sidebarVisible
        return HStack(spacing: compact ? 0 : 4) {
            Text(uiText("已选择 \(batch.ids.count) 项", "Selected: \(batch.ids.count)"))
                .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle()).gesture(WindowDragGesture())
            if !batch.trash {
                Button { model.perform(.pinToTop, batch: batch) } label: {
                    FoldIcon(batch.pinned == batch.ids ? "pin.fill" : "pin")
                }
                .help(batch.pinTitle).accessibilityLabel(batch.pinTitle)
            }
            Button {
                model.perform(batch.trash ? .restore : .star, batch: batch)
            } label: {
                FoldIcon(batch.trash ? "arrow.uturn.backward" : batch.favorites == batch.ids ? "star.fill" : "star")
            }
            .help(batch.actionTitle).accessibilityLabel(batch.actionTitle)
            Button(role: .destructive) { model.perform(.delete, batch: batch) } label: {
                FoldIcon(batch.trash || !batch.permanent.isEmpty ? "trash.slash" : "trash")
            }
            .buttonStyle(BatchButtonStyle(recoverableDeletion: !batch.trash && batch.permanent.isEmpty))
            .help(batch.deleteTitle).accessibilityLabel(batch.deleteTitle)
            divider.frame(height: 16).padding(.horizontal, compact ? 1 : 3)
            Button(action: model.clearSelection) { FoldIcon("xmark") }
                .help(uiText("取消选择", "Deselect")).accessibilityLabel(uiText("取消选择", "Deselect"))
        }
        .buttonStyle(BatchButtonStyle())
        .padding(.leading, compact ? 8 : 12).padding(.trailing, 3).frame(height: 38)
        .background(theme.selection, in: FoldShape(radius: 10))
    }

    private func selectionSummary(_ batch: LibraryBatch) -> some View {
        let records = model.rows.filter { batch.ids.contains($0.id) }
        let counts = Dictionary(grouping: records, by: \.kind)
        let breakdown = RecordKind.allCases.compactMap { kind in
            counts[kind].map { "\(kind.label) \($0.count)" }
        }.joined(separator: "   ·   ")
        return ZStack {
            LibraryBlankArea(model: model)
            VStack(spacing: 12) {
                HStack(spacing: -8) {
                    ForEach(Array(records.prefix(3)), id: \.id) { record in
                        RecordMark(record: record, store: controller.store, style: style)
                            .overlay(FoldShape().stroke(style.canvas, lineWidth: 2))
                    }
                }
                .padding(.bottom, 6).accessibilityHidden(true)
                Text(uiText("已选择 \(records.count) 项", "Selected: \(records.count)")).font(theme.titleFont(22))
                Text(breakdown).foregroundStyle(style.muted).multilineTextAlignment(.center)
            }
            .frame(maxWidth: 308).padding(20)
            .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var statusBar: some View {
        if controller.clipboard.pause != .none || controller.clipboard.state != .running { ClipboardStatus(clipboard: controller.clipboard) }
        if let notice = controller.store.notice(for: .library), notice.level != .success {
            WorkspaceFeedback(controller: controller, notice: notice).padding(6)
        }
    }

    private var purgeMessage: String {
        let ids = model.pendingPurge ?? []
        let includesFiles = model.rows.contains { ids.contains($0.id) && $0.kind == .files }
        return uiText("所选记录及其本地附件将永久移除，无法恢复。", "Selected records and their local attachments will be permanently deleted. This cannot be undone.") + (includesFiles ? uiText("\n文件记录只移除 Zavebar 引用，原文件不受影响。", "\nOnly Zavebar references will be removed. Original files will be kept.") : "")
    }
}

private struct BatchButtonStyle: ButtonStyle {
    var recoverableDeletion = false
    @Environment(\.workspaceTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let danger = configuration.role == .destructive && (!recoverableDeletion || hovered || configuration.isPressed)
        let tint = danger ? theme.dangerColor : theme.ink
        return configuration.label
            .foregroundStyle(tint)
            .frame(width: 32, height: 32)
            .background(tint.opacity(configuration.isPressed ? 0.24 : hovered ? 0.13 : 0), in: FoldShape(radius: 8))
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: hovered)
    }
}

private struct LibraryBlankArea: NSViewRepresentable {
    let model: NativeLibraryController

    func makeNSView(context: Context) -> Target { Target() }
    func updateNSView(_ view: Target, context: Context) { view.model = model }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Target, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }

    final class Target: NSView {
        weak var model: NativeLibraryController?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) { model?.clearSelection() }
        override func rightMouseDown(with event: NSEvent) { model?.clearSelection() }
    }
}

private struct LibraryRowView: View {
    let model: NativeLibraryController
    let record: LibraryRecord
    let style: WorkspacePanelStyle
    @State private var copyHover = false

    var body: some View {
        let controller = model.controller
        let isTrash = model.currentFilter == .trash
        let isSelected = model.selectedID == record.id
        let isMulti = model.multiIDs.contains(record.id)
        let hit = record.kind == .image ? ImageOCRHit.make(record, query: controller.mainQuery, selected: false, index: 0) : nil
        HStack(spacing: 2) {
            if isTrash {
                let checked = model.checkedTrashIDs.contains(record.id)
                Button { model.toggleTrashCheck(record.id, checked: !checked) } label: {
                    FoldIcon(checked ? "checkmark.square.fill" : "square", size: 19)
                        .foregroundStyle(checked ? style.accent : style.muted)
                        .frame(width: 22, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(uiText("勾选 \(record.displayTitle)", "Select \(record.displayTitle)"))
                .accessibilityAddTraits(checked ? .isSelected : [])
            }
            style.recordRow(record, store: controller.store, section: model.currentFilter, hit: hit,
                            selected: isSelected || isMulti, hovered: model.hovered == record.id,
                            copyHovered: !isTrash && model.multiIDs.isEmpty && copyHover, copied: controller.copiedRecordID == record.id && controller.copyOrigin == .manager,
                            multi: isMulti, onCopyHover: { copyHover = $0 })
                .overlay(alignment: .leading) {
                    if isMulti { Rectangle().fill(style.accent).frame(width: 3).allowsHitTesting(false) }
                }
                .overlay(LibraryRowTarget(model: model, id: record.id, inset: 11))
                .onHover { inside in
                    if inside { model.hovered = record.id }
                    else if model.hovered == record.id { model.hovered = nil }
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(style.recordStatus(record))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { model.select(record.id) }
                .accessibilityActions {
                    if !isTrash && model.multiIDs.isEmpty { Button(uiText("复制", "Copy")) { model.copy(record.id) } }
                }
        }
    }
}

struct LibraryRowTarget: NSViewRepresentable {
    let model: NativeLibraryController
    let id: UUID
    let inset: CGFloat

    func makeNSView(context: Context) -> Target { Target() }
    func updateNSView(_ view: Target, context: Context) { view.row = self }

    final class Target: NSView, NSDraggingSource {
        var row: LibraryRowTarget!
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil, let scroll = enclosingScrollView { row?.model.listScroll = scroll }
        }
        private var start: NSPoint?
        private var startModifiers: NSEvent.ModifierFlags = []
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control) {
                start = nil
                row.model.showContextMenu(for: row.id)
                return
            }
            start = event.locationInWindow
            startModifiers = event.modifierFlags
        }

        override func mouseUp(with event: NSEvent) {
            defer { start = nil }
            let point = convert(event.locationInWindow, from: nil)
            guard start != nil, visibleRect.contains(point) else { return }
            let time = CGRect(x: bounds.maxX - row.inset - 40, y: bounds.midY - 15, width: 40, height: 30)
            if row.model.multiIDs.isEmpty, row.model.currentFilter != .trash, time.contains(point),
               startModifiers.intersection([.command, .control, .shift, .option]).isEmpty {
                if event.clickCount == 1 { row.model.copy(row.id) }
                return
            }
            if row.model.multiIDs.isEmpty, event.clickCount >= 2, let record = row.model.active(row.id), record.kind == .files, record.deletedAt == nil {
                row.model.controller.openFile(record)
                return
            }
            row.model.select(row.id,
                             shift: startModifiers.contains(.shift),
                             command: startModifiers.contains(.command))
        }

        override func rightMouseDown(with event: NSEvent) {
            row.model.showContextMenu(for: row.id)
        }

        override func mouseDragged(with event: NSEvent) {
            let point = event.locationInWindow
            guard row.model.multiIDs.isEmpty, let start, hypot(point.x - start.x, point.y - start.y) >= 4,
                  let record = row.model.active(row.id) else { return }
            self.start = nil
            do {
                let writers = try row.model.controller.draggingWriters(for: record)
                guard !writers.isEmpty else { return }
                let items = writers.map { writer in
                    let item = NSDraggingItem(pasteboardWriter: writer)
                    item.setDraggingFrame(NSRect(origin: convert(point, from: nil), size: NSSize(width: 32, height: 32)),
                                          contents: FoldIcon.image(record.kind.symbol, size: 21))
                    return item
                }
                row.model.controller.temporaryContent.draggingID = record.id
                beginDraggingSession(with: items, event: event, source: self)
            } catch { row.model.controller.store.report(error, record: record) }
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            row.model.controller.temporaryContent.draggingID = nil
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    }
}

final class LibraryHostingView: PanelHostingView<NativeLibraryView> {
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingSource != nil { return super.draggingEntered(sender) }
        return !rootView.model.showingVault && sender.draggingSourceOperationMask.contains(.copy)
            && sender.draggingPasteboard.availableType(from: AppController.libraryDropTypes) != nil ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingSource != nil ? super.draggingUpdated(sender) : draggingEntered(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if sender.draggingSource != nil { return super.performDragOperation(sender) }
        guard draggingEntered(sender) == .copy, rootView.model.finishEditing() else { return false }
        return rootView.model.controller.acceptLibraryDrop(sender.draggingPasteboard, isLocal: sender.draggingSource != nil,
            favorite: rootView.model.favoriteDrop.contains(sender), origin: .manager)
    }
}
