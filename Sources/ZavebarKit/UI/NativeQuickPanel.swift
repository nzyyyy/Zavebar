import SwiftUI

@MainActor
protocol QuickPanelHost: AnyObject {
    var panel: QuickPanel { get }
    var isPresented: Bool { get }
    var isEditingText: Bool { get }
    func show()
    func hide()
    func close()
    func flushPendingNote()
    func finishEditing() -> Bool
    func withHoveredRecord(_ action: @escaping @MainActor (AppController, LibraryRecord) -> Void)
}

@MainActor @Observable
final class NativeQuickPanelController: QuickPanelHost, NoteDetailHost, QuickSearchHost {
    let controller: AppController
    let recordMenu = RecordMenu()
    let panel: QuickPanel
    var isPresented: Bool { panel.isVisible }
    var isEditingText: Bool { false } // AppController checks the native first responder.
    var searchFocused = false
    var searchTooLong = false
    @ObservationIgnored weak var searchField: QuickInput.Field?
    @ObservationIgnored weak var titleField: QuickInput.Field?
    @ObservationIgnored weak var editor: NoteTextView?
    var hovered: UUID?
    var keyboardID: UUID?
    @ObservationIgnored weak var listScroll: NSScrollView?
    private var anchor: (id: UUID, next: UUID?, previous: UUID?, offset: CGFloat)?
    private var previousQuery = ""
    private var previousFilter = LibraryFilter.all
    private(set) var rows: [LibraryRecord] = []
    private(set) var pinsExpanded = false
    private(set) var pinCount = 0
    private let pinLimit = 3
    var canFoldPins: Bool { pinCount > pinLimit }
    var visiblePinCount: Int { pinsExpanded ? pinCount : min(pinLimit, pinCount) }
    var totalCount: Int { rows.count + pinCount - visiblePinCount }
    static let pinHeaderHeight: CGFloat = 28
    private var observation: ViewObservation?

    init(controller: AppController, panel: QuickPanel) {
        self.controller = controller
        self.panel = panel
    }

    func install() {
        let controller = self.controller
        let host = QuickHostingView(rootView: NativeQuickPanel(model: self))
        host.sizingOptions = []
        host.themeProvider = { controller.settings.workspaceTheme }
        host.registerForDraggedTypes([.fileURL])
        panel.contentView = host
        observation = ViewObservation(read: { [weak controller] in
            guard let controller else { return }
            _ = controller.quickQuery
            _ = controller.quickFilter
            _ = controller.quickDetailID
            _ = controller.store.revision
            _ = controller.store.records
        }, onChange: { [weak self] in
            guard let self, isPresented else { return }
            refresh()
        })
        observation?.start()
    }

    private var metrics: (top: CGFloat, height: CGFloat, gap: CGFloat) {
        WorkspacePanelStyle(theme: controller.settings.workspaceTheme, scheme: .light, reduceTransparency: false, isQuickPanel: true).metrics
    }
    private var stride: CGFloat { metrics.height + metrics.gap }
    private var headerInset: CGFloat { canFoldPins ? Self.pinHeaderHeight + metrics.gap : 0 }

    func rememberPosition() {
        guard let scroll = listScroll, controller.quickDetailID == nil else { return }
        let y = scroll.contentView.bounds.minY - headerInset
        let index = Int(max(0, y) / stride)
        guard rows.indices.contains(index) else { return }
        anchor = (rows[index].id, rows.indices.contains(index + 1) ? rows[index + 1].id : nil,
                  index > 0 ? rows[index - 1].id : nil, y - CGFloat(index) * stride)
    }

