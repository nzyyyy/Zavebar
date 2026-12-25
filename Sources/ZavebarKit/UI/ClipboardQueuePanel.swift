import SwiftUI

extension ClipboardQueue {
    private static let expandedSize = NSSize(width: 348, height: 328)
    private static let barSize = NSSize(width: 520, height: 56)

    func show(adding texts: [String] = []) {
        if panel == nil {
            collect()
            let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
            let visible = screen?.visibleFrame ?? .zero
            let size = Self.expandedSize
            let origin = NSPoint(x: visible.maxX - size.width - 20, y: visible.maxY - size.height - 20)
            let window = NSPanel(contentRect: NSRect(origin: origin, size: size),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = true
            window.becomesKeyOnlyIfNeeded = true
            window.hidesOnDeactivate = false
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let host = NSHostingView(rootView: ClipboardQueueView(queue: self))
            host.sizingOptions = []
            window.contentView = host
            panel = window
        }
        append(texts)
        setCompact(false)
        panel?.orderFrontRegardless()
    }

    func setCompact(_ compact: Bool) {
        guard compact != isCompact, !compact || !isCollectingView else { return }
        preview.hide()
        isCompact = compact
        guard let panel else { return }
        var frame = panel.frame
        let top = frame.maxY, right = frame.maxX
        frame.size = compact ? Self.barSize : Self.expandedSize
        frame.origin.x = right - frame.width
        frame.origin.y = top - frame.height
        if let visible = panel.screen?.visibleFrame {
            frame.size.width = min(frame.width, visible.width)
            frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
            frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
        }
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }
}

struct ClipboardQueueView: View {
    let queue: ClipboardQueue
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var hovered: UUID?
    @State private var confirmingClose = false
    private var theme: WorkspaceTheme { queue.clipboard.settings.workspaceTheme }
    private var collecting: Bool { queue.isCollectingView }
    private var finished: Bool { queue.phase == .finished }
    private var currentID: UUID? {
        if collecting || finished { return queue.items.last?.id }
        return queue.items.indices.contains(queue.index) ? queue.items[queue.index].id : nil
    }
    private var progress: String {
        if collecting { return queue.items.isEmpty ? "" : uiText("\(queue.items.count) 项", englishCount(queue.items.count, "item")) }
        if finished { return uiText("已完成", "Done") }
        return "\(queue.index + 1) / \(queue.items.count)"
    }

    var body: some View {
        Group {
            if queue.isCompact {
                bar
            } else {
                VStack(spacing: 0) {
                    header
                    WorkspaceDivider()
                    if let warning {
                        Text(warning).font(.callout).foregroundStyle(theme.muted)
                            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16).padding(.top, 6)
                    }
                    content
                    WorkspaceDivider()
                    footer
                }
            }
        }
        .foregroundStyle(theme.ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.canvas, in: RoundedRectangle(cornerRadius: 14))
        .padding(queue.isCompact ? 5 : 8)
        .foldShell(theme, glass: queue.clipboard.settings.liquidGlassEnabled && !reduceTransparency)
        .workspaceTheme(theme)
        .alert(uiText("关闭并清空队列？", "Close and clear the queue?"), isPresented: $confirmingClose) {
            Button(uiText("取消", "Cancel"), role: .cancel) {}
            Button(uiText("关闭并清空", "Close and Clear"), role: .destructive, action: queue.close)
        }
        .onChange(of: theme, initial: true) { _, value in value.apply(to: queue.panel) }
        .onChange(of: queue.phase, initial: true) { _, _ in queue.panel?.clearAutomaticControlFocus() }
        .onChange(of: queue.isCompact) { _, _ in queue.panel?.clearAutomaticControlFocus() }
        .onChange(of: queue.items.isEmpty) { _, empty in
            if empty { queue.panel?.clearAutomaticControlFocus() }
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            HStack(spacing: 7) {
                FoldIcon(collecting ? "doc.on.doc" : "clipboard", size: 21)
                Text(collecting ? uiText("连续复制", "Copy Queue") : uiText("顺序粘贴", "Paste Queue"))
                    .font(.system(size: 17, weight: .semibold))
                Text(progress).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(finished ? theme.accent : theme.muted)
                Spacer(minLength: 0)
            }.contentShape(Rectangle()).gesture(WindowDragGesture())
            if collecting {
                control("trash", uiText("清空队列", "Clear Queue"), iconOnly: true, action: queue.clear)
                    .disabled(queue.items.isEmpty)
                Rectangle().fill(theme.line).frame(width: 1, height: 16).padding(.horizontal, 3)
            }
            pauseControl
            if !collecting { toggle }
            close
        }.padding(.leading, 16).padding(.trailing, 10).frame(height: 55)
    }

