import AppKit
import SwiftUI

private extension View {
    @ViewBuilder func noteMenu(_ label: String, compact: Bool) -> some View {
        if compact {
            menuStyle(.button).menuIndicator(.hidden).fixedSize().help(label).accessibilityLabel(label)
        } else {
            workspaceMenu(label).help(label)
        }
    }
}

struct NoteTools: View {
    let editor: NoteEditorController
    var compact = false

    var body: some View {
        Menu {
            Button(uiText("大标题", "Heading")) { editor.textView?.heading(22) }
            Button(uiText("小标题", "Subheading")) { editor.textView?.heading(17) }
            Button(uiText("正文", "Body")) { editor.textView?.heading(14) }
            Divider()
            Button(uiText("加粗", "Bold")) { editor.textView?.toggle(\.bold) }
            Button(uiText("斜体", "Italic")) { editor.textView?.toggle(\.italic) }
            Button(uiText("下划线", "Underline")) { editor.textView?.toggle(\.underline) }
            Button(uiText("删除线", "Strikethrough")) { editor.textView?.toggle(\.strike) }
            colors(false)
            colors(true)
            Menu(uiText("对齐", "Alignment")) {
                Button(uiText("左对齐", "Left")) { editor.textView?.alignParagraph(.left) }
                Button(uiText("居中", "Center")) { editor.textView?.alignParagraph(.center) }
                Button(uiText("右对齐", "Right")) { editor.textView?.alignParagraph(.right) }
            }
            Divider()
            Button(uiText("待办清单", "Checklist")) { editor.textView?.list(.task) }
            Button(uiText("项目符号", "Bullets")) { editor.textView?.list(.bullet) }
            Button(uiText("编号列表", "Numbering")) { editor.textView?.list(.number) }
            Divider()
            Button(uiText("编辑链接…", "Edit Link…")) { editor.textView?.editLink() }
            Button(uiText("清除格式", "Clear Formatting")) { editor.textView?.format { $0 = NoteStyle() } }
        } label: { FoldIcon("textformat", size: 17) }
        .noteMenu(uiText("文字格式", "Format"), compact: compact)

        Menu {
            Button(uiText("图片…", "Image…")) { editor.pick(.image) }
            Button(uiText("文件或文件夹引用…", "File or Folder Reference…")) { editor.pick(.reference) }
            Button(uiText("文件副本…", "File Copy…")) { editor.pick(.copy) }
            Divider()
            Button(uiText("链接…", "Link…")) { editor.textView?.editLink() }
            Button(uiText("待办事项", "Checklist")) { editor.textView?.list(.task) }
        } label: { FoldIcon("plus") }
        .noteMenu(uiText("插入", "Insert"), compact: compact)
    }

    private func colors(_ background: Bool) -> some View {
        Menu(background ? uiText("高亮", "Highlight") : uiText("文字颜色", "Text Color")) {
            let key: WritableKeyPath<NoteStyle, NoteStyle.Color?> = background ? \.highlight : \.ink
            Button(uiText("默认", "Default")) { editor.textView?.format { $0[keyPath: key] = nil } }
            ForEach(NoteStyle.Color.allCases, id: \.self) { color in
                Button(color.title) { editor.textView?.format { $0[keyPath: key] = color } }
            }
        }
    }
}

extension NoteTextView {
    func replaceNoteContent(_ range: NSRange, with value: NSAttributedString) {
        guard shouldChangeText(in: range, replacementString: value.string) else { return }
        content.replaceCharacters(in: range, with: value)
        selectedRange = NSRange(location: range.location + value.length, length: 0)
        didChangeText()
    }

    private var paragraphRange: NSRange { (string as NSString).paragraphRange(for: selectedRange) }

    func format(range: NSRange? = nil, _ change: (inout NoteStyle) -> Void) {
        guard isEditable, !hasMarkedText() else { return }
        window?.makeFirstResponder(self)
        let selection = selectedRange
        let target = range ?? selection
        if target.length == 0 {
            var style = NoteStyle(typingAttributes)
            change(&style)
            typingAttributes = style.attributes
            return
        }
        let result = NSMutableAttributedString(attributedString: content.attributedSubstring(from: target))
        content.enumerateAttributes(in: target) { attributes, run, _ in
            guard attributes[.attachment] == nil else { return }
            var style = NoteStyle(attributes)
            change(&style)
            result.setAttributes(style.attributes, range: NSRange(location: run.location - target.location, length: run.length))
        }
        replaceNoteContent(target, with: result)
        selectedRange = selection
    }

    func toggle(_ key: WritableKeyPath<NoteStyle, Bool>) {
        let attributes = selectedRange.length == 0 ? typingAttributes : content.attributes(at: selectedRange.location, effectiveRange: nil)
        let value = !NoteStyle(attributes)[keyPath: key]
        format { $0[keyPath: key] = value }
    }

