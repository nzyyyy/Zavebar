import SwiftUI

struct TodoDropTarget: Equatable {
    enum Zone { case before, child, after }
    let id: UUID
    let zone: Zone

    init(id: UUID, y: CGFloat) {
        self.id = id
        zone = y < 11 ? .before : y > 27 ? .after : .child
    }

    func lineRow(in rows: [LibraryRecord], tree: TodoTree) -> UUID? {
        guard zone != .child else { return nil }
        if zone == .before { return id }
        // A sibling follows the whole visible subtree, including expanded descendants.
        return rows.last { $0.id == id || tree.ancestors($0.id).contains { $0.id == id } }?.id
    }

    func destination(in tree: TodoTree) -> (parent: UUID?, before: UUID?)? {
        guard let item = tree.byID[id] else { return nil }
        switch zone {
        case .before: return (item.todoParentID, id)
        case .after: return (item.todoParentID, tree.next(item))
        case .child: return tree.depth(id) < TodoTree.limit ? (id, nil) : nil
        }
    }
}

struct TodoList: View {
    let controller: AppController
    var library = false
    var desktop = false
    var scope: UUID?
    weak var desktopPanel: TodoPanel?
    var detail = false
    @Environment(\.workspaceTheme) private var theme
    @State private var collapsed = Set<UUID>()
    @State private var showCompleted = false
    @State private var draft: TodoDraft?
    @State private var hovered: UUID?
    @Namespace private var listSpace
    @State private var drag = TodoReorder()
    @GestureState private var tracking = false
    @State private var destination: TodoReorder.Target?
    private var dropTarget: TodoDropTarget? { destination?.row }
    private var rootTarget: RootTarget? { destination?.root }
    @State private var viewportHeight: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    @State private var desktopDelete: UUID?
    @State private var pendingOpen: UUID?

    private typealias RootTarget = TodoReorder.Root
    private var rootTitle: String { uiText("移至顶层", "Move to top level") }

