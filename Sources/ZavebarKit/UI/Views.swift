import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct RecordDetailView: View {
    @Bindable var record: LibraryRecord
    let controller: AppController
    let origin: OperationOrigin
    var inputHost: (any NoteDetailHost)? = nil
    @State private var noteEditor = NoteEditorController()
    @Environment(\.workspaceTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                HStack { FoldIcon(record.kind.symbol); Text(record.kind == .files ? uiText("文件引用", "File Reference") : record.kind.label) }
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                if record.deletedAt != nil {
                    Button { controller.store.restore(record) } label: { HStack { FoldIcon("arrow.uturn.backward"); Text(uiText("恢复", "Restore")) } }
                    Button(role: .destructive) { (inputHost as? NativeLibraryController)?.delete([record.id]) } label: { FoldIcon("trash.slash") }
                        .help(uiText("永久删除", "Delete Permanently")).accessibilityLabel(uiText("永久删除", "Delete Permanently"))
                } else {
                    if record.kind == .note {
                        NoteTools(editor: noteEditor)
                    }
                    Button {
                        guard controller.finishLibraryDraft() else { return }
                        controller.setFavorite([record.id], !record.isFavorite, origin: origin)
                    } label: {
                        FoldIcon(record.isFavorite ? "star.fill" : "star")
                    }.help(record.isFavorite ? uiText("取消收藏", "Unfavorite") : uiText("收藏", "Favorite")).accessibilityLabel(record.isFavorite ? uiText("取消收藏", "Unfavorite") : uiText("收藏", "Favorite"))
                    if record.kind != .todo && record.kind != .note && record.kind != .files {
                        Button { controller.preview(record, origin: origin) } label: { FoldIcon("eye") }
                            .help(uiText("快速查看", "Quick Look")).accessibilityLabel(uiText("快速查看", "Quick Look"))
                    }
                    if record.kind == .text {
                        Button { controller.convertToNote(record, origin: origin) } label: { FoldIcon("note.text") }
                            .help(uiText("转为便签并保留原记录", "Convert to note and keep original")).accessibilityLabel(uiText("转为便签", "Convert to Note"))
                    }
                    if record.kind == .image {
                        Button { controller.saveImage(record, origin: origin) } label: { FoldIcon("square.and.arrow.down") }
                            .help(uiText("图片另存为", "Save Image As")).accessibilityLabel(uiText("图片另存为", "Save Image As"))
                    }
                    if record.kind == .todo {
                        Button { controller.setFlag(.pinned, ids: [record.id], value: record.pinnedAt == nil, origin: origin) } label: {
                            FoldIcon(record.pinnedAt == nil ? "pin" : "pin.fill")
                        }.accessibilityLabel(uiText("置顶", "Pin"))
                    }
                    if origin == .quickPanel, let host = controller.quickHost as? NativeQuickPanelController {
                        if record.kind == .note {
                            Button { host.perform(.desktop, id: record.id) } label: { FoldIcon("desktop.pin") }
                                .help(uiText("贴到桌面", "Pin to Desktop")).accessibilityLabel(uiText("贴到桌面", "Pin to Desktop"))
                            Button { host.perform(.edit, id: record.id) } label: { FoldIcon("square.and.pencil") }
                                .help(uiText("独立编辑", "Open in Editor")).accessibilityLabel(uiText("独立编辑", "Open in Editor"))
                        } else {
                            Button { host.perform(.pin, id: record.id) } label: { FoldIcon("desktop.pin") }
                                .help(uiText("贴到桌面", "Pin to Desktop")).accessibilityLabel(uiText("贴到桌面", "Pin to Desktop"))
                        }
                    } else if record.kind == .note {
                        Button { controller.showDesktopNote(record) } label: { FoldIcon("desktop.pin") }
                            .help(uiText("贴到桌面", "Pin to Desktop")).accessibilityLabel(uiText("贴到桌面", "Pin to Desktop"))
                        Button { controller.openNoteEditor(record) } label: { FoldIcon("square.and.pencil") }
                            .help(uiText("独立编辑", "Open in Editor")).accessibilityLabel(uiText("独立编辑", "Open in Editor"))
                    } else {
                        Button {
                            do { try controller.pinRecord(record) }
                            catch { controller.store.report(error, record: record) }
                        } label: { FoldIcon("desktop.pin") }
                            .help(uiText("贴到桌面", "Pin to Desktop")).accessibilityLabel(uiText("贴到桌面", "Pin to Desktop"))
                    }
                }
            }.buttonStyle(WorkspaceControlStyle()).padding(.horizontal, 17).padding(.vertical, 10)
            if let deletedAt = record.deletedAt {
                HStack {
                    FoldIcon("clock")
                    Text(uiText("保留至 ", "Keep until ") + "\(deletedAt.addingTimeInterval(Double(HistoryLimits.trashDays) * 86_400).formatted(date: .abbreviated, time: .omitted))")
                    Spacer()
                }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 24).padding(.top, 14)
            }
            detailContent.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            WorkspaceDivider()
            HStack(spacing: 8) {
                if record.deletedAt == nil {
                    Button(role: .destructive) { controller.requestDeletion(of: [record], origin: origin) } label: {
                        FoldIcon(record.isProtected ? "trash" : "trash.slash")
                    }.buttonStyle(WorkspaceControlStyle(recoverableDeletion: record.isProtected)).help(record.deletionTitle).accessibilityLabel(record.deletionTitle)
                }
                if record.kind != .image {
                    Text(record.kind == .todo ? record.createdAt : record.touchedAt, format: .dateTime.year().month().day().hour().minute()).lineLimit(1)
                }
                Spacer(minLength: 0)
                if record.kind == .image, record.deletedAt == nil {
                    let query = origin == .quickPanel ? controller.quickQuery : controller.mainQuery
                    if ImageOCRHit.make(record, query: query, selected: false, index: 0) == nil {
                        ImageTextActions(record: record, controller: controller, origin: origin, index: .constant(0))
                            .buttonStyle(WorkspaceControlStyle())
                            .background(theme.surface, in: RoundedRectangle(cornerRadius: 9))
                    }
                }
                if record.kind == .note || record.kind == .text { Text(uiText("\(record.body.count) 字", "Characters: \(record.body.count)")) }
                if record.deletedAt == nil && record.kind == .todo {
                    TodoCompletion(store: controller.store, record: record, primary: true)
                } else if record.deletedAt == nil && record.kind != .note {
                    let copied = controller.copiedRecordID == record.id && controller.copyOrigin == origin
                    Button { _ = controller.copy(record, origin: origin) } label: {
                        HStack {
                            FoldIcon(copied ? "checkmark" : "doc.on.doc").foregroundStyle(theme.highlight)
                            Text(copied ? uiText("已复制", "Copied") : uiText("复制", "Copy"))
                        }
                    }.buttonStyle(WorkspaceControlStyle(primary: true))
                }
            }.font(.system(size: 12)).foregroundStyle(theme.muted).padding(.horizontal, 20).padding(.vertical, 12)
        }
        .background(theme.canvas)
    }

    @ViewBuilder private var detailContent: some View {
        switch record.kind {
        case .todo:
            TodoDetail(controller: controller, record: record, origin: origin)
                .disabled(record.deletedAt != nil)
        case .note:
            PanelScrollView(margin: 24) {
                VStack(alignment: .leading, spacing: 16) {
                    Group {
                        if let inputHost {
                            QuickInput(controller: controller, note: record, prompt: uiText("标题", "Title"), origin: origin,
                                       getSearchValue: { "" }, onSearch: { _ in },
                                       onField: { [weak inputHost] field in inputHost?.titleField = field }).frame(height: 34)
                        } else {
                            TextField(uiText("标题", "Title"), text: Binding(get: { record.title }, set: { controller.store.updateNote(record, title: $0) })).textContentType(.zavebarNoteTitle)
                        }
                    }
                        .font(theme.titleFont(25)).foregroundStyle(theme.ink).textFieldStyle(.plain).disabled(record.deletedAt != nil)
                        .accessibilityLabel(uiText("便签标题", "Note title"))
                    RichNoteEditor(record: record, controller: controller, origin: origin, editor: noteEditor,
                                   onEditor: inputHost.map { host in { [weak host] textView in host?.editor = textView } })
                        .accessibilityLabel(uiText("便签正文", "Note body"))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 24)
            }
        case .text:
            PanelScrollView(margin: 24) {
                Text(record.body).font(.system(size: 16)).lineSpacing(6).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 24)
            }
        case .image:
            ImageDetailView(record: record, controller: controller, origin: origin).padding(.horizontal, origin == .manager ? 26 : 12)
        case .files:
            PanelScrollView(margin: 28) {
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(record.references) { reference in fileCard(reference) }
                    if record.deletedAt == nil {
                        HStack(spacing: 12) {
                            Button { controller.openFile(record) } label: { HStack { FoldIcon("arrow.up.right"); Text(uiText("打开", "Open")) } }
                                .buttonStyle(WorkspaceControlStyle(primary: true))
                            Button { controller.preview(record, origin: origin) } label: { HStack { FoldIcon("eye"); Text(uiText("快速查看", "Quick Look")) } }
                                .buttonStyle(WorkspaceControlStyle())
                        }
                        HStack(spacing: 16) {
                            Button(uiText("Finder 定位", "Reveal in Finder")) { controller.revealFile(record) }
                            Button(uiText("复制路径", "Copy Path")) { _ = controller.copy(record, pathsOnly: true, origin: origin) }
                        }.buttonStyle(.link).font(.caption)
                    }
                }.padding(.vertical, 28).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func fileCard(_ reference: FileReference) -> some View {
        let resolved = try? reference.resolved().url
        let available = resolved != nil
        let url = resolved ?? URL(fileURLWithPath: reference.path)
        let values = try? url.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey])
        let type = values?.contentType?.localizedDescription ?? (reference.isDirectory ? uiText("文件夹", "Folder") : uiText("文件", "File"))
        return VStack(alignment: .leading, spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable().scaledToFit().frame(width: 56, height: 56).padding(.vertical, 6)
            Text(reference.name).font(.system(size: 21, weight: .semibold)).textSelection(.enabled)
                .help(uiText("仅保存文件引用，不会移动或删除原文件。", "Only file references are saved. Original files won’t be moved or deleted."))
            HStack(spacing: 8) {
                Text(type)
                if let size = values?.fileSize {
                    Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                }
            }.font(.caption).foregroundStyle(.secondary)
            Text(reference.path).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if !available {
                Label { Text(uiText("找不到文件或暂时无法访问", "File missing or temporarily unavailable")) } icon: { FoldIcon("exclamationmark.circle") }.font(.caption).foregroundStyle(.orange)
            }
            if record.deletedAt == nil {
                Button(available ? uiText("更改关联…", "Relink…") : uiText("重新定位…", "Locate…")) { controller.relocate(record, reference: reference, origin: origin) }
                    .buttonStyle(.link).font(.caption)
            }
        }
        .padding(12)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.buttonRadius))
        .overlay { RoundedRectangle(cornerRadius: theme.buttonRadius).strokeBorder(theme.line).allowsHitTesting(false) }
    }
}

