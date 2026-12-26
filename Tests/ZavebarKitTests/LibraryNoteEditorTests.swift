import AppKit
import Carbon
import ImageIO
import SwiftData
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import ZavebarKit

@Suite(.serialized) @MainActor
struct LibraryNoteEditorTests {
    let now = Date(timeIntervalSince1970: 2_000_000_000)

    @Test func legacyNoteAndStyledRunsSurviveEditing() throws {
        let data = Data(#"{"version":1,"blocks":[{"text":{"_0":"旧便签"}}]}"#.utf8)
        let legacy = try NoteDocument.decode(data)
        let editor = NoteTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
        editor.content.setAttributedString(NoteDocument.attributedString(for: legacy, availableWidth: 320) { _ in nil })
        editor.selectedRange = NSRange(location: 0, length: 3)
        editor.heading(22)
        editor.toggle(\.italic)
        editor.toggle(\.underline)
        editor.toggle(\.strike)
        editor.format {
            $0.ink = .blue
            $0.highlight = .yellow
            $0.link = "https://example.org"
        }
        let document = try NoteDocument.decode(NoteDocument(attributedString: editor.content).encoded())
        #expect(document.plainText == "旧便签")
        guard case .styled(_, let style) = document.blocks.first else { Issue.record("Missing style"); return }
        #expect(style.size == 22 && style.bold && style.italic && style.underline && style.strike)
        #expect(style.ink == .blue && style.highlight == .yellow && style.link == "https://example.org")
        let rendered = NoteDocument.attributedString(for: document, availableWidth: 200) { _ in nil }
        #expect(try NoteDocument(attributedString: rendered) == document)
        #expect(NoteStyle.webURL("file:///tmp/test") == nil)
    }

    @Test func checklistSupportsMultipleLinesIndentationContinuationAndExit() throws {
        let editor = NoteTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
        editor.string = "设计🍎\n开发"
        editor.selectAll(nil)
        editor.list(.task)
        #expect(editor.string == "☐ 设计🍎\n☐ 开发")
        #expect(editor.toggleTask(at: 0))
        editor.refreshTasks()
        #expect(editor.string.hasPrefix("☑ "))
        editor.selectedRange = NSRange(location: editor.content.length, length: 0)
        #expect(editor.handleListKey(48, shift: false))
        #expect(editor.string.hasSuffix("\t☐ 开发"))
        #expect(editor.handleListKey(36, shift: false))
        #expect(editor.string.hasSuffix("\n\t☐ "))
        #expect(editor.handleListKey(36, shift: false))
        #expect(editor.string.hasSuffix("\n"))
    }

    @Test func noteFileCopyAndReferenceRemainDistinctAcrossConflicts() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let note = try #require(store.newNote())
        let url = try library.file()
        let editor = NoteTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
        editor.importsGraphics = true
        editor.store = store
        editor.record = note
        let controller = NoteEditorController()
        #expect(controller.insert(urls: [url], into: editor, mode: .copy))
        #expect(controller.insert(urls: [url], into: editor, mode: .automatic))
        let document = try NoteDocument(attributedString: editor.content)
        try #require(document.files.count == 2)
        #expect(store.updateNote(note, document: document))
        editor.reloadFromRecord()
        #expect(try NoteDocument(attributedString: editor.content) == document)
        try store.saveQuickConflict(note, title: "test", document: document)
        let conflict = try #require(store.records.first { $0.id != note.id })
        try Data("changed".utf8).write(to: url)
        #expect(try Data(contentsOf: store.noteFileURL(for: conflict, file: document.files[0])) == Data("original".utf8))
        #expect(try Data(contentsOf: store.noteFileURL(for: note, file: document.files[1])) == Data("changed".utf8))
        #expect(!NoteFile.validName("../secret.zf.txt"))
        #expect(!BackupArchive.validPath("NoteAttachments/\(note.id)/\(UUID()).zf../secret"))
    }