    @ViewBuilder private var pauseControl: some View {
        // Keep the same button in the focus chain when its action changes.
        if !finished && (queue.isCompact || queue.phase != .interrupted) {
            let paused = queue.phase == .collectionPaused || queue.phase == .interrupted
            let pauseTitle = collecting ? uiText("暂停收集", "Pause Collection") : uiText("暂停粘贴", "Pause Pasting")
            let resumeTitle = collecting ? uiText("恢复收集", "Resume Collection") : uiText("继续粘贴", "Resume Pasting")
            control(paused ? "play.fill" : "pause.fill", paused ? resumeTitle : pauseTitle, iconOnly: true) {
                if !paused { queue.pause() }
                else if collecting { queue.collect() }
                else { queue.start() }
            }
        }
    }

    private var toggle: some View {
        control(queue.isCompact ? "chevron.down" : "chevron.up",
                queue.isCompact ? uiText("展开队列", "Expand Queue") : uiText("收起为悬浮条", "Collapse to Bar"),
                iconOnly: true) { queue.setCompact(!queue.isCompact) }
    }

    private var close: some View {
        control("xmark", queue.items.isEmpty ? uiText("关闭", "Close") : uiText("关闭并清空", "Close and Clear"), iconOnly: true) {
            if queue.items.isEmpty { queue.close() }
            else { confirmingClose = true }
        }
    }

