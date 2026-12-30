import AppKit

@MainActor
final class PinShelf: NSObject, NSWindowDelegate {
    private let archive: PinArchive
    private var records: [PinRecord] = []
    private var loaded = false
    private var windows: [UUID: DesktopPanel] = [:]
    private(set) var tabs: [UUID: PinDockTab] = [:]
    private let drag = DockDrag()
    private var minimizedPreviews: [UUID] = []
    var hasMinimizedPreview: Bool { !minimizedPreviews.isEmpty }
    var onPreviewDockChange: (() -> Void)?
    private var persistTask: Task<Void, Never>?
    var onCommand: ((CaptureCommand, CaptureCanvas, NSWindow) -> Void)?
    var report: ((Error) -> Void)?
    var workspaceTheme: WorkspaceTheme = .native {
        didSet { for panel in windows.values { (panel as? PinPanel)?.applyWorkspaceTheme(workspaceTheme) } }
    }

    init(directory: URL) {
        archive = PinArchive(directory: directory)
        super.init()
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(interruptPeek(_:)), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func refreshLanguage() {
        for (id, panel) in windows {
            (panel as? PinPanel)?.refreshLanguage()
            if let tab = tabs[id], tab.selected == id { configure(tab, selected: id) }
        }
    }

    typealias Reopen = (date: Date, show: () -> Void)
    var latestExternal: (() -> Reopen?)?
    var addTextActions: ((NSMenu, String) -> Void)?
    private var externalIDs: [UUID] = []
    private var orderedIDs: [UUID] { records.map(\.id) + externalIDs }
    private var restoredStacks: [UUID: PinDockTab] = [:]

    func register(_ panel: DesktopPanel, options: DesktopOptions) {
        let id = panel.pinID
        panel.shelf = self
        panel.restoreOptions(options)
        windows[id] = panel
        externalIDs.append(id)
        if options.closedAt != nil, let neighbor = options.stack, let tab = tabs[neighbor] {
            join(id, to: tab, select: true)
        } else if let group = options.stack, let tab = restoredStacks[group], tabs.values.contains(where: { $0 === tab }) {
            join(id, to: tab, select: group == id)
        } else if let edge = options.edge, let screen = panel.screen ?? NSScreen.main,
                  dock(id, edge: edge, on: screen), let group = options.stack {
            restoredStacks[group] = tabs[id]
        }
    }

    private var shuttingDown = false

    func prepareForShutdown() {
        endPeek()
        // Each store must see the original stack until all layouts have been saved.
        shuttingDown = true
    }

    func unregister(_ panel: DesktopPanel) {
        let id = panel.pinID
        guard windows[id] === panel else { return }
        if drag.id == id { drag.cancel() }
        previousLayout[id] = nil
        if !shuttingDown { clearDock(id) }
        windows[id] = nil
        externalIDs.removeAll { $0 == id }
        panel.shelf = nil
    }

    func reveal(_ panel: DesktopPanel) {
        endPeek()
        let id = panel.pinID
        if let tab = tabs[id] {
            if let old = tab.selected, old != id {
                guard windows[old]?.finishDesktopEditing() != false else { return }
                windows[old]?.orderOut(nil)
                configure(tab, selected: id)
            }
            tab.cancelRetraction()
        }
        panel.setPassThrough(false)
        panel.expandContent?()
        if let tab = tabs[id] {
            tab.orderFrontRegardless()
            expand(id, refresh: true)
        }
        if let pin = panel as? PinPanel { pin.present(key: true) }
        else { panel.makeKeyAndOrderFront(nil) }
        update(panel)
    }

    var hasLocked: Bool { windows.values.contains { !$0.isPreview && $0.locked } }

    func unlockAll() {
        for panel in windows.values where !panel.isPreview && panel.locked { panel.toggleLock() }
    }

    func closeAll() {
        endPeek()
        for panel in Array(windows.values) where !panel.isPreview && panel.finishDesktopEditing() {
            panel.close()
        }
    }

    func restoreOpen() {
        guard load() else { return }
        var groups = restoredStacks
        restoredStacks.removeAll()
        for record in records where record.closedAt == nil && windows[record.id] == nil {
            do {
                try present(record, key: false, stack: record.stackSelection.flatMap { groups[$0] })
                if let key = record.stackSelection { groups[key] = tabs[record.id] }
            } catch { report?(error) }
        }
    }

    func restoreLast() {
        let loadedPins = load()
        if let external = latestExternal?(), external.date >= (records.compactMap(\.closedAt).max() ?? .distantPast) {
            external.show()
            return
        }
        guard loadedPins, let index = records.indices.filter({ records[$0].closedAt != nil })
            .max(by: { records[$0].closedAt! < records[$1].closedAt! }) else { return }
        do {
            try reopen(index)
        } catch { report?(error) }
    }

    private func reopen(_ index: Int) throws {
        var record = records[index]
        record.closedAt = nil
        record.passesMouse = false
        let stack = record.stackSelection.flatMap { tabs[$0] }
        record.stackSelection = stack == nil ? nil : record.id
        try present(record, key: false, stack: stack)
        records[index] = record
        if let panel = windows[record.id] { reveal(panel) }
        persist()
    }

    func duplicate(_ id: UUID) {
        guard let record = records.first(where: { $0.id == id }) else { return }
        var frame = record.frame.offsetBy(dx: 24, dy: -24)
        if let height = record.expandedHeight { frame.size.height = height }
        do {
            var png: Data?
            if case .image = record.content { png = try Data(contentsOf: archive.imageURL(id)) }
            try add(PinRecord(id: UUID(), content: record.content, frame: frame,
                              marks: record.marks, imageEffect: record.imageEffect), png: png)
        } catch { report?(error) }
    }

    func openWindow(_ preview: WindowPinView) {
        let scale = min(1, 460 / preview.size.width, 340 / preview.size.height)
        let size = CGSize(width: max(240, preview.size.width * scale), height: preview.size.height * scale + 52)
        let panel = PinPanel(frame: Self.visibleFrame(Self.defaultFrame(size: size)), miniaturizable: true)
        panel.shelf = self
        panel.delegate = self
        panel.showPreview(preview)
        panel.applyWorkspaceTheme(workspaceTheme)
        preview.freeze = { [weak self, weak panel] image in
            guard let self, let panel, load() else { return }
            do {
                try openImage(image, marks: [], near: panel.frame)
                panel.close()
            } catch { report?(error) }
        }
        windows[panel.pinID] = panel
        panel.present(key: false)
    }

    func restoreMinimizedPreview() -> Bool {
        guard let id = minimizedPreviews.last, let panel = windows[id] else { return false }
        panel.deminiaturize(nil)
        return true
    }

    func openImage(_ image: CGImage, marks: [CaptureMark], near frame: CGRect?, effect: CaptureImageEffect? = nil, sourceID: UUID? = nil) throws {
        let id = UUID()
        let size = CGSize(width: image.width, height: image.height)
        let scale = min(1, 620 / max(size.width, size.height))
        let suggested = frame ?? Self.defaultFrame(size: CGSize(width: max(120, size.width * scale), height: max(85, size.height * scale)))
        try add(PinRecord(id: id, content: .image, frame: suggested, marks: marks, sourceID: sourceID, imageEffect: effect),
                png: MarkupDocument.png(image))
    }

    @discardableResult
    func open(_ payload: ClipboardPayload, sourceID: UUID? = nil) throws -> Bool {
        guard load() else { return false }
        func reuse(path: String? = nil) throws -> Bool {
            guard let sourceID, let index = records.firstIndex(where: { record in
                guard record.sourceID == sourceID else { return false }
                if case .file(let file) = record.content { return file.path == path }
                return path == nil
            }) else { return false }
            if let panel = windows[records[index].id] { reveal(panel) }
            else { try reopen(index) }
            return true
        }
        switch payload {
        case .image(let bytes):
            if try reuse() { return true }
            try openImage(MarkupDocument.decode(bytes), marks: [], near: nil, sourceID: sourceID)
        case .text(let text):
            if try reuse() { return true }
            try add(PinRecord(id: UUID(), content: .text(text), frame: Self.defaultFrame(size: CGSize(width: 380, height: 230)), sourceID: sourceID))
        case .files(let files):
            let references = try files.map { try FileReference(url: $0) }
            for (index, reference) in references.enumerated() {
                if try reuse(path: reference.path) { continue }
                let frame = Self.defaultFrame(size: CGSize(width: 350, height: 215)).offsetBy(dx: CGFloat(index % 8) * 16, dy: -CGFloat(index % 8) * 16)
                try add(PinRecord(id: UUID(), content: .file(reference), frame: frame, sourceID: sourceID))
            }
        }
        return true
    }

    private func add(_ record: PinRecord, png: Data? = nil) throws {
        guard load() else { return }
        if let png { try archive.writeImage(png, id: record.id) }
        do {
            try present(record, key: true)
            records.append(record)
            persist()
        } catch {
            if png != nil { try? FileManager.default.removeItem(at: archive.imageURL(record.id)) }
            throw error
        }
    }

    private func load() -> Bool {
        guard !loaded else { return true }
        do {
            records = try archive.load()
            loaded = true
            return true
        } catch {
            report?(error)
            return false
        }
    }

    private func present(_ record: PinRecord, key: Bool, stack: PinDockTab? = nil) throws {
        let panel = PinPanel(frame: Self.visibleFrame(record.frame), id: record.id, locked: record.locked,
                             passesMouse: record.passesMouse)
        panel.applyWorkspaceTheme(workspaceTheme)
        panel.shelf = self
        panel.onReport = { [weak self] in self?.report?($0) }
        panel.onChange = { [weak self, weak panel] in
            guard let self, let panel, windows[panel.pinID] === panel else { return }
            update(panel)
        }
        panel.onCaptureCommand = { [weak self, weak panel] command, canvas in
            guard let panel else { return }
            self?.onCommand?(command, canvas, panel)
        }
        switch record.content {
        case .image:
            let image = try MarkupDocument.decode(Data(contentsOf: archive.imageURL(record.id)))
            panel.showImage(MarkupDocument(image: image, marks: record.marks, imageEffect: record.imageEffect ?? .init()))
        case .text(let text):
            panel.showText(text)
        case .file(let reference):
            panel.showFile(reference)
        }
        panel.level = record.pinned == false ? .normal : .floating
        panel.alphaValue = max(0.25, min(1, record.opacity ?? 1))
        if let height = record.expandedHeight {
            panel.toggleCollapse()
            panel.expandedHeight = height
        }
        panel.updateChrome()
        panel.delegate = self
        windows[record.id] = panel
        if let stack {
            join(record.id, to: stack, select: record.stackSelection == record.id)
            return
        }
        if let edge = record.dockEdge {
            if let screen = panel.screen ?? NSScreen.main, dock(record.id, edge: edge, on: screen) { return }
            update(panel)
        }
        panel.present(key: key)
    }

    private struct Position {
        let frame: CGRect
        let edge: PinDockEdge?
        let group: UUID?
        let visible: Bool
        let tabVisible: Bool
    }
    private var previousLayout: [UUID: Position] = [:]
    private var peek: [UUID: Position]?
    private func canRestorePosition(_ id: UUID) -> Bool {
        guard let panel = windows[id] else { return false }
        return !panel.locked && !panel.busy
    }
    var canRestoreLayout: Bool { drag.id == nil && previousLayout.keys.contains { canRestorePosition($0) } }

    private func snapshot() -> [UUID: Position] {
        var result: [UUID: Position] = [:]
        for (id, panel) in windows where !panel.isPreview {
            let tab = tabs[id]
            result[id] = Position(frame: panel.frame, edge: tab?.edge, group: tab?.selected,
                                  visible: panel.isVisible, tabVisible: tab?.isVisible == true)
        }
        return result
    }

    private func grid(for ids: Set<UUID>, onlyOverlapping: Bool = false) -> [UUID: CGRect] {
        let panels = orderedIDs.compactMap { ids.contains($0) ? windows[$0] : nil }
        var result: [UUID: CGRect] = [:]
        for screen in NSScreen.screens {
            let group = panels.filter { ($0.screen ?? NSScreen.main) == screen }
            if onlyOverlapping && !group.contains(where: { panel in
                group.contains { $0 !== panel && $0.frame.intersects(panel.frame) }
            }) { continue }
            let minWidth = group.map { $0.minSize.width }.max() ?? 120
            let minHeight = group.map { $0.minSize.height }.max() ?? 72
            let frames = PinLayout.grid(count: group.count, in: screen.visibleFrame, minWidth: minWidth, minHeight: minHeight)
            for (panel, frame) in zip(group, frames) { result[panel.pinID] = frame }
        }
        return result
    }

    var canRestoreLast: Bool { records.contains { $0.closedAt != nil } || latestExternal?() != nil }
    var hasPassThrough: Bool { windows.values.contains { $0.passesMouse } }

    var pinVisibility: (visible: Bool, hidden: Bool) {
        var visible = false
        var hidden = false
        for (id, panel) in windows where !panel.isPreview {
            let shown: Bool
            if let saved = peek?[id] {
                shown = saved.visible || saved.tabVisible
            } else {
                shown = panel.isVisible || tabs[id]?.isVisible == true
            }
            if shown { visible = true } else { hidden = true }
        }
        return (visible, hidden)
    }

    private func canTile(_ id: UUID) -> Bool {
        guard let panel = windows[id], !panel.isPreview, !panel.locked, !panel.busy else { return false }
        guard let tab = tabs[id] else { return true }
        return !members(of: tab).contains { windows[$0]?.locked == true || windows[$0]?.busy == true }
    }

    var canTileMultiple: Bool {
        drag.id == nil && windows.keys.lazy.filter { self.canTile($0) }.prefix(2).count == 2
    }

    func tile() {
        endPeek()
        guard drag.id == nil else { return }
        let targets = snapshot().filter { canTile($0.key) }
        guard !targets.isEmpty else { return }
        let grid = grid(for: Set(targets.keys))
        guard grid.count == targets.count else {
            report?(NSError(domain: "Zavebar.PinLayout", code: 1, userInfo: [NSLocalizedDescriptionKey: uiText("屏幕空间不足，请减少桌面窗口数量后重试。", "Not enough screen space. Reduce the number of windows and retry.")]))
            return
        }
        guard targets.contains(where: { id, state in
            !state.visible || state.edge != nil || state.frame != grid[id]
        }) else { return }
        previousLayout = targets
        for (id, frame) in grid {
            guard let panel = windows[id] else { continue }
            clearDock(id)
            panel.setFrame(frame, display: true)
            panel.orderFrontRegardless()
            update(panel)
        }
    }

    func restoreLayout() {
        endPeek()
        guard drag.id == nil else { return }
        let saved = previousLayout.filter { canRestorePosition($0.key) }
        for id in saved.keys { previousLayout[id] = nil }
        applyLayout(saved)
    }

    private func applyLayout(_ saved: [UUID: Position]) {
        for id in saved.keys { clearDock(id) }
        var groups: [UUID: PinDockTab] = [:]
        for id in orderedIDs {
            guard let state = saved[id], let panel = windows[id] else { continue }
            panel.setFrame(Self.visibleFrame(state.frame, minimumHeight: panel.minSize.height), display: false)
            if let edge = state.edge, let screen = panel.screen ?? NSScreen.main {
                if let key = state.group, let tab = groups[key] {
                    join(id, to: tab, select: key == id)
                } else if dock(id, edge: edge, on: screen), let key = state.group {
                    groups[key] = tabs[id]
                }
            }
            if tabs[id] == nil {
                if state.visible || state.tabVisible { panel.orderFrontRegardless() }
                else { panel.orderOut(nil) }
            }
            update(panel)
        }
        for (id, state) in saved {
            guard let tab = tabs[id], tab.selected == id else { continue }
            if state.visible { expand(id) }
            else if !state.tabVisible { tab.orderOut(nil) }
        }
    }

    var isPeeking: Bool { peek != nil }

    func beginPeek() {
        guard peek == nil, drag.id == nil else { return }
        let saved = snapshot()
        guard !saved.isEmpty else { return }
        peek = saved
        for id in saved.keys {
            guard let panel = windows[id] else { continue }
            tabs[id]?.orderOut(nil)
            panel.ignoresMouseEvents = true
            panel.orderFrontRegardless()
        }
        let movable = saved.keys.filter { canTile($0) }
        for (id, frame) in grid(for: Set(movable), onlyOverlapping: true) {
            windows[id]?.setFrame(frame, display: true)
        }
    }

    @objc private func interruptPeek(_ notification: Notification) { endPeek() }

    func endPeek() {
        guard let saved = peek else { return }
        for (id, state) in saved {
            guard let panel = windows[id] else { continue }
            if !state.visible { panel.orderOut(nil) }
            if panel.frame != state.frame { panel.setFrame(state.frame, display: false) }
            panel.ignoresMouseEvents = panel.passesMouse
            if state.tabVisible { tabs[id]?.orderFrontRegardless() }
        }
        peek = nil
    }

    func closedOptions(for panel: DesktopPanel) -> DesktopOptions {
        var state = panel.options
        state.closedAt = .now
        state.stack = tabs[panel.pinID].flatMap { tab in members(of: tab).first { $0 != panel.pinID } }
        return state
    }

    private func members(of tab: PinDockTab) -> [UUID] {
        orderedIDs.filter { tabs[$0] === tab }
    }

    private func configure(_ tab: PinDockTab, selected: UUID) {
        let ids = members(of: tab)
        guard let index = ids.firstIndex(of: selected), let panel = windows[selected] else { return }
        tab.selected = selected
        tab.setStack(index: index, count: ids.count, title: uiText("展开", "Expand ") + panel.dockTitle)
        tab.onExpand = { [weak self] in self?.expand(selected) }
        tab.onDrag = { [weak self, weak tab] point, finished in
            guard let self, let tab else { return }
            dragTab(tab, to: point, finished: finished)
        }
        tab.onStep = nil
        if ids.count > 1 {
            tab.onStep = { [weak self] direction in self?.step(selected, by: direction) }
        }
        for id in ids where !(windows[id] is PinPanel) { windows[id]?.onChange?() }
        for i in records.indices where tabs[records[i].id] === tab {
            records[i].stackSelection = ids.count > 1 ? selected : nil
        }
    }

    private func join(_ id: UUID, to tab: PinDockTab, select: Bool) {
        guard let panel = windows[id], tabs[id] !== tab else { return }
        clearDock(id)
        if let old = tab.selected, let previous = windows[old] {
            tab.cancelRetraction()
            previous.orderOut(nil)
        }
        tabs[id] = tab
        panel.orderOut(nil)
        alignToTab(panel, tab)
        configure(tab, selected: select ? id : tab.selected ?? id)
        tab.orderFrontRegardless()
        update(panel)
    }

    private func alignToTab(_ panel: DesktopPanel, _ tab: PinDockTab) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: tab.frame.midX, y: tab.frame.midY)) }) else { return }
        var frame = panel.frame
        switch tab.edge {
        case .left, .right: frame.origin.y = tab.frame.midY - frame.height / 2
        case .top, .bottom: frame.origin.x = tab.frame.midX - frame.width / 2
        }
        panel.setFrame(tab.edge.snapped(frame, in: screen.visibleFrame), display: false)
    }

    func step(_ id: UUID, by direction: Int) {
        guard peek == nil, let tab = tabs[id], tab.selected == id, let panel = windows[id],
              !panel.busy, drag.id == nil else { return }
        let ids = members(of: tab)
        guard ids.count > 1, let index = ids.firstIndex(of: id) else { return }
        let next = ids[(index + direction + ids.count) % ids.count]
        tab.cancelRetraction()
        panel.orderOut(nil)
        configure(tab, selected: next)
        expand(next)
        update(panel)
    }

    func splitStack(_ id: UUID) {
        guard let tab = tabs[id], let screen = tab.screen ?? windows[id]?.screen else { return }
        let ids = members(of: tab)
        for member in ids where member != id {
            clearDock(member)
            if !dock(member, edge: tab.edge, on: screen), let panel = windows[member] {
                panel.orderFrontRegardless()
                update(panel)
            }
        }
    }

    private func dragTab(_ source: PinDockTab, to point: CGPoint, finished: Bool) {
        guard peek == nil, drag.id == nil, let id = source.selected, tabs[id] === source,
              let panel = windows[id], !panel.locked, !panel.busy else { drag.showHint(nil); return }
        let target = tabs.values.first { tab in
            guard tab !== source, tab.isVisible, tab.frame.contains(point),
                  let selected = tab.selected, let owner = windows[selected] else { return false }
            return !owner.busy && !owner.locked
        }
        if finished {
            drag.showHint(nil)
            if let target {
                for member in members(of: source) where member != id { join(member, to: target, select: false) }
                join(id, to: target, select: true)
            }
        } else if let screen = source.screen {
            let ghost = source.frame.offsetBy(dx: point.x - source.frame.midX, dy: point.y - source.frame.midY)
            drag.showHint((source.edge, screen, ghost), stack: target)
        }
    }

    @discardableResult
    func stash(_ id: UUID) -> Bool {
        guard let panel = windows[id], !panel.locked, !panel.isPreview, panel.canDock, panel.finishDesktopEditing(),
              let screen = panel.screen ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) else { return false }
        let area = screen.visibleFrame
        let edges = PinDockEdge.allCases.sorted {
            $0.distance(panel.frame, in: area) < $1.distance(panel.frame, in: area)
        }
        return edges.contains { dock(id, edge: $0, on: screen) }
    }

    private func dock(_ id: UUID, edge: PinDockEdge, on screen: NSScreen) -> Bool {
        guard let panel = windows[id], !panel.isPreview,
              let position = edge.placement(panel.frame, on: screen, excluding: tabs[panel.pinID]) else { return false }
        clearDock(id)
        let tab = PinDockTab(edge: edge, frame: position.tab, title: uiText("展开", "Expand ") + panel.dockTitle)
        tabs[id] = tab
        configure(tab, selected: id)
        panel.setFrame(position.window, display: false)
        panel.orderOut(nil)
        tab.orderFrontRegardless()
        update(panel)
        return true
    }

    private func clearDock(_ id: UUID) {
        guard let tab = tabs.removeValue(forKey: id) else { return }
        if tab.selected == id { tab.cancelRetraction() }
        let remaining = members(of: tab)
        if let first = remaining.first {
            let next = tab.selected.flatMap { remaining.contains($0) ? $0 : nil } ?? first
            configure(tab, selected: next)
            tab.orderFrontRegardless()
        } else {
            tab.retire()
        }
    }

    func undock(_ id: UUID) {
        guard let panel = windows[id], !panel.locked, tabs[id] != nil else { return }
        clearDock(id)
        panel.orderFrontRegardless()
        update(panel)
    }

    func expand(_ id: UUID, refresh: Bool = false) {
        guard peek == nil, let panel = windows[id], let tab = tabs[id], tab.selected == id,
              tab.isVisible, refresh || !panel.isVisible else { return }
        if tab.onStep != nil { alignToTab(panel, tab) }
        panel.orderFrontRegardless()
        tab.watchExit(of: panel) { [weak self, weak panel] in
            self?.peek != nil || self?.drag.id == id || panel?.busy == true
        } retract: { [weak self, weak panel, weak tab] in
            guard let self, let panel, let tab else { return }
            if tab.onStep != nil {
                panel.orderOut(nil)
                tab.orderFrontRegardless()
            } else if let screen = panel.screen,
                      let position = tab.edge.placement(panel.frame, on: screen, excluding: tab) {
                panel.orderOut(nil)
                if position.window != panel.frame {
                    panel.setFrame(position.window, display: false)
                    update(panel)
                }
                tab.setFrame(position.tab, display: false)
                tab.orderFrontRegardless()
            } else {
                clearDock(id)
                update(panel)
            }
        }
    }

    func setPinsVisible(_ visible: Bool) {
        endPeek()
        drag.cancel()
        for (id, panel) in windows where !panel.isPreview {
            if !visible {
                guard panel.finishDesktopEditing() else { continue }
                tabs[id]?.cancelRetraction()
                (panel as? PinPanel)?.canvas?.finishTextEditing()
                (panel as? PinPanel)?.bodyView.tools?.closeOptions()
                panel.orderOut(nil)
                tabs[id]?.orderOut(nil)
            } else if let tab = tabs[id], !panel.isVisible {
                tab.orderFrontRegardless()
            } else {
                panel.orderFrontRegardless()
            }
        }
    }

    @objc private func screensChanged() {
        endPeek()
        drag.cancel()
        applyLayout(snapshot())
    }

    func windowWillMove(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, NSEvent.pressedMouseButtons & 1 != 0 else { return }
        beginDrag(window)
    }

    func beginDrag(_ window: NSWindow) {
        guard peek == nil, let panel = window as? DesktopPanel, panel.shelf === self, !panel.isPreview, !panel.locked,
              !panel.inLiveResize, drag.id != panel.pinID else { return }
        drag.begin(panel.pinID, frame: panel.frame) { [weak self] in self?.finishDrag() }
    }

    func finishDrag() {
        guard let id = drag.id, let panel = windows[id], panel.frame.origin != drag.origin else {
            drag.cancel()
            return
        }
        let target = dragTarget(panel)
        drag.cancel()
        clearDock(id)
        if let (edge, screen, _) = target, panel.finishDesktopEditing(), dock(id, edge: edge, on: screen) { return }
        align(panel)
        update(panel)
    }

    private func align(_ panel: DesktopPanel) {
        if let screen = panel.screen, screen.visibleFrame.contains(panel.frame), !NSEvent.modifierFlags.contains(.option) {
            let others = windows.values.filter {
                $0 !== panel && $0.isVisible && !$0.isPreview && $0.screen == screen
            }.map(\.frame)
            let aligned = PinLayout.aligned(panel.frame, to: others, in: screen.visibleFrame)
            if aligned != panel.frame {
                aligning = true
                panel.setFrame(aligned, display: true)
                aligning = false
            }
        }
    }

    func disablePassThrough() {
        for panel in windows.values where panel.passesMouse {
            panel.setPassThrough(false)
            update(panel)
        }
    }

    func stop() {
        endPeek()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        drag.cancel()
        for panel in windows.values {
            (panel as? PinPanel)?.preview?.stop()
            (panel as? PinPanel)?.canvas?.finishTextEditing()
            (panel as? PinPanel)?.closeMarkupOptions()
            panel.orderOut(nil)
        }
        // Releasing windows at shutdown must not dissolve the archived stacks.
        for tab in tabs.values { tab.retire() }
        tabs.removeAll()
        persistTask?.cancel()
        if loaded { persist() }
    }

    func windowWillMiniaturize(_ notification: Notification) {
        guard let panel = notification.object as? PinPanel, let preview = panel.preview else { return }
        guard !minimizedPreviews.contains(panel.pinID) else { return }
        minimizedPreviews.append(panel.pinID)
        panel.dockTile.showPinThumbnail(preview.dockThumbnail())
        onPreviewDockChange?()
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        guard let panel = notification.object as? PinPanel else { return }
        removeMinimizedPreview(panel)
    }

    private func removeMinimizedPreview(_ panel: PinPanel) {
        guard let index = minimizedPreviews.firstIndex(of: panel.pinID) else { return }
        minimizedPreviews.remove(at: index)
        panel.dockTile.showPinThumbnail(nil)
        onPreviewDockChange?()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let panel = notification.object as? PinPanel else { return }
        panel.preview?.setVisible(panel.occlusionState.contains(.visible))
    }

    private var aligning = false

    private func dragTarget(_ panel: DesktopPanel) -> (PinDockEdge, NSScreen, CGRect)? {
        guard !NSEvent.modifierFlags.contains(.option), panel.canDock,
              PinLayout.shouldDock(panel.frame, displays: NSScreen.screens.map(\.frame)) else { return nil }
        return drag.candidate(panel, current: nil)
    }

    func windowDidMove(_ notification: Notification) {
        guard let panel = notification.object as? DesktopPanel, !aligning else { return }
        guard drag.id == panel.pinID else { update(panel); return }
        if panel.frame.origin != drag.origin, tabs[panel.pinID] != nil { clearDock(panel.pinID) }
        drag.showHint(dragTarget(panel))
        align(panel)
    }

    func windowDidResize(_ notification: Notification) {
        if let panel = notification.object as? DesktopPanel { update(panel) }
    }

    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? PinPanel else { return }
        update(panel)
        let closed = closedOptions(for: panel)
        previousLayout[panel.pinID] = nil
        if drag.id == panel.pinID { drag.cancel() }
        clearDock(panel.pinID)
        windows.removeValue(forKey: panel.pinID)
        removeMinimizedPreview(panel)
        panel.preview?.stop()
        guard let index = records.firstIndex(where: { $0.id == panel.pinID }) else { return }
        panel.canvas?.finishTextEditing()
        panel.closeMarkupOptions()
        records[index].stackSelection = closed.stack
        records[index].dockEdge = closed.edge
        records[index].closedAt = closed.closedAt
        let removed = PinArchive.prune(&records)
        if persist() {
            for id in removed { try? FileManager.default.removeItem(at: archive.imageURL(id)) }
        }
    }

    private func update(_ window: DesktopPanel) {
        guard let panel = window as? PinPanel else {
            if peek == nil && windows[window.pinID] === window { window.onChange?() }
            return
        }
        guard let index = records.firstIndex(where: { $0.id == panel.pinID }) else { return }
        if peek?[panel.pinID] == nil {
            records[index].dockEdge = tabs[panel.pinID]?.edge
            if tabs[panel.pinID] == nil { records[index].stackSelection = nil }
            records[index].frame = panel.frame
        }
        records[index].opacity = panel.alphaValue
        records[index].pinned = panel.level == .floating
        records[index].expandedHeight = panel.expandedHeight
        records[index].locked = panel.locked
        records[index].passesMouse = panel.passesMouse
        if let document = panel.canvas?.document {
            records[index].marks = document.marks
            records[index].imageEffect = document.imageEffect.kind == .none ? nil : document.imageEffect
        }
        persistTask?.cancel()
        persistTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            self?.persist()
        }
    }

    @discardableResult
    private func persist() -> Bool {
        do {
            try archive.write(records)
            return true
        } catch {
            report?(error)
            return false
        }
    }

    private static func defaultFrame(size: CGSize) -> CGRect {
        let point = NSEvent.mouseLocation
        return CGRect(x: point.x + 10, y: point.y - size.height - 10, width: size.width, height: size.height)
    }

    static func visibleFrame(_ frame: CGRect, minimumHeight: CGFloat = 72) -> CGRect {
        let point = CGPoint(x: frame.midX, y: frame.midY)
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.visibleFrame.contains(point) }
            ?? NSScreen.screens.first { $0.visibleFrame.contains(mouse) } ?? NSScreen.main
        guard let available = screen?.visibleFrame else { return frame }
        let width = min(available.width, max(120, frame.width))
        let height = min(available.height, max(minimumHeight, frame.height))
        return CGRect(x: min(max(available.minX, frame.minX), available.maxX - width),
                      y: min(max(available.minY, frame.minY), available.maxY - height),
                      width: width, height: height)
    }
}

