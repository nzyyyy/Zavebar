import Foundation

// Only run the switch at startup, before any context opens the live store.
// The pending directory becomes the single undo point by an atomic rename.
struct LibraryRestore {
    let root: URL
    private var pending: URL { root.appendingPathComponent(".pending-restore") }
    private var last: URL { root.appendingPathComponent(".last-restore") }
    private var old: URL { pending.appendingPathComponent("Previous") }
    private var journal: URL { pending.appendingPathComponent("original.json") }
    private var fm: FileManager { .default }
    private static let files = ["Library.store", "Library.store-wal", "Library.store-shm",
                                "Images", "NoteAttachments", "desktop-notes.json", ".review-retention"]
    var previous: URL { last.appendingPathComponent("Previous") }
    var canUndo: Bool { previous.appendingPathComponent("Library.store").isLocalItem(.typeRegular) }
    var isPending: Bool { pending.isLocalItem(.typeDirectory) }

    func stagePrevious(in stage: URL) throws {
        guard canUndo else { throw BackupError.invalid }
        try fm.copyItem(at: previous, to: stage)
    }

    func schedule(_ stage: URL, count: Int) throws {
        guard !isPending, stage.appendingPathComponent("Library.store").isLocalItem(.typeRegular) else { throw BackupError.busy }
        try JSONEncoder().encode(count).write(to: stage.appendingPathComponent("count.json"), options: .withoutOverwriting)
        try Data().write(to: stage.appendingPathComponent(".review-retention"), options: .atomic)
        try fm.moveItem(at: stage, to: pending)
    }

    func begin() throws -> Int {
        let count = try JSONDecoder().decode(Int.self, from: Data(contentsOf: pending.appendingPathComponent("count.json")))
        guard pending.appendingPathComponent("Library.store").isLocalItem(.typeRegular),
              root.appendingPathComponent("Library.store").isLocalItem(.typeRegular) else { throw BackupError.invalid }
        let contents = Set(try fm.contentsOfDirectory(atPath: root.path))
        let original = Self.files.filter { contents.contains($0) }
        try BackupArchive.makeFolder(old)
        try JSONEncoder().encode(original).write(to: journal, options: .atomic)
        for name in original {
            try fm.moveItem(at: root.appendingPathComponent(name), to: old.appendingPathComponent(name))
        }
        for name in Self.files where fm.fileExists(atPath: pending.appendingPathComponent(name).path) {
            try fm.moveItem(at: pending.appendingPathComponent(name), to: root.appendingPathComponent(name))
        }
        return count
    }

    func rollback() throws {
        if journal.isLocalItem(.typeRegular) {
            let original = try JSONDecoder().decode([String].self, from: Data(contentsOf: journal))
            let saved = Set(try fm.contentsOfDirectory(atPath: old.path))
            guard original.contains("Library.store"), Set(original).isSubset(of: Self.files) else { throw BackupError.invalid }
            for name in Self.files {
                // No saved copy means this original hasn't moved yet, or is already back.
                if original.contains(name) && !saved.contains(name) { continue }
                let target = root.appendingPathComponent(name)
                if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                if saved.contains(name) { try fm.moveItem(at: old.appendingPathComponent(name), to: target) }
            }
        }
        let discarded = root.appendingPathComponent(".discard-" + UUID().uuidString)
        try fm.moveItem(at: pending, to: discarded)
        try? fm.removeItem(at: discarded)
    }

    @MainActor func open(settings: AppSettings) throws -> (LibraryStore, Bool) {
        guard isPending else { return (try LibraryStore(directory: root, settings: settings), false) }
        if !journal.isLocalItem(.typeRegular) {
            do {
                let count = try begin()
                let store = try LibraryStore(directory: root, settings: settings)
                guard store.records.count == count else { throw BackupError.invalid }
                if fm.fileExists(atPath: last.path) { try fm.removeItem(at: last) }
                try fm.moveItem(at: pending, to: last)
                return (store, false)
            } catch {
                // If installation or validation failed, recover the previous library below.
            }
        }
        try rollback()
        return (try LibraryStore(directory: root, settings: settings), true)
    }
}