struct RichNoteEditor: NSViewRepresentable {
    struct Signature: Equatable {
        let documentData: Data?
        let body: String
        init(_ record: LibraryRecord) {
            documentData = record.noteDocumentData
            body = record.body
        }
    }

    let record: LibraryRecord
    let controller: AppController
    let origin: OperationOrigin
    let editor: NoteEditorController
    var onEditor: ((NoteTextView) -> Void)? = nil
    @Environment(\.workspaceTheme) private var theme

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var isLoading = false
        var lastSignature: Signature?
        func textView(_ textView: NSTextView, willDisplayToolTip tooltip: String, forCharacterAt index: Int) -> String? {
            guard let editor = textView as? NoteTextView, index < editor.content.length,
                  let tag = editor.content.attribute(.attachment, at: index, effectiveRange: nil) as? NoteFileAttachment else {
                return tooltip
            }
            let url = try? editor.store.noteFileURL(for: editor.record, file: tag.file)
            var details = [tag.file.name]
            switch tag.file {
            case .reference(let ref):
                details.append(uiText("引用", "Reference") + " · " + (url?.path ?? ref.path))
                if !ref.isDirectory, let size = try? url?.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                    details.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                }
            case .copy(_, _, let bytes):
                details.append(uiText("副本", "Copy") + " · " + ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
                if let url { details.append(url.path) }
            }
            if url == nil { details.append(uiText("文件不可用", "File unavailable")) }
            return details.joined(separator: "\n")
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isLoading, let editor = notification.object as? NoteTextView else { return }
            editor.updateSelectionTools()
        }

