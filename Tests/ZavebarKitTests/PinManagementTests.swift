import AppKit
import Carbon.HIToolbox
import Testing
@testable import ZavebarKit

@Suite(.serialized) @MainActor
struct PinManagementTests {
    private func panel(_ shelf: PinShelf, frame: CGRect) throws -> NSWindow {
        let old = Set(NSApp.windows.map(ObjectIdentifier.init))
        try shelf.openImage(MarkupDocument.decode(samplePNG()), marks: [], near: frame)
        return try #require(NSApp.windows.first { !old.contains(ObjectIdentifier($0)) && $0.title == uiText("Zavebar 贴图", "Zavebar Pin") })
    }

    private func positions() throws -> (center: CGRect, docked: CGRect) {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) })
        let area = screen.visibleFrame
        let frame = CGRect(x: area.midX - 150, y: area.midY - 100, width: 300, height: 200)
        let neighbors = NSScreen.screens.filter { $0 != screen }.map(\.frame)
        let edge = try #require(PinDockEdge.allCases.first {
            $0.isOutside($0.snapped(frame, in: area), display: screen.frame, neighbors: neighbors)
        })
        return (frame, edge.snapped(frame, in: area))
    }

    @Test func statusMenuShowsOnlyAvailablePinActions() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let shelf = PinShelf(directory: directory)
        defer { shelf.stop() }
        let delegate = AppDelegate()
        let root = NSMenu()
        let app = NSMenu()
        root.addItem(withTitle: "Zavebar", action: nil, keyEquivalent: "").submenu = app
        let note = app.addItem(withTitle: uiText("新建便签", "New Note"), action: nil, keyEquivalent: "n")
        let files = app.addItem(withTitle: uiText("添加文件…", "Add Files…"), action: nil, keyEquivalent: "o")
        try delegate.withStatusMenu(in: app, pins: shelf) { menu in
            #expect(menu === root.items.first?.submenu)
            #expect(menu.items.filter { !$0.isSeparatorItem }.map(\.title) == [
                uiText("打开内容库", "Open Library"), uiText("新建待办", "New Task"), uiText("新建桌面便签", "New Desktop Note"),
                uiText("连续复制", "Copy Queue"), uiText("暂停记录 15 分钟", "Pause Recording for 15 Minutes"), uiText("暂停至手动恢复", "Pause Until Resumed"),
                uiText("开始截图", "Take Screenshot"), uiText("将剪贴板内容贴到桌面", "Pin Clipboard to Desktop"), uiText("窗口画中画…", "Window Picture in Picture…"), uiText("翻译", "Translate"), uiText("设置…", "Settings…"), uiText("退出 Zavebar", "Quit Zavebar")
            ])
            #expect(menu.items.filter(\.isSeparatorItem).count == 3)
            let translations = try #require(menu.item(withTitle: uiText("翻译", "Translate"))?.submenu)
            #expect(translations.items.map(\.title) == HotKeyAction.translationActions.map(\.title))
            for item in translations.items {
                #expect(item.target === delegate && item.action != nil)
                #expect(HotKeyAction(rawValue: UInt32(item.tag))?.title == item.title)
            }
        }
        #expect(app.items == [note, files])
        #expect(app.items.map(\.keyEquivalent) == ["n", "o"])
        func actions() -> [String] {
            delegate.withStatusMenu(in: app, pins: shelf) { menu in
                let submenu = menu.item(withTitle: uiText("桌面管理", "Manage Desktop"))?.submenu
                return submenu?.items.map { $0.isSeparatorItem ? "-" : $0.title } ?? []
            }
        }
        let peek = uiText("临时展开查看", "Peek at Desktop Windows")
        let close = uiText("关闭全部桌面窗口", "Close All Desktop Windows")
        let tail = [peek, "-", close]
        let frame = CGRect(x: 120, y: 120, width: 300, height: 200)
        let first = try panel(shelf, frame: frame)
        #expect(actions() == [uiText("隐藏全部桌面窗口", "Hide All Desktop Windows")] + tail)
        shelf.setPinsVisible(false)
        #expect(actions() == [uiText("显示全部桌面窗口", "Show All Desktop Windows")] + tail)
        shelf.beginPeek()
        #expect(actions() == [uiText("显示全部桌面窗口", "Show All Desktop Windows")] + [uiText("结束临时查看", "End Peek"), "-", close])
        shelf.endPeek()
        let second = try panel(shelf, frame: frame)
        #expect(actions() == [uiText("平铺桌面窗口", "Tile Desktop Windows"), "-", uiText("显示全部桌面窗口", "Show All Desktop Windows"), uiText("隐藏全部桌面窗口", "Hide All Desktop Windows")] + tail)
        shelf.tile()
        #expect(actions() == [uiText("平铺桌面窗口", "Tile Desktop Windows"), uiText("恢复上次排列", "Restore Last Layout"), "-", uiText("隐藏全部桌面窗口", "Hide All Desktop Windows")] + tail)
        shelf.restoreLayout()
        let context = try #require(second.contentView?.menu)
        context.delegate?.menuNeedsUpdate?(context)
        for title in [uiText("锁定", "Lock"), uiText("开启鼠标穿透", "Enable Click-Through")] {
            let item = try #require(context.item(withTitle: title))
            context.performActionForItem(at: context.index(of: item))
        }
        #expect(actions() == [uiText("显示全部桌面窗口", "Show All Desktop Windows"), uiText("隐藏全部桌面窗口", "Hide All Desktop Windows"), uiText("解除所有鼠标穿透", "Disable Click-Through for All Desktop Windows")] + [peek, uiText("解锁全部窗口", "Unlock All Windows"), "-", close])
        shelf.disablePassThrough()
        second.close()
        #expect(actions() == [uiText("恢复最近关闭的桌面窗口", "Restore Last Desktop Window"), "-", uiText("显示全部桌面窗口", "Show All Desktop Windows")] + tail)
        first.close()
        #expect(actions() == [uiText("恢复最近关闭的桌面窗口", "Restore Last Desktop Window")])
    }

    @Test func stackWheelTileUndoPeekAndReopen() throws {
        let (frame, docked) = try positions()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = PinArchive(directory: directory)
        let shelf = PinShelf(directory: directory)
        defer { shelf.stop() }
        let first = try panel(shelf, frame: frame)
        let second = try panel(shelf, frame: frame)
        let ids = try archive.load().map(\.id)
        try #require(ids.count == 2)
        for (id, window) in zip(ids, [first, second]) {
            window.setFrame(docked, display: true)
            try #require(shelf.stash(id))
        }
        let tab = try #require(shelf.tabs[ids[0]])
        let source = try #require(shelf.tabs[ids[1]])
        try #require(source !== tab)
        let button = try #require(source.contentView)
        let start = CGPoint(x: source.frame.width / 2, y: source.frame.height / 2)
        let end = source.convertPoint(fromScreen: CGPoint(x: tab.frame.midX, y: tab.frame.midY))
        func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: source.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        button.mouseDown(with: try event(.leftMouseDown, start))
        button.mouseDragged(with: try event(.leftMouseDragged, end))
        #expect(shelf.tabs[ids[1]] !== tab)
        button.mouseUp(with: try event(.leftMouseUp, end))
        try #require(shelf.tabs[ids[1]] === tab)
        #expect(tab.selected == ids[1])
        let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                                         wheel1: 1, wheel2: 0, wheel3: 0))
        let wheel = try #require(NSEvent(cgEvent: event))
        tab.sendEvent(wheel)
        #expect(tab.selected == ids[0])
        #expect(first.isVisible && !second.isVisible)
        tab.sendEvent(wheel)
        #expect(tab.selected == ids[0])
        #expect(shelf.pinVisibility.visible && !shelf.pinVisibility.hidden)
        shelf.tile()
        #expect(shelf.canRestoreLayout && shelf.tabs.isEmpty)
        #expect(first.isVisible && second.isVisible && !first.frame.intersects(second.frame))
        shelf.restoreLayout()
        #expect(!shelf.canRestoreLayout && shelf.tabs[ids[0]] === shelf.tabs[ids[1]])
        #expect(first.isVisible && !second.isVisible)
        shelf.setPinsVisible(false)
        let original = [first.frame, second.frame]
        shelf.beginPeek()
        shelf.beginPeek()
        #expect(first.isVisible && second.isVisible && !first.frame.intersects(second.frame))
        #expect(first.ignoresMouseEvents && second.ignoresMouseEvents)
        shelf.endPeek()
        #expect(!first.isVisible && !second.isVisible)
        #expect([first.frame, second.frame] == original)
        #expect(!first.ignoresMouseEvents && !second.ignoresMouseEvents)
        shelf.stop()
        let saved = try archive.load()
        #expect(saved.allSatisfy { $0.stackSelection == ids[0] && $0.closedAt == nil })
        let restored = PinShelf(directory: directory)
        defer { restored.stop() }
        restored.restoreOpen()
        let shared = try #require(restored.tabs[ids[0]])
        #expect(shared === restored.tabs[ids[1]])
        #expect(shared.selected == ids[0])
        restored.step(ids[0], by: 1)
        #expect(shared.selected == ids[1])
        restored.splitStack(ids[1])
        let other = try #require(restored.tabs[ids[0]])
        #expect(other !== shared && !other.frame.intersects(shared.frame))
        restored.undock(ids[1])
        #expect(restored.tabs.count == 1)
    }

    @Test func alignmentAndGridKeepVisibleWindowsSeparate() {
        let area = CGRect(x: -1440, y: 30, width: 1440, height: 800)
        let a = CGRect(x: -1200, y: 150, width: 300, height: 180)
        let b = a.offsetBy(dx: 305, dy: 5)
        #expect(PinLayout.aligned(b, to: [a], in: area) == a.offsetBy(dx: 308, dy: 0))
        let far = b.offsetBy(dx: 80, dy: 0)
        #expect(PinLayout.aligned(far, to: [a], in: area) == far)
        for count in 1...20 {
            let frames = PinLayout.grid(count: count, in: area)
            #expect(frames.count == count)
            for (index, frame) in frames.enumerated() {
                #expect(area.contains(frame))
                #expect(!frames.prefix(index).contains(where: { $0.intersects(frame) }))
            }
        }
    }

    @Test func desktopNoteDockRestoresAndDoesNotDeleteNote() throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }
        let (frame, docked) = try positions()
        let note = try #require(environment.store.newNote())
        let manager = environment.controller.desktopNotes
        let shelf = environment.controller.captureTools.pins
        manager.show(note)
        let window = try #require(manager.panels[note.id])
        shelf.beginDrag(window)
        window.setFrame(docked, display: true)
        shelf.finishDrag()
        #expect(shelf.tabs[note.id] == nil && window.isVisible)
        try #require(shelf.stash(note.id))
        #expect(shelf.tabs[note.id]?.isVisible == true && !window.isVisible)
        manager.stop()
        manager.restore()
        let restored = try #require(manager.panels[note.id])
        #expect(shelf.tabs[note.id]?.isVisible == true && !restored.isVisible)
        manager.show(note)
        #expect(restored.isVisible && shelf.tabs[note.id] != nil)
        shelf.beginDrag(restored)
        restored.setFrame(frame, display: true)
        shelf.finishDrag()
        #expect(shelf.tabs.isEmpty && restored.state.dockEdge == nil)
        restored.performClose(nil)
        #expect(note.deletedAt == nil && manager.panels.isEmpty)
    }

    @Test func carbonPressAndReleaseUseSeparateCallbacks() throws {
        _ = NSApplication.shared
        let hotKey = GlobalHotKey()
        defer { hotKey.stop() }
        let shortcut = HotKeyCombination(code: UInt32(kVK_F19), modifiers: UInt32(shiftKey | optionKey | cmdKey | controlKey), label: "Test")
        try hotKey.register(.peekPins, shortcut: shortcut)
        var actions: [String] = []
        hotKey.onPress = { actions.append("press-\($0.rawValue)") }
        hotKey.onRelease = { actions.append("release-\($0.rawValue)") }
        for kind in [kEventHotKeyPressed, kEventHotKeyReleased] {
            var created: EventRef?
            try #require(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), GetCurrentEventTime(), 0, &created) == noErr)
            let event = try #require(created)
            defer { ReleaseEvent(event) }
            var key = EventHotKeyID(signature: 0x5A766272, id: 1)
            try #require(SetEventParameter(event, OSType(kEventParamDirectObject), OSType(typeEventHotKeyID),
                                          MemoryLayout<EventHotKeyID>.size, &key) == noErr)
            try #require(SendEventToEventTarget(event, GetApplicationEventTarget()) == noErr)
        }
        #expect(actions == ["press-8", "release-8"])
    }
}

