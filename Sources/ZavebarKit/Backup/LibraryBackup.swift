import Foundation
import SwiftData

struct LibraryBackup: Sendable {
    let folder: URL
    let records: [BackupRecord]
    let paths: Set<String>

    // Take a main-actor snapshot before yielding. Attachments are immutable;
    // hard links keep them alive even if cleanup runs while the ZIP is written.
    @MainActor init(store: LibraryStore, layout: [DesktopNoteState], folder: URL) throws {
        guard store.flush() else { throw CocoaError(.fileWriteUnknown) }
        self.folder = folder
        try BackupArchive.makeFolder(folder)
        records = store.records.map(BackupRecord.init)
        var files = Set<String>()
        for record in records {
            for name in try record.attachmentPaths() where files.insert(name).inserted {
                let source = store.directory.appendingPathComponent(name)
                let target = folder.appendingPathComponent(name)
                guard source.isLocalItem(.typeRegular),
                      source.resolvingSymlinksInPath().path == store.directory.resolvingSymlinksInPath().appendingPathComponent(name).path
                else { throw LibraryError.missingImage }
                try BackupArchive.makeFolder(target.deletingLastPathComponent())
                try FileManager.default.linkItem(at: source, to: target)
            }
        }
        try JSONEncoder().encode(layout).write(to: folder.appendingPathComponent("desktop-notes.json"))
        paths = files.union(["desktop-notes.json", "records.jsonl"])
    }

    func write(to destination: URL, password: String?) throws {
        let fm = FileManager.default
        let json = folder.appendingPathComponent("records.jsonl")
        try Data().write(to: json)
        let file = try FileHandle(forWritingTo: json)
        let encoder = JSONEncoder()
        for record in records {
            let row = try encoder.encode(record)
            guard row.count <= 256 << 20 else { throw BackupError.space }
            try file.write(contentsOf: row)
            try file.write(contentsOf: [10])
        }
        try file.close()
        for name in paths where name.hasPrefix("Images/") || name.hasPrefix("NoteAttachments/") {
            try validateBackupAttachment(folder.appendingPathComponent(name))
        }
        var summary = BackupManifest(recordCount: records.count, noteCount: records.filter { $0.kindRaw == "note" }.count)
        if records.contains(where: { $0.kindRaw == RecordKind.todo.rawValue }) {
            summary.formatVersion = 3
        }
        let zip = folder.appendingPathComponent("backup.zip")
        let manifest = try BackupArchive.pack(folder, paths: paths, summary: summary, to: zip)
        let output: URL
        if let password {
            output = folder.appendingPathComponent("encrypted")
            try BackupArchive.crypt(zip, to: output, password: password, decrypt: false)
            try fm.removeItem(at: zip)
            try BackupArchive.crypt(output, to: zip, password: password, decrypt: true)
        } else { output = zip }
        guard try BackupArchive.unpack(zip) == manifest else { throw BackupError.invalid }
        let directory = destination.deletingLastPathComponent()
        try BackupArchive.checkSpace(Int64(try output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0), at: directory)
        let temp = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        defer { try? fm.removeItem(at: temp) }
        let copy = temp.appendingPathComponent("verified.zavebackup")
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: output.path)
        try fm.copyItem(at: output, to: copy)
        if fm.fileExists(atPath: destination.path) {
            guard destination.isLocalItem(.typeRegular) else { throw BackupError.invalid }
            _ = try fm.replaceItemAt(destination, withItemAt: copy, options: .usingNewMetadataOnly)
        } else { try fm.moveItem(at: copy, to: destination) }
    }

    static func prepare(_ source: URL, password: String?, in folder: URL, limits: HistoryLimits) throws -> (BackupManifest, Int) {
        try BackupArchive.makeFolder(folder)
        let zip: URL
        if let password {
            zip = folder.appendingPathComponent("decrypted.zip")
            try BackupArchive.crypt(source, to: zip, password: password, decrypt: true)
        } else { zip = source }
        let manifest = try BackupArchive.unpack(zip, into: folder)
        if password != nil { try FileManager.default.removeItem(at: zip) }
        let json = folder.appendingPathComponent("records.jsonl")
        let bytes = try Data(contentsOf: json, options: .alwaysMapped)
        try BackupArchive.checkSpace(Int64(bytes.count) * 2, at: folder)
        let decoder = JSONDecoder()
        let layout = try decoder.decode([DesktopNoteState].self, from: Data(contentsOf: folder.appendingPathComponent("desktop-notes.json")))
        guard Set(layout.map(\.id)).count == layout.count,
              layout.allSatisfy({ abs($0.frame.origin.x) < 1_000_000 && abs($0.frame.origin.y) < 1_000_000 &&
                  $0.frame.size.width > 0 && $0.frame.size.height > 0 && $0.frame.size.width <= 16384 && $0.frame.size.height <= 16384 }) else { throw BackupError.invalid }
        let container = try ModelContainer(for: LibraryRecord.self, TodoGroup.self, configurations: LibraryStore.configuration(in: folder))
        let context = ModelContext(container)
        context.autosaveEnabled = false
        guard (manifest.formatVersion == 2) == (manifest.todoGroups != nil) else { throw BackupError.invalid }
        var groupIDs = Set<UUID>()
        for (index, group) in (manifest.todoGroups ?? []).enumerated() {
            guard groupIDs.insert(group.id).inserted, !group.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { throw BackupError.invalid }
            context.insert(TodoGroup(id: group.id, name: group.name, position: index))
        }
        var ids = Set<UUID>(), expected: Set = ["records.jsonl", "desktop-notes.json"]
        var notes = 0
        var start = bytes.startIndex
        while start < bytes.endIndex {
            guard let end = bytes[start...].firstIndex(of: 10), end - start <= 256 << 20 else { throw BackupError.invalid }
            let dto = try decoder.decode(BackupRecord.self, from: bytes[start..<end])
            guard ids.insert(dto.id).inserted else { throw BackupError.invalid }
            let record = try dto.restored()
            if record.kind == .todo {
                switch manifest.formatVersion {
                case 2:
                    guard record.todoParentID == nil, record.todoGroupID.map(groupIDs.contains) ?? true else { throw BackupError.invalid }
                case 3:
                    guard record.todoGroupID == nil, record.stepsData == nil else { throw BackupError.invalid }
                default: throw BackupError.invalid
                }
            }
            if record.kind == .note { notes += 1 }
            for name in try dto.attachmentPaths() where expected.insert(name).inserted {
                guard manifest.files[name] != nil else { throw BackupError.invalid }
                try validateBackupAttachment(folder.appendingPathComponent(name))
            }
            context.insert(record)
            if ids.count.isMultiple(of: 500) { try context.save() }
            start = end + 1
        }
        guard expected == Set(manifest.files.keys), ids.count == manifest.recordCount, notes == manifest.noteCount else { throw BackupError.invalid }
        try context.save()
        let records = try context.fetch(FetchDescriptor<LibraryRecord>())
        guard Set(records.map(\.id)) == ids else { throw BackupError.invalid }
        try TodoTree.migrate(in: context, records: records)
        try FileManager.default.removeItem(at: json)
        return (manifest, RetentionPolicy.removals(in: records, limits: limits, now: .now).count)
    }
}

private func validateBackupAttachment(_ url: URL) throws {
    if NoteFile.validName(url.lastPathComponent) {
        guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max <= HistoryLimits.maximumItemBytes else {
            throw BackupError.invalid
        }
    } else {
        try LibraryStore.validateImage(Data(contentsOf: url, options: .mappedIfSafe))
    }
}