    func refresh() {
        if controller.quickDetailID != nil {
            hovered = nil
            if controller.quickDetail != nil { return }
            controller.closeQuickDetail()
        }
        let scopeChanged = previousQuery != controller.quickQuery || previousFilter != controller.quickFilter
        var matches = controller.quickRecords
        pinCount = matches.prefix { $0.pinnedAt != nil }.count
        if scopeChanged || !canFoldPins { pinsExpanded = false }
        matches.removeSubrange(visiblePinCount..<pinCount)
        rows = matches
        if let hovered, !rows.contains(where: { $0.id == hovered }) { self.hovered = nil }
        if scopeChanged {
            previousQuery = controller.quickQuery
            previousFilter = controller.quickFilter
            hovered = nil
            if let scroll = listScroll {
                let clip = scroll.contentView
                clip.scroll(to: .zero)
                scroll.reflectScrolledClipView(clip)
            }
        } else if let anchor, let scroll = listScroll {
            let index = [anchor.id, anchor.next, anchor.previous].compactMap { $0 }
                .lazy.compactMap { id in self.rows.firstIndex { $0.id == id } }.first
            if let index {
                panel.contentView?.layoutSubtreeIfNeeded()
                let clip = scroll.contentView
                let point = NSPoint(x: 0, y: headerInset + CGFloat(index) * stride + anchor.offset)
                clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: point, size: clip.bounds.size)).origin)
                scroll.reflectScrolledClipView(clip)
            }
        }
        anchor = nil
        if let keyboardID, !rows.contains(where: { $0.id == keyboardID }) { self.keyboardID = nil }
    }

    func togglePins() {
        guard canFoldPins else { return }
        pinsExpanded.toggle()
        refresh()
        listScroll?.contentView.scroll(to: .zero)
    }

    func reveal(_ id: UUID, proxy: ScrollViewProxy) {
        // Leave room above a keyboard-selected pin for the sticky header.
        if canFoldPins, let scroll = listScroll,
           let index = rows.prefix(visiblePinCount).firstIndex(where: { $0.id == id }),
           CGFloat(index) * stride < scroll.contentView.bounds.minY {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: CGFloat(index) * stride))
            scroll.reflectScrolledClipView(scroll.contentView)
        } else {
            proxy.scrollTo(id)
        }
    }

    func show() {
        pinsExpanded = false
        hovered = nil
        keyboardID = nil
        refresh()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nil)
    }

    func hide() {
        panel.orderOut(nil)
    }
    func close() {
        observation = nil
        hide()
        panel.contentView = nil
    }
    func finishEditing() -> Bool {
        guard commitDraft(in: panel) else { return false }
        return controller.store.flush()
    }

    func flushPendingNote() { panel.makeFirstResponder(nil) }

    func withHoveredRecord(_ action: @escaping @MainActor (AppController, LibraryRecord) -> Void) {
        guard let id = hovered ?? keyboardID, let record = active(id),
              record.matches(controller.quickQuery, filter: controller.quickFilter) else { return }
        action(controller, record)
    }

    var currentQuery: String { controller.quickQuery }
    func performSearch(_ query: String) { search(query) }

    func setFilter(_ filter: LibraryFilter) {
        controller.quickFilter = filter
        keyboardID = nil
        controller.quickSelection = nil
    }

    func search(_ query: String) {
        searchTooLong = query.utf8.count > 2_000
        guard !searchTooLong else { return }
        controller.quickQuery = query
        keyboardID = nil
        controller.quickSelection = nil
    }
}

struct NativeQuickPanel: View {
    let model: NativeQuickPanelController
    private var controller: AppController { model.controller }
    private var theme: WorkspaceTheme { controller.settings.workspaceTheme }
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var style: WorkspacePanelStyle {
        WorkspacePanelStyle(theme: theme, scheme: scheme, reduceTransparency: reduceTransparency, isQuickPanel: true)
    }

    var body: some View {
        let detail = controller.quickDetail
        VStack(spacing: 0) {
            panelContent(detail: detail)
            if controller.clipboard.pause != .none || controller.clipboard.state != .running {
                ClipboardStatus(clipboard: controller.clipboard)
            }
            if let notice = controller.store.notice(for: .quick), notice.level != .success {
                WorkspaceFeedback(controller: controller, notice: notice).padding(6)
            }
            footer
        }
        .font(.system(size: 13)).foregroundStyle(style.ink)
        .background(theme.canvas, in: RoundedRectangle(cornerRadius: 14))
        .padding(style.edge)
        .foldShell(theme, glass: controller.settings.liquidGlassEnabled && !reduceTransparency)
        .clipShape(RoundedRectangle(cornerRadius: theme.panelRadius))
        .workspaceTheme(theme)
        .ignoresSafeArea()
        .alert(controller.pendingDeletion?.title ?? uiText("删除记录？", "Delete record?"), isPresented: Binding(
            get: { controller.pendingDeletion?.origin == .quickPanel },
            set: { if !$0, controller.pendingDeletion?.origin == .quickPanel { controller.pendingDeletion = nil } }
        ), presenting: controller.pendingDeletion) { request in
            Button(request.confirmTitle, role: .destructive) {
                guard controller.pendingDeletion?.id == request.id else { return }
                controller.confirmPendingDeletion()
            }
            Button(uiText("取消", "Cancel"), role: .cancel) {}
        } message: { request in Text(request.message) }
    }

