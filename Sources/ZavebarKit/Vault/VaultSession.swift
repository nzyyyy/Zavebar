import AppKit
import CryptoKit
import LocalAuthentication
import Observation
import UniformTypeIdentifiers

struct VaultAccess: Sendable {
    var verify: @MainActor @Sendable (LAContext) async throws -> Bool = { context in
        try await context.evaluatePolicy(.deviceOwnerAuthentication,
            localizedReason: uiText("访问 Zavebar 保险箱", "Access the Zavebar vault"))
    }
    var read: @Sendable (String) throws -> SymmetricKey? = VaultKeychain.read
    var add: @Sendable (VaultFile) throws -> Void = VaultKeychain.add
}

@MainActor @Observable
final class VaultSession {
    let url: URL
    let clipboard: ClipboardMonitor
    private let access: VaultAccess
    private(set) var file: VaultFile?
    private(set) var exists: Bool
    private(set) var busy = false
    private var attempt = UUID()
    @ObservationIgnored private var authentication: LAContext?
    @ObservationIgnored private var idle: Task<Void, Never>?
    @ObservationIgnored private var conceal: Task<Void, Never>?
    @ObservationIgnored private var feedback: Task<Void, Never>?
    @ObservationIgnored private var suspendedDraft: AES.GCM.SealedBox?
    var query = ""
    var selected: UUID?
    var draft: VaultEntry?
    var revealed: UUID?
    var copied: UUID?
    var error: String?
    var notice: String?
    var restoring: URL?
    var legacyPassword = ""
    private(set) var needsLegacyPassword = false
    private(set) var needsBackupKey = false

    init(controller: AppController, access: VaultAccess = .init()) {
        self.access = access
        url = controller.store.directory.appendingPathComponent("Vault.zavevault")
        exists = FileManager.default.fileExists(atPath: url.path)
        clipboard = controller.clipboard
    }

    var rows: [VaultEntry] {
        (file?.entries ?? []).filter { $0.matches(query) }.sorted { $0.pinned && !$1.pinned }
    }

    var current: VaultEntry? {
        let visible = rows
        return visible.first { $0.id == selected } ?? visible.first
    }

    func unlock(backupKeyURL: URL? = nil) async {
        guard !busy, file == nil || restoring != nil else { return }
        let token = attempt
        let target = restoring ?? url
        let importing = restoring != nil
        let creating = !exists && !importing
        let oldPassword = legacyPassword
        let access = access
        error = nil
        busy = true
        defer {
            if attempt == token {
                busy = false
                authentication = nil
                legacyPassword = ""
            }
        }
        do {
            try await authenticate()
            guard attempt == token else { return }
            let source = try await Task.detached(priority: .userInitiated) { () throws -> VaultFile? in
                if creating { return nil }
                let data = try VaultFile.read(target)
                return try VaultFile.open(data, restoring: importing, legacyPassword: oldPassword,
                                          backupKey: try backupKeyURL.map(VaultFile.read), lookup: access.read)
            }.value
            guard attempt == token else { return }
            if importing, var local = file, let source {
                try local.merge(source.entries, at: url)
                file = local
                show(uiText("已合并备份，保留本机条目", "Backup merged. Local items kept."))
            } else {
                let opened: VaultFile
                if let source, !source.isLegacy, !importing {
                    opened = source
                } else {
                    // Create the new key first. Never overwrite a vault that failed to open.
                    let replacement = try VaultFile.create(entries: source?.entries ?? [])
                    try await Task.detached(priority: .userInitiated) {
                        try access.add(replacement)
                        guard try access.read(replacement.keyID) == replacement.key else { throw VaultError.device }
                    }.value
                    guard token == attempt else { return }
                    if exists {
                        guard !importing, let source, source.isLegacy,
                              try VaultFile.read(url) == source.encrypted else { throw VaultError.changed }
                        try replacement.encrypted.write(to: url, options: .atomic)
                    } else {
                        try replacement.install(at: url)
                        exists = true
                    }
                    opened = replacement
                }
                file = opened
                if let suspendedDraft,
                   let data = try? AES.GCM.open(suspendedDraft, using: opened.key, authenticating: Data("draft".utf8)) {
                    draft = try? JSONDecoder().decode(VaultEntry.self, from: data)
                    selected = draft?.id
                }
                suspendedDraft = nil
            }
            resetImport()
            activity()
        } catch {
            guard attempt == token else { return }
            switch error {
            case VaultError.legacyPassword:
                if needsLegacyPassword { report(VaultError.legacyPassword) }
                needsLegacyPassword = true
            case VaultError.backupKey:
                if needsBackupKey { report(VaultError.backupKey) }
                needsBackupKey = true
            case let failure as LAError where [.userCancel, .systemCancel, .appCancel].contains(failure.code): break
            case is LAError: report(VaultError.device)
            default: report(error)
            }
        }
    }

    func resetImport() {
        legacyPassword = ""
        needsLegacyPassword = false
        needsBackupKey = false
        restoring = nil
        error = nil
    }

    private func authenticate() async throws {
        let context = LAContext()
        authentication = context
        guard try await access.verify(context) else { throw VaultError.device }
    }

