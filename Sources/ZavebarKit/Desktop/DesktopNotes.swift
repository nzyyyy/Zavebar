import AppKit
import SwiftUI

struct DesktopNoteState: Codable, Equatable {
    enum Tint: String, Codable, CaseIterable {
        case standard = "跟随主题", yellow = "浅黄", mint = "薄荷", blue = "天蓝", pink = "玫瑰"
        var title: String {
            switch self {
            case .standard: uiText(rawValue, "Match Theme")
            case .yellow: uiText(rawValue, "Yellow")
            case .mint: uiText(rawValue, "Mint")
            case .blue: uiText(rawValue, "Sky Blue")
            case .pink: uiText(rawValue, "Rose")
            }
        }
        var color: Color {
            switch self {
            case .standard: .clear
            case .yellow: .yellow
            case .mint: .mint
            case .blue: .blue
            case .pink: .pink
            }
        }
    }

    let id: UUID
    var frame: CGRect
    var dockEdge: PinDockEdge? = nil
    var pinned = true
    var collapsed = false
    var tint = Tint.standard
    var desktop: DesktopOptions?
}

@MainActor
final class DesktopNoteManager: NSObject, NSWindowDelegate {
    private unowned let controller: AppController
    private(set) var panels: [UUID: DesktopNotePanel] = [:]
    private var shelf: PinShelf { controller.captureTools.pins }
    private var closed: [UUID: DesktopNoteState] = [:]
    private var pendingSave: Task<Void, Never>?
    private var url: URL { controller.store.directory.appendingPathComponent("desktop-notes.json") }

    init(controller: AppController) {
        self.controller = controller
        super.init()
    }

    var latestClosed: PinShelf.Reopen? {
        let notes = controller.store.records.filter { $0.kind == .note && $0.deletedAt == nil }
        guard let note = notes.filter({ closed[$0.id] != nil }).max(by: {
            (closed[$0.id]?.desktop?.closedAt ?? .distantPast) < (closed[$1.id]?.desktop?.closedAt ?? .distantPast)
        }), let date = closed[note.id]?.desktop?.closedAt else { return nil }
        return (date, { [weak controller] in controller?.showDesktopNote(note) })
    }

    func restore() {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let states = try JSONDecoder().decode([DesktopNoteState].self, from: Data(contentsOf: url))
            for state in states where panels[state.id] == nil {
                guard let record = controller.store.records.first(where: {
                    $0.id == state.id && $0.kind == .note && $0.deletedAt == nil
                }) else { continue }
                if state.desktop?.closedAt != nil {
                    closed[state.id] = state
                    continue
                }
                let panel = create(record, state: state)
                if shelf.tabs[state.id] != nil { continue }
                panel.orderFrontRegardless()
                panel.clearAutomaticFocus()
            }
        } catch { controller.store.notify(uiText("无法恢复桌面便签：\(error.localizedDescription)", "Couldn’t restore desktop notes: \(error.localizedDescription)")) }
    }

    func show(_ record: LibraryRecord) {
        guard record.kind == .note, record.deletedAt == nil else { return }
        let panel: DesktopNotePanel
        if let existing = panels[record.id] {
            panel = existing
        } else if let state = closed.removeValue(forKey: record.id) {
            panel = create(record, state: state)
        } else {
            let point = NSEvent.mouseLocation
            let area = NSScreen.screens.first { $0.visibleFrame.contains(point) }?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
            let offset = CGFloat(panels.count % 8) * 24
            let frame = CGRect(x: area.midX - 160 + offset, y: area.midY - 180 - offset, width: 320, height: 360)
            panel = create(record, state: DesktopNoteState(id: record.id, frame: frame))
            save()
        }
        NSApp.activate()
        shelf.reveal(panel)
        panel.clearAutomaticFocus()
    }

    private func create(_ record: LibraryRecord, state: DesktopNoteState) -> DesktopNotePanel {
        let panel = DesktopNotePanel(record: record, controller: controller, state: state)
        panels[state.id] = panel
        panel.pinID = state.id
        panel.commit = { [weak panel] in panel?.inputHost.finishEditing() == true }
        panel.expandContent = { [weak panel] in
            if panel?.state.collapsed == true { panel?.toggleCollapse() }
        }
        panel.contentActions = { [weak controller, weak panel] menu in
            menu.desktopAction(uiText("复制", "Copy")) { [weak controller] in controller?.copyRecordContents(record, origin: .manager) }
            let colors = NSMenu()
            for tint in DesktopNoteState.Tint.allCases {
                let item = colors.desktopAction(tint.title) { [weak panel] in panel?.setTint(tint) }
                item.state = panel?.state.tint == tint ? .on : .off
            }
            menu.addItem(withTitle: uiText("便签颜色", "Note Color"), action: nil, keyEquivalent: "").submenu = colors
            menu.desktopAction(uiText("独立编辑", "Open in Editor")) { [weak panel, weak controller] in
                guard let panel, panel.finishDesktopEditing() else { return }
                panel.close()
                controller?.openNoteEditor(record)
            }
            menu.desktopAction(uiText("在内容库中查看", "Show in Library")) { [weak controller] in
                controller?.revealInLibrary(record)
            }
        }
        shelf.register(panel, options: state.desktop ?? DesktopOptions(edge: state.dockEdge))
        panel.delegate = self
        panel.changed = { [weak self] in self?.scheduleSave() }
        panel.onChange = { [weak panel, weak self] in
            panel?.rememberFrame()
            self?.scheduleSave()
        }
        panel.rememberFrame()
        return panel
    }

    func windowDidMove(_ notification: Notification) { shelf.windowDidMove(notification) }
    func windowDidResize(_ notification: Notification) { shelf.windowDidResize(notification) }
    func windowWillMove(_ notification: Notification) { shelf.windowWillMove(notification) }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        (sender as? DesktopNotePanel)?.inputHost.finishEditing() ?? false
    }

    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? DesktopNotePanel else { return }
        var state = panel.state
        state.desktop = shelf.closedOptions(for: panel)
        closed[state.id] = state
        shelf.unregister(panel)
        panel.changed = nil
        panel.contentView = nil
        panels.removeValue(forKey: panel.state.id)
        save()
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            self?.save()
        }
    }

    private func save() {
        pendingSave?.cancel()
        do {
            try JSONEncoder().encode(panels.values.map(\.state) + closed.values).write(to: url, options: .atomic)
        } catch { controller.store.notify(uiText("桌面便签布局保存失败：\(error.localizedDescription)", "Couldn’t save desktop note layout: \(error.localizedDescription)")) }
    }

    func stop() {
        if !panels.isEmpty { save() }
        for panel in panels.values {
            shelf.unregister(panel)
            panel.delegate = nil
            panel.changed = nil
            panel.close()
            panel.contentView = nil
        }
        panels.removeAll()
    }
}

