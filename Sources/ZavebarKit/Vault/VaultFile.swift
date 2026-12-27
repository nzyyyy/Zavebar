import CommonCrypto
import CryptoKit
import Foundation
import Security

enum VaultError: LocalizedError {
    case invalid, missing, unnamed, legacyPassword, backupKey, changed, storage, device, large

    var errorDescription: String? {
        switch self {
        case .invalid: uiText("无法解密，请检查文件和对应的密钥。", "Cannot decrypt. Check the file and its key.")
        case .missing: uiText("请填写名称和至少一个字段值。", "Enter a name and at least one field value.")
        case .unnamed: uiText("请填写字段或分组名称。", "Enter a field or group name.")
        case .legacyPassword: uiText("请输入旧版保险箱密码。", "Enter the password for the previous vault format.")
        case .backupKey: uiText("请选择对应的备份密钥文件。", "Select the matching backup key file.")
        case .changed: uiText("磁盘上的保险箱已变化，请锁定后重新打开。", "The vault changed on disk. Lock and reopen it.")
        case .storage: uiText("保险箱读写失败，请检查文件权限和磁盘空间。", "Vault read or write failed. Check file permissions and free space.")
        case .device: uiText("系统验证失败或无法访问本机钥匙串。", "Authentication failed or the local keychain is unavailable.")
        case .large: uiText("保险箱文件超过 16 MB。", "Vault exceeds 16 MB.")
        }
    }
}

/// Version 1 used a password. Version 2 uses a random key kept in the login keychain.
struct VaultFile: Sendable {
    private static let legacy = Data("ZaveVault1".utf8)
    private static let local = Data("ZaveVault2".utf8)
    private static let backup = Data("ZaveVaultB".utf8)
    private static let limit = 16 * 1024 * 1024
    private let header: Data
    let key: SymmetricKey
    private(set) var entries: [VaultEntry]
    private(set) var encrypted: Data

    var keyID: String { header.suffix(16).base64EncodedString() }

    var isLegacy: Bool { header.starts(with: Self.legacy) }

    private static func derive(_ password: String, salt: Data) throws -> SymmetricKey {
        let bytes = Array(password.utf8)
        guard !bytes.isEmpty else { throw VaultError.invalid }
        var output = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeBytes { input in
            salt.withUnsafeBytes { random in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), input.bindMemory(to: Int8.self).baseAddress,
                    input.count, random.bindMemory(to: UInt8.self).baseAddress, random.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &output, 32)
            }
        }
        guard status == kCCSuccess else { throw VaultError.storage }
        return SymmetricKey(data: output)
    }

    static func create(entries: [VaultEntry] = []) throws -> Self {
        let id = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        var file = Self(header: local + id, key: SymmetricKey(size: .bits256), entries: [], encrypted: Data())
        try file.seal(entries)
        return file
    }

    // A portable backup key must never grant access to the live vault.
    private static func backupKey(for key: SymmetricKey) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: key, info: backup, outputByteCount: 32)
    }

    var backupKeyData: Data {
        Self.backupKey(for: key).withUnsafeBytes { Data($0) }
    }

    func encryptedBackup() throws -> Data {
        var copy = Self(header: Self.backup + header.suffix(16), key: Self.backupKey(for: key),
                        entries: [], encrypted: Data())
        try copy.seal(entries)
        return copy.encrypted
    }

    static func read(_ url: URL) throws -> Data {
        guard url.isLocalItem(.typeRegular) else { throw VaultError.storage }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: limit + 1), data.count <= limit else { throw VaultError.invalid }
        return data
    }

    static func open(_ data: Data, restoring: Bool = false, legacyPassword: String = "",
                     backupKey: Data? = nil, lookup: (String) throws -> SymmetricKey?) throws -> Self {
        let offset = local.count + 16
        guard data.count >= offset + 28, data.count <= limit else { throw VaultError.invalid }
        let header = data.prefix(offset)
        let id = header.suffix(16)
        let key: SymmetricKey
        if header.starts(with: legacy) {
            if !legacyPassword.isEmpty {
                key = try derive(legacyPassword, salt: id)
            } else {
                guard let stored = try? lookup(id.base64EncodedString()) else { throw VaultError.legacyPassword }
                key = stored
            }
        } else if header.starts(with: local) {
            guard let stored = try lookup(id.base64EncodedString()) else { throw VaultError.device }
            key = stored
        } else if restoring && header.starts(with: backup) {
            if let backupKey {
                guard backupKey.count == 32 else { throw VaultError.backupKey }
                key = SymmetricKey(data: backupKey)
            } else {
                guard let stored = try? lookup(id.base64EncodedString()) else { throw VaultError.backupKey }
                key = Self.backupKey(for: stored)
            }
        } else {
            throw VaultError.invalid
        }
        do {
            let box = try AES.GCM.SealedBox(combined: data.dropFirst(offset))
            let plain = try AES.GCM.open(box, using: key, authenticating: header)
            var entries = try JSONDecoder().decode([VaultEntry].self, from: plain)
            guard Set(entries.map(\.id)).count == entries.count else { throw VaultError.invalid }
            for i in entries.indices {
                entries[i].restoreLegacyGroups()
                guard try entries[i].normalized() == entries[i] else { throw VaultError.invalid }
            }
            return Self(header: header, key: key, entries: entries, encrypted: data)
        } catch {
            if header.starts(with: legacy), legacyPassword.isEmpty { throw VaultError.legacyPassword }
            if header.starts(with: backup), backupKey == nil { throw VaultError.backupKey }
            throw VaultError.invalid
        }
    }

    private mutating func seal(_ items: [VaultEntry]) throws {
        let plain = try JSONEncoder().encode(items)
        guard plain.count + header.count + 28 <= Self.limit else { throw VaultError.large }
        let box = try AES.GCM.seal(plain, using: key, authenticating: header)
        guard let combined = box.combined else { throw VaultError.storage }
        encrypted = header + combined
        entries = items
    }

    func install(at url: URL) throws {
        try encrypted.write(to: url, options: .withoutOverwriting)
    }

    mutating func save(_ items: [VaultEntry], at url: URL) throws {
        var next = self
        try next.seal(try items.map { try $0.normalized() })
        guard try Self.read(url) == encrypted else { throw VaultError.changed }
        try next.encrypted.write(to: url, options: .atomic)
        self = next
    }

    /// Keep local edits and give conflicting restored entries their own identity.
    mutating func merge(_ restored: [VaultEntry], at url: URL) throws {
        var items = entries
        let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        for var item in restored {
            if let current = byID[item.id] {
                guard current != item else { continue }
                item.id = UUID()
                item.title += uiText("（恢复）", " (restored)")
                if items.contains(where: { $0.title == item.title && $0.fields == item.fields }) { continue }
            }
            items.append(item)
        }
        try save(items, at: url)
    }
}

/// Use the macOS login keychain, including for builds without a provisioning profile.
enum VaultKeychain {
    private static func query(_ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.nzyyyy.Zavebar.vault",
         kSecAttrAccount as String: id]
    }

    static func read(_ id: String) throws -> SymmetricKey? {
        var request = query(id)
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess,
              let data = result as? Data, data.count == 32 else { throw VaultError.device }
        return SymmetricKey(data: data)
    }

    static func add(_ file: VaultFile) throws {
        var request = query(file.keyID)
        request[kSecValueData as String] = file.key.withUnsafeBytes { Data($0) }
        guard SecItemAdd(request as CFDictionary, nil) == errSecSuccess else { throw VaultError.device }
    }
}