        func textDidChange(_ notification: Notification) {
            guard !isLoading, let textView = notification.object as? NoteTextView,
                  !textView.isLayingOut, !textView.isResizingImage else { return }
            textView.invalidateIntrinsicContentSize()
            if !textView.hasMarkedText() { textView.refreshTasks() }
            textView.commitDocument()
        }
        func load(_ textView: NoteTextView) {
            isLoading = true
            textView.reloadFromRecord()
            lastSignature = Signature(textView.record)
            textView.isEditable = textView.record.deletedAt == nil && !textView.documentLoadFailed
            isLoading = false
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NoteTextView {
        let textView = NoteTextView(frame: .zero)
        textView.store = controller.store
        textView.appController = controller
        textView.record = record
        textView.origin = origin
        textView.editorController = editor
        textView.noteCoordinator = context.coordinator
        textView.delegate = context.coordinator
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: 240, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainerInset = .zero
        textView.isRichText = true
        textView.importsGraphics = true
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.workspaceTheme = theme
        textView.setAccessibilityLabel(uiText("便签正文", "Note body"))
        textView.registerForDraggedTypes([.fileURL, .png, .tiff, .rtfd, .rtf, .string])
        editor.attach(textView)
        onEditor?(textView)
        context.coordinator.load(textView)
        return textView
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NoteTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: nsView.measuredHeight(forWidth: width))
    }

    func updateNSView(_ textView: NoteTextView, context: Context) {
        textView.workspaceTheme = theme
        textView.origin = origin
        editor.attach(textView)
        let signature = Signature(record)
        if textView.record !== record {
            textView.record = record
            context.coordinator.load(textView)
        } else if signature != context.coordinator.lastSignature, !textView.hasPendingEdit, !textView.hasMarkedText() {
            if textView.isResizingImage { textView.cancelImageResize() }
            if let data = record.noteDocumentData, let document = try? NoteDocument.decode(data),
               let current = try? NoteDocument(attributedString: textView.content), document.hasSameStructure(as: current) {
                textView.applyExternalRatios(document)
                context.coordinator.lastSignature = signature
            } else {
                context.coordinator.load(textView)
            }
        }
        textView.isEditable = record.deletedAt == nil && !textView.documentLoadFailed
    }
}

private enum NoteImageCorner {
    case topLeft, topRight, bottomLeft, bottomRight
    var horizontalDirection: CGFloat {
        switch self { case .topLeft, .bottomLeft: -1; case .topRight, .bottomRight: 1 }
    }
}

private enum NoteImageHandles {
    /// 画出来的手柄大小。
    static let visualSize: CGFloat = 10
    /// 命中区域比视觉手柄向外扩，指针更容易抓住。
    static let hitInset: CGFloat = 7

    static func rects(in frame: NSRect) -> [(NoteImageCorner, NSRect)] {
        let size = visualSize
        return [
            (.topLeft, NSRect(x: frame.minX - size / 2, y: frame.maxY - size / 2, width: size, height: size)),
            (.topRight, NSRect(x: frame.maxX - size / 2, y: frame.maxY - size / 2, width: size, height: size)),
            (.bottomLeft, NSRect(x: frame.minX - size / 2, y: frame.minY - size / 2, width: size, height: size)),
            (.bottomRight, NSRect(x: frame.maxX - size / 2, y: frame.minY - size / 2, width: size, height: size))
        ]
    }

