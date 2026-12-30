import AppKit
import SwiftUI

@Observable
final class TodoPanel: DesktopPanel {
    var pendingChild = false
    var collapsed = false
    var pinned = true
    @ObservationIgnored var addChild: (() -> Void)?
    override var canBecomeKey: Bool { true }

    init(size: CGSize, desktop: Bool) {
        super.init(contentRect: CGRect(origin: .zero, size: size),
                   styleMask: desktop ? [.borderless, .resizable, .closable] : [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        hasShadow = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }
}

@MainActor
final class TodoWindows: NSObject, NSWindowDelegate {
    private unowned let controller: AppController
    private var entry: TodoPanel?
    private var panels: [UUID?: TodoPanel] = [:]
    private var shelf: PinShelf { controller.captureTools.pins }
    private var closed: [UUID?: Layout] = [:]
    private let key = "todoDesktopPanels"

    private struct Layout: Codable {
        enum CodingKeys: String, CodingKey { case scope = "group", frame, pinned, expandedHeight, desktop, windowID }
        var scope: UUID?
        var frame: CGRect
        var pinned: Bool
        var expandedHeight: CGFloat?
        var desktop: DesktopOptions?
        var windowID: UUID?
    }
    private var heights: [UUID?: CGFloat] = [:]

    init(controller: AppController) { self.controller = controller }

    func add(source: LibraryRecord? = nil, text: String = "") {
        if let entry {
            entry.makeKeyAndOrderFront(nil)
            return
        }
        let panel = TodoPanel(size: CGSize(width: 480, height: 72), desktop: false)
        entry = panel
        let title = source.map { String($0.displayTitle.prefix(200)) } ?? String(text.prefix(200))
        let body = source?.body ?? text
        let view = TodoEntry(controller: controller, title: title,
                             notes: title == body ? "" : body, close: { [weak panel] in panel?.close() })
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        panel.contentView = host
        panel.delegate = self
        controller.settings.workspaceTheme.apply(to: panel)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    var latestClosed: PinShelf.Reopen? {
        let tree = controller.store.todoTree
        guard let layout = closed.values.filter({ $0.scope.map { tree.byID[$0] != nil } ?? true })
            .max(by: { ($0.desktop?.closedAt ?? .distantPast) < ($1.desktop?.closedAt ?? .distantPast) }),
              let date = layout.desktop?.closedAt else { return nil }
        return (date, { [weak self] in self?.show(layout.scope) })
    }

    func show(_ scope: UUID?) {
        if panels[scope] == nil { show(scope, layout: closed.removeValue(forKey: scope)) }
        if let panel = panels[scope] {
            shelf.reveal(panel)
            panel.clearAutomaticControlFocus()
        }
    }

    private func show(_ scope: UUID?, layout: Layout?) {
        guard panels[scope] == nil else { return }
        let panel = TodoPanel(size: CGSize(width: 410, height: 380), desktop: true)
        panel.pinID = layout?.windowID ?? scope ?? UUID()
        panels[scope] = panel
        panel.title = scope.flatMap { controller.store.todoTree.byID[$0]?.title } ?? LibrarySection.todos.label
        panel.minSize = CGSize(width: 300, height: 175)
        if let area = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })?.visibleFrame {
            panel.setFrameOrigin(CGPoint(x: area.midX - 205, y: area.midY - 190))
        } else { panel.center() }
        if let layout {
            panel.level = layout.pinned ? .floating : .normal
            if let height = layout.expandedHeight {
                heights[scope] = height
                panel.minSize.height = 46
                panel.maxSize.height = 46
            }
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(layout.frame) }) {
                panel.setFrame(layout.frame, display: false)
            }
        } else {
            let delta = CGFloat((panels.count - 1) % 6) * 28
            panel.setFrameOrigin(CGPoint(x: panel.frame.minX + delta, y: panel.frame.minY - delta))
        }
        panel.pinned = panel.level == .floating
        panel.collapsed = heights[scope] != nil
        panel.expandContent = { [weak self, weak panel] in
            if panel?.collapsed == true { self?.collapse(scope) }
        }
        panel.contentActions = { [weak panel, weak controller] menu in
            guard let controller else { return }
            let item = scope.flatMap { controller.store.todoTree.byID[$0] }
            if let item {
                menu.desktopAction(uiText("复制", "Copy")) { [weak controller] in controller?.copyRecordContents(item, origin: .manager) }
            }
            if controller.store.todoTree.depth(scope) < TodoTree.limit {
                menu.desktopAction(scope == nil ? uiText("添加待办", "Add Task") : uiText("添加子待办", "Add Subtask")) { [weak panel] in
                    if panel?.collapsed == true {
                        panel?.pendingChild = true
                        panel?.expandContent?()
                    } else { panel?.addChild?() }
                }
            }
            if let item {
                menu.desktopAction(uiText("编辑", "Edit")) { [weak controller] in controller?.showQuickDetail(item) }
                menu.desktopAction(uiText("在内容库中查看", "Show in Library")) { [weak controller] in controller?.revealInLibrary(item) }
            }
        }
        let view = TodoDesktop(controller: controller, scope: scope, panel: panel)
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        panel.contentView = host
        controller.settings.workspaceTheme.apply(to: panel)
        shelf.register(panel, options: layout?.desktop ?? DesktopOptions())
        panel.delegate = self
        panel.onChange = { [weak self] in self?.save() }
        if shelf.tabs[panel.pinID] == nil { panel.orderFront(nil) }
        panel.clearAutomaticControlFocus()
    }

    func pin(_ scope: UUID?, _ pinned: Bool) {
        panels[scope]?.pinned = pinned
        panels[scope]?.level = pinned ? .floating : .normal
        save()
    }

    func collapse(_ scope: UUID?) {
        guard let panel = panels[scope], panel.finishDesktopEditing() else { return }
        var frame = panel.frame
        let top = frame.maxY
        if let height = heights.removeValue(forKey: scope) {
            panel.maxSize.height = 10000
            panel.minSize.height = 175
            frame.size.height = height
        } else {
            heights[scope] = frame.height
            panel.minSize.height = 46
            panel.maxSize.height = 46
            frame.size.height = 46
        }
        panel.collapsed = heights[scope] != nil
        frame.origin.y = top - frame.height
        panel.setFrame(frame, display: true)
        save()
    }

    func surface(for window: NSWindow) -> LibraryNotice.Surface? {
        panels.first(where: { $0.value === window }).map { .todoDesktop($0.key) }
    }

    func close(_ scope: UUID?) {
        if let panel = panels[scope], panel.finishDesktopEditing() { panel.close() }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        (sender as? TodoPanel)?.finishDesktopEditing() ?? true
    }

    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? TodoPanel else { return }
        if entry === panel { entry = nil }
        else if let pair = panels.first(where: { $0.value === panel }) {
            var state = layout(pair.key, panel)
            state.desktop = shelf.closedOptions(for: panel)
            closed[pair.key] = state
            shelf.unregister(panel)
            panel.commit = nil
            panel.addChild = nil
            panels.removeValue(forKey: pair.key)
            heights.removeValue(forKey: pair.key)
            save()
        }
    }

    func windowWillMove(_ notification: Notification) { shelf.windowWillMove(notification) }
    func windowDidMove(_ notification: Notification) { shelf.windowDidMove(notification) }
    func windowDidEndLiveResize(_ notification: Notification) { save() }

    private func layout(_ scope: UUID?, _ panel: TodoPanel) -> Layout {
        Layout(scope: scope, frame: panel.frame, pinned: panel.level == .floating,
               expandedHeight: heights[scope], desktop: panel.options, windowID: panel.pinID)
    }

    private func save() {
        let layouts = panels.map { layout($0.key, $0.value) } + closed.values
        if let data = try? JSONEncoder().encode(layouts) { controller.settings.defaults.set(data, forKey: key) }
    }

    func restore() {
        guard let data = controller.settings.defaults.data(forKey: key),
              let layouts = try? JSONDecoder().decode([Layout].self, from: data) else { return }
        for layout in layouts where layout.scope == nil || layout.scope.flatMap({ controller.store.todoTree.byID[$0] }) != nil {
            if layout.desktop?.closedAt != nil { closed[layout.scope] = layout }
            else { show(layout.scope, layout: layout) }
        }
    }

    func apply(_ theme: WorkspaceTheme) {
        theme.apply(to: entry)
        for panel in panels.values { theme.apply(to: panel) }
    }

    func finishEditing() -> Bool { panels.values.allSatisfy { $0.finishDesktopEditing() } }

    func stop() {
        save()
        entry?.close()
        for panel in panels.values {
            shelf.unregister(panel)
            panel.delegate = nil
            panel.close()
        }
        heights.removeAll()
        panels.removeAll()
    }
}

