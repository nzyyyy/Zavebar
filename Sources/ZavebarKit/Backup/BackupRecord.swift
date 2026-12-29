import Foundation

// Version 1 wire format, independent of SwiftData storage and migration.
struct BackupRecord: Codable, Sendable {
    var id: UUID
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
    var todoParentID: UUID?
    var todoGroupID: UUID? // Legacy groups, read only during migration.
    var todoOrder: Int?
    var completedAt: Date?
    var stepsData: Data?

    init(_ record: LibraryRecord) {
        id = record.id
        kindRaw = record.kindRaw
        isClipboard = record.isClipboard
        title = record.title
        body = record.body
        noteDocumentData = record.noteDocumentData
        referencesData = record.referencesData
        imageName = record.imageName
        ocrText = record.ocrText
        ocrLayout = record.ocrLayout
        ocrStateRaw = record.ocrStateRaw
        ocrVersion = record.ocrVersion
        fingerprint = record.fingerprint
        byteCount = record.byteCount
        createdAt = record.createdAt
        touchedAt = record.touchedAt
        lastCopiedAt = record.lastCopiedAt
        pinnedAt = record.pinnedAt
        isFavorite = record.isFavorite
        deletedAt = record.deletedAt
        todoParentID = record.todoParentID
        todoOrder = record.todoOrder
        completedAt = record.completedAt
        stepsData = record.stepsData
    }

    func restored() throws -> LibraryRecord {
        guard let kind = RecordKind(rawValue: kindRaw), byteCount >= 0, byteCount <= BackupArchive.maxBytes,
              (kind == .image) == (imageName != nil), kind == .note || noteDocumentData == nil,
              kind != .note || !isClipboard else { throw BackupError.invalid }
        let files = try JSONDecoder().decode([FileReference].self, from: referencesData)
        guard (kind == .files) == !files.isEmpty, Set(files.map(\.id)).count == files.count,
              files.allSatisfy({ $0.path.hasPrefix("/") && !$0.path.contains("\0") }) else { throw BackupError.invalid }
        let record = try LibraryRecord(kind: kind, isClipboard: isClipboard, title: title, body: body,
                                       imageName: imageName, fingerprint: fingerprint, byteCount: byteCount, now: createdAt)
        record.id = id
        record.noteDocumentData = noteDocumentData
        record.referencesData = referencesData
        record.ocrText = ocrText
        record.ocrLayout = ocrLayout
        record.ocrStateRaw = ocrStateRaw
        record.ocrVersion = ocrVersion
        record.touchedAt = touchedAt
        record.lastCopiedAt = lastCopiedAt
        record.pinnedAt = pinnedAt
        record.isFavorite = isFavorite
        record.deletedAt = deletedAt
        if kind == .todo {
            guard !isClipboard, fingerprint == nil, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  (todoOrder ?? 0) >= 0 else { throw BackupError.invalid }
            if let stepsData {
                let steps = try JSONDecoder().decode([TodoStep].self, from: stepsData)
                guard Set(steps.map(\.id)).count == steps.count,
                      steps.allSatisfy({ !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                else { throw BackupError.invalid }
            }
            record.todoParentID = todoParentID
            record.todoGroupID = todoGroupID
            record.todoOrder = todoOrder
            record.completedAt = completedAt
            record.stepsData = stepsData
        } else if todoParentID != nil || todoGroupID != nil || todoOrder != nil || completedAt != nil || stepsData != nil {
            throw BackupError.invalid
        }
        return record
    }

    func attachmentPaths() throws -> Set<String> {
        var paths = Set<String>()
        if let imageName { paths.insert("Images/" + imageName) }
        if let noteDocumentData {
            let document = try NoteDocument.decode(noteDocumentData)
            for name in document.files.compactMap(\.storedName) {
                paths.insert("NoteAttachments/\(id.uuidString)/\(name)")
            }
            for image in document.images {
                guard image.storedName.hasPrefix(image.id.uuidString + "."), !NoteFile.validName(image.storedName),
                      image.byteCount >= 0,
                      image.byteCount <= HistoryLimits.maximumItemBytes, image.pixelWidth > 0, image.pixelHeight > 0,
                      image.pixelWidth <= 16384, image.pixelHeight <= 16384 else { throw BackupError.invalid }
                paths.insert("NoteAttachments/\(id.uuidString)/\(image.storedName)")
            }
        }
        guard paths.allSatisfy(BackupArchive.validPath) else { throw BackupError.invalid }
        return paths
    }
}
