import AppKit
import SwiftUI
import SwiftData
import Testing
@testable import ZavebarKit

@MainActor
struct TodoTests {
    @Test func upgradeAddsTaskStorageWithoutLosingLegacyRecords() throws {
        let library = try TestLibrary()
        defer { library.clean() }
        let directory = library.root.appendingPathComponent("Library")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = UUID()
        try autoreleasepool {
            let container = try ModelContainer(for: BeforeTodos.LibraryRecord.self,
                                               configurations: LibraryStore.configuration(in: directory))
            let context = ModelContext(container)
            context.insert(BeforeTodos.LibraryRecord(id: id))
            try context.save()
        }
        let store = try library.store(inMemory: false)
        let original = try #require(store.records.first)
        #expect(original.id == id && original.kind == .note)
        #expect(original.title == "Original" && original.body == "Saved" && original.isFavorite)
        #expect(original.todoParentID == nil && original.completedAt == nil)
        #expect(store.newTodo("Check") != nil)
        #expect(store.records.count == 2)
    }

    @Test func legacyGroupsAndStepsMigrateOnlyOnce() throws {
        let library = try TestLibrary()
        defer { library.clean() }
        let directory = library.root.appendingPathComponent("Library")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let groupID = UUID(), step = TodoStep(title: "Verify", done: true)
        try autoreleasepool {
            let container = try ModelContainer(for: LibraryRecord.self, TodoGroup.self,
                                               configurations: LibraryStore.configuration(in: directory))
            let context = ModelContext(container)
            context.insert(TodoGroup(id: groupID, name: "Release", position: 0))
            let item = try LibraryRecord(kind: .todo, isClipboard: false, title: "Ship")
            item.todoGroupID = groupID
            item.stepsData = try JSONEncoder().encode([step])
            context.insert(item)
            context.insert(try LibraryRecord(kind: .todo, isClipboard: false, title: "Inbox task"))
            try context.save()
        }
        for _ in 0..<2 {
            let store = try library.store(inMemory: false)
            let tree = store.todoTree
            #expect(tree.byID.count == 4)
            #expect(tree.ancestors(step.id).map(\.title) == ["Ship", "Release"])
            #expect(tree.byID[step.id]?.completedAt != nil)
            #expect(tree.siblings(nil).map(\.title) == ["Inbox task", "Release"])
            #expect(tree.byID[groupID]?.title == "Release")
        }
    }

    @Test func depthLimitAppliesToWholeSubtreeAndRestoredChildren() throws {
        let library = try TestLibrary()
        defer { library.clean() }
        let store = try library.store()
        let a = try #require(store.newTodo("A"))
        let b = try #require(store.newTodo("B", parent: a.id))
        let c = try #require(store.newTodo("C", parent: b.id))
        let d = try #require(store.newTodo("D", parent: c.id))
        let e = try #require(store.newTodo("E"))
        #expect(store.newTodo("Too deep", parent: d.id) == nil)
        #expect(store.newTodo("Missing", parent: UUID()) == nil)
        #expect(store.newTodo(" ") == nil)
        #expect(!store.moveTodo(a.id, to: b.id))
        #expect(!store.moveTodo(a.id, to: e.id))
        #expect(!store.moveTodo(a.id, to: a.id))
        #expect(store.delete(d))
        #expect(!store.moveTodo(a.id, to: e.id))
        #expect(store.delete(b))
        #expect(store.orderedTodos.count == 2)
        #expect(store.restore(b))
        #expect(c.deletedAt == nil && d.deletedAt != nil)
        #expect(store.restore(d))
        #expect(store.todoTree.depth(d.id) == 4)
        let matches = store.visibleRecords(query: "D", filter: .todos).map(\.id)
        #expect(matches == [a.id, b.id, c.id, d.id])
        #expect(store.visibleRecords(query: "", filter: .collection).isEmpty)
        store.cleanup(now: Date.now.addingTimeInterval(365 * 86400))
        #expect(store.orderedTodos.count == 5)
    }