private struct TodoEntry: View {
    let controller: AppController
    @State var title: String
    let notes: String
    let close: () -> Void
    @FocusState private var focused: Bool
    @State private var failed = false

    var body: some View {
        let theme = controller.settings.workspaceTheme
        HStack(spacing: 12) {
            FoldIcon("checkmark.circle", size: 20).foregroundStyle(theme.accent)
            TextField(uiText("添加待办", "Add task"), text: $title)
                .textFieldStyle(.plain).font(.system(size: 16)).focused($focused).focusEffectDisabled()
                .onSubmit(save).onExitCommand(perform: close).onAppear { focused = true }
            Button(action: save) { FoldIcon("arrow.uturn.backward") }
                .buttonStyle(WorkspaceControlStyle(primary: true)).modifier(TodoFocus()).accessibilityLabel(uiText("保存", "Save"))
        }
        .foregroundStyle(theme.ink).padding(.horizontal, 18).frame(maxHeight: .infinity)
        .background(theme.canvas, in: RoundedRectangle(cornerRadius: 16))
        .workspaceTheme(theme).onExitCommand(perform: close)
        .alert(uiText("待办未保存，请检查磁盘空间。", "Task not saved. Check disk space."), isPresented: $failed) {
            Button(uiText("好", "OK")) {}
        }
    }