extension PinManagementTests {
    @Test func libraryPinsReuseTheirWindowWhileDirectPinsAndDuplicatesStayIndependent() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let c = env.controller
        let shelf = c.captureTools.pins
        let record = try env.store.capture(.text("Desktop reference"))
        func panels() -> [DesktopPanel] {
            NSApp.windows.compactMap { $0 as? DesktopPanel }.filter { $0.shelf === shelf && $0.isVisible }
        }
        try c.pinRecord(record)
        let panel = try #require(panels().first)
        let original = panel.frame
        let menu = try #require(panel.contentView?.menu)
        panel.menuNeedsUpdate(menu)
        let opacity = try #require(menu.item(withTitle: uiText("透明度", "Opacity"))?.submenu)
        opacity.performActionForItem(at: try #require(opacity.items.firstIndex { $0.title == "70%" }))
        panel.toggleLock()
        panel.setPassThrough(true)
        shelf.setPinsVisible(false)
        try c.pinRecord(record)
        #expect(panels() == [panel] && !panel.ignoresMouseEvents && panel.locked)
        panel.close()
        try c.pinRecord(record)
        let restored = try #require(panels().first)
        #expect(restored.frame == original && restored.locked)
        #expect(abs(restored.alphaValue - 0.7) < 0.01)
        shelf.duplicate(restored.pinID)
        try shelf.open(.text(record.body))
        #expect(panels().count == 3)
        shelf.closeAll()
        #expect(panels().isEmpty)
    }

