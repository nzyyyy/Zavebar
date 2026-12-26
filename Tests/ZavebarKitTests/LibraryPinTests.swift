import AppKit
import Testing
@testable import ZavebarKit

@MainActor
struct LibraryPinTests {
    @Test func sharedAcrossPanelsWithinMatchingScopes() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let c = env.controller
        let text = try env.store.capture(.text("first"), favorite: true)
        let note = try #require(env.store.newNote())
        let other = try env.store.capture(.text("second"))
        let library = NativeLibraryController(controller: c)
        let quick = NativeQuickPanelController(controller: c, panel: QuickPanel.makeWindow())
        defer { library.close(); quick.close() }
        quick.perform(.pinToTop, id: text.id)
        library.refresh()
        #expect(library.rows.first?.id == text.id)
        library.setFilter(.all)
        quick.setFilter(.all)
        library.perform(.pinToTop, id: note.id)
        _ = try env.store.capture(.text("first"))
        quick.refresh()
        #expect(quick.rows.map(\.id) == [note.id, text.id, other.id])
        quick.setKind(.text)
        quick.refresh()
        #expect(quick.rows.map(\.id) == [text.id, other.id])
        quick.search("second")
        quick.refresh()
        #expect(quick.rows.map(\.id) == [other.id])
        #expect(env.store.visibleRecords(query: "", filter: .favorites).map(\.id) == [text.id])
        library.perform(.pinToTop, id: text.id)
        #expect(text.pinnedAt == nil && text.isFavorite)
    }

    @Test func batchPinsCollapseOnlyInQuickPanelAndNavigationSkipsHiddenRows() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let c = env.controller
        for index in 0..<5 { _ = try env.store.capture(.text("item-\(index)")) }
        let library = NativeLibraryController(controller: c)
        let quick = NativeQuickPanelController(controller: c, panel: QuickPanel.makeWindow())
        defer { library.close(); quick.close() }
        let first = try #require(c.mainRecords.first)
        quick.perform(.pinToTop, id: first.id)
        let firstPin = try #require(first.pinnedAt)
        library.selectAll()
        library.perform(.pinToTop, batch: try #require(library.batch))
        #expect(first.pinnedAt == firstPin)
        let ordinary = try env.store.capture(.text("ordinary"))
        library.refresh()
        quick.refresh()
        #expect(library.rows.count == 6 && quick.totalCount == 6 && library.pinCount == 5 && quick.pinCount == 5)
        #expect(quick.rows.map(\.id) == library.rows.prefix(3).map(\.id) + [ordinary.id])
        quick.keyboardID = quick.rows[quick.visiblePinCount - 1].id
        #expect(quick.navigate(125) && quick.keyboardID == ordinary.id)
        quick.togglePins()
        #expect(quick.rows.map(\.id) == library.rows.map(\.id))
        quick.keyboardID = quick.rows[quick.visiblePinCount - 1].id
        quick.togglePins()
        #expect(quick.keyboardID == nil)
        library.perform(.pinToTop, batch: try #require(library.batch))
        quick.refresh()
        #expect(!quick.canFoldPins && quick.pinCount == 0 && quick.rows.allSatisfy { $0.pinnedAt == nil })
    }

    @Test func foldingDependsOnMatchingPinsAndKeepsFullCount() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let quick = NativeQuickPanelController(controller: env.controller, panel: QuickPanel.makeWindow())
        defer { quick.close() }
        for text in ["match A", "match B", "match C", "other"] {
            let record = try env.store.capture(.text(text))
            quick.perform(.pinToTop, id: record.id)
        }
        #expect(quick.canFoldPins && quick.totalCount == 4 && quick.rows.count == 3)
        quick.togglePins()
        #expect(quick.totalCount == 4 && quick.rows.count == 4)
        quick.search("match")
        quick.refresh()
        #expect(!quick.canFoldPins && !quick.pinsExpanded && quick.pinCount == 3 && quick.totalCount == 3)
        quick.search("")
        quick.refresh()
        #expect(quick.canFoldPins && !quick.pinsExpanded && quick.visiblePinCount == 3)
    }

    @Test(arguments: [WorkspaceTheme.light, .dark], [3, 10])
    func narrowQuickPanelKeepsKeyboardSelectionBelowPinHeader(theme: WorkspaceTheme, count: Int) async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let c = env.controller
        c.changeWorkspaceTheme(theme)
        for i in 0..<24 { _ = try env.store.capture(.text("row-\(i)")) }
        env.store.setFlag(.pinned, ids: Set(c.mainRecords.prefix(count).map(\.id)), value: true)
        c.performShortcut(.quickPanel)
        let quick = try #require(c.quickHost as? NativeQuickPanelController)
        quick.panel.setFrame(NSRect(origin: NSPoint(x: -20000, y: -20000), size: QuickPanel.minimumSize), display: true)
        quick.togglePins()
        try await Task.sleep(for: .milliseconds(220))
        let scroll = try #require(quick.listScroll)
        let clip = scroll.contentView
        func row(at y: CGFloat) -> UUID? {
            let point = clip.convert(NSPoint(x: 60, y: clip.bounds.minY + y), to: nil)
            return (quick.panel.contentView?.hitTest(point) as? QuickRowTarget.Target)?.row.id
        }
        clip.scroll(to: NSPoint(x: 0, y: count == 3 ? 60 : 300))
        try await Task.sleep(for: .milliseconds(120))
        #expect(row(at: 12) == nil)
        quick.keyboardID = quick.rows[count == 3 ? 0 : 2].id
        try await Task.sleep(for: .milliseconds(120))
        #expect(row(at: 40) == quick.keyboardID)
        clip.scroll(to: NSPoint(x: 0, y: 600))
        try await Task.sleep(for: .milliseconds(120))
        #expect(row(at: 12) != nil)
    }

    @Test func unpinRequiresConfirmationOnlyWhenLastProtectionExpires() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let store = env.store
        let record = try store.capture(.text("old"), favorite: true)
        let ids: Set<UUID> = [record.id]
        store.setFlag(.pinned, ids: ids, value: true)
        record.touchedAt = Date.now.addingTimeInterval(-31 * 86_400)
        store.setFavorite(record, false)
        store.cleanup()
        #expect(!record.isFavorite && store.records.count == 1)
        let c = env.controller
        c.setFlag(.pinned, ids: ids, value: false, origin: .quickPanel)
        #expect(c.pendingDeletion?.permanentIDs == ids && record.pinnedAt != nil)
        store.setFavorite(record, true)
        c.confirmPendingDeletion()
        #expect(record.pinnedAt != nil && store.records.count == 1)
        store.setFavorite(record, false)
        c.setFlag(.pinned, ids: ids, value: false, origin: .manager)
        c.confirmPendingDeletion()
        #expect(store.records.isEmpty)
    }

    @Test func pinSurvivesReopenBackupAndTrashMerge() throws {
        let library = try TestLibrary()
        defer { library.clean() }
        do {
            let store = try library.store(inMemory: false)
            let record = try store.capture(.text("persistent"))
            store.setFlag(.pinned, ids: [record.id], value: true)
        }
        let store = try library.store(inMemory: false)
        let record = try #require(store.records.first)
        let pin = try #require(record.pinnedAt)
        let backup = try JSONEncoder().encode(BackupRecord(record))
        #expect(try JSONDecoder().decode(BackupRecord.self, from: backup).restored().pinnedAt == pin)
        #expect(store.delete(record))
        let replacement = try store.capture(.text("persistent"))
        #expect(store.restore(record))
        #expect(replacement.pinnedAt == pin && store.records.count == 1)
    }
}
