import AppKit
import CryptoKit
import Darwin
import Observation
import SwiftData
import UniformTypeIdentifiers

enum RecordKind: String, Codable, CaseIterable {
    case text, image, files, note, todo

    var filterLabel: String {
        switch self {
        case .files: uiText("文件", "Files")
        case .image: uiText("图片", "Images")
        case .note: uiText("便签", "Notes")
        case .text, .todo: label
        }
    }

    var symbol: String {
        switch self {
        case .text: "doc.text"
        case .image: "photo"
        case .files: "folder"
        case .todo: "checkmark.circle"
        case .note: "note.text"
        }
    }
    var label: String {
        switch self {
        case .text: uiText("文本", "Text")
        case .image: uiText("图片", "Image")
        case .files: uiText("文件", "File")
        case .todo: uiText("待办", "Task")
        case .note: uiText("便签", "Note")
        }
    }
}

enum TodoStatus: String, CaseIterable, Encodable {
    case open, completed, all
    var title: String {
        switch self {
        case .open: uiText("未完成", "Open")
        case .completed: uiText("已完成", "Completed")
        case .all: uiText("全部", "All")
        }
    }

    func matches(_ record: LibraryRecord) -> Bool {
        self == .all || (self == .completed) == (record.completedAt != nil)
    }
}

struct LibraryOptions: Equatable, Encodable {
    enum Source: String, Encodable { case all, clipboard, manual }
    var source: Source = .all
    var favoritesOnly = false
    var kind: RecordKind?
    var todoStatus = TodoStatus.open
}

enum LibrarySection: String, CaseIterable, Identifiable {
    case clipboard, notes, todos, collection, favorites, all, trash
    var id: String { rawValue }
    static let quickFilters: [Self] = [.clipboard, .notes, .todos, .collection, .favorites]

    var kinds: [RecordKind] {
        switch self {
        case .clipboard, .collection: [.text, .image, .files]
        case .favorites, .all: RecordKind.allCases
        case .notes, .todos, .trash: []
        }
    }

    var isAggregate: Bool { self == .all || self == .favorites }

    var label: String {
        switch self {
        case .clipboard: uiText("剪贴板", "Clipboard")
        case .collection: uiText("收纳", "Shelf")
        case .all: uiText("全部记录", "All Records")
        case .todos: uiText("待办", "Tasks")
        case .notes: uiText("便签", "Notes")
        case .favorites: uiText("收藏", "Favorites")
        case .trash: uiText("最近删除", "Recently Deleted")
        }
    }

    var symbol: String {
        switch self {
        case .clipboard: "clipboard"
        case .collection: "tray"
        case .all: "square.stack.3d.up"
        case .todos: "checkmark.circle"
        case .notes: "note.text"
        case .favorites: "star"
        case .trash: "trash"
        }
    }

    var searchPrompt: String {
        switch self {
        case .clipboard: uiText("搜索剪贴板", "Search clipboard")
        case .collection: uiText("搜索收纳", "Search shelf")
        case .all: uiText("搜索全部记录", "Search all records")
        case .favorites: uiText("搜索收藏", "Search favorites")
        case .todos: uiText("搜索待办", "Search tasks")
        case .notes: uiText("搜索便签", "Search notes")
        case .trash: uiText("搜索最近删除", "Search Recently Deleted")
        }
    }
}

struct FileReference: Codable, Identifiable, Equatable {
    var id = UUID()
    var bookmark: Data
    var path: String
    var name: String
    var isDirectory: Bool

    var isImage: Bool {
        !isDirectory && UTType(filenameExtension: (name as NSString).pathExtension)?.conforms(to: .image) == true
    }

    static func checkReadable(_ url: URL) throws {
        // Opening without reading lets macOS request protected-folder access before sharing the URL.
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else {
            let code: CocoaError.Code = errno == EACCES || errno == EPERM ? .fileReadNoPermission : .fileReadUnknown
            throw CocoaError(code, userInfo: [NSFilePathErrorKey: url.path])
        }
        close(descriptor)
    }