    static func hitRects(in frame: NSRect) -> [(NoteImageCorner, NSRect)] {
        rects(in: frame).map { ($0.0, $0.1.insetBy(dx: -hitInset, dy: -hitInset)) }
    }
}

@MainActor
final class NoteEditorController {
    weak var textView: NoteTextView?
    func attach(_ textView: NoteTextView) { self.textView = textView }

    enum Insertion { case image, copy, reference, automatic }

    func pick(_ mode: Insertion, replacing: NSRange? = nil) {
        guard let textView, let window = textView.window, textView.isEditable else { return }
        let recordID = textView.record.id
        let selectedRange = replacing ?? textView.selectedRange
        let signature = RichNoteEditor.Signature(textView.record)
        let picker = NSOpenPanel()
        picker.canChooseDirectories = mode == .reference
        picker.canChooseFiles = true
        picker.allowsMultipleSelection = replacing == nil
        if mode == .image { picker.allowedContentTypes = [.image] }
        picker.prompt = uiText("插入", "Insert")
        picker.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated {
                guard response == .OK, let textView = self.textView,
                      textView.record.id == recordID, RichNoteEditor.Signature(textView.record) == signature else { return }
                textView.selectedRange = selectedRange
                window.makeFirstResponder(textView)
                _ = self.insert(urls: picker.urls, into: textView, mode: mode)
            }
        }
    }

    func insert(from pasteboard: NSPasteboard, at range: NSRange, into textView: NoteTextView, fileMode: Insertion = .automatic) -> Bool {
        guard textView.isEditable else { return false }
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            textView.selectedRange = range
            return insert(urls: urls, into: textView, mode: fileMode)
        }
        if pasteboard.data(forType: .rtfd) == nil, let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) {
            textView.selectedRange = range
            do { _ = try textView.insertImageData(data, originalName: uiText("粘贴的图片", "Pasted Image")) }
            catch { textView.store.notify(error.localizedDescription) }
            return true
        }
        if let data = pasteboard.data(forType: .rtfd), let richText = NSAttributedString(rtfd: data, documentAttributes: nil) {
            textView.selectedRange = range
            do { try textView.insertRichText(richText, replacing: range) }
            catch { textView.store.notify(error.localizedDescription) }
            return true
        }
        if let data = pasteboard.data(forType: .rtf), let richText = NSAttributedString(rtf: data, documentAttributes: nil) {
            textView.selectedRange = range
            do { try textView.insertRichText(richText, replacing: range) }
            catch { textView.store.notify(error.localizedDescription) }
            return true
        }
        return false
    }

    static func fileMode(for url: URL, requested: Insertion) -> Insertion {
        guard requested == .automatic else { return requested }
        return UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true ? .image : .reference
    }

    func insert(urls: [URL], into textView: NoteTextView, mode: Insertion) -> Bool {
        guard textView.isEditable, !textView.hasMarkedText() else { return false }
        let result = NSMutableAttributedString()
        do {
            for url in urls {
                let operation = Self.fileMode(for: url, requested: mode)
                var reference = operation == .reference || url.hasDirectoryPath || url.isLocalItem(.typeDirectory)
                if !reference, try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 > HistoryLimits.maximumItemBytes {
                    let alert = NSAlert()
                    alert.messageText = uiText("文件超过 20 MB，改为插入引用？", "File exceeds 20 MB. Insert a reference?")
                    alert.informativeText = url.lastPathComponent
                    alert.addButton(withTitle: uiText("插入引用", "Insert Reference"))
                    alert.addButton(withTitle: uiText("取消", "Cancel"))
                    guard alert.runModal() == .alertFirstButtonReturn else { return true }
                    reference = true
                }
                if !reference && operation == .image {
                    guard url.isLocalItem(.typeRegular) else { throw LibraryError.invalidFile }
                    let data = try Data(contentsOf: url, options: .mappedIfSafe)
                    result.append(try textView.makeImageAttributedString(data, originalName: url.lastPathComponent).1)
                } else {
                    let file = try textView.store.addNoteFile(to: textView.record, url: url, reference: reference)
                    result.append(NoteFileAttachment(file, width: textView.availableWidth).attributedTag)
                }
            }
            if result.length > 0 {
                let range = textView.selectedRange
                textView.replaceNoteContent(range, with: result)
                textView.highlightInsertedFiles(in: NSRange(location: range.location, length: result.length))
            }
        } catch { textView.store.notify(error.localizedDescription) }
        return true
    }
}

@MainActor
final class NoteTextView: NSTextView {
    struct AttachmentHit {
        let attachment: NoteImageAttachment
        let range: NSRange
        let frame: NSRect
    }
    private struct ResizeSession {
        let id: UUID
        let corner: NoteImageCorner
        let startX: CGFloat
        let initialRatio: Double
        var currentRatio: Double
    }