    private var store: LibraryStore { controller.store }
    private var selectedID: UUID? {
        desktop || detail ? nil : library ? controller.mainSelection : controller.quickSelection
    }
    private var query: String {
        (desktop || detail ? "" : library ? controller.mainQuery : controller.quickQuery)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var addTitle: String {
        scope == nil ? uiText("添加待办", "Add task") : uiText("添加子待办", "Add subtask")
    }

    var body: some View {
        let tree = store.todoTree
        let rows = tree.visible(scope: scope, query: query, collapsed: collapsed,
                                options: library && !detail ? controller.mainOptions : nil)
        let separate = !detail && !library && scope == nil
        let completed = separate ? rows.filter { tree.root(of: $0).completedAt != nil } : []
        let active = separate ? rows.filter { tree.root(of: $0).completedAt == nil } : rows
        let expanded = showCompleted || !query.isEmpty
        let ids = (active + (expanded ? completed : [])).map(\.id)
        VStack(spacing: 3) {
            if library && !detail { filters }
            if detail {
                contents(active, completed: [], expanded: false, tree: tree)
            } else {
                ScrollViewReader { proxy in
                    PanelScrollView(margin: 12) {
                        VStack(spacing: 0) {
                            contents(active, completed: completed, expanded: expanded, tree: tree)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                            if viewportHeight > contentHeight {
                                rootDropZone(.blank) {
                                    Color.clear.frame(height: viewportHeight - contentHeight)
                                }
                            }
                        }
                    }
                    .onGeometryChange(for: CGRect.self) { [listSpace] in $0.frame(in: .named(listSpace)) } action: { frame in
                        drag.viewport = frame
                        viewportHeight = frame.height
                    }
                    .onChange(of: selectedID) { _, id in if let id { proxy.scrollTo(id) } }
                    .onChange(of: draft?.id) { _, id in if let id { proxy.scrollTo(id) } }
                    .onChange(of: ids, initial: true) { _, ids in
                        if library { controller.selection.mainTodoIDs = ids }
                        else if !desktop {
                            controller.selection.quickTodoIDs = ids
                            if let selectedID, !ids.contains(selectedID) { controller.quickSelection = nil }
                        }
                    }
                    .onChange(of: controller.selection.todoCommand?.id) {
                        guard !desktop, let command = controller.selection.todoCommand, command.quick != library else { return }
                        if command.action == .root { begin(TodoDraft()); return }
                        guard let id = selectedID, let item = tree.byID[id] else { return }
                        switch command.action {
                        case .collapse: collapsed.insert(id)
                        case .expand: collapsed.remove(id)
                        case .child: addChild(item, tree)
                        case .below: below(item, tree)
                        case .root: break
                        }
                    }
                }
            }
        }
        .buttonStyle(.plain).font(.system(size: 13, weight: .medium))
        .coordinateSpace(name: listSpace)
        .background(PopoverFocusReset())
        .overlay(alignment: .topLeading) {
            TodoDragPreview(drag: drag)
        }
        .onChange(of: tracking) { _, active in if !active { endDrag() } }
        .onChange(of: drag.cancelled) { _, cancelled in
            if cancelled { destination = nil }
        }
        .task(id: pendingOpen) {
            guard let id = pendingOpen else { return }
            do { try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval)) } catch { return }
            pendingOpen = nil
            if (!library || detail), let item = store.todoTree.byID[id] { open(item) }
        }
        .onAppear {
            desktopPanel?.commit = { save() && store.flush() }
            desktopPanel?.addChild = { begin(TodoDraft(parent: scope)) }
            if desktopPanel?.pendingChild == true {
                desktopPanel?.pendingChild = false
                begin(TodoDraft(parent: scope))
            }
        }
        .onDisappear {
            desktopPanel?.commit = nil
            desktopPanel?.addChild = nil
            endDrag()
            pendingOpen = nil
            save()
        }
        .alert(controller.pendingDeletion?.title ?? "", isPresented: Binding(
            get: { desktopDelete != nil && controller.pendingDeletion?.id == desktopDelete },
            set: { if !$0, let desktopDelete, controller.pendingDeletion?.id == desktopDelete { controller.pendingDeletion = nil } }
        ), presenting: controller.pendingDeletion) { request in
            Button(request.confirmTitle, role: .destructive) { controller.confirmPendingDeletion() }
            Button(uiText("取消", "Cancel"), role: .cancel) {}
        } message: { request in Text(request.message) }
    }

    private func contents(_ active: [LibraryRecord], completed: [LibraryRecord],
                          expanded: Bool, tree: TodoTree) -> some View {
        VStack(spacing: 2) {
            if active.isEmpty && completed.isEmpty && !query.isEmpty {
                Text(uiText("无匹配结果", "No results")).foregroundStyle(theme.muted).padding(.top)
            }
            taskRows(active, tree)
            if let draft, draft.editing == nil, draft.before == nil, draft.parent == scope {
                editor(draft, tree)
            }
            if draft == nil, tree.depth(scope) < TodoTree.limit {
                rootDropZone(.add) {
                    Button { begin(TodoDraft(parent: scope)) } label: {
                        HStack(spacing: 6) {
                            FoldIcon(rootTarget == .add ? "arrow.up" : "plus", size: 16)
                            Text(rootTarget == .add ? rootTitle : addTitle)
                            Spacer()
                        }.padding(.leading, 28).frame(height: 36).contentShape(Rectangle())
                    }.foregroundStyle(theme.accent).modifier(CategoryHover(ink: theme.ink)).modifier(TodoFocus())
                        .background(rootTarget == .add ? theme.selection : .clear, in: RoundedRectangle(cornerRadius: 9))
                }
            }
            if !completed.isEmpty {
                WorkspaceDivider().padding(.top, 6)
                let count = completed.filter { $0.todoParentID == nil }.count
                Button { if save() { showCompleted.toggle() } } label: {
                    HStack {
                        FoldIcon(expanded ? "chevron.down" : "chevron.right", size: 14)
                        Text(uiText("已完成 \(count)", "Completed \(count)"))
                        Spacer()
                    }.frame(height: 35).padding(.horizontal, 8).contentShape(Rectangle())
                }.foregroundStyle(theme.muted).modifier(TodoFocus()).disabled(!query.isEmpty)
                if expanded { taskRows(completed, tree) }
            }
        }.padding(.bottom, 8)
            .background(TodoScrollAnchor(drag: drag))
    }

    private func taskRows(_ rows: [LibraryRecord], _ tree: TodoTree) -> some View {
        let last = draft?.parent.flatMap { parent in
            rows.last { $0.id == parent || tree.ancestors($0.id).contains { $0.id == parent } }?.id
        }
        let lineRow = dropTarget?.lineRow(in: rows, tree: tree)
        return ForEach(rows, id: \.id) { item in
            if let draft, draft.before == item.id || draft.editing == item.id {
                editor(draft, tree)
            }
            if draft?.editing != item.id {
                let indent = inset(item.todoParentID, tree)
                HStack(spacing: 0) {
                    if indent > 0 {
                        rootDropZone(.gutter(item.id)) {
                            Color.clear.frame(width: indent, height: 38)
                        }
                    }
                    row(item, tree)
                        .todoRegion(.row(item.id), in: listSpace, drag: drag)
                }
                .overlay {
                    if rootTarget == .gutter(item.id) { rootIndicator }
                }
                .overlay(alignment: dropTarget?.zone == .before ? .top : .bottom) {
                    if lineRow == item.id, let target = dropTarget, let anchor = tree.byID[target.id] {
                        Capsule().fill(WorkspaceTheme(mode: theme.mode, preset: .violet).accent).frame(height: 2)
                            .padding(.leading, inset(anchor.todoParentID, tree))
                            .offset(y: target.zone == .before ? -1 : 1)
                            .allowsHitTesting(false)
                    }
                }
                .id(item.id)
            }
            if let draft, draft.editing == nil, draft.before == nil, draft.parent != scope, last == item.id {
                editor(draft, tree)
            }
        }
    }

    private var rootIndicator: some View {
        Text(rootTitle).foregroundStyle(theme.accent)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(theme.canvas, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(theme.accent))
            .allowsHitTesting(false)
    }

    private func rootDropZone<Content: View>(_ target: RootTarget, @ViewBuilder content: () -> Content) -> some View {
        content().todoRegion(.root(target), in: listSpace, drag: drag)
            .overlay(alignment: .top) {
                if target == .blank && rootTarget == target { rootIndicator }
            }
    }

    private func promote(_ id: UUID, afterTreeContaining anchor: UUID? = nil) -> Bool {
        guard store.promoteTodo(id, afterTreeContaining: anchor) else { return false }
        if scope != nil {
            store.notify(uiText("已移至顶层", "Moved to top level"), level: .success)
        } else if store.todoTree.byID[id]?.completedAt != nil {
            showCompleted = true
        }
        return true
    }

    private func begin(_ next: TodoDraft) {
        pendingOpen = nil
        guard save() else { return }
        if !detail && !desktop {
            if library {
                controller.mainQuery = ""
                if controller.mainOptions.todoStatus == .completed || controller.mainOptions.favoritesOnly {
                    controller.mainOptions = .init(todoStatus: .all)
                }
            } else { controller.quickQuery = "" }
        }
        let tree = store.todoTree
        if let parent = next.parent {
            collapsed.remove(parent)
            for ancestor in tree.ancestors(parent) { collapsed.remove(ancestor.id) }
        }
        if let id = next.editing ?? next.parent, let item = tree.byID[id], tree.root(of: item).completedAt != nil {
            showCompleted = true
        }
        draft = next
    }

    @discardableResult
    private func save(another: Bool = false) -> Bool {
        guard let draft else { return true }
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            if let id = draft.editing {
                guard let item = store.todoTree.byID[id] else { return false }
                store.editTodo(item, title: text)
                guard store.flush() else { return false }
            } else {
                guard store.newTodo(text, parent: draft.parent, before: draft.before) != nil else {
                    store.notify(uiText("待办未保存，请检查位置或磁盘空间。", "Task not saved. Check its location or disk space."))
                    return false
                }
                if another {
                    self.draft = TodoDraft(parent: draft.parent, before: draft.before)
                    return true
                }
            }
        }
        self.draft = nil
        return true
    }

    private func editor(_ value: TodoDraft, _ tree: TodoTree) -> some View {
        let label = value.parent == nil ? uiText("添加待办", "Add task") : uiText("添加子待办", "Add subtask")
        return HStack(spacing: 3) {
            Circle().stroke(theme.muted, lineWidth: 1.3).frame(width: 16, height: 16).padding(.horizontal, 4)
            TodoEditor(text: Binding(get: { draft?.text ?? "" }, set: { if draft?.id == value.id { draft?.text = $0 } }),
                       prompt: label, selectTitle: value.editing != nil, submit: { save(another: true) }, cancel: { draft = nil },
                       blur: { if draft?.id == value.id { save() } },
                       indent: { shift(value, inward: $0, tree: tree) })
                .frame(maxWidth: .infinity)
            Button { save() } label: { FoldIcon("checkmark", size: 15) }
                .accessibilityLabel(uiText("保存", "Save")).modifier(TodoFocus())
            Button { draft = nil } label: { FoldIcon("xmark", size: 14) }
                .accessibilityLabel(uiText("取消", "Cancel")).modifier(TodoFocus())
        }.buttonStyle(WorkspaceControlStyle()).padding(.leading, 25).padding(.trailing, 3).frame(height: 38)
            .background(theme.selection.opacity(0.55), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(theme.accent.opacity(0.65)))
            .padding(.leading, inset(value.parent, tree)).id(value.id)
    }

    private func inset(_ parent: UUID?, _ tree: TodoTree) -> CGFloat {
        CGFloat(max(0, tree.depth(parent) - tree.depth(scope))) * 16
    }

    private func addChild(_ item: LibraryRecord, _ tree: TodoTree) {
        guard tree.depth(item.id) < TodoTree.limit else { NSSound.beep(); return }
        begin(TodoDraft(parent: item.id))
    }

    private func below(_ item: LibraryRecord, _ tree: TodoTree) {
        let next = tree.siblings(item.todoParentID).drop(while: { $0.id != item.id }).dropFirst().first {
            item.todoParentID != nil || library || $0.completedAt == nil
        }
        begin(TodoDraft(parent: item.todoParentID, before: next?.id))
    }

    private func shift(_ value: TodoDraft, inward: Bool, tree: TodoTree) {
        guard let position = tree.shift(value, inward: inward, scope: scope) else { NSSound.beep(); return }
        if let id = value.editing, !store.moveTodo(id, to: position.parent, before: position.before) {
            NSSound.beep()
            return
        }
        if let parent = position.parent {
            collapsed.remove(parent)
            if let item = tree.byID[parent], tree.root(of: item).completedAt != nil { showCompleted = true }
        }
        if let current = draft, current.id == value.id {
            draft = TodoDraft(parent: position.parent, before: current.editing == nil ? position.before : nil,
                              editing: current.editing, text: current.text)
        }
    }

    private var filters: some View {
        HStack(spacing: 3) {
            ForEach(TodoStatus.allCases, id: \.self) { status in
                let selected = controller.mainOptions.todoStatus == status
                Button { if save() { controller.mainOptions.todoStatus = status } } label: {
                    Text(status.title).lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(selected ? theme.accent : theme.muted)
                        .padding(.horizontal, 7).frame(height: 29)
                        .background(selected ? theme.selection : .clear, in: RoundedRectangle(cornerRadius: 8))
                }.modifier(TodoFocus()).accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 14)
    }

    private func open(_ record: LibraryRecord) {
        if library {
            if !controller.mainRecords.contains(where: { $0.id == record.id }) {
                controller.mainQuery = ""
                controller.mainOptions = .init(todoStatus: .all)
                controller.mainFilter = .todos
            }
            controller.mainSelection = record.id
        }
        else if desktop {
            if let host = controller.windows.libraryHost as? NativeLibraryController, !host.setFilter(.todos) { return }
            controller.mainFilter = .todos
            controller.mainOptions = .init()
            controller.mainOptions.todoStatus = .all
            controller.mainQuery = ""
            controller.mainSelection = record.id
            controller.showManager()
        } else { controller.showQuickDetail(record) }
    }

    private func taskTitle(_ item: LibraryRecord, depth: Int) -> some View {
        // A full-width Button tracks mouse-down before the row can start dragging.
        Text(item.title).font(.system(size: depth == 1 ? 14 : 13, weight: .medium))
            .strikethrough(item.completedAt != nil).lineLimit(1)
            .foregroundStyle(item.completedAt == nil ? theme.ink : theme.muted)
            .frame(maxWidth: .infinity, alignment: .leading).frame(height: 38)
            .contentShape(Rectangle())
            .onTapGesture {
                if pendingOpen == item.id {
                    begin(TodoDraft(parent: item.todoParentID, editing: item.id, text: item.title))
                } else {
                    pendingOpen = item.id
                    if library && !detail { controller.mainSelection = item.id }
                    if !desktop && !library && !detail { controller.quickSelection = item.id }
                }
            }
            .focusable(interactions: .activate)
            .modifier(TodoFocus())
            .onKeyPress(keys: [.return, .space]) { press in
                guard press.modifiers.isEmpty else { return .ignored }
                open(item)
                return .handled
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open(item) }
            .help(item.title)
    }

    private func row(_ item: LibraryRecord, _ tree: TodoTree) -> some View {
        let children = tree.siblings(item.id)
        let selected = selectedID == item.id || pendingOpen == item.id
        let nesting = dropTarget?.id == item.id && dropTarget?.zone == .child
        let over = hovered == item.id && !tracking
        let folded = collapsed.contains(item.id) && query.isEmpty && !(library && !detail && controller.mainOptions.favoritesOnly)
        let depth = tree.depth(item.id)
        let offset = inset(item.todoParentID, tree)
        return HStack(spacing: 3) {
            if children.isEmpty {
                Color.clear.frame(width: 16, height: 1)
            } else {
                Button {
                    guard save() else { return }
                    if folded { collapsed.remove(item.id) } else { collapsed.insert(item.id) }
                } label: {
                    FoldIcon(folded ? "chevron.right" : "chevron.down", size: 13)
                        .frame(width: 16, height: 32).contentShape(Rectangle())
                }.accessibilityLabel(folded ? uiText("展开", "Expand") : uiText("折叠", "Collapse"))
                    .modifier(TodoFocus()).disabled(!query.isEmpty)
            }
            TodoCompletion(store: store, record: item)
            taskTitle(item, depth: depth)
            if !children.isEmpty {
                Text("\(children.filter { $0.completedAt != nil }.count)/\(children.count)")
                    .font(.system(size: 12)).foregroundStyle(theme.muted).monospacedDigit().fixedSize()
            }
            HStack(spacing: 2) {
                if over {
                    if depth < TodoTree.limit {
                        Button { addChild(item, tree) } label: { FoldIcon("plus", size: 15) }
                            .buttonStyle(WorkspaceControlStyle()).modifier(TodoFocus())
                            .accessibilityLabel(uiText("添加子待办", "Add subtask"))
                            .help(uiText("添加子待办", "Add subtask"))
                    }
                    Menu { actions(item, tree) } label: { FoldIcon("ellipsis", size: 16).frame(width: 24, height: 32) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().modifier(TodoFocus())
                        .accessibilityLabel(uiText("更多操作", "More actions"))
                } else {
                    if item.pinnedAt != nil { FoldIcon("pin.fill", size: 13) }
                    if item.isFavorite { FoldIcon("star.fill", size: 13).foregroundStyle(theme.accent) }
                }
            }.frame(width: depth < TodoTree.limit ? 58 : 28, alignment: .trailing)
        }
        .padding(.horizontal, 6)
        .background(nesting || selected ? theme.selection : over ? theme.ink.opacity(0.055) : .clear,
                    in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            if nesting {
                RoundedRectangle(cornerRadius: 9).stroke(theme.accent, lineWidth: 1.5).allowsHitTesting(false)
            }
        }
        .overlay(alignment: .leading) {
            if offset > 0 { Rectangle().fill(theme.line).frame(width: 1).offset(x: -2) }
        }
        .onHover { inside in
            if inside { hovered = item.id } else if hovered == item.id { hovered = nil }
        }
        .contentShape(Rectangle())
        .contextMenu { actions(item, tree) }
        .opacity(drag.source == item.id && !drag.cancelled ? 0.5 : 1)
        .simultaneousGesture(reorder(item, tree))
    }

    private func reorder(_ item: LibraryRecord, _ tree: TodoTree) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named(listSpace))
            .updating($tracking) { _, active, _ in active = true }
            .onChanged { value in
                if drag.source == nil {
                    pendingOpen = nil
                    drag.begin(item)
                    controller.todoReorder = drag
                }
                guard !drag.cancelled else { return }
                drag.update(value.location)
                let target = drag.target(at: value.location, tree: tree)
                if destination != target { destination = target }
            }
            .onEnded { value in
                defer { endDrag() }
                guard let source = drag.source,
                      let target = drag.target(at: value.location, tree: store.todoTree) else { return }
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    switch target {
                    case .root(let root):
                        let anchor: UUID?
                        if case .gutter(let id) = root { anchor = id } else { anchor = nil }
                        _ = promote(source, afterTreeContaining: anchor)
                    case .row(let position):
                        guard let destination = position.destination(in: store.todoTree),
                              store.moveTodo(source, to: destination.parent, before: destination.before) else { return }
                        if position.zone == .child { collapsed.remove(position.id) }
                    }
                }
            }
    }

    private func endDrag() {
        if controller.todoReorder === drag { controller.todoReorder = nil }
        drag.finish()
        destination = nil
    }

    @ViewBuilder private func actions(_ item: LibraryRecord, _ tree: TodoTree) -> some View {
        let value = TodoDraft(parent: item.todoParentID, editing: item.id, text: item.title)
        Button(uiText("添加子待办", "Add subtask")) { addChild(item, tree) }
            .disabled(tree.depth(item.id) >= TodoTree.limit)
        Button(uiText("在下方添加待办", "Add task below")) { below(item, tree) }
        Divider()
        Button(uiText("编辑标题", "Edit title")) { begin(value) }
        Button(uiText("查看详情", "View details")) { open(item) }
        Divider()
        Button(uiText("增加缩进", "Indent")) { shift(value, inward: true, tree: tree) }
            .disabled(tree.shift(value, inward: true, scope: scope) == nil)
        Button(uiText("减少缩进", "Outdent")) { shift(value, inward: false, tree: tree) }
            .disabled(tree.shift(value, inward: false, scope: scope) == nil)
        if item.todoParentID != nil {
            Button(rootTitle) { _ = promote(item.id, afterTreeContaining: item.id) }
        }
        Divider()
        Button(item.pinnedAt == nil ? uiText("置顶", "Pin") : uiText("取消置顶", "Unpin")) {
            store.setFlag(.pinned, ids: [item.id], value: item.pinnedAt == nil)
        }
        Button(item.isFavorite ? uiText("取消收藏", "Unfavorite") : uiText("收藏", "Favorite")) {
            store.setFlag(.favorite, ids: [item.id], value: !item.isFavorite)
        }
        Button(uiText("贴到桌面", "Pin to Desktop")) { controller.todoWindows.show(item.id) }
        Divider()
        Button(item.deletionTitle, role: .destructive) {
            controller.requestDeletion(of: [item], origin: desktop ? .background : library ? .manager : .quickPanel)
            if desktop { desktopDelete = controller.pendingDeletion?.id }
        }
    }
}

extension TodoTree {
    func shift(_ value: TodoDraft, inward: Bool, scope: UUID?) -> (parent: UUID?, before: UUID?)? {
        if inward {
            let list = siblings(value.parent)
            let stop = value.editing ?? value.before
            guard let previous = list.prefix(while: { $0.id != stop }).last, depth(previous.id) < Self.limit,
                  value.editing.map({ canMove($0, to: previous.id) }) ?? true else { return nil }
            return (previous.id, nil)
        }
        guard value.parent != scope, let id = value.parent, let parent = byID[id] else { return nil }
        return (parent.todoParentID, next(parent))
    }
}