    init(url: URL) throws {
        guard url.isFileURL else { throw LibraryError.invalidFile }
        let canonical = url.standardizedFileURL.resolvingSymlinksInPath()
        bookmark = try canonical.bookmarkData(options: [], includingResourceValuesForKeys: [.fileResourceIdentifierKey], relativeTo: nil)
        path = canonical.path
        name = canonical.lastPathComponent
        isDirectory = (try? canonical.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }

    func resolved() throws -> (url: URL, refreshed: Self?) {
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale)
            .standardizedFileURL.resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: url.path) else { throw LibraryError.missingFile }
        let updated = stale || path != url.path ? try Self(url: url) : nil
        return (url, updated.map { value in
            var reference = value
            reference.id = id
            return reference
        })
    }
}

@Model
final class LibraryRecord {
    @Attribute(.unique) var id: UUID
    var kindRaw: String
    var isClipboard: Bool
    var title: String
    var body: String
    var noteDocumentData: Data?
    var todoParentID: UUID?
    var todoGroupID: UUID? // Legacy groups, read only during migration.
    var todoOrder: Int?
    var completedAt: Date?
    var stepsData: Data?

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

    init(kind: RecordKind, isClipboard: Bool, title: String = "", body: String = "", references: [FileReference] = [],
         imageName: String? = nil, fingerprint: String? = nil, byteCount: Int = 0, now: Date = .now) throws {
        id = UUID()
        kindRaw = kind.rawValue
        self.isClipboard = isClipboard
        self.title = title
        self.body = body
        noteDocumentData = nil
        referencesData = try JSONEncoder().encode(references)
        self.imageName = imageName
        self.fingerprint = fingerprint
        self.byteCount = byteCount
        createdAt = now
        touchedAt = now
        lastCopiedAt = isClipboard ? now : nil
        isFavorite = false
    }