    private func save() {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { focused = true; return }
        if controller.store.newTodo(title, body: notes) != nil { close() }
        else { failed = true }
    }
}

private struct TodoDesktop: View {
    let controller: AppController
    let scope: UUID?
    weak var panel: TodoPanel?

    var body: some View {
        let theme = controller.settings.workspaceTheme
        let windows = controller.todoWindows
        let pinned = panel?.pinned == true
        let collapsed = panel?.collapsed == true
        VStack(spacing: 0) {
            HStack(spacing: 3) {
                if let scope, let item = controller.store.todoTree.byID[scope] {
                    TodoCompletion(store: controller.store, record: item)
                }
                Text(scope.flatMap { controller.store.todoTree.byID[$0]?.title } ?? LibrarySection.todos.label)
                    .font(theme.titleFont(15)).lineLimit(1)
                Spacer(minLength: 0)
                Button { panel?.showDesktopMenu() } label: { FoldIcon("ellipsis") }
                    .modifier(TodoFocus()).accessibilityLabel(uiText("更多", "More"))
                Button { windows.pin(scope, !pinned) } label: {
                    FoldIcon(pinned ? "pin.fill" : "pin").foregroundStyle(pinned ? theme.accent : theme.muted)
                }.modifier(TodoFocus()).accessibilityLabel(pinned ? uiText("取消置顶", "Unpin") : uiText("置顶", "Pin"))
                Button { windows.collapse(scope) } label: {
                    FoldIcon(collapsed ? "chevron.down" : "chevron.up")
                }.modifier(TodoFocus()).accessibilityLabel(uiText("折叠或展开", "Collapse or expand"))
                Button { windows.close(scope) } label: { FoldIcon("xmark") }.modifier(TodoFocus()).accessibilityLabel(uiText("关闭", "Close"))
            }.buttonStyle(WorkspaceControlStyle()).padding(.horizontal, 14).frame(height: 46)
                .background(Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()))
            if !collapsed {
                WorkspaceDivider()
                TodoList(controller: controller, desktop: true, scope: scope, desktopPanel: panel)
                if let notice = controller.store.notice(for: .todoDesktop(scope)) ?? controller.store.toast(for: .todoDesktop(scope)) {
                    WorkspaceFeedback(controller: controller, notice: notice).padding(5)
                }
            }
        }.foregroundStyle(theme.ink).background(theme.canvas, in: RoundedRectangle(cornerRadius: 15))
            .workspaceTheme(theme)
            .onChange(of: controller.store.revision) {
                if let scope, controller.store.todoTree.byID[scope] == nil { windows.close(scope) }
            }
    }
}
