import AppKit
import Testing
@testable import ZavebarKit

@MainActor
struct LibraryNavigationTests {
    @Test func clipboardAndShelfKeepSeparateCopiesWhenUnstarredOrRestored() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let store = env.store
        store.settings.automaticImageOCR = false
        let data = try samplePNG()
        let copied = try store.capture(.image(data))
        let saved = try store.collect(.image(data), favorite: true)
        #expect(saved.id != copied.id && saved.lastCopiedAt == nil)
        #expect(try store.collect(.image(data), favorite: true).id == saved.id)
        #expect(try store.capture(.image(data)).id == copied.id)
        #expect(!copied.isFavorite && saved.isFavorite)
        #expect(store.delete(saved))
        let replacement = try store.collect(.image(data), favorite: false)
        #expect(store.restore(saved))
        #expect(replacement.isFavorite && !copied.isFavorite)
        #expect(store.visibleRecords(query: "", filter: .all).count == 2)
        store.setFavorite(replacement, false)
        let text = try store.collect(.text("识别文字"), favorite: true)
        store.setFavorite(text, false)
        store.cleanup(now: Date.now.addingTimeInterval(365 * 86400))
        #expect(store.visibleRecords(query: "", filter: .clipboard).isEmpty)
        #expect(Set(store.visibleRecords(query: "", filter: .collection).map(\.id)) == [replacement.id, text.id])
        #expect(try store.imageData(for: replacement) == data)
        #expect(try BackupRecord(text).restored().section == .collection)
    }

    @Test func fileDropsKeepReferencesAndImagesMatchBothKinds() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let file = env.root.appendingPathComponent("封面.png")
        try samplePNG().write(to: file)
        let copied = try env.store.capture(.files([file]))
        let c = env.controller
        try #require(env.pasteboard.writeObjects([file as NSURL]))
        #expect(c.acceptLibraryDrop(env.pasteboard, isLocal: false, favorite: true, origin: .background))
        let saved = try #require(c.mainRecords.first)
        #expect(c.mainFilter == .favorites && c.mainSelection == saved.id)
        #expect(saved.section == .collection && saved.kind == .files && saved.imageName == nil)
        #expect(env.store.thumbnailURL(for: saved)?.path == file.resolvingSymlinksInPath().path)
        #expect(c.quickRecords.map(\.id) == [copied.id])
        for kind in [RecordKind.image, .files] {
            let matches = env.store.visibleRecords(query: "封面", filter: .all, options: .init(kind: kind))
            #expect(Set(matches.map(\.id)) == [copied.id, saved.id])
        }
        try FileManager.default.removeItem(at: file)
        #expect(env.store.thumbnailURL(for: saved) == nil)
        #expect(saved.matches("封面", filter: .collection, options: .init(kind: .image)))
    }

    @Test func imageDataDropAndScopeChangesKeepTheTwoPanelsIndependent() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        env.store.settings.automaticImageOCR = false
        let c = env.controller
        let quick = NativeQuickPanelController(controller: c, panel: QuickPanel.makeWindow())
        let library = NativeLibraryController(controller: c)
        defer { quick.close(); library.close() }
        try #require(env.pasteboard.setData(try samplePNG(), forType: .png))
        #expect(c.acceptLibraryDrop(env.pasteboard, isLocal: false, origin: .background))
        let image = try #require(c.mainRecords.first)
        #expect(image.kind == .image && !image.isFavorite && image.section == .collection)
        #expect(c.quickRecords.isEmpty && c.quickFilter == .clipboard)
        let note = try #require(env.store.newNote())
        env.store.updateNote(note, title: "会议")
        let clip = try env.store.capture(.text("会议"))
        quick.setKind(.files)
        quick.search("会议")
        #expect(c.quickRecords.isEmpty)
        quick.setFilter(.all)
        #expect(c.quickQuery == "会议" && Set(c.quickRecords.map(\.id)) == [note.id, clip.id])
        #expect(c.mainFilter == .collection && c.mainRecords.map(\.id) == [image.id])
        library.setKind(.image)
        library.search("会议")
        library.setFilter(.notes)
        #expect(library.rows.map(\.id) == [note.id] && c.mainQuery == "会议")
        #expect(library.count(for: .clipboard) == 1 && library.count(for: .all) == 2)
    }
}
