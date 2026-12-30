import AppKit
import Quartz
import UniformTypeIdentifiers

extension AppController {
    private func presentFilePanel(_ picker: NSSavePanel, origin: OperationOrigin,
                                  completion: @escaping @MainActor (NSApplication.ModalResponse) -> Void) {
        let parent = origin == .quickPanel ? quickHost?.panel : origin == .manager ? windows.mainWindow : nil
        NSApp.activate()
        if let parent, parent.isVisible {
            guard parent.attachedSheet == nil else { return }
            picker.beginSheetModal(for: parent, completionHandler: completion)
        } else {
            picker.begin(completionHandler: completion)
        }
    }

    func chooseFiles(origin: OperationOrigin = .background) {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = true
        picker.allowsMultipleSelection = true
        picker.prompt = uiText("添加", "Add")
        presentFilePanel(picker, origin: origin) { [weak self] result in
            if result == .OK { _ = self?.addFiles(picker.urls, origin: origin) }
        }
    }

    @discardableResult
    func addFiles(_ urls: [URL], favorite: Bool = false, origin: OperationOrigin = .background) -> Bool {
        guard (origin == .quickPanel ? finishQuickEditing() : finishLibraryDraft()) else { return false }
        guard let record = actions.addFiles(urls, favorite: favorite, surface: origin == .quickPanel ? .quick : .library) else {
            if origin == .quickPanel { showQuickPanel() }
            return false
        }
        revealCollected(record, favorite: favorite, origin: origin)
        return true
    }

    private func revealCollected(_ record: LibraryRecord, favorite: Bool, origin: OperationOrigin) {
        switch origin {
        case .quickPanel:
            quickFilter = favorite ? .favorites : .collection
            quickQuery = ""
            quickDetailID = nil
            quickSelection = nil
            showQuickPanel()
        case .manager, .background:
            if origin == .manager { showManager() }
            mainFilter = favorite ? .favorites : .collection
            mainOptions = .init()
            mainQuery = ""
            mainSelection = record.id
        }
    }