    var kind: RecordKind { RecordKind(rawValue: kindRaw) ?? .text }
    var references: [FileReference] { (try? JSONDecoder().decode([FileReference].self, from: referencesData)) ?? [] }
    var section: LibrarySection { kind == .todo ? .todos : kind == .note ? .notes : isClipboard ? .clipboard : .collection }
    var isProtected: Bool { !isClipboard || isFavorite || pinnedAt != nil }
    var displayTitle: String {
        if !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return title }
        switch kind {
        case .text, .note, .todo: return body.split(whereSeparator: \.isNewline).first.map(String.init) ?? uiText("新便签", "New Note")
        case .image: return uiText("图片", "Image")
        case .files:
            let files = references
            return files.count > 1 ? uiText("\(files.first?.name ?? "文件") 等 \(files.count) 项", "\(files.first?.name ?? "File") and others (\(files.count) items)") : files.first?.name ?? uiText("文件", "File")
        }
    }
    var subtitle: String {
        switch kind {
        case .text, .note, .todo:
            let content: String
            if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let newline = body.firstIndex(of: "\n") {
                    content = String(body[body.index(after: newline)...])
                } else {
                    content = ""
                }
            } else {
                content = body
            }
            return content.replacingOccurrences(of: "\n", with: " ")
        case .image: return ByteCountFormatter.string(fromByteCount: Int64(byteCount), countStyle: .file)
        case .files: return references.map(\.path).joined(separator: " · ")
        }
    }
    var deletionTitle: String { isProtected ? uiText("移到最近删除", "Move to Recently Deleted") : uiText("永久删除", "Delete Permanently") }
    func matches(_ query: String, filter: LibrarySection, options: LibraryOptions = .init()) -> Bool {
        if filter == .trash {
            guard deletedAt != nil else { return false }
        } else {
            guard deletedAt == nil else { return false }
            if filter == .todos && !options.todoStatus.matches(self) { return false }
            if options.favoritesOnly && !isFavorite { return false }
            if options.source != .all && isClipboard != (options.source == .clipboard) { return false }
            if filter == .favorites {
                guard isFavorite else { return false }
            } else if filter != .all && filter != section { return false }
            if let requested = options.kind, requested != kind {
                guard requested == .image, kind == .files, references.contains(where: \.isImage) else { return false }
            }
        }
        return query.isEmpty || containsText(query.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func containsText(_ query: String) -> Bool {
        if query.isEmpty || title.localizedStandardContains(query) || body.localizedStandardContains(query) { return true }
        switch kind {
        case .image: return ocrText?.localizedStandardContains(query) == true || subtitle.localizedStandardContains(query)
        case .files: return references.contains { $0.name.localizedStandardContains(query) || $0.path.localizedStandardContains(query) }
        default: return false
        }
    }
}

struct LibraryNotice: Identifiable, Equatable {
    enum Surface: Hashable {
        case library, quick, settings, editor(UUID), desktop(UUID), todoDesktop(UUID?)

        @MainActor static func note(_ window: NSWindow?, id: UUID, origin: OperationOrigin) -> Self {
            if window is DesktopNotePanel { return .desktop(id) }
            if origin == .quickPanel { return .quick }
            if window?.delegate is AppController { return .editor(id) }
            return .library
        }
    }
    enum Level: Equatable { case success, warning, error }
    enum Action: Equatable {
        case retrySave
        case undoDelete(Set<UUID>, Date)
        case undoTodo(Set<UUID>, Date)
        case viewConflict(UUID)

        var title: String {
            switch self {
            case .retrySave: uiText("重试保存", "Retry Save")
            case .undoDelete, .undoTodo: uiText("撤销", "Undo")
            case .viewConflict: uiText("查看副本", "View Copy")
            case .relocate: uiText("重新定位", "Locate")
            }
        }
        case relocate(recordID: UUID, referenceID: UUID)
    }

    let id = UUID()
    let isDiskFailure: Bool
    let surface: Surface
    let recordID: UUID?
    let level: Level
    let message: String
    let action: Action?
}

struct FileReferenceError: LocalizedError {
    let referenceID: UUID
    let underlying: Error
    var errorDescription: String? { underlying.localizedDescription }
}

enum LibraryError: LocalizedError {
    case invalidFile, missingFile, missingImage, tooLarge, exceedsHistory, emptyClipboard, invalidImage, invalidNoteDocument, invalidRequest
    var errorDescription: String? {
        switch self {
        case .invalidFile: uiText("无法添加这个文件。", "Couldn’t add this file.")
        case .missingFile: uiText("找不到文件，请重新定位。", "File not found. Locate it again.")
        case .missingImage: uiText("找不到已保存的图片。", "Saved image not found.")
        case .tooLarge: uiText("内容超过 20 MB，未自动保存。", "Content exceeds 20 MB and wasn’t saved automatically.")
        case .exceedsHistory: uiText("单条内容超过历史容量上限，未自动保存。", "Item exceeds history capacity and wasn’t saved automatically.")
        case .emptyClipboard: uiText("剪贴板中没有可记录的内容。", "Nothing to save on the clipboard.")
        case .invalidImage: uiText("无法读取这张图片。", "Couldn’t read this image.")
        case .invalidNoteDocument: uiText("无法读取便签内容。", "Couldn’t read note content.")
        case .invalidRequest: uiText("操作参数无效。", "Invalid action parameters.")
        }
    }
}

struct HistoryLimits {
    var days = 30
    var count = 1_000
    var bytes = 1_000_000_000
    static let maximumItemBytes = 20_000_000
    static let trashDays = 7
}

enum RetentionPolicy {
    static func removals(in records: [LibraryRecord], limits: HistoryLimits, now: Date, losingProtection: Set<UUID> = []) -> Set<UUID> {
        var removed = Set(records.filter {
            $0.deletedAt.map { $0 <= now.addingTimeInterval(-Double(HistoryLimits.trashDays) * 86_400) } ?? false
        }.map(\.id))
        let history = records.filter {
            $0.deletedAt == nil && (!$0.isProtected || ($0.isClipboard && losingProtection.contains($0.id)))
        }
            .sorted { $0.touchedAt == $1.touchedAt ? $0.id.uuidString < $1.id.uuidString : $0.touchedAt > $1.touchedAt }
        var count = 0
        var bytes = 0
        var capacityReached = false
        for record in history {
            if record.byteCount > limits.bytes {
                removed.insert(record.id)
                continue
            }
            if record.touchedAt <= now.addingTimeInterval(-Double(limits.days) * 86_400)
                || capacityReached || count >= limits.count || record.byteCount > limits.bytes - bytes {
                removed.insert(record.id)
                capacityReached = true
            } else {
                count += 1
                bytes += record.byteCount
            }
        }
        return removed
    }
}

struct TranslationEnginePreference: Codable, Identifiable, Equatable {
    let engine: TranslationEngine
    var enabled: Bool
    var configuration: ModelTranslationConfiguration? = nil

    var id: TranslationEngineID { configuration.map { .model($0.id) } ?? .builtIn(engine) }
    var title: String { configuration?.title ?? engine.title }
    var shortTitle: String { configuration?.title ?? engine.shortTitle }
}

struct ModelTranslationConfiguration: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var address = ""
    var model = ""
    var apiProtocol: ModelTranslationProtocol = .chatCompletions
    var legacyEndpoint: URL?

    var title: String { name.isEmpty ? model : name }
    var service: OnlineTranslationService? {
        OnlineTranslationService(baseURL: address, model: model, apiProtocol: apiProtocol,
                                 configurationID: id, legacyEndpoint: legacyEndpoint)
    }
}

