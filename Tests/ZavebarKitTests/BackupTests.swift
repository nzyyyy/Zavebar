import Foundation
import Testing
@testable import ZavebarKit

@Suite(.serialized) @MainActor
struct BackupTests {
    @Test(arguments: [false, true])
    func roundTrip(encrypted: Bool) throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let text = try store.capture(.text("private\n内容"), favorite: true)
        let image = try store.capture(.image(samplePNG()))
        image.ocrText = "OCR"
        let file = try library.file()
        _ = try store.capture(.files([file]))
        let note = try #require(store.newNote())
        let attachment = try store.addNoteAttachment(to: note, data: samplePNG(), originalName: "photo.png")
        let document = try store.addNoteFile(to: note, url: file, reference: false)
        let reference = try store.addNoteFile(to: note, url: file, reference: true)
        var style = NoteStyle()
        style.bold = true
        let contents = NoteDocument(blocks: [.styled("note", style), .image(attachment), .file(document), .file(reference)])
        #expect(store.updateNote(note, document: contents))
        let snapshot = try LibraryBackup(store: store, layout: [.init(id: note.id, frame: .init(x: 0, y: 0, width: 300, height: 300))],
                                         folder: library.root.appendingPathComponent("snapshot"))
        let url = try library.file("backup.zavebackup")
        let password = encrypted ? "长密码🔐test12345" : nil
        try snapshot.write(to: url, password: password)
        #expect(try BackupArchive.encrypted(url) == encrypted)
        if encrypted {
            #expect(throws: (any Error).self) {
                try LibraryBackup.prepare(url, password: "incorrect", in: library.root.appendingPathComponent("failed"), limits: .init())
            }
        }
        let stage = library.root.appendingPathComponent("stage")
        let (summary, expired) = try LibraryBackup.prepare(url, password: password, in: stage, limits: .init())
        #expect(summary.recordCount == 4 && summary.noteCount == 1 && expired == 0)
        let restored = try LibraryStore(directory: stage, settings: library.settings)
        #expect(restored.records.count == 4)
        #expect(restored.records.contains { $0.id == text.id && $0.body == text.body && $0.isFavorite })
        #expect(restored.records.contains { $0.id == image.id && $0.ocrText == "OCR" })
        let copy = try #require(restored.records.first { $0.id == note.id })
        #expect(try NoteDocument.decode(#require(copy.noteDocumentData)) == contents)
        #expect(try Data(contentsOf: restored.noteFileURL(for: copy, file: document)) == Data(contentsOf: file))
        #expect(try restored.noteAttachmentData(for: copy, image: attachment) == samplePNG())
        #expect(restored.records.contains { $0.references.first?.path == file.path })
    }
    @Test(arguments: [false, true])
    func switchOrRecoverAfterInterruption(interrupt: Bool) throws {
        let library = try TestLibrary(); defer { library.clean() }
        let root = library.root.appendingPathComponent("Library")
        let restore = LibraryRestore(root: root)
        let stage = library.root.appendingPathComponent("stage")
        let archive = library.root.appendingPathComponent("backup.zavebackup")
        let oldDate = Date.now.addingTimeInterval(-90 * 86400)
        try autoreleasepool {
            let original = try library.store(inMemory: false)
            _ = try original.capture(.text("original"))
            _ = try original.capture(.image(samplePNG()))
            let sample = try LibraryStore(directory: library.root.appendingPathComponent("sample"), settings: library.settings, inMemory: true)
            let item = try sample.capture(.text("expired"))
            item.touchedAt = oldDate
            let note = try #require(sample.newNote())
            #expect(sample.delete(note, now: oldDate))
            let snapshot = try LibraryBackup(store: sample, layout: [], folder: library.root.appendingPathComponent("export"))
            try snapshot.write(to: archive, password: nil)
        }
        let pin = root.appendingPathComponent("Pins")
        try Data("unrelated".utf8).write(to: pin)
        try autoreleasepool {
            let (_, expired) = try LibraryBackup.prepare(archive, password: nil, in: stage, limits: .init())
            #expect(expired == 2)
        }
        try restore.schedule(stage, count: 2)
        if interrupt { _ = try restore.begin() }
        try autoreleasepool {
            let (store, rolledBack) = try restore.open(settings: library.settings)
            #expect(rolledBack == interrupt)
            #expect(store.records.count == 2)
            #expect(store.reviewingRetention == !interrupt)
            #expect(restore.canUndo == !interrupt)
            #expect(try Data(contentsOf: pin) == Data("unrelated".utf8))
            if interrupt {
                #expect(store.records.contains { $0.body == "original" })
                let image = try #require(store.records.first { $0.kind == .image })
                #expect(try store.imageData(for: image) == samplePNG())
            } else {
                _ = try store.capture(.text("new"))
                #expect(store.records.count == 3)
                try store.confirmRetention()
                store.cleanup()
                #expect(store.records.map(\.body) == ["new"])
            }
        }
        if !interrupt {
            try restore.stagePrevious(in: stage)
            try restore.schedule(stage, count: 2)
            let (undo, failed) = try restore.open(settings: library.settings)
            #expect(!failed)
            #expect(undo.records.contains { $0.body == "original" })
        }
    }

    @Test func emptyLibraryAndMissingAttachments() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let url = library.root.appendingPathComponent("empty.zavebackup")
        let snapshot = try LibraryBackup(store: store, layout: [], folder: library.root.appendingPathComponent("empty"))
        try snapshot.write(to: url, password: nil)
        let (summary, _) = try LibraryBackup.prepare(url, password: nil, in: library.root.appendingPathComponent("stage"), limits: .init())
        #expect(summary.recordCount == 0)
        let record = try store.capture(.image(samplePNG()))
        let image = try #require(store.imageURL(for: record))
        try FileManager.default.removeItem(at: image)
        #expect(throws: (any Error).self) {
            try LibraryBackup(store: store, layout: [], folder: library.root.appendingPathComponent("missing"))
        }
        #expect(try BackupArchive.unpack(url) == summary)
    }

    @Test func rejectsUnsafePathsAndUntrustedMetadata() throws {
        for path in ["../Library.store", "/Images/file", "NoteAttachments/../secret", "Pins/file", "Images/link.image"] {
            #expect(!BackupArchive.validPath(path))
        }
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let record = try store.capture(.text("unchanged"))
        var dto = BackupRecord(record)
        dto.byteCount = -1
        #expect(throws: BackupError.invalid) { try dto.restored() }
        let folder = library.root.appendingPathComponent("malformed")
        try BackupArchive.makeFolder(folder)
        var json = try JSONEncoder().encode(BackupRecord(record))
        json.append(10)
        try (json + json).write(to: folder.appendingPathComponent("records.jsonl"))
        try Data("[]".utf8).write(to: folder.appendingPathComponent("desktop-notes.json"))
        let zip = library.root.appendingPathComponent("corrupt.zip")
        _ = try BackupArchive.pack(folder, paths: ["records.jsonl", "desktop-notes.json"], summary: .init(recordCount: 2, noteCount: 0), to: zip)
        #expect(throws: BackupError.invalid) {
            try LibraryBackup.prepare(zip, password: nil, in: library.root.appendingPathComponent("invalid"), limits: .init())
        }
        let data = try Data(contentsOf: zip)
        try data.prefix(data.count / 2).write(to: zip)
        #expect(throws: (any Error).self) { try BackupArchive.unpack(zip) }
        #expect(store.records.map(\.body) == ["unchanged"])
    }
}