    private var bar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 12) {
                Text(progress).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(theme.accent).fixedSize()
                if !finished, queue.items.indices.contains(queue.index) {
                    let item = queue.items[queue.index]
                    queueText(item, past: false, active: false).id(item.id)
                } else {
                    Spacer(minLength: 0)
                }
            }.contentShape(Rectangle()).gesture(WindowDragGesture())
            Rectangle().fill(theme.line).frame(width: 1, height: 20).padding(.horizontal, 6)
            back
            pauseControl
            nextAction
            toggle
            close
        }.padding(.leading, 16).padding(.trailing, 8)
    }

    private func queueText(_ item: ClipboardQueue.Item, past: Bool, active: Bool) -> some View {
        Text(verbatim: item.text)
            .font(.system(size: 13.5, weight: past ? .medium : .semibold))
            .foregroundStyle(active ? theme.accent : past ? theme.muted : theme.ink)
            .lineLimit(1).truncationMode(queue.isCompact ? .middle : .tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .overlay {
                QueueHoverArea { inside, width in
                    if inside {
                        let font = NSFont.systemFont(ofSize: 13.5, weight: past ? .medium : .semibold)
                        let sample = String(item.text.prefix(512))
                        if sample.contains(where: \.isNewline) || sample.size(withAttributes: [.font: font]).width > width {
                            queue.preview.show(item, in: queue.panel, theme: theme, compact: queue.isCompact)
                        }
                    } else {
                        queue.preview.leave(item.id)
                    }
                }
            }
            .onDisappear { queue.preview.leave(item.id) }
    }

    @ViewBuilder private var content: some View {
        if queue.items.isEmpty {
            VStack(spacing: 12) {
                FoldIcon("doc.on.doc", size: 25).foregroundStyle(theme.accent).frame(width: 46, height: 46)
                    .background(theme.selection, in: RoundedRectangle(cornerRadius: 13))
                Text(queue.phase == .collectionPaused ? uiText("已暂停收集", "Collection paused") : uiText("复制文本或链接以加入队列", "Copy text or links to add them here."))
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(theme.muted)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                List {
                    ForEach(Array(queue.items.enumerated()), id: \.element.id) { position, item in
                        row(item, position).id(item.id)
                            .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
                            .moveDisabled(!collecting)
                    }.onMove(perform: queue.move)
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 37)
                .contentMargins(.vertical, 0, for: .scrollContent)
                .onChange(of: currentID, initial: true) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }.padding(.vertical, 7)
        }
    }

    private func row(_ item: ClipboardQueue.Item, _ position: Int) -> some View {
        let past = !collecting && position < queue.index
        let active = !collecting && position == queue.index
        let editing = collecting && hovered == item.id
        return HStack(spacing: 12) {
            if past {
                FoldIcon("checkmark", size: 17).foregroundStyle(theme.accent).frame(width: 24)
            } else {
                Text("\(position + 1)").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(active ? theme.canvas : theme.muted)
                    .frame(minWidth: 24, minHeight: 24)
                    .background(active ? theme.accent : editing ? theme.canvas : theme.surface, in: RoundedRectangle(cornerRadius: 7))
            }
            queueText(item, past: past, active: active)
            if active {
                Text(queue.phase == .pasting ? "⌘V" : uiText("已暂停", "Paused"))
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.accent)
                    .padding(.horizontal, 8).frame(height: 21).background(theme.canvas, in: RoundedRectangle(cornerRadius: 6))
            } else if editing {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(2), spacing: 3), count: 2), spacing: 3) {
                    ForEach(0..<6) { _ in Circle().fill(theme.muted).frame(width: 2, height: 2) }
                }.frame(width: 8).accessibilityHidden(true)
                control("trash", uiText("移除", "Remove"), iconOnly: true) { queue.remove(item.id) }
            }
        }
        .padding(.horizontal, 9).frame(height: 35)
        .background(active ? theme.selection : editing ? theme.surface : .clear, in: RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hovered = item.id } else if hovered == item.id { hovered = nil }
        }
        .accessibilityActions {
            if collecting { Button(uiText("移除", "Remove")) { queue.remove(item.id) } }
        }
        .padding(.horizontal, 2).frame(height: 37)
    }

    private var back: some View {
        control("arrow.uturn.backward", uiText("撤回", "Back"), iconOnly: queue.isCompact, action: queue.undo)
            .disabled(queue.index == 0)
    }

    @ViewBuilder private var nextAction: some View {
        switch queue.phase {
        case .pasting, .interrupted:
            if queue.phase == .interrupted && !queue.isCompact {
                control("queue.next", uiText("继续粘贴", "Resume"), primary: true, action: queue.start)
            } else {
                control("queue.skip", uiText("跳过", "Skip"), iconOnly: queue.isCompact, action: queue.skip)
                    .disabled(queue.phase == .interrupted)
            }
        case .finished: control("doc.on.doc", uiText("返回队列", "Back to Queue"), primary: true, action: queue.collect)
        case .collecting, .collectionPaused: control("queue.next", uiText("开始粘贴", "Start Pasting"), primary: true, action: queue.start)
                .disabled(queue.items.isEmpty)
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            if collecting {
                if !queue.items.isEmpty {
                    control("queue.reverse", uiText("反转顺序", "Reverse"), action: queue.reverse)
                        .disabled(queue.items.count < 2)
                }
            } else { back }
            Spacer(minLength: 0)
            nextAction
        }.padding(.leading, 10).padding(.trailing, 17).frame(height: 55)
    }

    private func control(_ icon: String, _ title: String, primary: Bool = false, iconOnly: Bool = false,
                         action: @escaping () -> Void) -> some View {
        let trailingIcon = primary || icon == "queue.skip"
        return Button(action: action) {
            HStack(spacing: 7) {
                if trailingIcon && !iconOnly { Text(title) }
                FoldIcon(icon, size: 17)
                if !trailingIcon && !iconOnly { Text(title) }
            }.fixedSize()
        }
        .buttonStyle(WorkspaceControlStyle(primary: primary))
        .accessibilityLabel(title).help(title)
    }

    private var warning: String? {
        if let message = queue.message { return message }
        guard collecting else { return nil }
        if queue.phase == .collectionPaused { return queue.items.isEmpty ? nil : uiText("已暂停收集", "Collection paused") }
        if let pause = queue.clipboard.pauseLabel { return pause }
        return queue.clipboard.state == .running ? nil : uiText("请在设置中开启剪贴板记录。", "Enable clipboard recording in Settings.")
    }
}