    @Test func notesAndTasksShareManagementAndRespectFailedEdits() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let c = env.controller
        let shelf = c.captureTools.pins
        let note = try #require(env.store.newNote())
        let task = try #require(env.store.newTodo("Work"))
        c.showDesktopNote(note)
        c.todoWindows.show(task.id)
        let first = try #require(c.desktopNotes.panels[note.id])
        let second = try #require(NSApp.windows.compactMap { $0 as? TodoPanel }.first { $0.pinID == task.id })
        c.todoWindows.collapse(task.id)
        second.setPassThrough(true)
        c.todoWindows.show(task.id)
        #expect(!second.collapsed && !second.ignoresMouseEvents && second.frame.height > 46)
        first.toggleLock()
        #expect(!shelf.canTileMultiple)
        shelf.unlockAll()
        #expect(shelf.canTileMultiple)
        let original = first.frame
        shelf.tile()
        #expect(!first.frame.intersects(second.frame))
        shelf.restoreLayout()
        #expect(first.frame == original)
        try #require(shelf.stash(task.id))
        shelf.setPinsVisible(false)
        shelf.beginPeek()
        #expect(first.isVisible && second.isVisible)
        shelf.endPeek()
        #expect(!first.isVisible && !second.isVisible)
        shelf.setPinsVisible(true)
        #expect(first.isVisible && shelf.tabs[task.id]?.isVisible == true)
        first.commit = { false }
        shelf.closeAll()
        #expect(first.isVisible && shelf.tabs[task.id] == nil)
        shelf.restoreLast()
        #expect(shelf.tabs[task.id] != nil)
        first.commit = { true }
        first.close()
        shelf.restoreLast()
        #expect(c.desktopNotes.panels[note.id]?.isVisible == true)
        #expect(note.deletedAt == nil && task.deletedAt == nil)
    }
}