@MainActor @Observable
final class DesktopNotePanel: DesktopPanel {
    static let headerHeight: CGFloat = 40
    let inputHost: NoteWindowHost
    private(set) var state: DesktopNoteState
    var changed: (() -> Void)?
    override var canBecomeKey: Bool { true }

    init(record: LibraryRecord, controller: AppController, state: DesktopNoteState) {
        self.state = state
        inputHost = NoteWindowHost(controller: controller)
        super.init(contentRect: state.frame, styleMask: [.borderless, .resizable, .closable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        title = record.displayTitle
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        level = state.pinned ? .floating : .normal
        let view = DesktopNoteView(record: record, controller: controller, panel: self)
        let host = PanelHostingView(rootView: view)
        host.sizingOptions = []
        host.themeProvider = { [settings = controller.settings] in settings.workspaceTheme }
        contentView = host
        controller.settings.workspaceTheme.apply(to: self)
        fit()
    }

    override func becomeKey() {
        super.becomeKey()
        clearAutomaticFocus()
    }

    func clearAutomaticFocus() {
        // Keep the title field editor or body caret, but don't auto-select a toolbar button.
        if !(firstResponder is NSTextView) { makeFirstResponder(nil) }
    }

    // A borderless panel has no standard close button for AppKit to click.
    override func performClose(_ sender: Any?) {
        guard delegate?.windowShouldClose?(self) != false else { return }
        close()
    }

    func rememberFrame() {
        state.desktop = options
        state.dockEdge = options.edge
        if state.collapsed {
            state.frame.origin = CGPoint(x: frame.minX, y: frame.maxY - state.frame.height)
            state.frame.size.width = frame.width
        } else {
            state.frame = frame
        }
    }

    func fit() {
        var rect = state.frame
        rect.size.width = max(256, rect.width)
        rect.size.height = max(160, rect.height)
        rect = PinShelf.visibleFrame(rect)
        state.frame = rect
        if state.collapsed {
            minSize = NSSize(width: 256, height: Self.headerHeight)
            maxSize = NSSize(width: 10000, height: Self.headerHeight)
        } else {
            maxSize = NSSize(width: 10000, height: 10000)
            minSize = NSSize(width: 256, height: 160)
        }
        if state.collapsed {
            rect.origin.y = rect.maxY - Self.headerHeight
            rect.size.height = Self.headerHeight
        }
        setFrame(rect, display: true)
    }

    func toggleCollapse() {
        guard inputHost.finishEditing() else { return }
        state.collapsed.toggle()
        fit()
        changed?()
    }

    func togglePin() {
        state.pinned.toggle()
        level = state.pinned ? .floating : .normal
        changed?()
    }

    func setTint(_ tint: DesktopNoteState.Tint) {
        state.tint = tint
        changed?()
    }
}

private struct DesktopNoteView: View {
    let record: LibraryRecord
    let controller: AppController
    weak var panel: DesktopNotePanel?
    @State private var editor = NoteEditorController()
    @State private var hovering = false
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if let panel { note(panel) }
    }

    private func note(_ panel: DesktopNotePanel) -> some View {
        let collapsed = panel.state.collapsed
        let pinned = panel.state.pinned
        let quiet = !hovering && activeState == .inactive && contrast != .increased
        let tint = panel.state.tint
        let theme = controller.settings.workspaceTheme
        return VStack(spacing: 0) {
            HStack(spacing: 9) {
                Text(collapsed ? record.displayTitle : uiText("便签", "Note"))
                    .font(.headline).lineLimit(1).frame(minWidth: 28, maxWidth: .infinity, alignment: .leading)
                    .frame(height: DesktopNotePanel.headerHeight)
                    .overlay(NoteDragArea())
                HStack(spacing: 7) {
                    if !collapsed { NoteTools(editor: editor, compact: true) }
                    Menu {
                        Picker(uiText("便签颜色", "Note Color"), selection: Binding(get: { tint }, set: { panel.setTint($0) })) {
                            ForEach(DesktopNoteState.Tint.allCases, id: \.self) { color in
                                Text(color.title).tag(color)
                            }
                        }.pickerStyle(.inline)
                    } label: { FoldIcon("paintpalette") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help(uiText("便签颜色", "Note Color")).accessibilityLabel(uiText("便签颜色", "Note Color"))
                    Button { panel.showDesktopMenu() } label: { FoldIcon("ellipsis") }
                        .help(uiText("更多", "More")).accessibilityLabel(uiText("更多", "More"))
                    Button { panel.togglePin() } label: {
                        FoldIcon(pinned ? "pin.fill" : "pin")
                    }.help(pinned ? uiText("取消置顶", "Unpin") : uiText("置顶", "Pin")).accessibilityLabel(pinned ? uiText("取消置顶", "Unpin") : uiText("置顶", "Pin"))
                    Button { panel.toggleCollapse() } label: {
                        FoldIcon(collapsed ? "chevron.down" : "chevron.up")
                    }.help(collapsed ? uiText("展开", "Expand") : uiText("折叠", "Collapse")).accessibilityLabel(collapsed ? uiText("展开", "Expand") : uiText("折叠", "Collapse"))
                    Button { panel.performClose(nil) } label: { FoldIcon("xmark") }
                        .help(uiText("关闭桌面便签，保留内容库记录", "Close desktop note and keep it in the library")).accessibilityLabel(uiText("关闭桌面便签", "Close Desktop Note"))
                }
                .opacity(quiet ? 0.68 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: quiet)
            }
            .buttonStyle(.plain).padding(.horizontal, 14)
            .frame(height: DesktopNotePanel.headerHeight)
            .background(tint.color.opacity(0.16))
            .onHover { hovering = $0 }
            if !collapsed {
                if let notice = controller.store.notice(for: .desktop(record.id)) {
                    WorkspaceFeedback(controller: controller, notice: notice).padding(5)
                }
                WorkspaceDivider()
                PanelScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        QuickInput(controller: controller, note: record, prompt: uiText("便签标题", "Note title"), origin: .manager,
                                   titleFont: .systemFont(ofSize: 19, weight: .semibold), focusWhenEmpty: false,
                                   onField: { [weak panel] in panel?.inputHost.titleField = $0 })
                            .frame(height: 28).accessibilityLabel(uiText("便签标题", "Note title"))
                        RichNoteEditor(record: record, controller: controller, origin: .manager, editor: editor,
                                       onEditor: { [weak panel] in panel?.inputHost.editor = $0 })
                            .accessibilityLabel(uiText("便签正文", "Note body"))
                    }.padding(.vertical, 16)
                }
            }
        }
        .foregroundStyle(theme.ink)
        .background(tint.color.opacity(0.12).background(theme.canvas))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .environment(\.workspaceTheme, theme)
    }
}

private struct NoteDragArea: NSViewRepresentable {
    final class Handle: NSView {
        override func mouseDown(with event: NSEvent) {
            guard let panel = window as? DesktopNotePanel else { return }
            if event.clickCount == 2 { panel.toggleCollapse() }
            else {
                guard !panel.locked else { return }
                panel.shelf?.beginDrag(panel)
                panel.performDrag(with: event)
            }
        }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ nsView: Handle, context: Context) {}
}