enum DockMode: String, CaseIterable {
    case automatic, always, never

    var title: String {
        switch self {
        case .automatic: uiText("自动", "Auto")
        case .always: uiText("始终显示", "Always Show")
        case .never: uiText("始终隐藏", "Always Hide")
        }
    }

    func showsIcon(hasWindow: Bool, hasMinimizedPreview: Bool) -> Bool {
        switch self {
        case .automatic: hasWindow || hasMinimizedPreview
        case .always: true
        case .never: false
        }
    }
}

@MainActor @Observable
final class AppSettings {
    private static let translationEntriesKey = "translationEngineEntries"
    @ObservationIgnored let defaults: UserDefaults
    var ignoredClipboardMarkers: Set<ClipboardMarker> {
        didSet { defaults.set(ignoredClipboardMarkers.map(\.rawValue), forKey: "ignoredClipboardMarkers") }
    }
    var clipboardTextFilter: ClipboardTextFilter {
        didSet { defaults.set(try? JSONEncoder().encode(clipboardTextFilter), forKey: "clipboardTextFilter") }
    }
    var excludeClipboardApps: Bool {
        didSet { defaults.set(excludeClipboardApps, forKey: "excludeClipboardApps") }
    }
    var excludedClipboardApps: [String] {
        didSet {
            defaults.set(excludedClipboardApps, forKey: "excludedClipboardApps")
            disabledClipboardExclusions.formIntersection(excludedClipboardApps)
        }
    }
    var disabledClipboardExclusions: Set<String> {
        didSet { defaults.set(Array(disabledClipboardExclusions), forKey: "disabledClipboardExclusions") }
    }
    var historyDays: Int { didSet { defaults.set(historyDays, forKey: "historyDays") } }
    var historyCount: Int { didSet { defaults.set(historyCount, forKey: "historyCount") } }
    var historyMegabytes: Int { didSet { defaults.set(historyMegabytes, forKey: "historyMegabytes") } }
    var hotKeyCode: UInt32 { didSet { defaults.set(Int(hotKeyCode), forKey: "hotKeyCode") } }
    var hotKeyModifiers: UInt32 { didSet { defaults.set(Int(hotKeyModifiers), forKey: "hotKeyModifiers") } }
    var hotKeyLabel: String { didSet { defaults.set(hotKeyLabel, forKey: "hotKeyLabel") } }
    var sidebarVisible: Bool { didSet { defaults.set(sidebarVisible, forKey: "sidebarVisible") } }
    var liquidGlassEnabled: Bool { didSet { defaults.set(liquidGlassEnabled, forKey: "liquidGlassEnabled") } }
    var workspaceTheme: WorkspaceTheme {
        didSet {
            defaults.set(workspaceTheme.mode.rawValue, forKey: "appearanceMode")
            defaults.set(workspaceTheme.preset.rawValue, forKey: "appearancePreset")
        }
    }
    var interfaceLanguage: AppLanguage {
        didSet { defaults.set(interfaceLanguage.rawValue, forKey: "interfaceLanguage") }
    }
    var dockMode: DockMode { didSet { defaults.set(dockMode.rawValue, forKey: "dockMode") } }
    var automaticImageOCR: Bool { didSet { defaults.set(automaticImageOCR, forKey: "automaticImageOCR") } }
    var autoPinNotes: Bool { didSet { defaults.set(autoPinNotes, forKey: "autoPinNotes") } }
    var desktopFloatingBallEnabled: Bool { didSet { defaults.set(desktopFloatingBallEnabled, forKey: "desktopFloatingBallEnabled") } }
    var hasCompletedScreenshotSelection: Bool {
        get { defaults.bool(forKey: "hasCompletedScreenshotSelection") }
        set { defaults.set(newValue, forKey: "hasCompletedScreenshotSelection") }
    }
    var smartSelectionEnabled: Bool { didSet { defaults.set(smartSelectionEnabled, forKey: "smartSelectionEnabled") } }
    var translationTarget: String { didSet { defaults.set(translationTarget, forKey: "translationTarget") } }
    private(set) var translationEnginePreferences: [TranslationEnginePreference] {
        didSet { defaults.set(try? JSONEncoder().encode(translationEnginePreferences), forKey: Self.translationEntriesKey) }
    }
    var youdaoTranslationConfigured: Bool { didSet { defaults.set(youdaoTranslationConfigured, forKey: "youdaoTranslationConfigured") } }
    var deepLTranslationConfigured: Bool { didSet { defaults.set(deepLTranslationConfigured, forKey: "deepLTranslationConfigured") } }
    var youdaoUsesOfficialAPI: Bool { didSet { defaults.set(youdaoUsesOfficialAPI, forKey: "youdaoUsesOfficialAPI") } }
    var deepLUsesOfficialAPI: Bool { didSet { defaults.set(deepLUsesOfficialAPI, forKey: "deepLUsesOfficialAPI") } }
    private(set) var captureShortcuts: [UInt32: HotKeyCombination] {
        didSet { defaults.set(try? JSONEncoder().encode(captureShortcuts), forKey: "captureShortcuts") }
    }
    private var translationShortcuts: [UInt32: HotKeyCombination] {
        didSet { defaults.set(try? JSONEncoder().encode(translationShortcuts), forKey: "translationShortcuts") }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        ignoredClipboardMarkers = Set((defaults.stringArray(forKey: "ignoredClipboardMarkers") ?? []).compactMap(ClipboardMarker.init(rawValue:)))
        clipboardTextFilter = defaults.data(forKey: "clipboardTextFilter")
            .flatMap { try? JSONDecoder().decode(ClipboardTextFilter.self, from: $0) }
            ?? ClipboardTextFilter(legacy: defaults.stringArray(forKey: "clipboardTextFilters"))
        excludeClipboardApps = defaults.bool(forKey: "excludeClipboardApps")
        let apps = defaults.stringArray(forKey: "excludedClipboardApps") ?? []
        excludedClipboardApps = apps
        disabledClipboardExclusions = Set(defaults.stringArray(forKey: "disabledClipboardExclusions") ?? [])
            .intersection(apps)
        interfaceLanguage = defaults.string(forKey: "interfaceLanguage").flatMap(AppLanguage.init(rawValue:)) ?? .system
        dockMode = defaults.string(forKey: "dockMode").flatMap(DockMode.init(rawValue:))
            ?? (defaults.object(forKey: "showInDock") as? Bool == true ? .always : .automatic)
        automaticImageOCR = defaults.object(forKey: "automaticImageOCR") as? Bool ?? true
        autoPinNotes = defaults.object(forKey: "autoPinNotes") as? Bool ?? false
        desktopFloatingBallEnabled = defaults.bool(forKey: "desktopFloatingBallEnabled")
        smartSelectionEnabled = defaults.object(forKey: "smartSelectionEnabled") as? Bool ?? false
        translationTarget = defaults.string(forKey: "translationTarget") ?? "auto"
        translationEnginePreferences = Self.loadTranslationEnginePreferences(defaults)
        youdaoTranslationConfigured = defaults.bool(forKey: "youdaoTranslationConfigured")
        deepLTranslationConfigured = defaults.bool(forKey: "deepLTranslationConfigured")
        youdaoUsesOfficialAPI = defaults.bool(forKey: "youdaoUsesOfficialAPI")
        deepLUsesOfficialAPI = defaults.bool(forKey: "deepLUsesOfficialAPI")
        historyDays = defaults.object(forKey: "historyDays").map { _ in min(3650, max(1, defaults.integer(forKey: "historyDays"))) } ?? 30
        historyCount = defaults.object(forKey: "historyCount").map { _ in min(100_000, max(1, defaults.integer(forKey: "historyCount"))) } ?? 1000
        historyMegabytes = defaults.object(forKey: "historyMegabytes").map { _ in min(100_000, max(1, defaults.integer(forKey: "historyMegabytes"))) } ?? 1000
        hotKeyCode = UInt32(clamping: defaults.object(forKey: "hotKeyCode") == nil ? 49 : defaults.integer(forKey: "hotKeyCode"))
        hotKeyModifiers = UInt32(clamping: defaults.object(forKey: "hotKeyModifiers") == nil ? 6144 : defaults.integer(forKey: "hotKeyModifiers"))
        hotKeyLabel = defaults.string(forKey: "hotKeyLabel") ?? "⌃⌥Space"
        sidebarVisible = defaults.object(forKey: "sidebarVisible") as? Bool
            ?? (defaults.string(forKey: "workspaceLayout") != "dual")
        liquidGlassEnabled = defaults.object(forKey: "liquidGlassEnabled") as? Bool ?? true
        workspaceTheme = WorkspaceTheme(preference: defaults.string(forKey: "appearanceMode")
            ?? defaults.string(forKey: "workspaceTheme"), preset: defaults.string(forKey: "appearancePreset"))
        captureShortcuts = defaults.data(forKey: "captureShortcuts")
            .flatMap { try? JSONDecoder().decode([UInt32: HotKeyCombination].self, from: $0) } ?? [:]
        translationShortcuts = defaults.data(forKey: "translationShortcuts")
            .flatMap { try? JSONDecoder().decode([UInt32: HotKeyCombination].self, from: $0) } ?? [:]
        if defaults.object(forKey: Self.translationEntriesKey) == nil {
            defaults.set(try? JSONEncoder().encode(translationEnginePreferences), forKey: Self.translationEntriesKey)
        }
    }
    var limits: HistoryLimits { HistoryLimits(days: historyDays, count: historyCount, bytes: historyMegabytes * 1_000_000) }