    func activity() {
        guard file != nil else { return }
        idle?.cancel()
        idle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(300))
            if !Task.isCancelled { self?.lock() }
        }
    }

    func lock() {
        attempt = UUID()
        authentication?.invalidate()
        authentication = nil
        idle?.cancel()
        conceal?.cancel()
        feedback?.cancel()
        if let draft, let file, let data = try? JSONEncoder().encode(draft) {
            suspendedDraft = try? AES.GCM.seal(data, using: file.key, authenticating: Data("draft".utf8))
        }
        draft = nil
        file = nil
        busy = false
        resetImport()
        query = ""
        selected = nil
        revealed = nil
        copied = nil
        error = nil
        notice = nil
    }

    func select(_ id: UUID?) {
        guard draft == nil else { return }
        selected = id
        revealed = nil
        copied = nil
        error = nil
    }

    func navigate(by offset: Int) {
        let visible = rows
        guard draft == nil, !visible.isEmpty else { return }
        let index = visible.firstIndex { $0.id == selected } ?? 0
        select(visible[max(0, min(index + offset, visible.count - 1))].id)
    }

    func edit(_ entry: VaultEntry?) {
        revealed = nil
        error = nil
        draft = entry
    }

    func save(_ entry: VaultEntry) {
        guard var items = file?.entries else { return }
        if let index = items.firstIndex(where: { $0.id == entry.id }) {
            items[index] = entry
        } else {
            items.insert(entry, at: 0)
        }
        do {
            try file?.save(items, at: url)
            edit(nil)
            query = ""
            select(entry.id)
        } catch { report(error) }
    }

    func delete(_ id: UUID) {
        guard let items = file?.entries else { return }
        do {
            try file?.save(items.filter { $0.id != id }, at: url)
            edit(nil)
            select(nil)
        } catch { report(error) }
    }

    func toggleReveal(_ id: UUID) {
        conceal?.cancel()
        revealed = revealed == id ? nil : id
        guard revealed != nil else { return }
        conceal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { self?.revealed = nil }
        }
    }

    @discardableResult
    func copy(_ value: String, id: UUID? = nil) -> Bool {
        guard file != nil else { return false }
        do {
            try clipboard.copyVaultValue(value)
            copied = id
            show(uiText("已复制，30 秒后清除", "Copied. Clears in 30 seconds."))
            return true
        } catch {
            self.error = uiText("复制失败，请重试。", "Couldn’t copy. Try again.")
            return false
        }
    }

    private func show(_ message: String) {
        error = nil
        notice = message
        feedback?.cancel()
        feedback = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.notice = nil
            self?.copied = nil
        }
    }

    private func report(_ failure: Error) {
        error = (failure as? VaultError)?.localizedDescription ?? VaultError.storage.localizedDescription
    }

    func exportBackup(keyOnly: Bool = false) async {
        guard !busy, file != nil else { return }
        let token = attempt
        if keyOnly {
            busy = true
            defer { if attempt == token { busy = false; authentication = nil } }
            do { try await authenticate() }
            catch {
                if attempt == token { report(VaultError.device) }
                return
            }
            guard attempt == token else { return }
        }
        let panel = NSSavePanel()
        if let type = UTType(filenameExtension: keyOnly ? "zavekey" : "zavevault") {
            panel.allowedContentTypes = [type]
        }
        panel.nameFieldStringValue = keyOnly ? "Zavebar.zavekey" : "Zavebar-\(Date.now.ISO8601Format().prefix(10)).zavevault"
        panel.message = keyOnly
            ? uiText("持有密钥和备份即可读取全部条目。请将密钥与备份分开保管。", "Anyone with the key and backup can read every item. Store them separately.")
            : uiText("换机恢复还需单独导出备份密钥。", "Export the backup key separately to restore on another Mac.")
        guard panel.runModal() == .OK, let target = panel.url, let file else { return }
        do {
            guard !target.resolvingSymlinksInPath().path.hasPrefix(url.deletingLastPathComponent().resolvingSymlinksInPath().path + "/") else {
                error = uiText("请将备份保存到内容库以外的位置。", "Choose a location outside the library.")
                return
            }
            guard try VaultFile.read(url) == file.encrypted else { throw VaultError.changed }
            if keyOnly {
                let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                          appropriateFor: target, create: true)
                defer { try? FileManager.default.removeItem(at: folder) }
                let temp = folder.appendingPathComponent("backup.zavekey")
                guard FileManager.default.createFile(atPath: temp.path, contents: file.backupKeyData,
                                                     attributes: [.posixPermissions: 0o600]) else { throw VaultError.storage }
                if FileManager.default.fileExists(atPath: target.path) {
                    _ = try FileManager.default.replaceItemAt(target, withItemAt: temp, options: .usingNewMetadataOnly)
                } else {
                    try FileManager.default.moveItem(at: temp, to: target)
                }
                show(uiText("备份密钥已保存", "Backup key saved"))
            } else {
                try file.encryptedBackup().write(to: target, options: .atomic)
                show(uiText("加密备份已保存", "Encrypted backup saved"))
            }
        } catch { report(error) }
    }

    func chooseBackup() {
        let panel = NSOpenPanel()
        panel.message = uiText("选择 .zavevault 加密备份", "Choose an encrypted .zavevault backup")
        guard panel.runModal() == .OK, let source = panel.url, !exists || file != nil else { return }
        resetImport()
        restoring = source
    }
}
