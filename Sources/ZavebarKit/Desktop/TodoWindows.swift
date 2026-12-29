import AppKit
import SwiftUI

private final class TodoPanel: NSPanel {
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
    private let key = "todoDesktopPanels"

    private struct Layout: Codable {
        enum CodingKeys: String, CodingKey { case scope = "group", frame, pinned, expandedHeight }
        var scope: UUID?
        var frame: CGRect
        var pinned: Bool
        var expandedHeight: CGFloat?
    }
    private var heights: [UUID?: CGFloat] = [:]

    init(controller: AppController) { self.controller = controller }

    func add(source: LibraryRecord? = nil) {
        if let entry {
            entry.makeKeyAndOrderFront(nil)
            return
        }
        let panel = TodoPanel(size: CGSize(width: 480, height: 72), desktop: false)
        entry = panel
        let title = source.map { String($0.displayTitle.prefix(200)) } ?? ""
        let body = source?.body ?? ""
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

    func show(_ scope: UUID?) { show(scope, layout: nil) }

    private func show(_ scope: UUID?, layout: Layout?) {
        if let panel = panels[scope] { panel.makeKeyAndOrderFront(nil); return }
        let panel = TodoPanel(size: CGSize(width: 410, height: 380), desktop: true)
        panels[scope] = panel
        panel.title = scope.flatMap { controller.store.todoTree.byID[$0]?.title } ?? LibrarySection.todos.label
        panel.minSize = CGSize(width: 300, height: 175)
        panel.center()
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
        let view = TodoDesktop(controller: controller, scope: scope, pinned: panel.level == .floating,
                               collapsed: heights[scope] != nil)
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        panel.contentView = host
        controller.settings.workspaceTheme.apply(to: panel)
        panel.delegate = self
        if layout == nil { panel.makeKeyAndOrderFront(nil) } else { panel.orderFront(nil) }
        panel.clearAutomaticControlFocus()
        save()
    }

    func pin(_ scope: UUID?, _ pinned: Bool) {
        panels[scope]?.level = pinned ? .floating : .normal
        save()
    }

    func collapse(_ scope: UUID?) {
        guard let panel = panels[scope] else { return }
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
        frame.origin.y = top - frame.height
        panel.setFrame(frame, display: true)
        save()
    }

    func surface(for window: NSWindow) -> LibraryNotice.Surface? {
        panels.first(where: { $0.value === window }).map { .todoDesktop($0.key) }
    }

    func close(_ scope: UUID?) { panels[scope]?.close() }

    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? TodoPanel else { return }
        if entry === panel { entry = nil }
        else if let pair = panels.first(where: { $0.value === panel }) {
            panels.removeValue(forKey: pair.key)
            heights.removeValue(forKey: pair.key)
            save()
        }
    }

    func windowDidMove(_ notification: Notification) { save() }
    func windowDidEndLiveResize(_ notification: Notification) { save() }

    private func save() {
        let layouts = panels.map { Layout(scope: $0.key, frame: $0.value.frame,
                                          pinned: $0.value.level == .floating, expandedHeight: heights[$0.key]) }
        if let data = try? JSONEncoder().encode(layouts) { controller.settings.defaults.set(data, forKey: key) }
    }

    func restore() {
        guard let data = controller.settings.defaults.data(forKey: key),
              let layouts = try? JSONDecoder().decode([Layout].self, from: data) else { return }
        for layout in layouts where layout.scope == nil || layout.scope.flatMap({ controller.store.todoTree.byID[$0] }) != nil {
            show(layout.scope, layout: layout)
        }
    }

    func apply(_ theme: WorkspaceTheme) {
        theme.apply(to: entry)
        for panel in panels.values { theme.apply(to: panel) }
    }

    func stop() {
        save()
        entry?.close()
        for panel in panels.values { panel.delegate = nil; panel.close() }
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
    @State var pinned: Bool
    @State var collapsed: Bool

    var body: some View {
        let theme = controller.settings.workspaceTheme
        let windows = controller.todoWindows
        VStack(spacing: 0) {
            HStack(spacing: 3) {
                if let scope, let item = controller.store.todoTree.byID[scope] {
                    TodoCompletion(store: controller.store, record: item)
                }
                Text(scope.flatMap { controller.store.todoTree.byID[$0]?.title } ?? LibrarySection.todos.label)
                    .font(theme.titleFont(15)).lineLimit(1)
                Spacer(minLength: 0)
                Button { pinned.toggle(); windows.pin(scope, pinned) } label: {
                    FoldIcon(pinned ? "pin.fill" : "pin").foregroundStyle(pinned ? theme.accent : theme.muted)
                }.modifier(TodoFocus()).accessibilityLabel(uiText("置顶", "Pin"))
                Button { collapsed.toggle(); windows.collapse(scope) } label: {
                    FoldIcon(collapsed ? "chevron.down" : "chevron.up")
                }.modifier(TodoFocus()).accessibilityLabel(uiText("折叠或展开", "Collapse or expand"))
                Button { windows.close(scope) } label: { FoldIcon("xmark") }.modifier(TodoFocus()).accessibilityLabel(uiText("关闭", "Close"))
            }.buttonStyle(WorkspaceControlStyle()).padding(.horizontal, 14).frame(height: 46)
                .background(Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()))
            if !collapsed {
                WorkspaceDivider()
                TodoList(controller: controller, desktop: true, scope: scope)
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