@MainActor
private final class PinPanel: DesktopPanel {
    let bodyView = PinBody()
    var canvas: CaptureCanvas?
    var expandedHeight: CGFloat?
    var onReport: ((Error) -> Void)?
    var onCaptureCommand: ((CaptureCommand, CaptureCanvas) -> Void)?
    override var isPreview: Bool { preview != nil }
    override var canDock: Bool { super.canDock && annotationTools == nil && preview == nil }
    override var busy: Bool {
        super.busy || annotationTools != nil || canvas?.editingText == true
    }

    override var dockTitle: String {
        if let textView { return uiText("文本贴图 · ", "Text Pin · ") + String(textView.string.prefix(32)) }
        if let file { return uiText("文件贴图 · ", "File Pin · ") + file.name }
        return uiText("图片贴图", "Image Pin")
    }

    private var annotationTools: CaptureToolbar?
    private var textView: NSTextView?
    private var file: FileReference?
    private var workspaceTheme: WorkspaceTheme = .native
    private weak var nativeChrome: PinChromeView?

    override var canBecomeKey: Bool { true }

    private(set) var preview: WindowPinView?

    init(frame: CGRect, id: UUID = UUID(), locked: Bool = false, passesMouse: Bool = false,
         miniaturizable: Bool = false) {
        var style: NSWindow.StyleMask = [.titled, .closable, .resizable, .nonactivatingPanel, .fullSizeContentView]
        if miniaturizable { style.insert(.miniaturizable) }
        super.init(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
        pinID = id
        self.locked = locked
        self.passesMouse = passesMouse
        animationBehavior = .none
        title = uiText("Zavebar 贴图", "Zavebar Pin")
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        ignoresMouseEvents = passesMouse
        contentMinSize = CGSize(width: 120, height: 72)
        contentView = bodyView
        let menu = NSMenu()
        menu.delegate = self
        bodyView.menu = menu
        let chrome = PinChromeView(frame: bodyView.bounds)
        chrome.onMenu = { [weak self] in
            guard let self else { return }
            bodyView.menu?.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
        chrome.onPin = { [weak self] in self?.togglePin() }
        chrome.onCollapse = { [weak self] in self?.toggleCollapse() }
        expandContent = { [weak self] in if self?.expandedHeight != nil { self?.toggleCollapse() } }
        chrome.onClose = { [weak self] in self?.closePin() }
        bodyView.addSubview(chrome, positioned: .below, relativeTo: nil)
        bodyView.chrome = chrome
        nativeChrome = chrome
        standardWindowButton(.zoomButton)?.isHidden = true
        applyLock()
        if let button = standardWindowButton(.miniaturizeButton) {
            button.isHidden = !miniaturizable
            button.isEnabled = miniaturizable
        }
    }

    required init?(coder: NSCoder) { nil }

    func present(key: Bool) {
        bodyView.layoutSubtreeIfNeeded()
        if key && !passesMouse {
            makeKeyAndOrderFront(nil)
            // Clear AppKit's automatic title-bar selection only on initial presentation.
            if let chrome = nativeChrome, let button = firstResponder as? NSButton,
               button.isDescendant(of: chrome) {
                makeFirstResponder(nil)
            }
        } else { orderFrontRegardless() }
    }

    func refreshLanguage() {
        if let preview { preview.refreshLanguage(); updateSource() }
        else { title = uiText("Zavebar 贴图", "Zavebar Pin") }
        nativeChrome?.refreshLanguage()
        annotationTools?.refreshLanguage()
    }

    func applyWorkspaceTheme(_ theme: WorkspaceTheme) {
        workspaceTheme = theme
        bodyView.theme = theme
        theme.apply(to: self, opaque: true)
        annotationTools?.workspaceTheme = theme
        textView?.backgroundColor = theme.palette?.canvas ?? .textBackgroundColor
        textView?.textColor = theme.palette?.ink ?? .labelColor
        if let scroll = textView?.enclosingScrollView { PanelScrollStyling.apply(to: scroll, theme: theme) }
        bodyView.needsDisplay = true
        updateChrome()
    }

    func showPreview(_ view: WindowPinView) {
        preview = view
        view.sourceChanged = { [weak self] in self?.updateSource() }
        updateSource()
        view.menu = bodyView.menu
        bodyView.addSubview(view)
        bodyView.body = view
    }

    private func updateSource() {
        guard let preview else { return }
        title = uiText("窗口画中画 · ", "Picture in Picture · ") + preview.appName
        bodyView.imageSize = preview.size
        bodyView.needsLayout = true
        updateChrome()
    }

    func showImage(_ document: MarkupDocument) {
        let canvas = CaptureCanvas(document: document, directEditing: true)
        canvas.changed = { [weak self] in self?.onChange?() }
        acceptsMouseMovedEvents = true
        canvas.menu = bodyView.menu
        bodyView.addSubview(canvas, positioned: .below, relativeTo: nativeChrome)
        nativeChrome?.onMarkup = { [weak self] in self?.toggleMarkup() }
        bodyView.imageSize = CGSize(width: document.image.width, height: document.image.height)
        bodyView.body = canvas
        self.canvas = canvas
    }

    func showText(_ text: String) {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        let view = NSTextView()
        view.backgroundColor = .textBackgroundColor
        view.isEditable = false
        view.isSelectable = true
        view.autoresizingMask = [.width]
        view.isVerticallyResizable = true
        view.textContainerInset = CGSize(width: 12, height: 14)
        view.textContainer?.widthTracksTextView = true
        view.font = .systemFont(ofSize: 14)
        view.string = text
        scroll.documentView = view
        bodyView.addSubview(scroll)
        bodyView.body = scroll
        textView = view
        applyWorkspaceTheme(workspaceTheme)
    }

    func showFile(_ file: FileReference) {
        self.file = file
        let view = PinFileView(file: file)
        view.report = { [weak self] in self?.onReport?($0) }
        view.menu = bodyView.menu
        bodyView.addSubview(view)
        bodyView.body = view
    }

    override func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
        }
        preview?.addControls(to: menu)
        if canvas != nil || textView != nil { add(uiText("复制", "Copy"), #selector(copyPin)) }
        if canvas != nil {
            add(annotationTools == nil ? uiText("显示标注工具", "Show Markup Tools") : uiText("隐藏标注工具", "Hide Markup Tools"), #selector(toggleMarkup))
            add(uiText("识别文字", "Recognize Text"), #selector(recognize))
            add(uiText("另存为 PNG…", "Save as PNG…"), #selector(savePNG))
            add(uiText("收藏图片", "Favorite Image"), #selector(favorite))
        }
        if file != nil { add(uiText("打开文件", "Open File"), #selector(openFile)) }
        if preview == nil {
            if let textView { shelf?.addTextActions?(menu, textView.string) }
            if file != nil {
                add(uiText("在 Finder 中显示", "Show in Finder"), #selector(revealFile))
                add(uiText("复制路径", "Copy Path"), #selector(copyPath))
            }
            menu.desktopAction(uiText("创建副本", "Duplicate")) { [weak self] in
                guard let self else { return }
                shelf?.duplicate(pinID)
            }
            menu.desktopAction(level == .floating ? uiText("取消置顶", "Unpin") : uiText("置顶", "Pin")) { [weak self] in self?.togglePin() }
            menu.desktopAction(expandedHeight == nil ? uiText("折叠", "Collapse") : uiText("展开", "Expand")) { [weak self] in self?.toggleCollapse() }
        }
        addWindowActions(to: menu)
    }

    @objc private func revealFile() {
        guard let file else { return }
        do { NSWorkspace.shared.activateFileViewerSelecting([try file.resolved().url]) }
        catch { onReport?(error) }
    }

    @objc private func copyPath() {
        guard let file else { return }
        do {
            let path = try file.resolved().url.path
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
        } catch { onReport?(error) }
    }

    func togglePin() {
        level = level == .floating ? .normal : .floating
        updateChrome()
        onChange?()
    }

    func toggleCollapse() {
        guard preview == nil else { return }
        var rect = frame
        let top = rect.maxY
        if let height = expandedHeight {
            expandedHeight = nil
            maxSize.height = 10000
            minSize.height = 72
            rect.size.height = height
        } else {
            if annotationTools != nil { toggleMarkup() }
            expandedHeight = rect.height
            minSize.height = 51
            maxSize.height = 51
            rect.size.height = 51
        }
        bodyView.collapsed = expandedHeight != nil
        rect.origin.y = top - rect.height
        setFrame(rect, display: true)
        updateChrome()
        onChange?()
    }

    override func sendEvent(_ event: NSEvent) {
        // The drag path consumes mouse-down before AppKit can focus the preview.
        if event.type == .leftMouseDown, preview != nil, !isKeyWindow, !ignoresMouseEvents, attachedSheet == nil {
            makeKeyAndOrderFront(nil)
        }
        if event.type == .leftMouseDown, !locked,
           bodyView.canDragWindow(at: bodyView.convert(event.locationInWindow, from: nil)) {
            if NSEvent.pressedMouseButtons & 1 != 0 { (delegate as? PinShelf)?.beginDrag(self) }
            performDrag(with: event)
            return
        }
        if event.type == .keyDown, firstResponder is NSTextView {
            super.sendEvent(event)
            return
        }
        if expandedHeight != nil { super.sendEvent(event); return }
        if let canvas, event.type == .keyDown {
            if event.keyCode == 49, event.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty {
                toggleMarkup()
                return
            }
            if annotationTools != nil, canvas.annotationKey(event) { return }
            if event.keyCode == 53, annotationTools?.closeOptions() == true || canvas.deselectAnnotation() { return }
        }
        if event.type == .scrollWheel, annotationTools != nil, let canvas,
           canvas.bounds.contains(canvas.convert(event.locationInWindow, from: nil)), canvas.adjustWithScroll(event) { return }
        if event.type == .scrollWheel, !event.modifierFlags.contains(.command),
           (canvas != nil || preview != nil), !locked, abs(event.scrollingDeltaY) > 0.5 {
            let factor = event.scrollingDeltaY > 0 ? 1.10 : 1 / 1.10
            let rect = CGRect(x: frame.minX, y: frame.maxY - frame.height * factor,
                              width: frame.width * factor, height: frame.height * factor)
            setFrame(PinShelf.visibleFrame(rect), display: true)
        } else if event.type == .keyDown, event.modifierFlags.contains(.command), let canvas,
                  let letter = event.charactersIgnoringModifiers?.lowercased() {
            switch letter {
            case "c": onCaptureCommand?(.copy, canvas)
            case "z": canvas.editHistory(redo: event.modifierFlags.contains(.shift))
            default: super.sendEvent(event)
            }
        } else {
            super.sendEvent(event)
        }
    }

    @objc private func copyPin() {
        if let canvas { onCaptureCommand?(.copy, canvas) }
        else if let textView, textView.selectedRange().length > 0 { textView.copy(nil) }
        else if let textView {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(textView.string, forType: .string)
        }
    }

    @objc private func recognize() { if let canvas { onCaptureCommand?(.ocr, canvas) } }
    @objc private func savePNG() { if let canvas { onCaptureCommand?(.save, canvas) } }
    @objc private func favorite() { if let canvas { onCaptureCommand?(.favorite, canvas) } }
    @objc private func closePin() { close() }

    override func setPassThrough(_ passes: Bool) {
        super.setPassThrough(passes)
        updateChrome()
    }

    func updateChrome() {
        nativeChrome?.setState(pinned: level == .floating, collapsed: expandedHeight != nil)
        nativeChrome?.update(theme: workspaceTheme, passesMouse: passesMouse,
                             live: preview != nil, appName: preview?.appName ?? "",
                             sourceTitle: preview?.sourceTitle ?? "", iconPNG: preview?.iconPNG ?? "")
    }

    @objc private func openFile() {
        guard let file else { return }
        do { NSWorkspace.shared.open(try file.resolved().url) }
        catch { onReport?(error) }
    }

    func closeMarkupOptions() {
        annotationTools?.closeOptions()
        canvas?.cancelPrivacyRecognition()
    }

    @objc private func toggleMarkup() {
        guard let canvas else { return }
        if expandedHeight != nil { toggleCollapse() }
        if let tools = annotationTools {
            tools.closeOptions()
            tools.removeFromSuperview()
            annotationTools = nil
            bodyView.tools = nil
            canvas.tool = nil
            canvas.toolChanged = nil
            canvas.defaultSizeChanged = nil
        } else {
            let tools = CaptureToolbar(frame: .zero, embedded: true)
            tools.workspaceTheme = workspaceTheme
            tools.canvas = canvas
            tools.onCommand = { [weak self, weak canvas] command in
                guard let self, let canvas else { return }
                onCaptureCommand?(command, canvas)
            }
            tools.onHeightChange = { [weak self] in self?.bodyView.needsLayout = true }
            canvas.toolChanged = { [weak tools] in tools?.refreshTool() }
            canvas.defaultSizeChanged = { [weak tools] in tools?.setDefaultSize($0, for: $1) }
            bodyView.addSubview(tools)
            bodyView.tools = tools
            annotationTools = tools
            if CaptureAnnotationPreferences.current.rememberPinTool {
                canvas.tool = CaptureAnnotationPreferences.current.lastTool
            }
            let width = max(frame.width, tools.preferredWidth)
            let height = max(frame.height, 104 + tools.preferredHeight)
            if width != frame.width || height != frame.height {
                setFrame(PinShelf.visibleFrame(CGRect(x: frame.minX, y: frame.maxY - height, width: width, height: height)), display: true)
            }
            makeFirstResponder(canvas)
        }
        bodyView.needsLayout = true
    }

}
