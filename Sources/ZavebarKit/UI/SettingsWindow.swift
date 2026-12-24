import AppKit

enum SettingsPage: String {
    case general, history, privacy, imageOCR, capture, translate, appearance, permissions, permissionSetup
    case annotation, annotationGeneral, tools, style, behavior, palette, shortcuts
    case engines, engineDetail, addModel, editModel, credentials

    var parent: Self? {
        switch self {
        case .imageOCR: .history
        case .annotation: .capture
        case .annotationGeneral, .tools, .style, .behavior, .palette, .shortcuts: .annotation
        case .engines: .translate
        case .addModel, .engineDetail: .engines
        case .editModel, .credentials: .engineDetail
        default: nil
        }
    }
}

final class SettingsWindow: NSWindow {
    var goBack: (() -> Bool)?
    var handleScreenshot: ((NSEvent) -> Bool)?
    /// Native settings consume key presses while recording a shortcut, including Command combinations.
    var handleRecording: ((NSEvent) -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            if handleRecording?(event) == true { return }
            if handleScreenshot?(event) == true { return }
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, handleRecording?(event) == true { return true }
        if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command {
            if event.charactersIgnoringModifiers == "[", goBack?() == true { return true }
            if event.charactersIgnoringModifiers == "w" { performClose(nil); return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}

extension AppController {
    /// 两个设置宿主使用相同规则。确认期间剪贴板或收藏状态可能改变。
    func applyHistory(days: Int?, count: Int?, megabytes: Int?, in window: NSWindow) async throws -> Bool {
        guard let days, (1...3650).contains(days),
              let count, (1...100_000).contains(count),
              let megabytes, (1...100_000).contains(megabytes) else { throw HistoryError.invalidLimits }
        guard window.isVisible, window.attachedSheet == nil else { return false }
        let limits = HistoryLimits(days: days, count: count, bytes: megabytes * 1_000_000)
        let ids = RetentionPolicy.removals(in: store.records, limits: limits, now: .now)
        if !ids.isEmpty {
            let alert = NSAlert()
            alert.messageText = uiText("永久删除 \(ids.count) 条记录？", "Permanently delete \(englishCount(ids.count, "record"))?")
            alert.informativeText = uiText("应用后将删除超出保留规则的历史和已过期的最近删除记录，包括对应的本地附件。此操作无法撤销，原始引用文件不受影响。", "Applying removes history beyond the retention limits and expired entries in Recently Deleted, including local attachments. This cannot be undone. Original files will be kept.")
            alert.addButton(withTitle: uiText("取消", "Cancel"))
            alert.addButton(withTitle: uiText("应用并永久删除", "Apply and Delete Permanently")).hasDestructiveAction = true
            guard await alert.beginSheetModal(for: window) == .alertSecondButtonReturn,
                  window.isVisible else { return false }
            guard RetentionPolicy.removals(in: store.records, limits: limits, now: .now) == ids
            else { throw HistoryError.changed }
            guard store.permanentlyDelete(store.records.filter { ids.contains($0.id) }) else { return false }
        }
        settings.historyDays = days
        settings.historyCount = count
        settings.historyMegabytes = megabytes
        try store.confirmRetention()
        return true
    }

    private enum HistoryError: LocalizedError {
        case invalidLimits, changed
        var errorDescription: String? {
            switch self {
            case .invalidLimits: uiText("请输入整数。保留天数为 1–3650，记录数和容量（MB）为 1–100000。", "Use whole numbers. Days must be 1–3650, records and capacity (MB) 1–100000.")
            case .changed: uiText("待删除记录已变化，请重新应用并确认。", "Records to delete changed. Apply and confirm again.")
            }
        }
    }
}