    @Test func droppingOnTitleReordersBeforeTheNextRunLoop() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let first = try #require(env.store.newTodo("First"))
        let second = try #require(env.store.newTodo("Second"))
        let panel = QuickPanel.makeWindow()
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let host = NSHostingView(rootView: TodoList(controller: env.controller))
        host.sizingOptions = []
        host.safeAreaRegions = []
        panel.contentView = host
        panel.setFrame(NSRect(x: -20000, y: -20000, width: 400, height: 420), display: true)
        panel.makeKeyAndOrderFront(nil)
        panel.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        try await Task.sleep(for: .milliseconds(180))
        func send(_ type: NSEvent.EventType, y: CGFloat) throws {
            let event = try #require(NSEvent.mouseEvent(with: type,
                location: NSPoint(x: 110, y: host.bounds.height - y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            panel.sendEvent(event)
        }
        try send(.leftMouseDown, y: 59)
        try await Task.sleep(for: .milliseconds(40))
        try send(.leftMouseDragged, y: 42)
        try await Task.sleep(for: .milliseconds(40))
        try send(.leftMouseDragged, y: 19)
        try await Task.sleep(for: .milliseconds(40))
        #expect(env.store.orderedTodos.first?.id == first.id)
        try send(.leftMouseUp, y: 5)
        #expect(env.store.orderedTodos.map(\.id) == [second.id, first.id])
        #expect(env.controller.todoReorder == nil)
        try await Task.sleep(for: .milliseconds(100))
        try send(.leftMouseDown, y: 59)
        try send(.leftMouseDragged, y: 20)
        try send(.leftMouseUp, y: 20)
        #expect(first.todoParentID == second.id)
        try await Task.sleep(for: .milliseconds(100))
        try send(.leftMouseDown, y: 59)
        try send(.leftMouseDragged, y: 160)
        try send(.leftMouseUp, y: 160)
        #expect(first.todoParentID == nil)
        #expect(env.controller.quickDetail == nil)
    }

    @Test func localDragUsesReleasePositionAndCancelsWithoutMoving() throws {
        let library = try TestLibrary()
        defer { library.clean() }
        let store = try library.store()
        let a = try #require(store.newTodo("A"))
        let b = try #require(store.newTodo("B"))
        let drag = TodoReorder()
        drag.frames[.row(a.id)] = CGRect(x: 0, y: 10, width: 200, height: 38)
        drag.frames[.root(.blank)] = CGRect(x: 0, y: 90, width: 200, height: 100)
        drag.begin(b)
        let tree = store.todoTree
        #expect(drag.target(at: CGPoint(x: 100, y: 30), tree: tree)?.row?.zone == .child)
        #expect(drag.target(at: CGPoint(x: 100, y: 11), tree: tree)?.row?.zone == .before)
        #expect(drag.target(at: CGPoint(x: 100, y: 120), tree: tree)?.root == .blank)
        #expect(drag.target(at: CGPoint(x: 230, y: 120), tree: tree) == nil)
        drag.viewport = CGRect(x: 0, y: 0, width: 200, height: 95)
        #expect(drag.target(at: CGPoint(x: 100, y: 120), tree: tree) == nil)
        drag.cancelled = true
        #expect(drag.target(at: CGPoint(x: 100, y: 11), tree: tree) == nil)
        drag.finish()
        #expect(drag.source == nil)
        #expect(store.orderedTodos.first?.id == a.id)
    }