    var store: LibraryStore!
    var appController: AppController!
    var record: LibraryRecord!
    var origin: OperationOrigin = .manager
    weak var editorController: NoteEditorController?
    weak var noteCoordinator: RichNoteEditor.Coordinator?
    var workspaceTheme: WorkspaceTheme = .native {
        didSet {
            if workspaceTheme != oldValue {
                selectionTools?.removeFromSuperview()
                selectionTools = nil
                needsDisplay = true
            }
        }
    }
    private(set) var documentLoadFailed = false
    private(set) var isLayingOut = false
    private var hoveredAttachmentID: UUID?
    private(set) var selectedAttachmentID: UUID?
    private var resizeSession: ResizeSession?
    private var hoverTrackingArea: NSTrackingArea?
    var selectionTools: NSView?
    private var dropFeedback: NoteDropFeedback?
    private var lastLayoutWidth: CGFloat = 0
    var isResizingImage: Bool { resizeSession != nil }
    var content: NSTextStorage { textStorage! }

    fileprivate var availableWidth: CGFloat {
        max(1, (textContainer?.containerSize.width ?? 1) - 2 * (textContainer?.lineFragmentPadding ?? 0))
    }

    override func layout() {
        super.layout()
        refreshAttachmentWidth()
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        guard let textContainer, let layoutManager else { return 140 }
        if abs(textContainer.containerSize.width - width) > 0.5 {
            textContainer.containerSize.width = width
            refreshAttachmentWidth()
        }
        layoutManager.ensureLayout(for: textContainer)
        let textHeight = max(layoutManager.usedRect(for: textContainer).maxY, layoutManager.extraLineFragmentRect.maxY)
        return max(140, ceil(textHeight + textContainerInset.height * 2 + 4))
    }

