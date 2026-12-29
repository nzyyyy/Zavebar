import AppleArchive
import CArchive
import CryptoKit
import Foundation
import System

enum BackupError: Error {
    case invalid, password, space, busy
}

struct BackupTodoGroup: Codable, Equatable, Sendable {
    let id: UUID
    let name: String
}

struct BackupManifest: Codable, Equatable, Sendable {
    var formatVersion = 1
    var todoGroups: [BackupTodoGroup]?
    var appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    var createdAt = Date()
    let recordCount: Int
    let noteCount: Int
    var files: [String: String] = [:]
    var totalBytes: Int64 = 0
}

enum BackupArchive {
    static var fm: FileManager { .default }
    static let maxBytes: Int64 = 256 << 30
    static let manifestName = "manifest.json"

    static func makeFolder(_ url: URL) throws {
        try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    static func checkSpace(_ bytes: Int64, at url: URL) throws {
        let free = try fm.attributesOfFileSystem(forPath: url.path)[.systemFreeSize] as? NSNumber
        guard bytes >= 0, bytes <= maxBytes, let free, bytes + (32 << 20) < free.int64Value else { throw BackupError.space }
    }

    static func encrypted(_ url: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let prefix = try handle.read(upToCount: 4)
        if prefix == Data("AEA1".utf8) { return true }
        guard prefix == Data([80, 75, 3, 4]) else { throw BackupError.invalid }
        return false
    }

    // The password protects the entire ZIP, including record counts and file names.
    static func crypt(_ input: URL, to output: URL, password: String, decrypt: Bool) throws {
        let size = try input.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        try checkSpace(Int64(size), at: output.deletingLastPathComponent())
        guard !password.isEmpty,
              let source = ArchiveByteStream.fileStream(path: FilePath(input.path), mode: .readOnly, options: [], permissions: []) else { throw BackupError.invalid }
        defer { try? source.close() }
        guard let target = ArchiveByteStream.fileStream(path: FilePath(output.path), mode: .writeOnly, options: [.create, .exclusiveCreate], permissions: [.ownerRead, .ownerWrite]) else { throw CocoaError(.fileWriteUnknown) }
        defer { try? target.close() }
        let profile = ArchiveEncryptionContext.Profile.hkdf_sha256_aesctr_hmac__scrypt__none
        if decrypt {
            guard let context = ArchiveEncryptionContext(from: source), context.profile == profile,
                  context.compressionAlgorithm == .none else { throw BackupError.invalid }
            try context.setPassword(password)
            guard let stream = ArchiveByteStream.decryptionStream(readingFrom: source, encryptionContext: context) else { throw BackupError.password }
            var buffer = [UInt8](repeating: 0, count: 1 << 20)
            var remaining = size
            do {
                while true {
                    let count = try buffer.withUnsafeMutableBytes { try stream.read(into: $0) }
                    if count == 0 { break }
                    guard count > 0, count <= remaining else { throw BackupError.invalid }
                    remaining -= count
                    let written = try buffer.withUnsafeBytes { try target.write(from: .init(rebasing: $0[..<count])) }
                    guard written == count else { throw CocoaError(.fileWriteUnknown) }
                }
                try stream.close()
            } catch { throw BackupError.password }
        } else {
            let context = ArchiveEncryptionContext(profile: profile, compressionAlgorithm: .none)
            try context.setPassword(password)
            guard let stream = ArchiveByteStream.encryptionStream(writingTo: target, encryptionContext: context) else { throw BackupError.invalid }
            let count = try ArchiveByteStream.process(readingFrom: source, writingTo: stream)
            try stream.close()
            guard count == size else { throw BackupError.invalid }
        }
    }

    static func pack(_ folder: URL, paths: Set<String>, summary: BackupManifest, to zip: URL) throws -> BackupManifest {
        guard let archive = archive_write_new() else { throw BackupError.invalid }
        defer { archive_write_free(archive) }
        guard archive_write_set_format_zip(archive) == 0, archive_write_open_filename(archive, zip.path) == 0 else { throw BackupError.invalid }
        var manifest = summary
        for name in paths.sorted() + [manifestName] {
            let url = folder.appendingPathComponent(name)
            if name == manifestName { try JSONEncoder().encode(manifest).write(to: url) }
            guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  let entry = archive_entry_new() else { throw BackupError.invalid }
            defer { archive_entry_free(entry) }
            archive_entry_set_pathname(entry, name)
            archive_entry_set_mode(entry, 0o100600)
            archive_entry_set_size(entry, Int64(size))
            guard archive_write_header(archive, entry) == 0 else { throw BackupError.invalid }
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            var hash = SHA256()
            while let data = try file.read(upToCount: 1 << 20), !data.isEmpty {
                hash.update(data: data)
                guard data.withUnsafeBytes({ archive_write_data(archive, $0.baseAddress, $0.count) }) == data.count else { throw CocoaError(.fileWriteUnknown) }
            }
            if name != manifestName {
                manifest.files[name] = Data(hash.finalize()).base64EncodedString()
                manifest.totalBytes += Int64(size)
            }
        }
        guard archive_write_close(archive) == 0 else { throw CocoaError(.fileWriteUnknown) }
        return manifest
    }

    static func validPath(_ name: String) -> Bool {
        guard name.utf8.count <= 128 else { return false }
        if ["records.jsonl", "desktop-notes.json", manifestName].contains(name) { return true }
        let parts = name.components(separatedBy: "/")
        guard let last = parts.last, last.count <= 64 else { return false }
        if parts.count == 3, parts[0] == "NoteAttachments", UUID(uuidString: parts[1]) != nil,
           NoteFile.validName(last) { return true }
        let file = last.components(separatedBy: ".")
        guard file.count == 2, UUID(uuidString: file[0]) != nil else { return false }
        if parts.count == 2 { return parts[0] == "Images" && file[1] == "image" }
        return parts.count == 3 && parts[0] == "NoteAttachments" && UUID(uuidString: parts[1]) != nil &&
            !file[1].isEmpty && file[1].allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    // A nil destination verifies the newly written archive without making another library copy.
    static func unpack(_ zip: URL, into folder: URL? = nil) throws -> BackupManifest {
        guard let archive = archive_read_new() else { throw BackupError.invalid }
        defer { archive_read_free(archive) }
        guard archive_read_support_format_zip_seekable(archive) == 0, archive_read_open_filename(archive, zip.path, 65536) == 0 else { throw BackupError.invalid }
        var hashes = [String: String]()
        var manifest: BackupManifest?
        var total: Int64 = 0
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        while true {
            var entry: OpaquePointer?
            let status = archive_read_next_header(archive, &entry)
            if status == 1 { break }
            guard status == 0, let entry, archive_entry_filetype(entry) == 0o100000, archive_entry_hardlink(entry) == nil,
                  let path = archive_entry_pathname(entry), let name = String(validatingCString: path), validPath(name),
                  hashes[name] == nil, manifest == nil, hashes.count <= 500_000 else { throw BackupError.invalid }
            let size = archive_entry_size(entry)
            let limit: Int64 = name == "records.jsonl" ? 16 << 30 : (name == manifestName ? 128 << 20 : 64 << 20)
            guard size >= 0, size <= limit, total + size <= maxBytes else { throw BackupError.invalid }
            var output: FileHandle?
            if let folder, name != manifestName {
                let url = folder.appendingPathComponent(name)
                try makeFolder(url.deletingLastPathComponent())
                try checkSpace(size, at: folder)
                try Data().write(to: url, options: .withoutOverwriting)
                output = try FileHandle(forWritingTo: url)
            }
            var hash = SHA256(), json = Data()
            var remaining = size
            while true {
                let count = buffer.withUnsafeMutableBytes { archive_read_data(archive, $0.baseAddress, $0.count) }
                if count == 0 { break }
                guard count > 0, count <= remaining else { throw BackupError.invalid }
                remaining -= Int64(count)
                let data = Data(buffer.prefix(count))
                if name == manifestName { json.append(data) }
                else { hash.update(data: data); try output?.write(contentsOf: data) }
            }
            try output?.close()
            guard remaining == 0 else { throw BackupError.invalid }
            if name == manifestName { manifest = try JSONDecoder().decode(BackupManifest.self, from: json) }
            else {
                total += size
                hashes[name] = Data(hash.finalize()).base64EncodedString()
            }
        }
        guard let manifest, (1...3).contains(manifest.formatVersion), manifest.files == hashes, manifest.totalBytes == total,
              hashes["records.jsonl"] != nil, hashes["desktop-notes.json"] != nil else { throw BackupError.invalid }
        return manifest
    }
}