    func heading(_ size: Int) {
        format(range: paragraphRange) { $0.size = size; $0.bold = size != 14 }
    }

    func alignParagraph(_ alignment: NSTextAlignment) {
        format(range: paragraphRange) { $0.alignment = alignment.rawValue }
    }

    func editLink() {
        guard isEditable, !hasMarkedText(), let window else { return }
        var range = selectedRange
        var address = ""
        if range.location < content.length {
            var run = NSRange()
            if let url = content.attribute(.link, at: range.location, effectiveRange: &run) as? URL {
                address = url.absoluteString
                if range.length == 0 { range = run }
            }
        }
        let alert = NSAlert()
        alert.messageText = uiText("编辑链接", "Edit Link")
        let field = NSTextField(string: address)
        field.placeholderString = "https://"
        field.frame.size = NSSize(width: 290, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: uiText("确定", "OK"))
        alert.addButton(withTitle: uiText("取消", "Cancel"))
        if !address.isEmpty { alert.addButton(withTitle: uiText("移除链接", "Remove Link")) }
        let signature = RichNoteEditor.Signature(record)
        let id = record.id
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, record.id == id, signature == RichNoteEditor.Signature(record), isEditable else { return }
            if response == .alertThirdButtonReturn {
                format(range: range) { $0.link = nil }
            } else if response == .alertFirstButtonReturn {
                guard let url = NoteStyle.webURL(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                    store.notify(uiText("请输入 HTTP 或 HTTPS 网址。", "Enter an HTTP or HTTPS URL."))
                    return
                }
                if range.length == 0 {
                    var style = NoteStyle(typingAttributes)
                    style.link = url.absoluteString
                    insertText(NSAttributedString(string: url.absoluteString, attributes: style.attributes), replacementRange: range)
                    style.link = nil
                    typingAttributes = style.attributes
                } else { format(range: range) { $0.link = url.absoluteString } }
            }
        }
    }

    enum ListKind { case task, bullet, number, indent, outdent }

    private struct Marker {
        let indent: String
        let prefix: String
        var length: Int { (indent + prefix).utf16.count }
        var task: Bool { prefix == "☐ " || prefix == "☑ " }
        var number: Int? { Int(prefix.dropLast(2)) }

        init(_ line: String) {
            indent = String(line.prefix { $0 == "\t" })
            let rest = line.dropFirst(indent.count)
            let digits = rest.prefix { $0.isNumber }
            if let symbol = ["☐ ", "☑ ", "• "].first(where: { rest.hasPrefix($0) }) { prefix = symbol }
            else if !digits.isEmpty, digits.count <= 8, rest.dropFirst(digits.count).hasPrefix(". ") {
                prefix = String(digits) + ". "
            } else { prefix = "" }
        }
    }

    func list(_ kind: ListKind) {
        guard isEditable, !hasMarkedText() else { return }
        window?.makeFirstResponder(self)
        let range = paragraphRange
        let result = NSMutableAttributedString(attributedString: content.attributedSubstring(from: range))
        let text = result.string as NSString
        var lines: [(NSRange, Marker)] = []
        var start = 0
        repeat {
            let line = text.paragraphRange(for: NSRange(location: start, length: 0))
            lines.append((line, Marker(text.substring(with: line))))
            start = NSMaxRange(line)
        } while start < text.length
        let remove = lines.allSatisfy { _, marker in
            switch kind {
            case .task: marker.task
            case .bullet: marker.prefix == "• "
            case .number: marker.number != nil
            default: false
            }
        }
        for (index, item) in lines.enumerated().reversed() {
            let (line, marker) = item
            let prefix = switch kind {
            case .task: marker.indent + (remove ? "" : marker.task ? marker.prefix : "☐ ")
            case .bullet: marker.indent + (remove ? "" : "• ")
            case .number: marker.indent + (remove ? "" : "\(index + 1). ")
            case .indent: "\t" + marker.indent + marker.prefix
            case .outdent: String(marker.indent.dropFirst()) + marker.prefix
            }
            result.replaceCharacters(in: NSRange(location: line.location, length: marker.length),
                                     with: NSAttributedString(string: prefix, attributes: NoteStyle().attributes))
        }
        let selection = selectedRange
        replaceNoteContent(range, with: result)
        if lines.count > 1 { selectedRange = NSRange(location: range.location, length: result.length) }
        else {
            let offset = max(lines[0].1.length, selection.location - range.location) + result.length - range.length
            selectedRange = NSRange(location: range.location + min(result.length, offset), length: 0)
        }
    }

    func handleListKey(_ code: UInt16, shift: Bool) -> Bool {
        guard isEditable, !hasMarkedText(), code == 48 || code == 36 || code == 76 else { return false }
        let range = paragraphRange
        let line = (string as NSString).substring(with: range)
        let marker = Marker(line)
        guard !marker.prefix.isEmpty else { return false }
        if code == 48 { list(shift ? .outdent : .indent); return true }
        guard !shift, selectedRange.length == 0, selectedRange.location >= range.location + marker.length else { return false }
        if line.dropFirst(marker.length).allSatisfy(\.isWhitespace) {
            insertText("", replacementRange: NSRange(location: range.location, length: marker.length))
        } else {
            let prefix = marker.number.map { "\($0 + 1). " } ?? (marker.task ? "☐ " : "• ")
            insertText(NSAttributedString(string: "\n" + marker.indent + prefix, attributes: NoteStyle().attributes),
                       replacementRange: selectedRange)
        }
        return true
    }

    func toggleTask(at index: Int) -> Bool {
        guard isEditable, index < content.length, !hasMarkedText() else { return false }
        let text = string as NSString
        let range = text.paragraphRange(for: NSRange(location: index, length: 0))
        let marker = Marker(text.substring(with: range))
        guard marker.task, index == range.location + marker.indent.count else { return false }
        let selection = selectedRange
        insertText(marker.prefix == "☐ " ? "☑" : "☐", replacementRange: NSRange(location: index, length: 1))
        selectedRange = selection
        return true
    }

    func refreshTasks() {
        guard let layoutManager else { return }
        let full = NSRange(location: 0, length: content.length)
        layoutManager.removeTemporaryAttribute(.strikethroughStyle, forCharacterRange: full)
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
        guard string.contains("☑") else { return }
        (string as NSString).enumerateSubstrings(in: full, options: .byParagraphs) { line, range, _, _ in
            guard let line, line.drop(while: { $0 == "\t" }).hasPrefix("☑ ") else { return }
            layoutManager.addTemporaryAttributes([.strikethroughStyle: 1, .foregroundColor: NSColor.secondaryLabelColor],
                                                 forCharacterRange: range)
        }
    }
}