    @Test func dragFeedbackTracksEdgesAndExpandedSubtrees() throws {
        let library = try TestLibrary()
        defer { library.clean() }
        let store = try library.store()
        let root = try #require(store.newTodo("Root"))
        let child = try #require(store.newTodo("Child", parent: root.id))
        let nested = try #require(store.newTodo("Nested", parent: child.id))
        let leaf = try #require(store.newTodo("Leaf", parent: nested.id))
        let next = try #require(store.newTodo("Next"))
        let tree = store.todoTree
        let rows = tree.visible(scope: nil, query: "", collapsed: [], options: nil)
        let before = TodoDropTarget(id: root.id, y: 10)
        #expect(before.zone == .before)
        #expect(before.lineRow(in: rows, tree: tree) == root.id)
        #expect(before.destination(in: tree)?.before == root.id)
        for y: CGFloat in [11, 19, 27] {
            let center = TodoDropTarget(id: root.id, y: y)
            #expect(center.zone == .child)
            #expect(center.lineRow(in: rows, tree: tree) == nil)
            #expect(center.destination(in: tree)?.parent == root.id)
        }
        let after = TodoDropTarget(id: root.id, y: 28)
        #expect(after.zone == .after)
        #expect(after.lineRow(in: rows, tree: tree) == leaf.id)
        #expect(after.destination(in: tree)?.before == next.id)
        let folded = tree.visible(scope: nil, query: "", collapsed: [child.id], options: nil)
        #expect(after.lineRow(in: folded, tree: tree) == child.id)
        #expect(TodoDropTarget(id: leaf.id, y: 19).destination(in: tree) == nil)
    }

    @Test func promotingSubtreeFromIndentOrBlankSpacePreservesOrderAndChildren() throws {
        let library = try TestLibrary()
        defer { library.clean() }
        let store = try library.store(inMemory: false)
        let root = try #require(store.newTodo("Root"))
        let child = try #require(store.newTodo("Child", parent: root.id))
        let nested = try #require(store.newTodo("Nested", parent: child.id))
        let leaf = try #require(store.newTodo("Leaf", parent: nested.id))
        #expect(store.promoteTodo(nested.id, afterTreeContaining: nested.id))
        #expect(store.todoTree.siblings(nil).map(\.id) == [root.id, nested.id])
        #expect(store.todoTree.depth(leaf.id) == 2)
        #expect(store.promoteTodo(child.id, afterTreeContaining: child.id))
        #expect(store.todoTree.siblings(nil).map(\.id) == [root.id, child.id, nested.id])
        #expect(store.moveTodo(nested.id, to: root.id))
        #expect(store.promoteTodo(nested.id))
        let copy = try library.store(inMemory: false)
        #expect(copy.todoTree.siblings(nil).map(\.id) == [root.id, child.id, nested.id])
        #expect(copy.todoTree.siblings(nested.id).map(\.id) == [leaf.id])
    }

