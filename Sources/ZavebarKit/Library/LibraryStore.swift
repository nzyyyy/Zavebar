import AppKit
import CryptoKit
import Darwin
import ImageIO
import Observation
import SwiftData

enum ClipboardPayload {
    case text(String)
    case image(Data)
    case files([URL])

    var kind: RecordKind {
        switch self { case .text: .text; case .image: .image; case .files: .files }
    }
    var fingerprint: String {
        let data: Data
        switch self {
        case .text(let text): data = Data(text.utf8)
        case .image(let bytes): data = bytes
        case .files(let urls): data = (try? JSONEncoder().encode(urls.map { $0.standardizedFileURL.resolvingSymlinksInPath().path })) ?? Data()
        }
        return kind.rawValue + ":" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

@MainActor @Observable
final class LibraryStore {
    private(set) var records: [LibraryRecord] = [] {
        didSet {
            cachedTodoRecords = nil
            cachedTodoTree = nil
        }
    }
    @ObservationIgnored private var cachedTodoRecords: [LibraryRecord]?
    @ObservationIgnored private(set) var lastTodoMoveRevision: Int?
    @ObservationIgnored private var cachedTodoTree: TodoTree?
    private var notices: [LibraryNotice] = []
    var notice: LibraryNotice? { notices.last }
    @ObservationIgnored var currentSurface: () -> LibraryNotice.Surface = { .library }
    @ObservationIgnored private var pendingSaves: [UUID: LibraryNotice.Surface] = [:]

    func notice(for surface: LibraryNotice.Surface) -> LibraryNotice? {
        notices.last { $0.surface == surface && $0.level != .success } ?? toast(for: surface)
    }

    func toast(for surface: LibraryNotice.Surface) -> LibraryNotice? {
        notices.last { $0.surface == surface && $0.level == .success }
    }
    /// 任意记录内容变化都会递增，供原生列表观察者刷新。
    private(set) var revision = 0 {
        didSet {
            lastSearch = nil
            cachedTodoTree = nil
        }
    }
    @ObservationIgnored var beforeNotesDeleted: ((Set<UUID>) -> Bool)?
    @ObservationIgnored var onPermanentDeletion: ((Set<UUID>) -> Void)?
    @ObservationIgnored var onNotesDeleted: ((Set<UUID>) -> Void)?
    @ObservationIgnored lazy var imageOCR = ImageOCRIndex(store: self)
    let settings: AppSettings
    @ObservationIgnored let container: ModelContainer
    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored let directory: URL
    @ObservationIgnored private let writeImage: (Data, URL) throws -> Void
    @ObservationIgnored private let saveNoteChanges: (ModelContext) throws -> Void
    @ObservationIgnored private let noteSaveDelay: Duration
    @ObservationIgnored private let noticeSuccessDuration: Duration
    @ObservationIgnored private var noteSaveTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTimers: [LibraryNotice.Surface: Task<Void, Never>] = [:]

    init(directory: URL, settings: AppSettings, inMemory: Bool = false,
         noteSaveDelay: Duration = .milliseconds(350), noticeSuccessDuration: Duration = .seconds(2),
         writeImage: @escaping (Data, URL) throws -> Void = { data, url in try data.write(to: url, options: .atomic) },
         saveNoteChanges: @escaping (ModelContext) throws -> Void = { try $0.save() }) throws {
        self.settings = settings
        self.directory = directory
        self.saveNoteChanges = saveNoteChanges
        self.noteSaveDelay = noteSaveDelay
        self.noticeSuccessDuration = noticeSuccessDuration
        self.writeImage = writeImage
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Images"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let configuration = Self.configuration(in: directory)
        container = try ModelContainer(for: LibraryRecord.self, TodoGroup.self, configurations: inMemory
            ? ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none) : configuration)
        context = ModelContext(container)
        context.autosaveEnabled = false
        try reload()
        if try TodoTree.migrate(in: context, records: records) { try reload() }
        reviewingRetention = directory.appendingPathComponent(".review-retention").isLocalItem(.typeRegular)
        if reviewingRetention { return }
        cleanup()
        removeOrphanedImages()
        removeOrphanedNoteAttachments()
    }

    nonisolated static func configuration(in directory: URL) -> ModelConfiguration {
        ModelConfiguration(url: directory.appendingPathComponent("Library.store"), allowsSave: true, cloudKitDatabase: .none)
    }

    static func applicationDirectory() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Zavebar", isDirectory: true)
    }

    func notify(_ message: String, level: LibraryNotice.Level = .error, action: LibraryNotice.Action? = nil,
                surface: LibraryNotice.Surface? = nil, recordID: UUID? = nil, isDiskFailure: Bool = false) {
        let target = surface ?? currentSurface()
        let current = LibraryNotice(isDiskFailure: isDiskFailure, surface: target, recordID: recordID,
                                    level: level, message: message, action: action)
        if level == .success {
            // A brief confirmation must not retire a pending undo or recovery action.
            if action == nil, toast(for: target)?.action != nil { return }
            notices.removeAll { $0.surface == target && $0.level == .success }
        } else {
            notices.removeAll {
                guard $0.surface == target, $0.level != .success else { return false }
                return $0.action == nil || ($0.action == action && $0.recordID == recordID && $0.isDiskFailure == isDiskFailure)
            }
        }
        notices.append(current)
        if level == .success { setNoticeFocused(current, false) }
    }

    @ObservationIgnored private var focusedNotices: Set<UUID> = []