extension PinManagementTests {
    @Test func mixedStackSurvivesShutdownAndReopeningAClosedMember() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let next = env.controller
        let note = try #require(env.store.newNote())
        let task = try #require(env.store.newTodo("Stack"))
        let id: UUID
        do {
            let c = AppController(store: env.store, settings: next.settings, pasteboard: env.pasteboard)
            c.clipboard.stop()
            defer { c.stop() }
            let shelf = c.captureTools.pins
            c.showDesktopNote(note)
            c.todoWindows.show(task.id)
            try shelf.open(.text("Reference"))
            let archive = PinArchive(directory: env.root.appendingPathComponent("Pins"))
            id = try #require(archive.load().first?.id)
            for member in [note.id, task.id, id] { try #require(shelf.stash(member)) }
            let target = try #require(shelf.tabs[note.id])
            let center = CGPoint(x: target.frame.midX, y: target.frame.midY)
            for member in [task.id, id] { shelf.tabs[member]?.onDrag?(center, true) }
            try #require(shelf.tabs[task.id] === target && shelf.tabs[id] === target)
        }

        next.desktopNotes.restore()
        next.todoWindows.restore()
        next.captureTools.restoreOpenPins()
        let manager = next.captureTools.pins
        let tab = try #require(manager.tabs[id])
        #expect(manager.tabs[note.id] === tab && manager.tabs[task.id] === tab)
        #expect(tab.selected == id)
        next.todoWindows.close(task.id)
        #expect(manager.tabs[task.id] == nil)
        manager.restoreLast()
        #expect(manager.tabs[task.id] === tab && tab.selected == task.id)
    }
}