    @Test func movesRefreshTaskCountsAndSkipUnchangedPositions() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let store = env.store
        let first = try #require(store.newTodo("First"))
        let second = try #require(store.newTodo("Second"))
        _ = try #require(store.newNote())
        env.controller.showManager()
        let host = try #require(env.controller.windows.libraryHost as? NativeLibraryController)
        host.window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        #expect(host.setFilter(.todos))
        #expect(host.count(for: .todos) == 2)
        let revision = store.revision
        #expect(store.moveTodo(first.id, to: nil, before: second.id))
        #expect(store.revision == revision)
        #expect(store.moveTodo(first.id, to: second.id))
        host.refresh()
        #expect(host.rows.map(\.id) == [second.id, first.id])
        #expect(host.count(for: .todos) == 1)
        #expect(host.count(for: .notes) == 1)
        #expect(store.promoteTodo(first.id))
        host.refresh()
        #expect(host.count(for: .todos) == 2)
        store.setFlag(.pinned, ids: [first.id], value: true)
        #expect(store.todoTree.siblings(nil).first?.id == first.id)
        #expect(store.delete(first))
        host.refresh()
        #expect(host.count(for: .trash) == 1)
        #expect(store.todoTree.byID[first.id] == nil)
    }

    @Test func movingTasksPreservesIdentityAndOrderOnDisk() throws {
        let library = try TestLibrary()
        defer { library.clean() }
        let store = try library.store(inMemory: false)
        let root = try #require(store.newTodo("A"))
        let item = try #require(store.newTodo("One"))
        let second = try #require(store.newTodo("Two", parent: root.id))
        #expect(store.moveTodo(item.id, to: root.id, before: second.id))
        #expect(!store.moveTodo(item.id, to: UUID()))
        store.editTodo(item, title: "Edited", body: "Notes")
        #expect(store.flush())
        let copy = try library.store(inMemory: false)
        #expect(copy.todoTree.siblings(root.id).map(\.title) == ["Edited", "Two"])
        #expect(copy.todoTree.byID[item.id]?.body == "Notes")
    }

    @Test func backupKeepsTaskHierarchyAndProgress() throws {
        let library = try TestLibrary()
        defer { library.clean() }
        let store = try library.store()
        let group = try #require(store.newTodo("Release"))
        let task = try #require(store.newTodo("Ship", parent: group.id))
        let step = try #require(store.newTodo("Test", parent: task.id))
        #expect(store.setTodoDone(task, true))
        let snapshot = try LibraryBackup(store: store, layout: [], folder: library.root.appendingPathComponent("snapshot"))
        let archive = library.root.appendingPathComponent("tasks.zavebackup")
        try snapshot.write(to: archive, password: nil)
        let stage = library.root.appendingPathComponent("restored")
        let (manifest, _) = try LibraryBackup.prepare(archive, password: nil, in: stage, limits: .init())
        #expect(manifest.formatVersion == 3)
        let copy = try LibraryStore(directory: stage, settings: library.settings)
        #expect(copy.todoTree.ancestors(step.id).map(\.id) == [task.id, group.id])
        #expect(copy.todoTree.byID[step.id]?.completedAt != nil)
        #expect(copy.todoTree.byID[group.id]?.completedAt == nil)
    }

    @Test func undoRestoresPartialProgressAndKeepsLaterEdits() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let record = try #require(env.store.newTodo("Release"))
        let a = try #require(env.store.newTodo("Build", parent: record.id))
        let b = try #require(env.store.newTodo("Check", parent: record.id))
        #expect(env.store.setTodoDone(a, true))
        #expect(env.store.setTodoDone(record, true))
        #expect(b.completedAt != nil)
        let notice = try #require(env.store.toast(for: .library))
        env.store.editTodo(b, title: "Changed")
        env.controller.handleNotice(notice)
        #expect(record.completedAt == nil && b.completedAt == nil && a.completedAt != nil)
        #expect(b.title == "Changed")
        #expect(env.store.setTodoDone(record, true))
        #expect(env.store.setTodoDone(b, false))
        #expect(record.completedAt == nil && a.completedAt != nil)
        env.controller.requestDeletion(of: [record], origin: .manager)
        #expect(env.controller.pendingDeletion?.childCount == 2)
        env.controller.confirmPendingDeletion()
        #expect(env.store.orderedTodos.isEmpty)
        env.controller.handleNotice(try #require(env.store.toast(for: .library)))
        #expect(env.store.orderedTodos.count == 3)
    }

    @Test func desktopSubtreeRestoresOnceAndClosingKeepsItsTasks() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let id = try #require(env.store.newTodo("Work")).id
        let record = try #require(env.store.newTodo("Build", parent: id))
        let windows = env.controller.todoWindows
        windows.show(id)
        windows.show(id)
        func panels() -> [NSWindow] { NSApp.windows.filter { $0.delegate === windows && $0.isVisible } }
        #expect(panels().count == 1)
        let window = try #require(panels().first)
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        #expect(windows.surface(for: window) == .todoDesktop(id))
        windows.pin(id, false)
        windows.collapse(id)
        #expect(window.frame.height == 46)
        windows.stop()
        windows.restore()
        let restored = try #require(panels().first)
        #expect(restored.level == .normal)
        windows.collapse(id)
        #expect(restored.frame.height > 46)
        windows.close(id)
        windows.restore()
        #expect(panels().isEmpty)
        #expect(env.store.todoTree.siblings(id).first?.id == record.id)
    }

    @Test(arguments: [WorkspaceTheme.light, .dark])
    func narrowPanelSearchAndKeysFollowVisibleTasks(theme: WorkspaceTheme) async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let c = env.controller
        c.settings.workspaceTheme = theme
        let group = try #require(env.store.newTodo("Project"))
        let task = try #require(env.store.newTodo("Ship", parent: group.id))
        let child = try #require(env.store.newTodo("Verify", parent: task.id))
        _ = env.store.newTodo("Another")
        c.toggleQuickPanel()
        let host = try #require(c.quickHost as? NativeQuickPanelController)
        host.panel.setFrame(NSRect(origin: .init(x: -20000, y: -20000), size: QuickPanel.minimumSize), display: true)
        host.setFilter(.todos)
        host.search("verify")
        host.refresh()
        try await Task.sleep(for: .milliseconds(300))
        #expect(c.selection.quickTodoIDs == [group.id, task.id, child.id])
        #expect(c.selection.navigateTodos(125, quick: true))
        #expect(c.quickSelection == group.id)
        #expect(c.selection.mainSelection == nil)
        host.open(task.id)
        #expect(c.quickDetail?.id == task.id)
    }

    @Test func inlineEditorAddsSiblingsIndentsAndCancelsInPlace() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let controller = env.controller
        let root = try #require(env.store.newTodo("Root"))
        controller.toggleQuickPanel()
        let host = try #require(controller.quickHost as? NativeQuickPanelController)
        host.panel.setFrame(NSRect(origin: .init(x: -20000, y: -20000), size: QuickPanel.minimumSize), display: true)
        host.setFilter(.todos)
        host.refresh()
        try await Task.sleep(for: .milliseconds(200))
        controller.quickSelection = root.id
        controller.selection.todoCommand = (UUID(), true, .child)
        func find(_ view: NSView) -> TodoEditor.Field? {
            if let field = view as? TodoEditor.Field { return field }
            for child in view.subviews {
                if let field = find(child) { return field }
            }
            return nil
        }
        func send(_ command: Selector, text: String) async throws {
            try await Task.sleep(for: .milliseconds(160))
            let content = try #require(host.panel.contentView)
            let field = try #require(find(content))
            #expect(field.focusRingType == .none)
            #expect(field.bounds.width > 50)
            field.stringValue = text
            let editor = try #require(field.currentEditor() as? NSTextView)
            #expect(field.control(field, textView: editor, doCommandBy: command))
        }
        try await send(#selector(NSResponder.insertNewline(_:)), text: "First")
        let first = try #require(env.store.todoTree.siblings(root.id).first)
        #expect(first.title == "First")
        try await send(#selector(NSResponder.insertTab(_:)), text: "Nested")
        try await send(#selector(NSResponder.insertNewline(_:)), text: "Nested")
        #expect(env.store.todoTree.siblings(first.id).first?.title == "Nested")
        try await send(#selector(NSResponder.insertBacktab(_:)), text: "")
        try await send(#selector(NSResponder.insertNewline(_:)), text: "Second")
        try await send(#selector(NSResponder.cancelOperation(_:)), text: "Canceled")
        try await Task.sleep(for: .milliseconds(100))
        #expect(env.store.todoTree.siblings(root.id).map(\.title) == ["First", "Second"])
        #expect(env.store.orderedTodos.count == 4)
        #expect(controller.quickDetail == nil)
        controller.selection.todoCommand = (UUID(), true, .root)
        try await Task.sleep(for: .milliseconds(160))
        let content = try #require(host.panel.contentView)
        let field = try #require(find(content))
        let input = try #require(field.currentEditor() as? NSTextView)
        input.insertText("Finish on blur", replacementRange: input.selectedRange())
        #expect(host.panel.makeFirstResponder(nil))
        try await Task.sleep(for: .milliseconds(120))
        #expect(env.store.todoTree.siblings(nil).last?.title == "Finish on blur")
    }

    @Test func globalEntryReusesWindowAndLeavesPasteboardAlone() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let c = env.controller
        let original = try env.store.capture(.text("New task"))
        let count = env.pasteboard.changeCount
        c.todoWindows.add(source: original)
        c.performShortcut(.newTodo)
        try await Task.sleep(for: .milliseconds(180))
        let windows = NSApp.windows.filter { $0.delegate === c.todoWindows && $0.isVisible }
        #expect(windows.count == 1)
        let entry = try #require(windows.first)
        defer { entry.close() }
        #expect(entry.styleMask.contains(.nonactivatingPanel))
        #expect(env.store.orderedTodos.isEmpty)
        #expect(env.pasteboard.changeCount == count)
        #expect(c.settings.shortcut(for: .newTodo).label == "⌥8")
    }

    @Test func legacyArchiveRestoresEmptyGroupsAndRejectsBrokenTrees() throws {
        let library = try TestLibrary()
        defer { library.clean() }
        let folder = library.root.appendingPathComponent("snapshot")
        try BackupArchive.makeFolder(folder)
        try Data("[]".utf8).write(to: folder.appendingPathComponent("desktop-notes.json"))
        func restore(_ rows: [BackupRecord], manifest: BackupManifest) throws -> URL {
            let json = try rows.reduce(into: Data()) { data, row in
                data.append(try JSONEncoder().encode(row))
                data.append(10)
            }
            try json.write(to: folder.appendingPathComponent("records.jsonl"))
            let archive = library.root.appendingPathComponent(UUID().uuidString)
            _ = try BackupArchive.pack(folder, paths: ["desktop-notes.json", "records.jsonl"], summary: manifest, to: archive)
            let stage = library.root.appendingPathComponent(UUID().uuidString)
            _ = try LibraryBackup.prepare(archive, password: nil, in: stage, limits: .init())
            return stage
        }
        let group = BackupTodoGroup(id: UUID(), name: "Work")
        let empty = BackupTodoGroup(id: UUID(), name: "Empty")
        var row = BackupRecord(try LibraryRecord(kind: .todo, isClipboard: false, title: "Ship"))
        row.todoGroupID = group.id
        row.stepsData = try JSONEncoder().encode([TodoStep(title: "Verify")])
        let manifest = BackupManifest(formatVersion: 2, todoGroups: [group, empty], recordCount: 1, noteCount: 0)
        let stage = try restore([row], manifest: manifest)
        let copy = try LibraryStore(directory: stage, settings: library.settings)
        #expect(copy.todoTree.siblings(nil).map(\.title) == ["Work", "Empty"])
        #expect(copy.todoTree.siblings(row.id).first?.title == "Verify")
        row.stepsData = nil
        row.todoGroupID = nil
        let current = BackupManifest(formatVersion: 3, recordCount: 1, noteCount: 0)
        row.todoParentID = row.id
        #expect(throws: BackupError.self) { try restore([row], manifest: current) }
        row.todoParentID = UUID()
        #expect(throws: BackupError.self) { try restore([row], manifest: current) }
    }

    @Test func invalidTaskBackupIsRejected() throws {
        let task = try LibraryRecord(kind: .todo, isClipboard: false, title: "Ship")
        var dto = BackupRecord(task)
        dto.isClipboard = true
        #expect(throws: BackupError.self) { try dto.restored() }
        dto.isClipboard = false
        let step = TodoStep(title: "Check")
        dto.stepsData = try JSONEncoder().encode([step, step])
        #expect(throws: BackupError.self) { try dto.restored() }
    }
}

// Freeze the previous on-disk schema so the migration runs against a real store.
private enum BeforeTodos {
    @Model
    final class LibraryRecord {
        @Attribute(.unique) var id: UUID
        var kindRaw: String
        var isClipboard: Bool
        var title: String
        var body: String
        var noteDocumentData: Data?
        var referencesData: Data
        var imageName: String?
        var ocrText: String?
        var ocrLayout: Data?
        var ocrStateRaw: String?
        var ocrVersion: Int?
        var fingerprint: String?
        var byteCount: Int
        var createdAt: Date
        var touchedAt: Date
        var lastCopiedAt: Date?
        var pinnedAt: Date?
        var isFavorite: Bool
        var deletedAt: Date?

        init(id: UUID) {
            self.id = id
            kindRaw = "note"
            isClipboard = false
            title = "Original"
            body = "Saved"
            referencesData = Data("[]".utf8)
            byteCount = 5
            createdAt = .now
            touchedAt = .now
            isFavorite = true
        }
    }
}