private struct NoteSelectionBar: View {
    weak var editor: NoteTextView?
    let theme: WorkspaceTheme

    var body: some View {
        HStack(spacing: 0) {
            tool("bold", uiText("加粗", "Bold")) { $0.toggle(\.bold) }
            tool("italic", uiText("斜体", "Italic")) { $0.toggle(\.italic) }
            tool("underline", uiText("下划线", "Underline")) { $0.toggle(\.underline) }
            tool("strikethrough", uiText("删除线", "Strikethrough")) { $0.toggle(\.strike) }
            Rectangle().fill(theme.line).frame(width: 1, height: 16).padding(.horizontal, 3)
            tool("link", uiText("编辑链接", "Edit Link")) { $0.editLink() }
        }
        .buttonStyle(WorkspaceControlStyle())
        .environment(\.workspaceTheme, theme)
        .padding(3)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 11))
        .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(theme.line).allowsHitTesting(false) }
        .fixedSize()
    }

    private func tool(_ icon: String, _ title: String, action: @escaping (NoteTextView) -> Void) -> some View {
        Button { if let editor { action(editor) } } label: { FoldIcon(icon, size: 16) }
            .accessibilityLabel(title).help(title)
    }
}

extension NoteTextView {
    func updateSelectionTools() {
        selectionTools?.isHidden = true
        guard isEditable, selectedRange.length > 0, !hasMarkedText(), window?.firstResponder === self,
              selectedRange.location < content.length, content.attribute(.attachment, at: selectedRange.location, effectiveRange: nil) == nil,
              let layoutManager, let textContainer else { return }
        let bar: NSHostingView<NoteSelectionBar>
        if let existing = selectionTools as? NSHostingView<NoteSelectionBar> {
            bar = existing
        } else {
            bar = NSHostingView(rootView: NoteSelectionBar(editor: self, theme: workspaceTheme))
            bar.setFrameSize(bar.fittingSize)
            bar.wantsLayer = true
            bar.layer?.shadowOpacity = 0.17
            bar.layer?.shadowRadius = 4
            bar.layer?.shadowOffset = NSSize(width: 0, height: -1)
            bar.isHidden = true
            addSubview(bar)
            selectionTools = bar
        }
        let size = bar.frame.size
        let area = visibleRect.intersection(bounds).insetBy(dx: 4, dy: 4)
        guard area.width >= size.width else { return }
        let glyph = layoutManager.glyphRange(forCharacterRange: selectedRange, actualCharacterRange: nil)
        let rect = layoutManager.boundingRect(forGlyphRange: glyph, in: textContainer)
            .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        let above = rect.minY - size.height - 6
        let y = above >= area.minY ? above : rect.maxY + 6
        guard y + size.height <= area.maxY else { return }
        let x = max(area.minX, min(rect.midX - size.width / 2, area.maxX - size.width))
        bar.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
        bar.isHidden = false
    }
}