    var hasFocusedNotice: Bool {
        guard !focusedNotices.isEmpty else { return false }
        let surface = currentSurface()
        return notices.contains { $0.surface == surface && focusedNotices.contains($0.id) }
    }

    func setNoticeFocused(_ current: LibraryNotice, _ focused: Bool) {
        if focused { focusedNotices.insert(current.id) }
        else { focusedNotices.remove(current.id) }
        let target = current.surface
        guard current.level == .success, toast(for: target)?.id == current.id else { return }
        noticeTimers[target]?.cancel()
        guard !focused else { return }
        let delay: Duration = current.action == nil ? noticeSuccessDuration : .seconds(5)
        noticeTimers[target] = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            self?.clearNotice(current)
        }
    }

    func clearNotice(_ current: LibraryNotice) {
        if toast(for: current.surface)?.id == current.id {
            noticeTimers.removeValue(forKey: current.surface)?.cancel()
        }
        notices.removeAll { $0.id == current.id }
    }

    func clearDraftFailure(on surface: LibraryNotice.Surface, recordID: UUID) {
        guard !notices.isEmpty else { return }
        notices.removeAll {
            $0.surface == surface && $0.recordID == recordID && $0.action == .retrySave && !$0.isDiskFailure
        }
    }

    func clearNotice() {
        notices.removeAll()
        for timer in noticeTimers.values { timer.cancel() }
        noticeTimers.removeAll()
    }

    func report(_ error: Error, record: LibraryRecord? = nil) {
        let referenceError = error as? FileReferenceError
        let underlying = referenceError?.underlying ?? error
        let canRelocate = referenceError != nil || underlying is LibraryError || (underlying as? CocoaError)?.code == .fileReadNoPermission
        let reference = record?.references.first { $0.id == referenceError?.referenceID } ?? record?.references.first
        if let record, let reference, canRelocate {
            notify(underlying.localizedDescription, action: .relocate(recordID: record.id, referenceID: reference.id))
        } else {
            notify(underlying.localizedDescription)
        }
    }

    // The list, selection reconciliation and sidebar all ask for the same matches.
    @ObservationIgnored private var lastSearch: (revision: Int, query: String, matches: [LibraryRecord])?

    func searchCandidates(_ query: String) -> [LibraryRecord] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return records }
        if let lastSearch, lastSearch.revision == revision, lastSearch.query == needle { return lastSearch.matches }
        let matches = records.filter { $0.containsText(needle) }
        lastSearch = (revision, needle, matches)
        return matches
    }

    func visibleRecords(query: String, filter: LibrarySection, options: LibraryOptions = .init()) -> [LibraryRecord] {
        if filter == .todos {
            return todoTree.visible(scope: nil, query: query.trimmingCharacters(in: .whitespacesAndNewlines),
                                    collapsed: [], options: options)
        }
        // Read SwiftData properties once per result, not once per sort comparison.
        let matches = searchCandidates(query).filter { $0.matches("", filter: filter, options: options) }
        var keyed: [(record: LibraryRecord, pinned: Bool, date: Date, id: String)] = matches.map { record in
            let date = filter == .trash ? record.deletedAt ?? record.touchedAt : record.touchedAt
            let pin = filter == .trash ? nil : record.pinnedAt
            return (record, pin != nil, pin ?? date, record.id.uuidString)
        }
        keyed.sort { lhs, rhs in
            if lhs.pinned != rhs.pinned { return lhs.pinned }
            return lhs.date == rhs.date ? lhs.id < rhs.id : lhs.date > rhs.date
        }
        return keyed.map { $0.record }
    }

    @discardableResult
    func flush() -> Bool {
        noteSaveTask?.cancel()
        noteSaveTask = nil
        return saveImmediately()
    }

    @discardableResult
    private func saveImmediately() -> Bool {
        guard context.hasChanges || !pendingSaves.isEmpty else { return true }
        do {
            if context.hasChanges { try saveNoteChanges(context) }
            let savedIDs = pendingSaves
            notices.removeAll { notice in
                guard let id = notice.recordID else { return false }
                return notice.action == .retrySave && savedIDs[id] == notice.surface && notice.isDiskFailure
            }
            pendingSaves.removeAll()
            return true
        } catch {
            let message = uiText("保存失败：\(error.localizedDescription)", "Save failed: \(error.localizedDescription)")
            if pendingSaves.isEmpty { notify(message, action: .retrySave) }
            for (id, surface) in pendingSaves {
                notify(message, action: .retrySave, surface: surface, recordID: id, isDiskFailure: true)
            }
            return false
        }
    }

    private func reload() throws {
        records = try context.fetch(FetchDescriptor<LibraryRecord>(sortBy: [SortDescriptor(\.touchedAt, order: .reverse)]))
    }

    @discardableResult
    private func change(_ action: () throws -> Void, reloadRecords: Bool = true) -> Bool {
        guard flush() else { return false }
        do {
            try action()
            try context.save()
            if reloadRecords {
                do { try reload() }
                catch { notify(uiText("已保存，但列表刷新失败：\(error.localizedDescription)", "Saved, but couldn’t refresh the list: \(error.localizedDescription)"), level: .warning, action: .retrySave) }
            }
            revision &+= 1
            return true
        } catch {
            context.rollback()
            try? reload()
            notify(error.localizedDescription)
            return false
        }
    }

    @discardableResult
    func capture(_ payload: ClipboardPayload, now: Date = .now, favorite: Bool = false) throws -> LibraryRecord {
        try save(payload, now: now, isClipboard: true, favorite: favorite)
    }

    @discardableResult
    func collect(_ payload: ClipboardPayload, favorite: Bool) throws -> LibraryRecord {
        try save(payload, now: .now, isClipboard: false, favorite: favorite)
    }

    private func save(_ payload: ClipboardPayload, now: Date, isClipboard: Bool, favorite: Bool) throws -> LibraryRecord {
        guard flush() else { throw CocoaError(.fileWriteUnknown) }
        switch payload {
        case .text(let text):
            guard text.utf8.count <= HistoryLimits.maximumItemBytes else { throw LibraryError.tooLarge }
            guard !text.isEmpty else { throw LibraryError.emptyClipboard }
        case .image(let data):
            guard data.count <= HistoryLimits.maximumItemBytes else { throw LibraryError.tooLarge }
            try Self.validateImage(data)
        case .files(let urls):
            guard !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { throw LibraryError.invalidFile }
        }
        let fingerprint = payload.fingerprint
        if let existing = records.first(where: { $0.isClipboard == isClipboard && $0.deletedAt == nil && $0.fingerprint == fingerprint }) {
            let previousTouchedAt = existing.touchedAt
            let previousCopiedAt = existing.lastCopiedAt
            let previousFavorite = existing.isFavorite
            existing.touchedAt = now
            if isClipboard { existing.lastCopiedAt = now }
            existing.isFavorite = previousFavorite || favorite
            do { try context.save() }
            catch {
                existing.touchedAt = previousTouchedAt
                existing.lastCopiedAt = previousCopiedAt
                existing.isFavorite = previousFavorite
                throw error
            }
            revision &+= 1
            cleanup(now: now)
            return existing
        }

        var attachment: URL?
        do {
            let record: LibraryRecord
            switch payload {
            case .text(let text):
                record = try LibraryRecord(kind: .text, isClipboard: isClipboard, body: text, fingerprint: fingerprint, byteCount: text.utf8.count, now: now)
            case .image(let data):
                let name = UUID().uuidString + ".image"
                let url = try imageURL(name: name)
                attachment = url
                try writeImage(data, url)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                record = try LibraryRecord(kind: .image, isClipboard: isClipboard, imageName: name, fingerprint: fingerprint, byteCount: data.count, now: now)
            case .files(let urls):
                let references = try urls.map { try FileReference(url: $0) }
                record = try LibraryRecord(kind: .files, isClipboard: isClipboard, references: references, fingerprint: fingerprint,
                                           byteCount: try JSONEncoder().encode(references).count, now: now)
            }
            guard !isClipboard || favorite || record.byteCount <= settings.limits.bytes else { throw LibraryError.exceedsHistory }
            record.isFavorite = favorite
            context.insert(record)
            try context.save()
            revision &+= 1
            attachment = nil
            do { try reload() }
            catch {
                records.insert(record, at: 0)
                notify(uiText("已保存，但列表刷新失败：\(error.localizedDescription)", "Saved, but couldn’t refresh the list: \(error.localizedDescription)"), level: .warning, action: .retrySave)
            }
            cleanup(now: now)
            if case .image = payload, settings.automaticImageOCR, records.contains(where: { $0 === record }) {
                imageOCR.enqueue(record.id, source: .automatic)
            }
            return record
        } catch {
            context.rollback()
            if let attachment { try? FileManager.default.removeItem(at: attachment) }
            try? reload()
            throw error
        }
    }

    nonisolated static func validateImage(_ data: Data) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 16_384, height <= 16_384,
              width <= 40_000_000 / height else { throw LibraryError.invalidImage }
    }

    @discardableResult
    func newNote() -> LibraryRecord? {
        do {
            let record = try LibraryRecord(kind: .note, isClipboard: false)
            return change { context.insert(record) } ? record : nil
        } catch { notify(error.localizedDescription); return nil }
    }

    @discardableResult
    func makeNote(from source: LibraryRecord) -> LibraryRecord? {
        guard source.kind == .text, source.deletedAt == nil else { return nil }
        do {
            let record = try LibraryRecord(kind: .note, isClipboard: false, title: source.title, body: source.body)
            return change { context.insert(record) } ? record : nil
        } catch { notify(error.localizedDescription); return nil }
    }

    // A note owns its attachment directory. A conflict copy must survive deletion of the original.
    func saveQuickConflict(_ source: LibraryRecord, title: String, document: NoteDocument,
                           origin: OperationOrigin = .quickPanel, surface: LibraryNotice.Surface? = nil) throws {
        guard source.kind == .note, source.deletedAt == nil else { throw LibraryError.invalidRequest }
        let draft = try LibraryRecord(kind: .note, isClipboard: false, title: uiText("冲突副本 · ", "Conflict copy · ") + title,
                                      body: document.plainText)
        draft.noteDocumentData = try document.encoded()
        draft.byteCount = draft.body.utf8.count + document.attachmentBytes
        var saved = false
        defer { if !saved { removeNoteAttachmentDirectories(for: [draft.id]) } }
        if !document.images.isEmpty || !document.files.isEmpty {
            try FileManager.default.createDirectory(at: noteAttachmentDirectory(for: draft.id),
                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            for file in Set(document.files.compactMap(\.storedName)) {
                guard NoteFile.validName(file) else { throw LibraryError.invalidFile }
                try FileManager.default.copyItem(at: noteAttachmentDirectory(for: source.id).appendingPathComponent(file),
                                                to: noteAttachmentDirectory(for: draft.id).appendingPathComponent(file))
            }
            for image in document.images {
                let target = try noteAttachmentURL(for: draft, image: image)
                if !FileManager.default.fileExists(atPath: target.path) {
                    try FileManager.default.copyItem(at: noteAttachmentURL(for: source, image: image), to: target)
                }
            }
        }
        guard change({ context.insert(draft) }) else { throw LibraryError.invalidRequest }
        saved = true
        notify(uiText("便签已在其他窗口修改，\(origin == .quickPanel ? "快捷面板" : "当前窗口")草稿已另存为冲突副本。", "This note changed in another window. The draft from \(origin == .quickPanel ? "Quick Panel" : "this window") was saved as a separate copy."), level: .warning, action: .viewConflict(draft.id), surface: surface, recordID: source.id)
    }

    func updateNote(_ record: LibraryRecord, title: String? = nil, body: String? = nil, surface: LibraryNotice.Surface? = nil) {
        guard record.kind == .note, record.deletedAt == nil else { return }
        if let title { record.title = title }
        if let body {
            record.body = body
            record.noteDocumentData = nil
            record.byteCount = body.utf8.count
        }
        record.touchedAt = .now
        revision &+= 1
        scheduleNoteSave(record.id, surface: surface)
    }

    @discardableResult
    func updateNote(_ record: LibraryRecord, document: NoteDocument, surface: LibraryNotice.Surface? = nil) -> Bool {
        guard record.kind == .note, record.deletedAt == nil else { return false }
        do {
            let data = try document.encoded()
            record.noteDocumentData = data
            record.body = document.plainText
            record.byteCount = record.body.utf8.count + document.attachmentBytes
            record.touchedAt = .now
            revision &+= 1
            scheduleNoteSave(record.id, surface: surface)
            return true
        } catch {
            notify(error.localizedDescription, action: .retrySave, surface: surface, recordID: record.id)
            return false
        }
    }

    private func scheduleNoteSave(_ id: UUID, surface: LibraryNotice.Surface?) {
        noteSaveTask?.cancel()
        pendingSaves[id] = surface ?? currentSurface()
        let saveDelay = noteSaveDelay
        noteSaveTask = Task { [weak self] in
            do { try await Task.sleep(for: saveDelay) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            noteSaveTask = nil
            _ = saveImmediately()
        }
    }

    func addNoteFile(to record: LibraryRecord, url: URL, reference: Bool) throws -> NoteFile {
        guard record.kind == .note, record.deletedAt == nil, url.isFileURL else { throw LibraryError.invalidFile }
        if reference || url.isLocalItem(.typeDirectory) { return .reference(try FileReference(url: url)) }
        guard url.isLocalItem(.typeRegular) else { throw LibraryError.invalidFile }
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= HistoryLimits.maximumItemBytes else { throw LibraryError.tooLarge }
        let suffix = url.pathExtension
        let name = UUID().uuidString + ".zf." + (NoteFile.validExtension(suffix) ? suffix : "bin")
        let directory = noteAttachmentDirectory(for: record.id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let target = directory.appendingPathComponent(name)
        // Copy the file itself so macOS retains its quarantine attributes.
        try FileManager.default.copyItem(at: url, to: target)
        do {
            guard target.isLocalItem(.typeRegular), try target.resourceValues(forKeys: [.fileSizeKey]).fileSize == size else {
                throw LibraryError.invalidFile
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
            return .copy(name: url.lastPathComponent, storedName: name, bytes: size)
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }

    func noteFileURL(for record: LibraryRecord, file: NoteFile) throws -> URL {
        guard record.kind == .note, file.isValid else { throw LibraryError.invalidFile }
        switch file {
        case .reference(let reference): return try reference.resolved().url
        case .copy(_, let name, _):
            let url = noteAttachmentDirectory(for: record.id).appendingPathComponent(name)
            guard url.isLocalItem(.typeRegular) else { throw LibraryError.missingFile }
            return url
        }
    }

    func addNoteAttachment(to record: LibraryRecord, data: Data, originalName: String) throws -> NoteImageMetadata {
        guard record.kind == .note, record.deletedAt == nil else { throw LibraryError.invalidFile }
        guard data.count <= HistoryLimits.maximumItemBytes else { throw LibraryError.tooLarge }
        try Self.validateImage(data)
        let imageMetadata = try ImageContent.metadata(for: data)
        let id = UUID()
        let storedName = id.uuidString + "." + imageMetadata.fileExtension
        let directory = noteAttachmentDirectory(for: record.id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = directory.appendingPathComponent(storedName)
        do {
            try writeImage(data, url)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return NoteImageMetadata(id: id, storedName: storedName, originalName: originalName,
                                     typeIdentifier: imageMetadata.typeIdentifier, pixelWidth: imageMetadata.pixelWidth,
                                     pixelHeight: imageMetadata.pixelHeight, byteCount: data.count, displayWidthRatio: 1)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    func noteAttachmentURL(for record: LibraryRecord, image: NoteImageMetadata) throws -> URL {
        guard record.kind == .note else { throw LibraryError.invalidFile }
        let prefix = image.id.uuidString + "."
        let fileExtension = String(image.storedName.dropFirst(prefix.count))
        guard image.storedName.hasPrefix(prefix), !fileExtension.isEmpty,
              fileExtension.allSatisfy({ $0.isLetter || $0.isNumber }) else { throw LibraryError.missingImage }
        return noteAttachmentDirectory(for: record.id).appendingPathComponent(image.storedName)
    }

    func noteAttachmentData(for record: LibraryRecord, image: NoteImageMetadata) throws -> Data {
        try Data(contentsOf: noteAttachmentURL(for: record, image: image))
    }

    @discardableResult
    func recordCopied(_ record: LibraryRecord, now: Date = .now) -> Bool {
        guard record.isClipboard, record.deletedAt == nil else { return true }
        let previous = record.lastCopiedAt
        record.lastCopiedAt = now
        do {
            try context.save()
            try reload()
            revision &+= 1
            return true
        } catch {
            record.lastCopiedAt = previous
            try? reload()
            notify(uiText("已复制，但复制时间保存失败：\(error.localizedDescription)", "Copied, but couldn’t save the copy time: \(error.localizedDescription)"), level: .warning, action: .retrySave)
            return false
        }
    }

    @discardableResult
    func addFiles(_ urls: [URL], favorite: Bool = false, surface: LibraryNotice.Surface? = nil) -> LibraryRecord? {
        var last: LibraryRecord?
        var savedCount = 0
        var failures = [String]()
        for url in urls {
            do {
                guard url.isFileURL else { throw LibraryError.invalidFile }
                if let existing = records.first(where: {
                    !$0.isClipboard && $0.kind == .files && $0.deletedAt == nil && $0.references.first?.path == url.standardizedFileURL.resolvingSymlinksInPath().path
                }) {
                    if change({
                        existing.touchedAt = .now
                        if favorite { existing.isFavorite = true }
                    }) { last = existing; savedCount += 1 }
                    continue
                }
                let reference = try FileReference(url: url.standardizedFileURL)
                let record = try LibraryRecord(kind: .files, isClipboard: false, references: [reference])
                record.isFavorite = favorite
                if change({ context.insert(record) }) { last = record; savedCount += 1 }
                else { failures.append(url.lastPathComponent) }
            } catch { failures.append("\(url.lastPathComponent)\(uiText("：", ": "))\(error.localizedDescription)") }
        }
        if !failures.isEmpty {
            let prefix = savedCount > 0 ? uiText("已添加 \(savedCount) 个文件，但有部分失败：", "Some files failed. Added: \(savedCount). ") : uiText("文件未添加：", "File not added: ")
            notify(prefix + failures.joined(separator: uiText("；", "; ")), level: .warning, surface: surface)
        } else if savedCount > 0 {
            notify(savedCount == 1 ? uiText("已收纳 1 个文件", "1 file added to Shelf") : uiText("已收纳 \(savedCount) 个文件", "\(savedCount) files added to Shelf"), level: .success, surface: surface)
        }
        return last
    }

    func setFavorite(_ record: LibraryRecord, _ value: Bool) {
        setFavorite([record.id], value)
    }

    enum Flag { case favorite, pinned }

    func removalsAfterClearing(_ flag: Flag, ids: Set<UUID>) -> Set<UUID> {
        let losingProtection = Set(records.filter {
            $0.deletedAt == nil && ids.contains($0.id) && $0.isClipboard &&
                (flag == .favorite ? $0.isFavorite && $0.pinnedAt == nil : !$0.isFavorite && $0.pinnedAt != nil)
        }.map(\.id))
        guard !losingProtection.isEmpty else { return [] }
        return RetentionPolicy.removals(in: records.filter { $0.deletedAt == nil }, limits: settings.limits,
                                        now: .now, losingProtection: losingProtection)
    }

    func setFavorite(_ ids: Set<UUID>, _ value: Bool, confirmedRemovals: Set<UUID> = []) {
        setFlag(.favorite, ids: ids, value: value, confirmedRemovals: confirmedRemovals)
    }

    func setFlag(_ flag: Flag, ids: Set<UUID>, value: Bool, confirmedRemovals: Set<UUID> = []) {
        let targets = records.filter {
            $0.deletedAt == nil && ids.contains($0.id) && (flag == .favorite ? $0.isFavorite : $0.pinnedAt != nil) != value
        }
        guard !targets.isEmpty else { return }
        let removals = value ? [] : removalsAfterClearing(flag, ids: ids)
        guard removals == confirmedRemovals, removals.isEmpty || targets.count == ids.count else {
            notify(uiText("删除范围已变化，请重新操作。", "Deletion scope changed. Try again."), level: .warning)
            return
        }
        let victims = records.filter { removals.contains($0.id) }
        let names = victims.compactMap(\.imageName)
        let now = Date.now
        guard change({
            for record in targets {
                switch flag {
                case .favorite: record.isFavorite = value
                case .pinned: record.pinnedAt = value ? now : nil
                }
            }
            for record in victims { context.delete(record) }
        }) else { return }
        finishDeletion(removals, images: names)
    }

    @discardableResult
    func delete(_ record: LibraryRecord, now: Date = .now) -> Bool {
        delete([record.id], now: now)
    }

    @discardableResult
    func delete(_ ids: Set<UUID>, now: Date = .now) -> Bool {
        let ids = todoTree.includingDescendants(ids)
        guard beforeNotesDeleted?(ids) != false else { return false }
        let targets = records.filter { $0.deletedAt == nil && ids.contains($0.id) }
        guard !targets.isEmpty else { return false }
        let protected = targets.filter(\.isProtected)
        let ordinary = targets.filter { !$0.isProtected }
        let ordinaryIDs = Set(ordinary.map(\.id))
        let imageNames = ordinary.compactMap(\.imageName)
        guard change({
            for record in protected { record.deletedAt = now }
            for record in ordinary { context.delete(record) }
        }) else { return false }
        let notes = Set(protected.filter { $0.kind == .note }.map(\.id))
        if !notes.isEmpty { onNotesDeleted?(notes) }
        imageOCR.invalidate(ids.subtracting(ordinaryIDs))
        finishDeletion(ordinaryIDs, images: imageNames)
        return true
    }

    @discardableResult
    func restore(_ record: LibraryRecord) -> Bool {
        restore([record.id])
    }

    private func duplicateKey(_ record: LibraryRecord) -> String? {
        if record.kind == .note { return nil }
        if record.kind == .files {
            let references = record.references
            guard !references.isEmpty else { return nil }
            guard let paths = try? references.map({ try $0.resolved().url.path }) else { return nil }
            return (record.isClipboard ? "clipboard:" : "manual:") + paths.joined(separator: "\0")
        }
        return record.fingerprint.map { (record.isClipboard ? "clipboard:" : "manual:") + $0 }
    }

    private func hasValidImage(_ record: LibraryRecord) -> Bool {
        guard let url = imageURL(for: record), url.isLocalItem(.typeRegular) else { return false }
        return (try? ImageContent.metadata(at: url)) != nil
    }

    private func mergeRestored(_ record: LibraryRecord, into existing: LibraryRecord, now: Date) -> String? {
        if let pin = record.pinnedAt { existing.pinnedAt = max(existing.pinnedAt ?? pin, pin) }
        existing.isFavorite = existing.isFavorite || record.isFavorite
        if let copied = record.lastCopiedAt {
            existing.lastCopiedAt = max(existing.lastCopiedAt ?? existing.touchedAt, copied)
        }
        existing.touchedAt = now
        guard record.kind == .image else { return nil }
        if !hasValidImage(existing), hasValidImage(record) {
            swap(&existing.imageName, &record.imageName)
            existing.byteCount = record.byteCount
        }
        if existing.ocrText == nil, record.ocrText != nil {
            existing.ocrText = record.ocrText
            existing.ocrLayout = record.ocrLayout
            existing.ocrStateRaw = record.ocrStateRaw
            existing.ocrVersion = record.ocrVersion
        }
        return record.imageName == existing.imageName ? nil : record.imageName
    }

    @discardableResult
    func restore(_ ids: Set<UUID>) -> Bool {
        let all = TodoTree(records)
        var restoring = ids
        for item in trashedRecords(withIDs: ids) where item.kind == .todo {
            restoring.formUnion(all.descendants(item.id).filter { $0.deletedAt == item.deletedAt }.map(\.id))
        }
        let trashed = trashedRecords(withIDs: restoring)
        guard !trashed.isEmpty else { return false }
        let now = Date.now
        let kinds = Set(trashed.map(\.kind))
        var active = [String: LibraryRecord]()
        for record in records where record.deletedAt == nil && kinds.contains(record.kind) {
            if let key = duplicateKey(record), active[key] == nil { active[key] = record }
        }
        var merged = Set<UUID>()
        var obsoleteImages = [String]()
        guard change({
            for record in trashed {
                if record.isClipboard, record.lastCopiedAt == nil { record.lastCopiedAt = record.touchedAt }
                if let key = duplicateKey(record) {
                    if let existing = active[key] {
                        if let name = mergeRestored(record, into: existing, now: now) { obsoleteImages.append(name) }
                        merged.insert(record.id)
                        context.delete(record)
                        continue
                    }
                    active[key] = record
                }
                if let parent = record.todoParentID, !restoring.contains(parent), all.byID[parent]?.deletedAt != nil {
                    record.todoParentID = nil
                }
                record.deletedAt = nil
                record.touchedAt = now
            }
        }) else { return false }
        finishDeletion(merged, images: obsoleteImages)
        return true
    }

    @discardableResult
    func permanentlyDeleteTrashed(_ ids: Set<UUID>) -> Bool {
        let trashed = trashedRecords(withIDs: ids)
        return !trashed.isEmpty && permanentlyDelete(trashed)
    }

    private func trashedRecords(withIDs ids: Set<UUID>) -> [LibraryRecord] {
        records.filter { $0.deletedAt != nil && ids.contains($0.id) }
    }

    @discardableResult
    func permanentlyDelete(_ records: [LibraryRecord]) -> Bool {
        let ids = Set(records.map(\.id))
        let names = records.compactMap(\.imageName)
        let noteIDs = records.filter { $0.kind == .note }.map(\.id)
        guard change({
            for child in self.records where child.todoParentID.map(ids.contains) == true { child.todoParentID = nil }
            for record in records { context.delete(record) }
        }) else { return false }
        finishDeletion(ids, images: names)
        removeNoteAttachmentDirectories(for: noteIDs)
        return true
    }

    private func finishDeletion(_ ids: Set<UUID>, images: [String]) {
        guard !ids.isEmpty else { return }
        imageOCR.invalidate(ids)
        onPermanentDeletion?(ids)
        removeImageAttachments(named: images)
    }

    private func removeImageAttachments(named names: [String]) {
        for name in names {
            do {
                let url = try imageURL(name: name)
                if url.deletingLastPathComponent().isLocalItem(.typeDirectory), url.isLocalItem(.typeRegular) {
                    try FileManager.default.removeItem(at: url)
                }
            } catch { notify(uiText("图片清理未完成，将在下次启动重试。", "Image cleanup incomplete. Will retry on next launch."), level: .warning) }
        }
    }

    private func noteAttachmentDirectory(for noteID: UUID) -> URL {
        directory.appendingPathComponent("NoteAttachments", isDirectory: true)
            .appendingPathComponent(noteID.uuidString, isDirectory: true)
    }

    private func pruneNoteDirectory(_ folder: URL, keeping names: Set<String>) throws {
        guard folder.deletingLastPathComponent().isLocalItem(.typeDirectory), folder.isLocalItem(.typeDirectory) else { return }
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        where !names.contains(file.lastPathComponent) && (file.isGeneratedImage || (NoteFile.validName(file.lastPathComponent) && file.isLocalItem(.typeRegular))) {
            try FileManager.default.removeItem(at: file)
        }
        _ = rmdir(folder.path) // Only remove an empty directory. Unknown files belong to the user.
    }

    private func removeNoteAttachmentDirectories(for noteIDs: [UUID]) {
        for id in noteIDs {
            do { try pruneNoteDirectory(noteAttachmentDirectory(for: id), keeping: []) }
            catch { notify(uiText("便签附件清理未完成，将在下次启动重试。", "Note attachment cleanup incomplete. Will retry on next launch."), level: .warning) }
        }
    }

    private func removeOrphanedNoteAttachments() {
        let root = directory.appendingPathComponent("NoteAttachments", isDirectory: true)
        guard root.isLocalItem(.typeDirectory) else { return }
        let notes = Dictionary(uniqueKeysWithValues: records.filter { $0.kind == .note }.map { ($0.id, $0) })
        do {
            for folder in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
                guard let id = UUID(uuidString: folder.lastPathComponent) else { continue }
                var names = Set<String>()
                if let data = notes[id]?.noteDocumentData {
                    guard let document = try? NoteDocument.decode(data) else { continue }
                    names = Set(document.images.map(\.storedName) + document.files.compactMap(\.storedName))
                }
                try pruneNoteDirectory(folder, keeping: names)
            }
        } catch { notify(uiText("便签附件清理未完成：\(error.localizedDescription)", "Note attachment cleanup incomplete: \(error.localizedDescription)"), level: .warning) }
    }

    private(set) var reviewingRetention = false

    func confirmRetention() throws {
        guard reviewingRetention else { return }
        try FileManager.default.removeItem(at: directory.appendingPathComponent(".review-retention"))
        reviewingRetention = false
        removeOrphanedImages()
        removeOrphanedNoteAttachments()
    }

    func cleanup(now: Date = .now) {
        guard !reviewingRetention else { return }
        let ids = RetentionPolicy.removals(in: records, limits: settings.limits, now: now)
        if !ids.isEmpty { permanentlyDelete(records.filter { ids.contains($0.id) }) }
    }

    var canSaveOCR: Bool { !context.hasChanges }

    func saveOCR(_ record: LibraryRecord, result: CaptureOCRResult?, layout: Data?, missing: Bool = false) {
        guard canSaveOCR else { return }
        if result == nil, record.ocrText != nil {
            notify(missing ? uiText("找不到原图，已保留原有文字", "Original image missing. Existing text kept.") : uiText("重新识别失败，已保留原有文字", "Recognition failed. Existing text kept."))
            return
        }
        let empty = result?.text.isEmpty == true
        record.ocrStateRaw = result == nil ? (missing ? "missing" : "failed") : (empty ? "empty" : "ready")
        record.ocrText = empty ? nil : result?.text
        record.ocrLayout = empty ? nil : layout
        record.ocrVersion = ImageOCRIndex.version
        do {
            try context.save()
            revision &+= 1
        } catch {
            // No pending note edits were present at entry.
            context.rollback()
            notify(uiText("图片文字保存失败，请重试", "Couldn’t save recognized text. Try again."))
        }
    }

    func clearOCR() {
        settings.automaticImageOCR = false
        imageOCR.cancelAll()
        guard flush() else { return }
        let indexed = records.filter { $0.kind == .image && $0.ocrStateRaw != nil }
        for start in stride(from: 0, to: indexed.count, by: 100) {
            for record in indexed[start..<min(start + 100, indexed.count)] {
                record.ocrText = nil
                record.ocrLayout = nil
                record.ocrVersion = nil
                record.ocrStateRaw = nil
            }
            do { try context.save() }
            catch {
                context.rollback()
                revision &+= 1
                notify(uiText("识别结果未完全清除，请重试", "Some results couldn’t be cleared. Try again."), surface: .settings)
                return
            }
        }
        revision &+= 1
        notify(uiText("已清除图片文字识别结果", "Recognized text cleared"), level: .success, surface: .settings)
    }

    func imageURL(for record: LibraryRecord) -> URL? {
        guard let name = record.imageName else { return nil }
        return try? imageURL(name: name)
    }

    private func imageURL(name: String) throws -> URL {
        guard name.hasSuffix(".image"), UUID(uuidString: String(name.dropLast(6))) != nil else { throw LibraryError.missingImage }
        return directory.appendingPathComponent("Images", isDirectory: true).appendingPathComponent(name)
    }

    func imageData(for record: LibraryRecord) throws -> Data {
        guard let url = imageURL(for: record) else { throw LibraryError.missingImage }
        return try Data(contentsOf: url)
    }

    private func removeOrphanedImages() {
        let activeNames = Set(records.compactMap(\.imageName))
        do {
            let root = directory.appendingPathComponent("Images")
            guard root.isLocalItem(.typeDirectory) else { return }
            for url in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
                if !activeNames.contains(url.lastPathComponent), (try? imageURL(name: url.lastPathComponent)) != nil,
                   url.isLocalItem(.typeRegular) {
                    try FileManager.default.removeItem(at: url)
                }
            }
        } catch { notify(uiText("图片清理未完成：\(error.localizedDescription)", "Image cleanup incomplete: \(error.localizedDescription)"), level: .warning) }
    }

    func resolvedFiles(for record: LibraryRecord) throws -> [URL] {
        let references = record.references
        guard !references.isEmpty else { throw LibraryError.invalidFile }
        var refreshed = references
        let urls = try references.enumerated().map { index, reference in
            do {
                let result = try reference.resolved()
                if let update = result.refreshed { refreshed[index] = update }
                return result.url
            } catch { throw FileReferenceError(referenceID: reference.id, underlying: error) }
        }
        if refreshed != references {
            let data = try JSONEncoder().encode(refreshed)
            guard change({ record.referencesData = data }) else { throw CocoaError(.fileWriteUnknown) }
        }
        return urls
    }

    func fileIsAvailable(_ reference: FileReference) -> Bool { (try? reference.resolved()) != nil }

    func readableFiles(for record: LibraryRecord) throws -> [URL] {
        let urls = try resolvedFiles(for: record)
        for (index, url) in urls.enumerated() {
            do { try FileReference.checkReadable(url) }
            catch { throw FileReferenceError(referenceID: record.references[index].id, underlying: error) }
        }
        return urls
    }

    func relocate(_ record: LibraryRecord, referenceID: UUID, to url: URL) {
        do {
            var references = record.references
            guard let index = references.firstIndex(where: { $0.id == referenceID }) else { throw LibraryError.invalidFile }
            var newReference = try FileReference(url: url)
            newReference.id = referenceID
            references[index] = newReference
            let data = try JSONEncoder().encode(references)
            guard change({ record.referencesData = data; record.fingerprint = nil }) else { return }
            notices.removeAll { $0.action == .relocate(recordID: record.id, referenceID: referenceID) }
        } catch { notify(error.localizedDescription) }
    }
}

struct TodoStep: Codable, Equatable, Identifiable {
    var id = UUID()
    var title: String
    var done = false
}

@Model
final class TodoGroup {
    @Attribute(.unique) var id: UUID
    var name: String
    var position: Int

    init(id: UUID = UUID(), name: String, position: Int) {
        self.id = id
        self.name = name
        self.position = position
    }
}

extension LibraryStore {
    // Membership changes only when the library array changes. Keep trashed tasks
    // here too so moves can validate the depth of children restored later.
    private var todoRecords: [LibraryRecord] {
        if let cachedTodoRecords { return cachedTodoRecords }
        let tasks = records.filter { $0.kind == .todo }
        cachedTodoRecords = tasks
        return tasks
    }

    var orderedTodos: [LibraryRecord] { todoTree.items }

    var todoTree: TodoTree {
        _ = revision // Keep SwiftUI observing updates even on cache hits.
        if let cachedTodoTree { return cachedTodoTree }
        let tree = TodoTree(activeTodos: todoRecords)
        cachedTodoTree = tree
        return tree
    }

    func newTodo(_ input: String, body: String = "", parent: UUID? = nil, before: UUID? = nil) -> LibraryRecord? {
        let title = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let tree = todoTree
        guard !title.isEmpty, tree.depth(parent) < TodoTree.limit else { return nil }
        do {
            let record = try LibraryRecord(kind: .todo, isClipboard: false, title: title, body: body)
            record.byteCount = title.utf8.count + body.utf8.count
            return change {
                context.insert(record)
                try tree.place(record, under: parent, before: before)
            } ? record : nil
        } catch { report(error); return nil }
    }

    func editTodo(_ record: LibraryRecord, title: String? = nil, body: String? = nil) {
        guard record.kind == .todo, record.deletedAt == nil else { return }
        if let title {
            guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            record.title = title
        }
        if let body { record.body = body }
        record.byteCount = record.title.utf8.count + record.body.utf8.count
        record.touchedAt = .now
        revision &+= 1
        scheduleNoteSave(record.id, surface: nil)
    }

    func promoteTodo(_ id: UUID, afterTreeContaining anchor: UUID? = nil) -> Bool {
        let tree = todoTree
        let before = anchor.flatMap { tree.byID[$0] }.flatMap { tree.next(tree.root(of: $0)) }
        return moveTodo(id, to: nil, before: before)
    }

    @discardableResult
    func moveTodo(_ id: UUID, to parent: UUID?, before: UUID? = nil) -> Bool {
        let tree = todoTree
        guard let item = tree.byID[id], id != before else { return false }
        if item.todoParentID == parent {
            if tree.next(item) == before { return true }
        } else if let parent {
            guard tree.byID[parent] != nil, TodoTree(todoRecords).canMove(id, to: parent) else { return false }
        }
        // Ordering and parent changes do not affect membership or touchedAt order.
        guard change({ try tree.place(item, under: parent, before: before) }, reloadRecords: false) else { return false }
        lastTodoMoveRevision = revision
        return true
    }

    @discardableResult
    func setTodoDone(_ record: LibraryRecord, _ done: Bool) -> Bool {
        let tree = todoTree
        guard tree.byID[record.id] != nil else { return false }
        let date = Date.now
        let targets = ([record] + (done ? tree.descendants(record.id) : tree.ancestors(record.id)))
            .filter { ($0.completedAt == nil) == done }
        guard !targets.isEmpty, change({
            for target in targets {
                target.completedAt = done ? date : nil
                target.touchedAt = date
            }
        }) else { return false }
        if done {
            notify(uiText("已完成待办", "Task completed"), level: .success,
                   action: .undoTodo(Set(targets.map(\.id)), date))
        }
        return true
    }

    func undoTodo(_ ids: Set<UUID>, date: Date) -> Bool {
        let tree = todoTree
        return change {
            for id in ids where tree.byID[id]?.completedAt == date {
                tree.byID[id]?.completedAt = nil
                for parent in tree.ancestors(id) { parent.completedAt = nil }
            }
        }
    }
}