    @ViewBuilder private func panelContent(detail: LibraryRecord?) -> some View {
        header
        ZStack {
            // Keep the scroll view mounted, including its fractional row offset.
            list.opacity(detail == nil ? 1 : 0)
                .offset(x: detail == nil || reduceMotion ? 0 : -16)
                .allowsHitTesting(detail == nil)
                .accessibilityHidden(detail != nil).disabled(detail != nil)
            if let detail {
                RecordDetailView(record: detail, controller: controller, origin: .quickPanel, inputHost: model)
                    .id(detail.id)
                    .transition(reduceMotion ? .identity : .offset(x: 16).combined(with: .opacity))
            }
        }
        .clipped()
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: detail != nil)
    }

    private var header: some View {
        HStack(spacing: 11) {
            let detail = controller.quickDetail != nil
            if detail {
                style.tool("chevron.left", label: uiText("返回列表", "Back to List"), action: controller.closeQuickDetail)
            }
            HStack(spacing: 9) {
                if !detail { FoldIcon("bolt", size: 21) }
                Text(detail ? uiText("记录详情", "Record Details") : uiText("快捷面板", "Quick Panel")).font(theme.titleFont(18))
            }
                .frame(maxWidth: .infinity, alignment: .leading).frame(height: 48)
                .contentShape(Rectangle()).gesture(WindowDragGesture())
            style.tool(controller.isPinned ? "pin.fill" : "pin", label: controller.isPinned ? uiText("取消面板置顶", "Unpin Panel") : uiText("置顶面板", "Keep Panel on Top"), selected: controller.isPinned) { controller.isPinned.toggle() }
            style.tool("rectangle.split.3x1", label: uiText("打开内容库", "Open Library"), action: controller.showManager)
        }
        .foregroundStyle(style.ink)
        .padding(.horizontal, 18).frame(height: 60)
    }

    private var list: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                style.search(controller.quickFilter.searchPrompt, query: Binding(get: { controller.quickQuery }, set: { model.search($0) }), host: model)
                style.categories(LibraryFilter.quickFilters, selection: Binding(get: { controller.quickFilter }, set: { model.setFilter($0) }))
            }
            .padding(.horizontal, PanelScrollStyling.columnInset).padding(.top, 11)
            .frame(height: style.metrics.top - 52 - 2 * style.edge, alignment: .top)
            ScrollViewReader { proxy in
                PanelScrollView {
                    LazyVStack(spacing: style.metrics.gap, pinnedViews: [.sectionHeaders]) {
                        if model.rows.isEmpty {
                            if controller.quickQuery.isEmpty {
                                style.message(controller.clipboard.pause != .none ? uiText("暂无记录", "No records yet") : controller.clipboard.state == .running
                                              ? uiText("暂无记录，复制一段文字试试", "No records yet. Copy some text to get started.")
                                              : uiText("允许访问剪贴板后，复制的内容会显示在这里", "Allow clipboard access to see copied items here"),
                                              symbol: "square.stack.3d.up").padding(.top, 28)
                            } else {
                                style.emptySearch(scoped: controller.quickFilter != .all, searchAll: {
                                    model.setFilter(.all)
                                }, clear: { model.search("") }).padding(.top, 28)
                            }
                        }
                        if model.canFoldPins {
                            Section {
                                quickRows(model.rows.prefix(model.visiblePinCount))
                            } header: {
                                pinHeader
                            }
                            quickRows(model.rows.dropFirst(model.visiblePinCount))
                        } else {
                            quickRows(model.rows[...])
                        }
                    }
                }
                .onChange(of: model.keyboardID) { _, id in
                    if let id { model.reveal(id, proxy: proxy) }
                }
            }
        }
    }

    private func quickRows(_ records: ArraySlice<LibraryRecord>) -> some View {
        ForEach(records, id: \.id) { record in
            NativeQuickRow(model: model, record: record, style: style)
                .padding(.leading, -PanelScrollStyling.rowLeadingInset)
        }
    }

    private var pinHeader: some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { model.togglePins() }
        } label: {
            HStack(spacing: 5) {
                Text(uiText("置顶", "Pinned"))
                Text("\(model.pinCount)").monospacedDigit()
                Spacer()
                Text(model.pinsExpanded ? uiText("收起", "Collapse") : uiText("展开", "Expand"))
                FoldIcon("chevron.down", size: 12).rotationEffect(.degrees(model.pinsExpanded ? 180 : 0))
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(style.muted)
            .padding(.horizontal, PanelScrollStyling.rowLeadingInset)
            .frame(height: NativeQuickPanelController.pinHeaderHeight)
            .contentShape(Rectangle())
            .modifier(CategoryHover(ink: style.ink))
        }
        .buttonStyle(.plain)
        .padding(.leading, -PanelScrollStyling.rowLeadingInset)
        .background(style.canvas)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let notice = controller.store.toast(for: .quick) {
                WorkspaceFeedback(controller: controller, notice: notice)
            } else if controller.quickDetail == nil {
                Group {
                    let count = Text(style.recordCount(model.totalCount, pinned: model.pinCount))
                        .lineLimit(1).minimumScaleFactor(0.85)
                    if model.keyboardID != nil && model.pinCount == 0 {
                        ViewThatFits(in: .horizontal) {
                            Text(uiText("↵  查看详情　 ⌘ C  复制", "↵  Details    ⌘ C  Copy"))
                            count
                        }
                    } else {
                        count
                    }
                }.font(.system(size: 12)).foregroundStyle(style.muted)
                if let progress = controller.store.imageOCR.progressLabel {
                    Button(progress) { controller.showSettings(imageOCR: true) }
                        .font(.caption).buttonStyle(.plain)
                }
            }
            Spacer()
            style.tool("doc.badge.plus", label: uiText("添加文件", "Add Files")) { controller.chooseFiles(origin: .quickPanel) }
            style.tool("note.badge.plus", label: uiText("新建便签", "New Note")) { controller.newNote() }
            style.tool("gear", label: uiText("设置", "Settings")) { controller.showSettings() }
        }
        .padding(.horizontal, 13).frame(height: 45)
        .background(style.chrome)
        .overlay(alignment: .top) { style.separator.frame(height: 1) }
    }
}

