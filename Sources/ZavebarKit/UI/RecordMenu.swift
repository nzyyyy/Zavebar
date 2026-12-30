import AppKit

/// Freeze the scope and labels together while NSMenu runs its tracking loop.
struct LibraryBatch: Equatable {
    let ids: Set<UUID>
    let pinned: Set<UUID>
    let favorites: Set<UUID>
    let permanent: Set<UUID>
    let trash: Bool
    let canQueue: Bool

    init(_ records: [LibraryRecord], trash: Bool) {
        ids = Set(records.map(\.id))
        pinned = Set(records.filter { $0.pinnedAt != nil }.map(\.id))
        favorites = Set(records.filter(\.isFavorite).map(\.id))
        permanent = Set(records.filter { !$0.isProtected }.map(\.id))
        self.trash = trash
        canQueue = !trash && records.allSatisfy { $0.kind == .text && $0.deletedAt == nil }
    }

    var pinTitle: String {
        if pinned == ids { return uiText("取消置顶 \(ids.count) 项", "Unpin (\(ids.count))") }
        let count = ids.count - pinned.count
        return uiText("置顶 \(count) 项", "Pin to Top (\(count))")
    }

    var actionTitle: String {
        if trash { return uiText("恢复 \(ids.count) 项", "Restore (\(ids.count))") }
        if favorites == ids { return uiText("取消收藏 \(ids.count) 项", "Unfavorite (\(ids.count))") }
        if favorites.isEmpty { return uiText("收藏 \(ids.count) 项", "Favorite (\(ids.count))") }
        return uiText("收藏剩余 \(ids.count - favorites.count) 项", "Favorite Remaining (\(ids.count - favorites.count))")
    }

    var deleteTitle: String {
        if trash { return uiText("永久删除 \(ids.count) 项…", "Delete Permanently (\(ids.count))…") }
        if permanent.isEmpty { return uiText("移到最近删除（\(ids.count) 项）…", "Move to Recently Deleted (\(ids.count))…") }
        if permanent == ids { return uiText("永久删除 \(ids.count) 项…", "Delete Permanently (\(ids.count))…") }
        return uiText("删除 \(ids.count) 项…", "Delete (\(ids.count))…")
    }
}

@MainActor
final class RecordMenu: NSObject {
    enum Command: String {
        case restore, delete, copy, newTodo, convert, star, enqueue, pinToTop
        case preview = "open-preview", pin = "pin-record", save = "save-image", index = "index-image"
        case open = "open-file", reveal = "reveal-file", path = "copy-path"
        case edit = "open-native-note", desktop = "desktop-note"
    }
    private var command: Command?

    func chooseCommand(for record: LibraryRecord) -> Command? {
        chooseCommand(in: makeMenu(for: record))
    }

    func chooseCommand(in menu: NSMenu) -> Command? {
        command = nil
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        return command
    }

    func makeMenu(for record: LibraryRecord) -> NSMenu { makeMenu(single: record, batch: nil) }

    func makeMenu(for batch: LibraryBatch) -> NSMenu { makeMenu(single: nil, batch: batch) }

    private func makeMenu(single: LibraryRecord?, batch: LibraryBatch?) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ command: Command) {
            let item = menu.addItem(withTitle: title, action: #selector(choose(_:)), keyEquivalent: "")
            if command == .pinToTop { item.image = FoldIcon.image("pin", size: 16) }
            if command == .pin || command == .desktop { item.image = FoldIcon.image("desktop.pin", size: 16) }
            item.target = self
            item.representedObject = command.rawValue
        }
        if let batch {
            menu.addItem(withTitle: uiText("已选择 \(batch.ids.count) 项", "Selected: \(batch.ids.count)"), action: nil, keyEquivalent: "").isEnabled = false
            menu.addItem(.separator())
            if batch.canQueue { add(uiText("加入粘贴队列", "Add to Paste Queue"), .enqueue) }
            if !batch.trash { add(batch.pinTitle, .pinToTop) }
            add(batch.actionTitle, batch.trash ? .restore : .star)
            menu.addItem(.separator())
            add(batch.deleteTitle, .delete)
            return menu
        }
        guard let record = single else { return menu }
        if record.deletedAt != nil {
            add(uiText("恢复", "Restore"), .restore)
            add(uiText("永久删除…", "Delete Permanently…"), .delete)
            return menu
        }
        if record.kind != .note && record.kind != .todo {
            add(uiText("复制", "Copy"), .copy)
            add(uiText("快速查看", "Quick Look"), .preview)
            add(uiText("贴到桌面", "Pin to Desktop"), .pin)
        }
        if record.kind == .text || record.kind == .note { add(uiText("添加到待办…", "Add to Tasks…"), .newTodo) }
        switch record.kind {
        case .todo:
            add(uiText("复制", "Copy"), .copy)
            add(uiText("贴到桌面", "Pin to Desktop"), .pin)
        case .text:
            add(uiText("加入粘贴队列", "Add to Paste Queue"), .enqueue)
            add(uiText("转为便签", "Convert to Note"), .convert)
        case .image:
            add(uiText("图片另存为…", "Save Image As…"), .save)
            add(record.ocrStateRaw == nil ? uiText("识别文字并加入搜索", "Recognize and Index Text") : uiText("重新识别文字", "Recognize Text Again"), .index)
        case .files:
            add(uiText("打开", "Open"), .open)
            add(uiText("Finder 中显示", "Show in Finder"), .reveal)
            add(uiText("复制路径", "Copy Path"), .path)
        case .note:
            add(uiText("复制正文", "Copy Body"), .copy)
            menu.items.last?.isEnabled = !record.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            add(uiText("编辑便签", "Edit Note"), .edit)
            add(uiText("贴到桌面", "Pin to Desktop"), .desktop)
        }
        menu.addItem(.separator())
        add(record.pinnedAt == nil ? uiText("置顶", "Pin to Top") : uiText("取消置顶", "Unpin"), .pinToTop)
        add(record.isFavorite ? uiText("取消收藏", "Unfavorite") : uiText("收藏", "Favorite"), .star)
        add(record.isProtected ? uiText("移到最近删除", "Move to Recently Deleted") : uiText("永久删除…", "Delete Permanently…"), .delete)
        return menu
    }

    @objc private func choose(_ sender: NSMenuItem) {
        command = (sender.representedObject as? String).flatMap(Command.init(rawValue:))
    }
}