// The queue usually floats above another active app. Do not intercept clicks,
// drag gestures or scroll events just to track the pointer.
private struct QueueHoverArea: NSViewRepresentable {
    let changed: (Bool, CGFloat) -> Void

    func makeNSView(context: Context) -> Target {
        let view = Target()
        view.addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                            owner: view))
        return view
    }

    func updateNSView(_ view: Target, context: Context) { view.changed = changed }

    final class Target: NSView {
        var changed: ((Bool, CGFloat) -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func mouseEntered(with event: NSEvent) { changed?(true, bounds.width) }
        override func mouseExited(with event: NSEvent) { changed?(false, bounds.width) }
    }
}

/// A nonactivating child panel keeps the destination app ready for ⌘V.
@MainActor
final class QueueTextPreview {
    private var window: NSPanel?
    private var task: Task<Void, Never>?
    private var itemID: UUID?
    private var insidePreview = false

    func show(_ item: ClipboardQueue.Item, in parent: NSPanel?, theme: WorkspaceTheme, compact: Bool) {
        guard let parent else { return }
        hide()
        itemID = item.id
        task = Task { [weak self, weak parent] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard let self, let parent, parent.isVisible, let visible = parent.screen?.visibleFrame else { return }
            let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.hidesOnDeactivate = false
            panel.becomesKeyOnlyIfNeeded = true
            panel.level = parent.level
            theme.apply(to: panel)
            let width = min(380, visible.width - 16)
            let height = min(300, visible.height - 16)
            let host = previewView(for: item, theme: theme, width: width, height: height)
            let size = host.fittingSize
            panel.contentView = host
            let frame = parent.frame
            var x = frame.minX
            var y = frame.minY - size.height - 4
            if !compact && max(frame.minX - visible.minX, visible.maxX - frame.maxX) >= width + 4 {
                x = frame.minX - visible.minX >= width + 4 ? frame.minX - width - 4 : frame.maxX + 4
                y = NSEvent.mouseLocation.y - size.height / 2
            } else if y < visible.minY {
                y = frame.maxY + 4
            }
            let origin = NSPoint(x: min(max(x, visible.minX), visible.maxX - size.width),
                                 y: min(max(y, visible.minY), visible.maxY - size.height))
            panel.setFrame(NSRect(origin: origin, size: size), display: true)
            window = panel
            parent.addChildWindow(panel, ordered: .above)
            panel.orderFrontRegardless()
        }
    }

    private func previewView(for item: ClipboardQueue.Item, theme: WorkspaceTheme, width: CGFloat, height: CGFloat) -> NSView {
        let text = Text(verbatim: item.text).font(.system(size: 13)).foregroundStyle(theme.ink)
            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .padding(14)
        return NSHostingView(rootView: ViewThatFits(in: .vertical) {
            text
            ScrollView { text }
        }
        .frame(width: width).frame(maxHeight: height)
        .background(theme.canvas, in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(theme.line))
        .overlay {
            QueueHoverArea { [weak self] inside, _ in
                guard let self, itemID == item.id else { return }
                insidePreview = inside
                if inside { task?.cancel() } else { leave(item.id) }
            }
        })
    }

    func leave(_ id: UUID) {
        guard itemID == id, !insidePreview else { return }
        task?.cancel()
        guard window != nil else { hide(); return }
        task = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            self?.hide()
        }
    }

    func hide() {
        task?.cancel()
        task = nil
        itemID = nil
        insidePreview = false
        if let window {
            window.parent?.removeChildWindow(window)
            window.orderOut(nil)
            self.window = nil
        }
    }
}