    @Test func inlineFileFitsBodyLineAndShowsDetailsOnHover() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let file = try library.file("notes.pdf")
        let frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        let editor = NoteTextView(frame: frame)
        editor.isVerticallyResizable = false
        editor.store = try library.store()
        editor.record = try #require(editor.store.newNote())
        editor.importsGraphics = true
        window.contentView = editor
        let controller = NoteEditorController()
        editor.editorController = controller
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try #require(board.writeObjects([file as NSURL]))
        editor.string = "项目资料\n前文后文\n下一段内容"
        editor.font = .systemFont(ofSize: 14)
        let location = 7
        let layout = try #require(editor.layoutManager)
        let container = try #require(editor.textContainer)
        layout.ensureLayout(for: container)
        let original = layout.usedRect(for: container)
        let point = NSPoint(x: 33, y: 23)
        #expect(editor.updateFileDrag(board, at: point) == .copy)
        #expect(layout.usedRect(for: container) == original)
        editor.draggingExited(nil)
        editor.selectedRange = NSRange(location: location, length: 0)
        #expect(controller.insert(urls: [file], into: editor, mode: .automatic))
        layout.ensureLayout(for: container)
        let tag = try #require(editor.content.attribute(.attachment, at: location, effectiveRange: nil) as? NoteFileAttachment)
        #expect(tag.bounds.height == 18 && tag.bounds.width < 140)
        #expect(layout.usedRect(for: container).height <= original.height + 1)
        let hint = RichNoteEditor.Coordinator().textView(editor, willDisplayToolTip: "", forCharacterAt: location)
        #expect(hint?.contains(file.lastPathComponent) == true)
        #expect(hint?.contains(file.resolvingSymlinksInPath().path) == true)
        tag.render(width: 80)
        #expect(tag.bounds.width <= 80)
        #expect(editor.string == "项目资料\n前文\u{fffc}后文\n下一段内容")
    }

    @Test func fileDragTracksTheInsertionPointAndExitLeavesTheNoteUnchanged() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let file = try library.file()
        try #require(board.writeObjects([file as NSURL]))
        let frame = NSRect(x: 0, y: 0, width: 190, height: 140)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        let editor = NoteTextView(frame: frame)
        editor.isVerticallyResizable = false
        window.contentView = editor
        let controller = NoteEditorController()
        editor.editorController = controller
        editor.string = "abcdef"
        editor.selectedRange = NSRange(location: 1, length: 2)
        let point = NSPoint(x: 6, y: 6)
        #expect(editor.updateFileDrag(board, at: point) == .copy)
        let feedback = try #require(editor.subviews.compactMap { $0 as? NoteDropFeedback }.first)
        #expect(feedback.subviews.isEmpty)
        #expect(feedback.insertionIndex == 0)
        #expect(feedback.hitTest(point) == nil)
        let start = feedback.marker
        #expect(feedback.bounds.intersects(start))
        #expect(editor.updateFileDrag(board, at: NSPoint(x: 80, y: 6)) == .copy)
        #expect(feedback.subviews.isEmpty)
        #expect(feedback.insertionIndex == 6)
        #expect(feedback.marker.minX > start.minX)
        #expect(feedback.marker.minY == start.minY)
        #expect(editor.string == "abcdef")
        editor.draggingExited(nil)
        #expect(feedback.superview == nil)
        #expect(editor.string == "abcdef" && editor.selectedRange == NSRange(location: 1, length: 2))
        editor.isEditable = false
        #expect(editor.updateFileDrag(board, at: point).isEmpty)
    }

    @Test func pastedFilesAndFoldersUseSeparateStorageAndRespectSizeLimits() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let note = try #require(store.newNote())
        let file = try library.file("report.pdf", text: "sample")
        let folder = library.root.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try #require(board.writeObjects([file as NSURL, folder as NSURL]))
        let editor = NoteTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        editor.store = store
        editor.record = note
        editor.importsGraphics = true
        let coordinator = RichNoteEditor.Coordinator()
        editor.delegate = coordinator
        editor.noteCoordinator = coordinator
        coordinator.load(editor)
        let controller = NoteEditorController()
        #expect(controller.insert(from: board, at: editor.selectedRange, into: editor))
        let document = try NoteDocument.decode(#require(note.noteDocumentData))
        try #require(document.files.count == 2)
        #expect(document.files[0].storedName == nil)
        #expect(document.files[1].storedName == nil)
        let archived = try BackupRecord(note).attachmentPaths()
        #expect(archived.isEmpty)
        let original = try store.noteFileURL(for: note, file: document.files[0])
        #expect(original.path == file.resolvingSymlinksInPath().path)
        #expect(controller.insert(from: board, at: editor.selectedRange, into: editor, fileMode: .copy))
        let updated = try NoteDocument.decode(#require(note.noteDocumentData))
        #expect(updated.files.last?.storedName == nil)
        #expect(updated.files.compactMap(\.storedName).first?.hasSuffix(".zf.pdf") == true)
        #expect(try BackupRecord(note).attachmentPaths().count == 1)
        #expect(try store.noteFileURL(for: note, file: document.files[1]).lastPathComponent == "folder")
        let large = try library.file("large.dat")
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: UInt64(HistoryLimits.maximumItemBytes + 1))
        try handle.close()
        #expect(throws: LibraryError.self) {
            try store.addNoteFile(to: note, url: large, reference: false)
        }
        #expect(try store.addNoteFile(to: note, url: large, reference: true).storedName == nil)
    }

    @Test func noteDocumentKeepsInlineImagesTextAndSizeAcrossReopening() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let directory = library.root.appendingPathComponent("Library")
        var noteID: UUID!
        var attachmentURL: URL!
        let png = try samplePNG()
        try autoreleasepool {
            let store = try LibraryStore(directory: directory, settings: library.settings, inMemory: false)
            let note = try #require(store.newNote())
            noteID = note.id
            var image = try store.addNoteAttachment(to: note, data: png, originalName: "inline.png")
            image.displayWidthRatio = 0.4
            attachmentURL = try store.noteAttachmentURL(for: note, image: image)
            let document = NoteDocument(blocks: [.text("前文"), .image(image), .text("后文")])
            #expect(store.updateNote(note, document: document))
            store.updateNote(note, title: "图文便签")
            #expect(store.flush())
            #expect(note.body == "前文后文")
            #expect(!note.body.contains("\u{FFFC}"))
            #expect(store.visibleRecords(query: "后文", filter: .notes).count == 1)
            #expect(try Data(contentsOf: attachmentURL) == png)
        }
        try autoreleasepool {
            let store = try LibraryStore(directory: directory, settings: library.settings, inMemory: false)
            let note = try #require(store.records.first { $0.id == noteID })
            let data = try #require(note.noteDocumentData)
            let document = try NoteDocument.decode(data)
            #expect(document.blocks.count == 3)
            #expect(document.images.first?.displayWidthRatio == 0.4)
            #expect(document.images.first?.originalName == "inline.png")
            #expect(try store.noteAttachmentData(for: note, image: document.images[0]) == png)
            store.updateNote(note, title: "只改标题")
            #expect(store.flush())
        }
        try autoreleasepool {
            let store = try LibraryStore(directory: directory, settings: library.settings, inMemory: false)
            let note = try #require(store.records.first { $0.id == noteID })
            #expect(note.title == "只改标题")
            #expect(note.noteDocumentData != nil)
            #expect(try NoteDocument.decode(note.noteDocumentData!).images.first?.displayWidthRatio == 0.4)
        }
    }

    @Test func noteDocumentAttributedStringRoundTripPreservesInlineOrder() throws {
        let image = NoteImageMetadata(id: UUID(), storedName: UUID().uuidString + ".png", originalName: "inline.png",
                                      typeIdentifier: UTType.png.identifier, pixelWidth: 200, pixelHeight: 100,
                                      byteCount: 10, displayWidthRatio: 0.4)
        let attributed = NSMutableAttributedString(string: "前文")
        attributed.append(NSAttributedString(attachment: NoteImageAttachment(metadata: image, image: nil)))
        attributed.append(NSAttributedString(string: "后文"))
        let document = try NoteDocument(attributedString: attributed)
        #expect(document.plainText == "前文后文")
        #expect(document.images == [image])
        let rendered = NoteDocument.attributedString(for: document, availableWidth: 400) { _ in nil }
        let roundTrip = try NoteDocument(attributedString: rendered)
        #expect(roundTrip == document)
        var resized = image
        resized.displayWidthRatio = 0.8
        #expect(document.hasSameStructure(as: NoteDocument(blocks: [.text("前文"), .image(resized), .text("后文")])))

        let invalid = NSMutableAttributedString()
        invalid.append(NSAttributedString(attachment: NSTextAttachment()))
        #expect(throws: (any Error).self) { try NoteDocument(attributedString: invalid) }
    }

    @Test func noteTextViewInsertsAtCaretAndRelayoutDoesNotRewriteDocument() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let note = try #require(store.newNote())
        let textView = NoteTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        textView.store = store
        textView.record = note
        textView.isEditable = true
        textView.textContainer?.containerSize = NSSize(width: 400, height: 300)
        textView.string = "前后"
        textView.selectedRange = NSRange(location: 1, length: 0)
        _ = try textView.insertImageData(samplePNG(), originalName: "inline.png")
        textView.commitDocument()
        #expect(textView.content.length == 3)
        #expect(note.body == "前后")
        let data = try #require(note.noteDocumentData)
        let document = try NoteDocument.decode(data)
        #expect(document.blocks.count == 3)
        if case .text(let prefix) = document.blocks.first { #expect(prefix == "前") }
        else { Issue.record("Expected text before image") }
        if case .text(let suffix) = document.blocks.last { #expect(suffix == "后") }
        else { Issue.record("Expected text after image") }

        var resizedImage = try #require(document.images.first)
        resizedImage.displayWidthRatio = 0.5
        var resizedDocument = document
        resizedDocument.blocks[1] = .image(resizedImage)
        textView.applyExternalRatios(resizedDocument)
        textView.commitDocument()
        let beforeLayout = note.noteDocumentData
        textView.textContainer?.containerSize = NSSize(width: 200, height: 300)
        textView.layout()
        #expect(note.noteDocumentData == beforeLayout)
        let attachment = try #require(textView.content.attribute(.attachment, at: 1, effectiveRange: nil) as? NoteImageAttachment)
        let availableWidth = 200 - 2 * (textView.textContainer?.lineFragmentPadding ?? 0)
        #expect(attachment.bounds.width == resizedImage.displaySize(availableWidth: availableWidth).width)
    }

    @Test func noteTextViewRichPasteKeepsTextAndImagesOnly() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let note = try #require(store.newNote())
        let textView = NoteTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        textView.store = store
        textView.record = note
        textView.isEditable = true
        textView.string = "old"
        let richText = NSMutableAttributedString(string: "富")
        let attachment = NSTextAttachment()
        attachment.image = NSImage(data: try samplePNG())
        richText.append(NSAttributedString(attachment: attachment))
        richText.append(NSAttributedString(string: "文本"))
        try textView.insertRichText(richText, replacing: NSRange(location: 0, length: 3))
        textView.commitDocument()
        #expect(note.body == "富文本")
        let data = try #require(note.noteDocumentData)
        #expect(try NoteDocument.decode(data).images.count == 1)

        let invalidRichText = NSMutableAttributedString()
        invalidRichText.append(NSAttributedString(attachment: NSTextAttachment()))
        #expect(throws: (any Error).self) {
            try textView.insertRichText(invalidRichText, replacing: NSRange(location: 0, length: 0))
        }
        #expect(note.noteDocumentData == data)
    }

    @Test func noteTextViewCornerDragCommitsAndEscapeCancellation() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let note = try #require(store.newNote())
        let textView = NoteTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        textView.store = store
        textView.record = note
        textView.isEditable = true
        textView.textContainer?.containerSize = NSSize(width: 400, height: 300)
        _ = try textView.insertImageData(samplePNG(), originalName: "inline.png")
        textView.commitDocument()
        textView.layout()
        func savedRatio() throws -> Double {
            let data = try #require(note.noteDocumentData)
            return try #require(NoteDocument.decode(data).images.first?.displayWidthRatio)
        }
        let initialRatio = try savedRatio()

        func attachmentPoint() throws -> NSPoint {
            let layout = try #require(textView.layoutManager)
            let container = try #require(textView.textContainer)
            layout.ensureLayout(for: container)
            let frame = layout.boundingRect(forGlyphRange: NSRange(location: 0, length: 1), in: container)
                .offsetBy(dx: textView.textContainerOrigin.x, dy: textView.textContainerOrigin.y)
            return NSPoint(x: frame.maxX, y: frame.minY)
        }
        let start = try attachmentPoint()
        let end = NSPoint(x: start.x + 40, y: start.y)
        _ = try #require(textView.attachmentHit(at: start))
        #expect(textView.beginImageResize(at: start))
        #expect(textView.isResizingImage)
        textView.updateImageResize(to: end)
        #expect(note.noteDocumentData != nil)
        textView.finishImageResize()
        #expect(!textView.isResizingImage)
        let resizedRatio = try savedRatio()
        #expect(resizedRatio > initialRatio)

        let beforeCancellation = note.noteDocumentData

        let secondStart = try attachmentPoint()
        #expect(textView.beginImageResize(at: secondStart))
        textView.updateImageResize(to: NSPoint(x: secondStart.x + 20, y: secondStart.y))
        textView.cancelImageResize()
        #expect(!textView.isResizingImage)
        #expect(note.noteDocumentData == beforeCancellation)
    }

    @Test func noteTextViewSingleSelectsAndDoubleOpensAttachmentViewer() throws {
        let application = NSApplication.shared
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let note = try #require(store.newNote())
        let pasteboard = NSPasteboard(name: .init("ZavebarTests-" + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let controller = AppController(store: store, settings: library.settings, pasteboard: pasteboard)
        controller.clipboard.stop()
        let existingWindows = Set(application.windows.map(ObjectIdentifier.init))
        defer {
            controller.stop()
            for window in application.windows where !existingWindows.contains(ObjectIdentifier(window)) { window.close() }
        }
        let textView = NoteTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        textView.store = store
        textView.record = note
        textView.appController = controller
        textView.isEditable = true
        textView.textContainer?.containerSize = NSSize(width: 400, height: 300)
        let metadata = try textView.insertImageData(samplePNG(), originalName: "inline.png")
        textView.commitDocument()
        textView.layout()
        let layout = try #require(textView.layoutManager)
        let container = try #require(textView.textContainer)
        layout.ensureLayout(for: container)
        let frame = layout.boundingRect(forGlyphRange: NSRange(location: 0, length: 1), in: container)
            .offsetBy(dx: textView.textContainerOrigin.x, dy: textView.textContainerOrigin.y)
        let center = NSPoint(x: frame.midX, y: frame.midY)

        #expect(textView.handleImageClick(at: center, clickCount: 1))
        #expect(textView.selectedAttachmentID == metadata.id)
        #expect(!application.windows.contains { $0.title == "inline.png" })
        textView.clearImageSelection()
        #expect(textView.selectedAttachmentID == nil)
        #expect(textView.handleImageClick(at: center, clickCount: 1))
        textView.reloadFromRecord()
        #expect(textView.selectedAttachmentID == nil)
        #expect(textView.handleImageClick(at: center, clickCount: 1))
        #expect(!textView.handleImageClick(at: NSPoint(x: 390, y: 290), clickCount: 1))
        #expect(textView.selectedAttachmentID == nil)

        #expect(textView.handleImageClick(at: center, clickCount: 1))
        #expect(textView.handleImageClick(at: center, clickCount: 2))
        let previewWindow = try #require(application.windows.first { $0.title == "inline.png" && !existingWindows.contains(ObjectIdentifier($0)) })
        #expect(previewWindow.title == "inline.png")
        #expect(previewWindow.level == .statusBar)
        #expect(controller.windowShouldClose(previewWindow))
        previewWindow.close()
    }

    @Test func noteImageSizingNormalizesRatioForEachAvailableWidth() throws {
        var image = NoteImageMetadata(id: UUID(), storedName: "image.png", originalName: "image.png",
                                      typeIdentifier: UTType.png.identifier, pixelWidth: 200, pixelHeight: 100,
                                      byteCount: 10, displayWidthRatio: .nan)
        #expect(image.displaySize(availableWidth: 400) == CGSize(width: 400, height: 200))
        image.displayWidthRatio = -1
        #expect(image.displaySize(availableWidth: 400) == CGSize(width: 40, height: 20))
        image.displayWidthRatio = 2
        #expect(image.displaySize(availableWidth: 400) == CGSize(width: 400, height: 200))
        image.displayWidthRatio = 0.25
        #expect(image.displaySize(availableWidth: 400) == CGSize(width: 100, height: 50))
        #expect(image.displaySize(availableWidth: 200) == CGSize(width: 50, height: 25))
        #expect(NoteImageMetadata.initialRatio(pixelWidth: 800, availableWidth: 400) == 1)
        #expect(NoteImageMetadata.initialRatio(pixelWidth: 100, availableWidth: 400) == 0.25)
        let document = NoteDocument(blocks: [.image(image)])
        let decoded = try NoteDocument.decode(document.encoded())
        #expect(decoded.images.first?.displayWidthRatio == 0.25)
    }
}
