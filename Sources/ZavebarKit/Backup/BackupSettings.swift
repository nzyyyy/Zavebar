import AppKit
import UniformTypeIdentifiers

extension BackupError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .invalid: uiText("备份损坏、缺少附件或版本不兼容。", "The backup is damaged, incomplete or incompatible.")
        case .password: uiText("密码错误或加密备份损坏。", "Incorrect password or damaged encrypted backup.")
        case .space: uiText("磁盘空间不足或备份过大。", "Insufficient disk space or backup too large.")
        case .busy: uiText("无法独占内容库，请检查是否有其他 Zavebar 实例正在运行。", "Can’t lock the library. Check for another running copy of Zavebar.")
        }
    }
}

extension NativeSettingsController {
    private var backupType: UTType { UTType(filenameExtension: "zavebackup") ?? .data }

    private func workFolder() throws -> URL {
        let root = controller.store.directory.appendingPathComponent(".backup-work")
        try BackupArchive.makeFolder(root)
        guard root.isLocalItem(.typeDirectory) else { throw BackupError.invalid }
        return root.appendingPathComponent(UUID().uuidString)
    }

    func backupLibrary() async {
        guard backupActivity == nil else { return }
        errorMessage = nil
        let panel = NSSavePanel()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        panel.nameFieldStringValue = "Zavebar-" + formatter.string(from: .now) + ".zavebackup"
        panel.allowedContentTypes = [backupType]
        panel.message = uiText("包含历史、便签和图片，不含保险箱和外部文件。密码留空将以明文保存。忘记密码无法找回。",
                               "Includes history, notes and images. Excludes the vault and external files. Leave blank for an unencrypted backup. Lost passwords cannot be recovered.")
        let key = NSSecureTextField(), confirm = NSSecureTextField()
        key.setAccessibilityLabel(uiText("备份密码", "Backup password"))
        confirm.setAccessibilityLabel(uiText("确认密码", "Confirm password"))
        key.placeholderString = uiText("备份密码（可选）", "Backup password (optional)")
        confirm.placeholderString = uiText("再次输入密码", "Confirm password")
        let stack = NSStackView(views: [key, confirm])
        stack.orientation = .vertical
        stack.alignment = .width
        stack.frame = NSRect(x: 0, y: 0, width: 310, height: 60)
        panel.accessoryView = stack
        guard await panel.beginSheetModal(for: window) == .OK, let url = panel.url else { return }
        guard key.stringValue == confirm.stringValue else {
            errorMessage = uiText("两次输入的密码不一致。", "Passwords don’t match.")
            return
        }
        guard !url.resolvingSymlinksInPath().path.hasPrefix(controller.store.directory.resolvingSymlinksInPath().path + "/") else {
            errorMessage = uiText("请将备份保存到内容库以外的位置。", "Choose a location outside the library.")
            return
        }
        let password = key.stringValue.isEmpty ? nil : key.stringValue
        backupActivity = uiText("正在备份…", "Backing up…")
        defer { backupActivity = nil }
        do {
            guard controller.flushNoteEditors() else { throw CocoaError(.fileWriteUnknown) }
            let folder = try workFolder()
            defer { try? FileManager.default.removeItem(at: folder) }
            let snapshot = try LibraryBackup(store: controller.store, layout: controller.desktopNotes.panels.values.map(\.state), folder: folder)
            try await Task.detached(priority: .utility) { try snapshot.write(to: url, password: password) }.value
            controller.store.notify(uiText("备份完成", "Backup complete"), level: .success, surface: .settings)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch { errorMessage = error.localizedDescription }
    }

    func restoreLibrary(previous: Bool = false) async {
        guard backupActivity == nil else { return }
        errorMessage = nil
        backupActivity = uiText("正在检查备份…", "Checking backup…")
        defer { backupActivity = nil }
        do {
            let stage = try workFolder()
            defer { try? FileManager.default.removeItem(at: stage) }
            let store = controller.store
            let count: Int
            let expired: Int
            let info: String
            if previous {
                let restore = LibraryRestore(root: store.directory)
                try await Task.detached(priority: .utility) { try restore.stagePrevious(in: stage) }.value
                try Data().write(to: stage.appendingPathComponent(".review-retention"))
                let copy = try LibraryStore(directory: stage, settings: store.settings)
                count = copy.records.count
                expired = RetentionPolicy.removals(in: copy.records, limits: store.settings.limits, now: .now).count
                info = uiText("恢复前的内容库 · \(count) 条记录", "Previous library · \(count) records")
            } else {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [backupType]
                guard await panel.beginSheetModal(for: window) == .OK, let url = panel.url else { return }
                let password: String?
                if try BackupArchive.encrypted(url) {
                    let prompt = NSAlert()
                    prompt.messageText = uiText("输入备份密码", "Enter backup password")
                    let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
                    field.setAccessibilityLabel(uiText("备份密码", "Backup password"))
                    prompt.accessoryView = field
                    prompt.window.initialFirstResponder = field
                    prompt.addButton(withTitle: uiText("继续", "Continue"))
                    prompt.addButton(withTitle: uiText("取消", "Cancel"))
                    guard await prompt.beginSheetModal(for: window) == .alertFirstButtonReturn else { return }
                    password = field.stringValue
                } else { password = nil }
                let limits = store.settings.limits
                let result = try await Task.detached(priority: .utility) {
                    try LibraryBackup.prepare(url, password: password, in: stage, limits: limits)
                }.value
                let summary = result.0
                count = summary.recordCount
                expired = result.1
                let size = ByteCountFormatter.string(fromByteCount: summary.totalBytes, countStyle: .file)
                info = summary.createdAt.formatted() + "\n" + uiText("\(count) 条记录，含 \(summary.noteCount) 条便签", "\(count) records including \(summary.noteCount) notes") + " · " + size
            }
            guard window.isVisible else { return }
            let alert = NSAlert()
            alert.messageText = uiText("替换当前内容库？", "Replace the current library?")
            alert.informativeText = info + "\n\n" + uiText("仅保留本次替换前的本地副本，副本未加密。恢复后自动清理将暂停，直到你应用保留规则。当前规则会清理 \(expired) 条记录。",
                "Only the latest pre-restore copy is kept locally, unencrypted. Automatic cleanup pauses until you apply retention settings. Current limits would remove \(expired) records.")
            alert.addButton(withTitle: uiText("取消", "Cancel"))
            alert.addButton(withTitle: uiText("恢复并重新启动", "Restore and Restart")).hasDestructiveAction = true
            guard await alert.beginSheetModal(for: window) == .alertSecondButtonReturn else { return }
            controller.onRestore?(stage, count)
        } catch { errorMessage = error.localizedDescription }
    }
}