    static let libraryDropTypes: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff, .init(UTType.jpeg.identifier)]

    func acceptLibraryDrop(_ pasteboard: NSPasteboard, isLocal: Bool, favorite: Bool = false, origin: OperationOrigin) -> Bool {
        guard !isLocal, pasteboard.availableType(from: Self.libraryDropTypes) != nil else { return false }
        let surface: LibraryNotice.Surface = origin == .quickPanel ? .quick : .library
        do {
            switch try ClipboardMonitor.read(from: pasteboard) {
            case .files(let urls):
                return addFiles(urls, favorite: favorite, origin: origin)
            case .image(let data):
                guard origin == .quickPanel ? finishQuickEditing() : finishLibraryDraft() else { return false }
                let image = try store.collect(.image(data), favorite: favorite)
                store.notify(uiText("已收纳图片", "Image added to Shelf"), level: .success, surface: surface)
                revealCollected(image, favorite: favorite, origin: origin)
                return true
            default: return false
            }
        } catch {
            store.notify(error.localizedDescription, surface: surface)
            return false
        }
    }

    func pasteFiles(origin: OperationOrigin = .background) {
        guard let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else {
            store.notify(uiText("剪贴板中没有文件。", "No files on the clipboard."), level: .warning)
            return
        }
        addFiles(urls, origin: origin)
    }

    func relocate(_ record: LibraryRecord, reference: FileReference, origin: OperationOrigin = .manager) {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = true
        picker.prompt = uiText("重新关联", "Relink")
        picker.message = reference.name
        presentFilePanel(picker, origin: origin) { [weak self] result in
            guard result == .OK, let url = picker.url else { return }
            guard record.deletedAt == nil, record.references.contains(where: { $0.id == reference.id && $0.path == reference.path }) else { return }
            self?.actions.relocate(record, referenceID: reference.id, to: url)
        }
    }

    func openFile(_ record: LibraryRecord) {
        actions.openFile(record)
    }

    func revealFile(_ record: LibraryRecord) {
        actions.revealFile(record)
    }

    func canPreview(_ record: LibraryRecord) -> Bool {
        actions.canPreview(record)
    }

    func previewItemURLs(for record: LibraryRecord) throws -> [URL] {
        try actions.previewItemURLs(for: record)
    }

    func preview(_ record: LibraryRecord, origin: OperationOrigin = .manager) {
        guard canPreview(record) else { return }
        do { presentPreview(try previewItemURLs(for: record), origin: origin) }
        catch { store.report(error, record: record) }
    }

    func previewNoteAttachment(_ record: LibraryRecord, attachmentID: UUID, origin: OperationOrigin) {
        guard record.kind == .note, record.deletedAt == nil, let data = record.noteDocumentData,
              let document = try? NoteDocument.decode(data), let image = document.image(id: attachmentID) else { return }
        do {
            let url = try store.noteAttachmentURL(for: record, image: image)
            guard FileManager.default.fileExists(atPath: url.path) else { throw LibraryError.missingImage }
            presentNotePreview(record, image: image)
        } catch { store.report(error, record: record) }
    }

    private func presentNotePreview(_ record: LibraryRecord, image: NoteImageMetadata) {
        windows.presentNotePreview(record, image: image)
    }

    func presentPreview(_ urls: [URL], origin: OperationOrigin) {
        windows.previewURLs = urls
        temporaryContent.previewURLs = urls
        NSApp.activate()
        guard let previewPanel = QLPreviewPanel.shared() else { return }
        // Keep the originating window in the responder chain until Quick Look takes control.
        previewPanel.updateController()
        previewPanel.dataSource = self
        previewPanel.delegate = self
        previewPanel.reloadData()
        previewPanel.makeKeyAndOrderFront(nil)
        if origin == .quickPanel, !isPinned { closeQuickPanel(returnFocus: false) }
    }

    func pinRecord(_ record: LibraryRecord) throws {
        guard store.records.contains(where: { $0 === record }), record.deletedAt == nil, !captureTools.isSelecting else {
            throw AppActionError.invalidRequest
        }
        do {
            let content: ClipboardPayload
            switch record.kind {
            case .text: content = .text(record.body)
            case .image: content = .image(try store.imageData(for: record))
            case .files: content = .files(try store.readableFiles(for: record))
            case .todo:
                todoWindows.show(record.id)
                return
            case .note: throw AppActionError.invalidRequest
            }
            try captureTools.pins.open(content, sourceID: record.id)
        } catch let error as AppActionError { throw error }
        catch { store.report(error, record: record) }
    }

    func saveImage(_ record: LibraryRecord, origin: OperationOrigin) {
        guard record.kind == .image, record.deletedAt == nil else { return }
        do {
            guard let imageURL = store.imageURL(for: record) else { throw LibraryError.missingImage }
            let metadata = try ImageContent.metadata(at: imageURL)
            let picker = NSSavePanel()
            picker.nameFieldStringValue = uiText("图片.", "Image.") + metadata.fileExtension
            if let type = UTType(metadata.typeIdentifier) { picker.allowedContentTypes = [type] }
            picker.prompt = uiText("导出", "Export")
            presentFilePanel(picker, origin: origin) { [weak self] result in
                guard let self, result == .OK, let url = picker.url else { return }
                let surface: LibraryNotice.Surface = origin == .quickPanel ? .quick : .library
                do {
                    try self.actions.exportImage(record, to: url)
                    self.store.notify(uiText("图片已导出", "Image exported"), level: .success, surface: surface)
                } catch { self.store.notify(uiText("图片导出失败：\(error.localizedDescription)", "Image export failed: \(error.localizedDescription)"), surface: surface) }
            }
        } catch { store.notify(error.localizedDescription) }
    }

    func draggingWriters(for record: LibraryRecord) throws -> [NSPasteboardWriting] {
        try actions.draggingWriters(for: record)
    }

    func setFavorite(_ ids: Set<UUID>, _ value: Bool, origin: OperationOrigin) {
        setFlag(.favorite, ids: ids, value: value, origin: origin)
    }

    func setFlag(_ flag: LibraryStore.Flag, ids: Set<UUID>, value: Bool, origin: OperationOrigin) {
        if !value {
            let removals = store.removalsAfterClearing(flag, ids: ids)
            if !removals.isEmpty {
                pendingDeletion = DeleteRequest(origin: origin, ids: removals, permanentIDs: removals,
                                                includesFiles: false, clearing: (flag, ids))
                return
            }
        }
        store.setFlag(flag, ids: ids, value: value)
    }

    func requestDeletion(of records: [LibraryRecord], origin: OperationOrigin) {
        let selected = Set(records.filter { $0.deletedAt == nil }.map(\.id))
        let expanded = store.todoTree.includingDescendants(selected)
        let active = store.records.filter { expanded.contains($0.id) && $0.deletedAt == nil }
        guard !active.isEmpty else { return }
        let permanentIDs = Set(active.filter { !$0.isProtected }.map(\.id))
        if permanentIDs.isEmpty, active.count == 1 {
            deleteRecords([active[0].id], recoverable: true, origin: origin)
            return
        }
        pendingDeletion = DeleteRequest(origin: origin, ids: expanded, permanentIDs: permanentIDs,
                                        includesFiles: active.contains { $0.kind == .files },
                                        childIDs: expanded.subtracting(selected))
    }

    func confirmPendingDeletion() {
        guard let request = pendingDeletion else { return }
        pendingDeletion = nil
        if let clearing = request.clearing {
            store.setFlag(clearing.flag, ids: clearing.ids, value: false, confirmedRemovals: request.permanentIDs)
            return
        }
        let selected = request.ids.subtracting(request.childIDs)
        let expanded = store.todoTree.includingDescendants(selected)
        let active = store.records.filter { expanded.contains($0.id) && $0.deletedAt == nil }
        let permanent = Set(active.filter { !$0.isProtected }.map(\.id))
        guard Set(active.map(\.id)) == request.ids, permanent == request.permanentIDs else {
            guard !active.isEmpty else {
                store.notify(uiText("所选记录已移除。", "The selected record was removed."), level: .warning, surface: request.origin == .quickPanel ? .quick : .library)
                return
            }
            let updated = DeleteRequest(origin: request.origin, ids: Set(active.map(\.id)), permanentIDs: permanent,
                                        includesFiles: active.contains { $0.kind == .files },
                                        childIDs: expanded.subtracting(selected), changed: true)
            // Wait until SwiftUI has dismissed the previous alert.
            DispatchQueue.main.async { [weak self] in
                if self?.pendingDeletion == nil { self?.pendingDeletion = updated }
            }
            return
        }
        deleteRecords(request.ids, recoverable: permanent.isEmpty, origin: request.origin)
    }

    private func deleteRecords(_ ids: Set<UUID>, recoverable: Bool, origin: OperationOrigin) {
        let now = Date.now
        let target: LibraryNotice.Surface = origin == .background ? store.currentSurface() : origin == .quickPanel ? .quick : .library
        guard store.delete(ids, now: now) else { return }
        if recoverable {
            store.notify(uiText("已移到最近删除，保留 \(HistoryLimits.trashDays) 天", "Moved to Recently Deleted for \(HistoryLimits.trashDays) days"), level: .success,
                         action: .undoDelete(ids, now), surface: target)
        } else {
            store.notify(uiText("已删除 \(ids.count) 条记录", "Deleted \(englishCount(ids.count, "record"))"), level: .success, surface: target)
        }
    }

    func handleNotice(_ notice: LibraryNotice) {
        let visible = notice.level == .success ? store.toast(for: notice.surface) : store.notice(for: notice.surface)
        guard visible?.id == notice.id else { return }
        switch notice.action {
        case .retrySave:
            let saved: Bool
            switch notice.surface {
            case .quick: saved = finishQuickEditing()
            case .editor: saved = windows.finishNoteEditorEditing()
            case let .desktop(id): saved = desktopNotes.panels[id]?.inputHost.finishEditing() ?? store.flush()
            case .library: saved = finishLibraryDraft() && store.flush()
            case .settings, .todoDesktop: saved = store.flush()
            }
            if saved { store.clearNotice(notice) }
        case let .relocate(id, referenceID):
            guard let record = store.records.first(where: { $0.id == id && $0.deletedAt == nil }),
                  let reference = record.references.first(where: { $0.id == referenceID }) else { return }
            relocate(record, reference: reference, origin: notice.surface == .quick ? .quickPanel : .manager)
        case let .undoTodo(ids, date):
            if store.undoTodo(ids, date: date) { store.clearNotice(notice) }
        case let .undoDelete(ids, date):
            let valid = store.records.filter { ids.contains($0.id) && $0.deletedAt == date }
            guard valid.count == ids.count else {
                store.clearNotice(notice)
                store.notify(uiText("记录状态已变化，请在最近删除中查看。", "Record changed. Check Recently Deleted."), level: .warning, surface: notice.surface)
                return
            }
            if store.restore(ids) { store.clearNotice(notice) }
        case let .viewConflict(id):
            guard let draft = store.records.first(where: { $0.id == id && $0.deletedAt == nil }) else {
                store.clearNotice(notice)
                return
            }
            openNoteEditor(draft)
            if windows.noteEditorID == id { store.clearNotice(notice) }
        case nil: break
        }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { windows.previewURLs.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { windows.previewURLs[index] as NSURL }

    nonisolated override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        MainActor.assumeIsolated { !windows.previewURLs.isEmpty }
    }

    nonisolated override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { panel.dataSource = self; panel.delegate = self }
    }

    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = nil
            panel.delegate = nil
            windows.previewURLs = []
            temporaryContent.previewURLs = []
        }
    }
}