    private func refreshAttachmentWidth() {
        let width = availableWidth
        if abs(width - lastLayoutWidth) > 0.5 {
            lastLayoutWidth = width
            updateAttachmentBounds()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        for (attachment, range) in attachmentItems() {
            let id = attachment.metadata.id
            guard id == hoveredAttachmentID || id == selectedAttachmentID, let frame = attachmentFrame(for: range) else { continue }
            NSColor.controlAccentColor.withAlphaComponent(id == selectedAttachmentID ? 1 : 0.6).setStroke()
            let border = NSBezierPath(rect: frame.insetBy(dx: 0.5, dy: 0.5))
            border.lineWidth = id == selectedAttachmentID ? 2 : 1
            border.stroke()
            guard isEditable else { continue }
            for (_, rect) in NoteImageHandles.rects(in: frame) {
                let path = NSBezierPath(rect: rect)
                NSColor.white.setFill()
                path.fill()
                NSColor.controlAccentColor.setStroke()
                path.lineWidth = 1.5
                path.stroke()
            }
        }
    }

    func reloadFromRecord() {
        endFileDrag()
        isLayingOut = true
        selectionTools?.isHidden = true
        documentLoadFailed = false
        resizeSession = nil
        selectedAttachmentID = nil
        hoveredAttachmentID = nil
        if let data = record.noteDocumentData {
            do {
                let document = try NoteDocument.decode(data)
                content.setAttributedString(NoteDocument.attributedString(for: document, availableWidth: availableWidth) { metadata in
                    if let url = try? store.noteAttachmentURL(for: record, image: metadata), let image = NSImage(contentsOf: url) { return image }
                    return FoldIcon.image("photo", size: 24)
                })
            } catch {
                store.notify(error.localizedDescription)
                documentLoadFailed = true
                string = record.body
            }
        } else {
            let document = NoteDocument(blocks: [.text(record.body)])
            content.setAttributedString(NoteDocument.attributedString(for: document, availableWidth: availableWidth) { _ in nil })
        }
        typingAttributes = NoteStyle().attributes
        lastLayoutWidth = availableWidth
        updateAttachmentBounds()
        refreshTasks()
        isLayingOut = false
    }

    private(set) var hasPendingEdit = false

    func commitDocument() {
        guard !documentLoadFailed, record.deletedAt == nil else { return }
        let surface = LibraryNotice.Surface.note(window, id: record.id, origin: origin)
        hasPendingEdit = true
        guard !hasMarkedText() else { return }
        let document: NoteDocument
        do { document = try NoteDocument(attributedString: content) }
        catch {
            store.notify(error.localizedDescription, action: .retrySave, surface: surface, recordID: record.id)
            return
        }
        if let base = noteCoordinator?.lastSignature, base != RichNoteEditor.Signature(record) {
            do {
                try store.saveQuickConflict(record, title: record.displayTitle, document: document, origin: origin, surface: surface)
                hasPendingEdit = false
                store.clearDraftFailure(on: surface, recordID: record.id)
                noteCoordinator?.load(self)
            } catch {
                store.notify(error.localizedDescription, action: .retrySave, surface: surface, recordID: record.id)
            }
            return
        }
        if store.updateNote(record, document: document, surface: surface) {
            hasPendingEdit = false
            store.clearDraftFailure(on: surface, recordID: record.id)
            noteCoordinator?.lastSignature = RichNoteEditor.Signature(record)
        }
    }

    func applyExternalRatios(_ document: NoteDocument) {
        for image in document.images { setLocalRatio(NoteImageMetadata.normalizedRatio(image.displayWidthRatio), for: image.id) }
    }

    private func attachmentItems() -> [(NoteImageAttachment, NSRange)] {
        var items: [(NoteImageAttachment, NSRange)] = []
        content.enumerateAttribute(.attachment, in: NSRange(location: 0, length: content.length)) { value, range, _ in
            if let attachment = value as? NoteImageAttachment { items.append((attachment, range)) }
        }
        return items
    }

    private func updateAttachmentBounds() {
        let wasLayingOut = isLayingOut
        isLayingOut = true
        content.enumerateAttribute(.attachment, in: NSRange(location: 0, length: content.length)) { value, range, _ in
            guard let file = value as? NoteFileAttachment else { return }
            file.render(width: availableWidth)
            layoutManager?.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        }
        for (attachment, range) in attachmentItems() {
            attachment.bounds = CGRect(origin: .zero, size: attachment.metadata.displaySize(availableWidth: availableWidth))
            content.addAttribute(.attachment, value: attachment, range: range)
            layoutManager?.invalidateDisplay(forCharacterRange: range)
        }
        needsDisplay = true
        isLayingOut = wasLayingOut
    }

    private func setLocalRatio(_ ratio: Double, for id: UUID) {
        guard let (attachment, range) = attachmentItems().first(where: { $0.0.metadata.id == id }) else { return }
        attachment.metadata.displayWidthRatio = ratio
        attachment.bounds = CGRect(origin: .zero, size: attachment.metadata.displaySize(availableWidth: availableWidth))
        let wasLayingOut = isLayingOut
        isLayingOut = true
        content.addAttribute(.attachment, value: attachment, range: range)
        layoutManager?.invalidateDisplay(forCharacterRange: range)
        invalidateIntrinsicContentSize()
        needsDisplay = true
        isLayingOut = wasLayingOut
    }

    fileprivate func makeImageAttributedString(_ data: Data, originalName: String) throws -> (NoteImageMetadata, NSAttributedString) {
        var metadata = try store.addNoteAttachment(to: record, data: data, originalName: originalName)
        metadata.displayWidthRatio = NoteImageMetadata.initialRatio(pixelWidth: metadata.pixelWidth, availableWidth: availableWidth)
        let attachment = NoteImageAttachment(metadata: metadata, image: NSImage(data: data))
        attachment.bounds = CGRect(origin: .zero, size: metadata.displaySize(availableWidth: availableWidth))
        let attributed = NSMutableAttributedString()
        attributed.append(NSAttributedString(attachment: attachment))
        return (metadata, attributed)
    }

    func insertImageData(_ data: Data, originalName: String) throws -> NoteImageMetadata {
        guard isEditable else { throw LibraryError.invalidFile }
        let (metadata, attributed) = try makeImageAttributedString(data, originalName: originalName)
        let location = min(selectedRange.location, content.length)
        let range = NSRange(location: location, length: min(selectedRange.length, content.length - location))
        insertText(attributed, replacementRange: range)
        selectedRange = NSRange(location: location + 1, length: 0)
        return metadata
    }

    func insertRichText(_ richText: NSAttributedString, replacing range: NSRange) throws {
        guard isEditable else { throw LibraryError.invalidFile }
        let result = NSMutableAttributedString()
        var cursor = 0
        var insertionError: Error?
        func appendText(upTo location: Int) {
            guard location > cursor else { return }
            let range = NSRange(location: cursor, length: location - cursor)
            richText.enumerateAttributes(in: range) { attributes, run, _ in
                result.append(NSAttributedString(string: (richText.string as NSString).substring(with: run),
                                                 attributes: NoteStyle(attributes).attributes))
            }
        }
        richText.enumerateAttribute(.attachment, in: NSRange(location: 0, length: richText.length)) { value, attachmentRange, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            appendText(upTo: attachmentRange.location)
            let data = attachment.fileWrapper?.regularFileContents ?? attachment.contents ?? attachment.image?.tiffRepresentation
            do {
                guard let data else { throw LibraryError.invalidImage }
                let image = try makeImageAttributedString(data, originalName: attachment.fileWrapper?.filename ?? uiText("粘贴的图片", "Pasted Image"))
                result.append(image.1)
            } catch { insertionError = error }
            cursor = attachmentRange.location + attachmentRange.length
        }
        if let insertionError { throw insertionError }
        appendText(upTo: richText.length)
        replaceNoteContent(range, with: result)
    }

    override func paste(_ sender: Any?) {
        if let editorController, editorController.insert(from: .general, at: selectedRange, into: self) { return }
        super.paste(sender)
    }

    func highlightInsertedFiles(in range: NSRange) {
        guard NSMaxRange(range) <= content.length, let window, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        content.enumerateAttribute(.attachment, in: range) { value, run, _ in
            guard let tag = value as? NoteFileAttachment, let rect = attachmentFrame(for: run) else { return }
            let flash = CALayer()
            flash.frame = NSRect(x: rect.minX, y: rect.midY - tag.bounds.height / 2, width: tag.bounds.width, height: tag.bounds.height)
            flash.cornerRadius = 5
            flash.backgroundColor = (workspaceTheme.palette?.accent ?? .controlAccentColor).withAlphaComponent(0.28).cgColor
            flash.contentsScale = window.backingScaleFactor
            wantsLayer = true
            layer?.addSublayer(flash)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = 0.45
            CATransaction.begin()
            CATransaction.setCompletionBlock { flash.removeFromSuperlayer() }
            flash.add(fade, forKey: "fade")
            CATransaction.commit()
        }
    }

    func updateFileDrag(_ board: NSPasteboard, at point: NSPoint) -> NSDragOperation {
        guard isEditable, !hasMarkedText(), editorController != nil else {
            endFileDrag()
            return []
        }
        if dropFeedback == nil {
            guard let urls = board.readObjects(forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return [] }
            let feedback = NoteDropFeedback(editor: self)
            selectionTools?.isHidden = true
            addSubview(feedback)
            dropFeedback = feedback
        }
        let index = characterIndexForInsertion(at: point)
        if let window {
            let screen = firstRect(forCharacterRange: NSRange(location: index, length: 0), actualRange: nil)
            let caret = convert(window.convertFromScreen(screen), from: nil)
            dropFeedback?.update(at: index, caret: caret, area: visibleRect.intersection(bounds))
        }
        return .copy
    }

    private func endFileDrag() {
        guard let dropFeedback else { return }
        dropFeedback.removeFromSuperview()
        self.dropFeedback = nil
    }

    private func updateFileDrag(_ sender: any NSDraggingInfo) -> NSDragOperation {
        updateFileDrag(sender.draggingPasteboard, at: convert(sender.draggingLocation, from: nil))
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if sender.draggingPasteboard.availableType(from: [.fileURL]) != nil { return updateFileDrag(sender) }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let board = sender.draggingPasteboard
        if board.availableType(from: [.fileURL]) != nil {
            if let event = NSApp.currentEvent { _ = autoscroll(with: event) }
            return updateFileDrag(sender)
        }
        if isEditable, board.availableType(from: [.png, .tiff, .rtfd, .rtf]) != nil { return .copy }
        return super.draggingUpdated(sender)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        if dropFeedback != nil { endFileDrag() } else { super.draggingExited(sender) }
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        endFileDrag()
        super.draggingEnded(sender)
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if dropFeedback != nil { return isEditable && !hasMarkedText() }
        return super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ draggingInfo: any NSDraggingInfo) -> Bool {
        let point = convert(draggingInfo.draggingLocation, from: nil)
        let location = dropFeedback?.insertionIndex ?? characterIndexForInsertion(at: point)
        endFileDrag()
        if let editorController,
           editorController.insert(from: draggingInfo.draggingPasteboard, at: NSRange(location: location, length: 0),
                                   into: self, fileMode: NSEvent.modifierFlags.contains(.option) ? .copy : .automatic) { return true }
        return super.performDragOperation(draggingInfo)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let point = convert(event.locationInWindow, from: nil)
        updateHover(at: point)
        guard isEditable, let hit = attachmentHit(at: point) else { return }
        if NoteImageHandles.hitRects(in: hit.frame).contains(where: { $0.1.contains(point) }) {
            NSCursor.crosshair.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        updateHoveredAttachment(nil)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let (index, attributes) = item(at: point) {
            if let file = attributes[.attachment] as? NoteFileAttachment {
                clearImageSelection()
                window?.makeFirstResponder(self)
                selectedRange = NSRange(location: index, length: 1)
                if event.clickCount == 2 { previewFile(file.file) }
                return
            }
            if toggleTask(at: index) { return }
            if let url = attributes[.link] as? URL, NoteStyle.webURL(url.absoluteString) != nil {
                NSWorkspace.shared.open(url)
                return
            }
        }
        if beginImageResize(at: point) { return }
        if handleImageClick(at: point, clickCount: event.clickCount) { return }
        super.mouseDown(with: event)
        updateSelectionTools()
    }

    override func mouseDragged(with event: NSEvent) {
        if resizeSession != nil {
            updateImageResize(to: convert(event.locationInWindow, from: nil))
            return
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if resizeSession != nil {
            finishImageResize()
            return
        }
        super.mouseUp(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if window?.firstResponder === self, isEditable, !hasMarkedText() {
            if modifiers == [.command, .shift, .option], event.charactersIgnoringModifiers?.lowercased() == "v" {
                pasteAsPlainText(nil)
                return true
            }
            guard modifiers == .command else { return super.performKeyEquivalent(with: event) }
            switch event.charactersIgnoringModifiers {
            case "b": toggle(\.bold)
            case "i": toggle(\.italic)
            case "u": toggle(\.underline)
            case "k": editLink()
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           handleListKey(event.keyCode, shift: event.modifierFlags.contains(.shift)) { return }
        if event.keyCode == 49, selectedRange.length == 1,
           let file = content.attribute(.attachment, at: selectedRange.location, effectiveRange: nil) as? NoteFileAttachment {
            previewFile(file.file)
            return
        }
        if event.keyCode == 53, selectionTools?.isHidden == false {
            selectionTools?.isHidden = true
            return
        }
        if event.keyCode == 53, resizeSession != nil {
            cancelImageResize()
            return
        }
        if event.keyCode == 53, selectedAttachmentID != nil {
            clearImageSelection()
            return
        }
        super.keyDown(with: event)
    }

    @discardableResult
    func handleImageClick(at point: NSPoint, clickCount: Int) -> Bool {
        guard let hit = attachmentHit(at: point) else {
            clearImageSelection()
            return false
        }
        selectedAttachmentID = hit.attachment.metadata.id
        hoveredAttachmentID = hit.attachment.metadata.id
        needsDisplay = true
        if clickCount >= 2 {
            appController.previewNoteAttachment(record, attachmentID: hit.attachment.metadata.id, origin: origin)
        }
        return true
    }

    func clearImageSelection() {
        guard selectedAttachmentID != nil else { return }
        selectedAttachmentID = nil
        needsDisplay = true
    }

    var hasSelectedImage: Bool { selectedAttachmentID != nil }

    func beginImageResize(at point: NSPoint) -> Bool {
        guard isEditable, let hit = attachmentHit(at: point),
              let (corner, _) = NoteImageHandles.hitRects(in: hit.frame).first(where: { $0.1.contains(point) }) else { return false }
        let ratio = NoteImageMetadata.normalizedRatio(hit.attachment.metadata.displayWidthRatio)
        resizeSession = ResizeSession(id: hit.attachment.metadata.id, corner: corner, startX: point.x,
                                      initialRatio: ratio, currentRatio: ratio)
        selectedAttachmentID = hit.attachment.metadata.id
        needsDisplay = true
        return true
    }

    func updateImageResize(to point: NSPoint) {
        guard var session = resizeSession else { return }
        let delta = (point.x - session.startX) * session.corner.horizontalDirection
        let ratio = NoteImageMetadata.normalizedRatio(session.initialRatio + Double(delta / availableWidth))
        session.currentRatio = ratio
        resizeSession = session
        setLocalRatio(ratio, for: session.id)
    }

    func finishImageResize() {
        guard let session = resizeSession else { return }
        resizeSession = nil
        if session.currentRatio != session.initialRatio {
            undoManager?.registerUndo(withTarget: self) { target in
                target.applyUndoRatio(session.initialRatio, for: session.id)
            }
            undoManager?.setActionName(uiText("调整图片大小", "Resize Image"))
            commitDocument()
        }
    }

    func cancelImageResize() {
        guard let session = resizeSession else { return }
        resizeSession = nil
        setLocalRatio(session.initialRatio, for: session.id)
    }

    private func applyUndoRatio(_ ratio: Double, for id: UUID) {
        let current = attachmentItems().first { $0.0.metadata.id == id }?.0.metadata.displayWidthRatio ?? ratio
        undoManager?.registerUndo(withTarget: self) { target in target.applyUndoRatio(current, for: id) }
        setLocalRatio(ratio, for: id)
        commitDocument()
    }

    private func updateHover(at point: NSPoint) {
        updateHoveredAttachment(isEditable ? attachmentHit(at: point)?.attachment.metadata.id : nil)
    }

    private func updateHoveredAttachment(_ id: UUID?) {
        guard hoveredAttachmentID != id else { return }
        hoveredAttachmentID = id
        needsDisplay = true
    }

    func attachmentHit(at point: NSPoint) -> AttachmentHit? {
        guard let layoutManager, let textContainer, content.length > 0 else { return nil }
        layoutManager.ensureLayout(for: textContainer)
        for (attachment, range) in attachmentItems() {
            guard let frame = attachmentFrame(for: range), frame.insetBy(dx: -6, dy: -6).contains(point) else { continue }
            return AttachmentHit(attachment: attachment, range: range, frame: frame)
        }
        return nil
    }

    private func item(at point: NSPoint) -> (Int, [NSAttributedString.Key: Any])? {
        guard let layoutManager, let textContainer else { return nil }
        let local = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let index = layoutManager.characterIndex(for: local, in: textContainer, fractionOfDistanceBetweenInsertionPoints: nil)
        guard index < content.length, attachmentFrame(for: NSRange(location: index, length: 1))?.contains(point) == true else { return nil }
        return (index, content.attributes(at: index, effectiveRange: nil))
    }

    private func previewFile(_ file: NoteFile) {
        do {
            let url = try store.noteFileURL(for: record, file: file)
            appController.presentPreview([url], origin: origin)
        } catch { store.notify(error.localizedDescription) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let (index, attributes) = item(at: convert(event.locationInWindow, from: nil)),
              let file = attributes[.attachment] as? NoteFileAttachment else { return super.menu(for: event) }
        selectedRange = NSRange(location: index, length: 1)
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        add(uiText("快速查看", "Quick Look"), #selector(showSelectedFile))
        add(uiText("打开", "Open"), #selector(openSelectedFile))
        add(uiText("在 Finder 中显示", "Show in Finder"), #selector(revealSelectedFile))
        if file.file.storedName == nil && isEditable {
            add(uiText("重新定位…", "Relink…"), #selector(relinkSelectedFile))
        }
        return menu
    }

    private var selectedFile: NoteFile? {
        guard selectedRange.length == 1 else { return nil }
        return (content.attribute(.attachment, at: selectedRange.location, effectiveRange: nil) as? NoteFileAttachment)?.file
    }

    @objc private func showSelectedFile() {
        if let selectedFile { previewFile(selectedFile) }
    }

    @objc private func revealSelectedFile() {
        guard let selectedFile else { return }
        do { NSWorkspace.shared.activateFileViewerSelecting([try store.noteFileURL(for: record, file: selectedFile)]) }
        catch { store.notify(error.localizedDescription) }
    }

    @objc private func openSelectedFile() {
        guard let selectedFile else { return }
        do {
            let url = try store.noteFileURL(for: record, file: selectedFile)
            if !NSWorkspace.shared.open(url) { throw LibraryError.invalidFile }
        } catch { store.notify(error.localizedDescription) }
    }

    @objc private func relinkSelectedFile() {
        editorController?.pick(.reference, replacing: selectedRange)
    }

    private func attachmentFrame(for range: NSRange) -> NSRect? {
        guard let layoutManager, let textContainer else { return nil }
        let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        return layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
            .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }
}