private struct NativeQuickRow: View {
    let model: NativeQuickPanelController
    let record: LibraryRecord
    let style: WorkspacePanelStyle
    @State private var thumbnail: CGImage?
    @State private var copyHover = false
    @State private var copyPressed = false

    var body: some View {
        let controller = model.controller
        let hit = record.kind == .image ? ImageOCRHit.make(record, query: controller.quickQuery, selected: false, index: 0) : nil
        style.recordRow(record, summary: controller.store.listSummary(for: record), hit: hit,
                        selected: model.keyboardID == record.id, hovered: model.hovered == record.id,
                        copyHovered: copyHover || copyPressed, copyPressed: copyPressed,
                        copied: controller.copiedRecordID == record.id && controller.copyOrigin == .quickPanel, thumbnail: thumbnail)
            .overlay(QuickRowTarget(model: model, id: record.id, copyHover: $copyHover, copyPressed: $copyPressed))
            .onHover { inside in
                if inside { model.hovered = record.id }
                else {
                    copyHover = false
                    if model.hovered == record.id { model.hovered = nil }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.open(record.id) }
            .accessibilityAction(named: record.kind == .note ? uiText("复制正文", "Copy Body") : uiText("复制", "Copy")) { model.copy(record.id) }
            .task(id: record.imageName) {
                thumbnail = nil
                guard let name = record.imageName, let url = controller.store.imageURL(for: record) else { return }
                let image = await RecordImageCache.shared.image(name: name, url: url, maximumPixelSize: 96)
                if !Task.isCancelled, record.imageName == name { thumbnail = image?.image }
            }
    }
}