    var enabledTranslationEngines: [TranslationEngine] {
        enabledTranslationEntries.map(\.engine)
    }

    var enabledTranslationEntries: [TranslationEnginePreference] {
        translationEnginePreferences.filter(\.enabled)
    }

    var firstAvailableTranslationEntry: TranslationEnginePreference? {
        enabledTranslationEntries.first(where: isTranslationEngineAvailable)
    }

    var translationLanguagePreferences: TranslationLanguagePreferences {
        TranslationLanguages.systemPreferences()
    }

    func moveTranslationEngines(from source: IndexSet, to destination: Int) {
        let moving = source.map { translationEnginePreferences[$0] }
        var remaining = translationEnginePreferences.enumerated()
            .filter { !source.contains($0.offset) }
            .map(\.element)
        let insertion = destination - source.filter { $0 < destination }.count
        remaining.insert(contentsOf: moving, at: min(max(insertion, 0), remaining.count))
        translationEnginePreferences = remaining
    }

    private static func loadTranslationEnginePreferences(_ defaults: UserDefaults) -> [TranslationEnginePreference] {
        let decoder = JSONDecoder()
        let builtIns = TranslationEngine.allCases.filter { $0 != .online }
        let stored: [TranslationEnginePreference]
        if defaults.object(forKey: translationEntriesKey) != nil {
            stored = defaults.data(forKey: translationEntriesKey)
                .flatMap { try? decoder.decode([TranslationEnginePreference].self, from: $0) }
                ?? builtIns.map { TranslationEnginePreference(engine: $0, enabled: true) }
        } else {
            let legacyEngine = defaults.string(forKey: "translationEngine").flatMap(TranslationEngine.init(rawValue:))
            var legacyOrder = defaults.data(forKey: "translationEnginePreferences")
                .flatMap { try? decoder.decode([TranslationEnginePreference].self, from: $0) }
                ?? TranslationEngine.allCases.map { TranslationEnginePreference(engine: $0, enabled: $0 != .online || $0 == legacyEngine) }
            let model = (defaults.string(forKey: "translationModel") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let address = defaults.string(forKey: "translationBaseURL") ?? ""
            let legacyEndpoint = OnlineTranslationService.legacyChatEndpoint(for: address)
            if !legacyOrder.contains(where: { $0.engine == .online }) {
                legacyOrder.append(.init(engine: .online, enabled: false))
            }
            let configuration = legacyEndpoint.flatMap { endpoint -> ModelTranslationConfiguration? in
                guard !model.isEmpty else { return nil }
                let migratedAddress = OnlineTranslationService.endpoint(for: address, apiProtocol: .chatCompletions) == endpoint
                    ? address : endpoint.absoluteString
                return ModelTranslationConfiguration(address: migratedAddress, model: model, legacyEndpoint: endpoint)
            }
            stored = legacyOrder.map { entry in
                guard entry.engine == .online else { return entry }
                return TranslationEnginePreference(engine: .online, enabled: entry.enabled, configuration: configuration)
            }
        }
        var seen: Set<TranslationEngineID> = []
        var preferences = stored.filter { ($0.engine == .online) == ($0.configuration != nil) && seen.insert($0.id).inserted }
        for engine in builtIns where !seen.contains(.builtIn(engine)) {
            preferences.append(TranslationEnginePreference(engine: engine, enabled: false))
        }
        return preferences
    }

    func setTranslationEntry(_ id: TranslationEngineID, enabled: Bool) {
        guard let index = translationEnginePreferences.firstIndex(where: { $0.id == id }) else { return }
        translationEnginePreferences[index].enabled = enabled
    }

    func saveTranslationModel(_ draft: ModelTranslationConfiguration, key: String,
                              saveKey: (String, String) throws -> Void = TranslationKeychain.save(_:account:)) throws -> Bool {
        let index = translationEnginePreferences.firstIndex { $0.id == .model(draft.id) }
        let previous = index.flatMap { translationEnginePreferences[$0].configuration?.service }
        var configuration = draft
        configuration.address = draft.address.trimmingCharacters(in: .whitespacesAndNewlines)
        configuration.model = draft.model.trimmingCharacters(in: .whitespacesAndNewlines)
        configuration.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        configuration.legacyEndpoint = nil
        guard let service = configuration.service, let account = service.keychainAccount else {
            throw OnlineTranslationError.invalidModelConfiguration
        }
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.rangeOfCharacter(from: .newlines) == nil else { throw OnlineTranslationError.invalidAPIKey }
        if key.isEmpty {
            guard let previous, previous.keychainAccount == account else { throw OnlineTranslationError.missingKey }
            _ = try previous.readKey()
            configuration.legacyEndpoint = previous.legacyEndpoint
        } else {
            try saveKey(key, account)
        }

        if let index {
            translationEnginePreferences[index].configuration = configuration
        } else {
            translationEnginePreferences.append(.init(engine: .online, enabled: true, configuration: configuration))
        }
        if let previousAccount = previous?.keychainAccount, previousAccount != account {
            try? TranslationKeychain.delete(account: previousAccount)
        }
        return !key.isEmpty || previous?.model != service.model
    }

    func deleteTranslationModel(_ id: UUID) throws {
        guard let index = translationEnginePreferences.firstIndex(where: { $0.id == .model(id) }) else { return }
        if let account = translationEnginePreferences[index].configuration?.service?.keychainAccount {
            try TranslationKeychain.delete(account: account)
        }
        translationEnginePreferences.remove(at: index)
    }

    func remoteTranslationService(for entry: TranslationEnginePreference) -> RemoteTranslationService? {
        switch entry.engine {
        case .apple: nil
        case .online: entry.configuration?.service.map(RemoteTranslationService.model)
        case .youdao: .youdao(useOfficialAPI: youdaoUsesOfficialAPI)
        case .deepL: .deepL(useOfficialAPI: deepLUsesOfficialAPI)
        }
    }

    func isTranslationEngineAvailable(_ entry: TranslationEnginePreference) -> Bool {
        switch entry.engine {
        case .apple: true
        case .online: entry.configuration?.service != nil
        case .youdao: !youdaoUsesOfficialAPI || youdaoTranslationConfigured
        case .deepL: !deepLUsesOfficialAPI || deepLTranslationConfigured
        }
    }

    func shortcut(for action: HotKeyAction) -> HotKeyCombination {
        if action == .quickPanel { return HotKeyCombination(code: hotKeyCode, modifiers: hotKeyModifiers, label: hotKeyLabel) }
        if HotKeyAction.translationActions.contains(action) { return translationShortcuts[action.rawValue] ?? action.defaultShortcut }
        return captureShortcuts[action.rawValue] ?? action.defaultShortcut
    }

    func setShortcut(_ shortcut: HotKeyCombination, for action: HotKeyAction) {
        if action == .quickPanel {
            hotKeyCode = shortcut.code
            hotKeyModifiers = shortcut.modifiers
            hotKeyLabel = shortcut.label
        } else if HotKeyAction.translationActions.contains(action) {
            translationShortcuts[action.rawValue] = shortcut
        } else {
            captureShortcuts[action.rawValue] = shortcut
        }
    }
}
