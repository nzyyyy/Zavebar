import SwiftUI

struct VaultEditor: View {
    let session: VaultSession
    @Binding var draft: VaultEntry
    let style: WorkspacePanelStyle
    @State private var removing: VaultField?
    @State private var collapsed: Set<UUID?> = []
    @State private var renaming: UUID?
    @State private var frames: [VaultRegion: CGRect] = [:]
    @State private var viewport = CGSize.zero
    @State private var drag: (id: UUID, point: CGPoint)?
    @State private var landed: UUID?
    @State private var scrollTo: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                let existing = session.file?.entries.contains(where: { $0.id == draft.id }) == true
                Text(existing ? uiText("编辑条目", "Edit item") : uiText("新建条目", "New item")).font(.headline)
                Spacer(minLength: 0)
                actionMenu(uiText("模板", "Template")) {
                    ForEach(VaultTemplate.allCases, id: \.self) { template in
                        Button(template.label) {
                            session.revealed = nil
                            collapsed.remove(nil)
                            draft.apply(template)
                        }
                    }
                }
                Button {
                    let heading = VaultField("", .heading)
                    draft.fields.append(heading)
                    renaming = heading.id
                    scrollTo = heading.id
                } label: {
                    HStack(spacing: 5) {
                        FoldIcon("folder.badge.plus", size: 17)
                        Text(uiText("添加分组", "Add group"))
                    }
                }.buttonStyle(WorkspaceControlStyle()).fixedSize()
            }.padding(.horizontal, 20).padding(.vertical, 14)
            editor
            WorkspaceDivider()
            HStack {
                Spacer()
                Button(uiText("取消", "Cancel")) { session.edit(nil) }.buttonStyle(WorkspaceControlStyle())
                Button(uiText("保存", "Save")) { session.save(draft) }
                    .keyboardShortcut("s").buttonStyle(WorkspaceControlStyle(primary: true))
            }.padding(.horizontal, 20).padding(.vertical, 12)
        }
        .textFieldStyle(.plain).literalInput(.zavebarSetting)
        .alert(uiText("移除此字段？", "Remove this field?"), isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { field in
            Button(uiText("移除", "Remove"), role: .destructive) { draft.fields.removeAll { $0.id == field.id } }
            Button(uiText("取消", "Cancel"), role: .cancel) {}
        }
    }

    private var editor: some View {
        let groups = draft.groups
        let simple = groups.count == 1
        let target = dropTarget(groups)
        return ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VaultTextInput(value: $draft.title, label: uiText("条目名称", "Item name"),
                                   multiline: false, session: session, isTitle: true)
                        .frame(height: 38).padding(.horizontal, 6)
                        .background(style.control, in: FoldShape()).padding(.bottom, 4)
                    ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                        if simple || group.heading != nil || !group.fields.isEmpty {
                            let active = target != nil && target?.groupID == group.id && !movingGroup
                            VStack(spacing: 8) {
                                if !simple { header(group, index: index, count: groups.count) }
                                if simple || !collapsed.contains(group.id) {
                                    ForEach(Array(group.fields.enumerated()), id: \.element.id) { position, field in
                                        row(field, index: position, group: group, groups: groups)
                                            .vaultFrame(.field(field.id)).id(field.id)
                                    }
                                    if simple || group.fields.isEmpty {
                                        actionMenu(uiText("添加字段", "Add field")) { fieldTypes(in: group.id) }
                                            .frame(maxWidth: .infinity, alignment: simple ? .leading : .center)
                                    }
                                }
                            }
                            .padding(simple ? 0 : 8)
                            .vaultGroupBorder(style, visible: !simple, active: active)
                            .vaultFrame(.group(group.id))
                            .modifier(MoveFeedback(moving: group.id != nil && drag?.id == group.id,
                                                   arrived: group.id != nil && landed == group.id, accent: style.accent))
                        }
                    }
                }.padding(.horizontal, 20).padding(.bottom, 28)
            }
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) { dragOverlay(target, groups: groups) }.allowsHitTesting(false)
            }
            .coordinateSpace(name: "vaultRows")
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { viewport = $0 }
            .onPreferenceChange(VaultFrames.self) { frames = $0 }
            .onChange(of: scrollTo) { _, id in
                if let id { reader.scrollTo(id); scrollTo = nil }
            }
            .task(id: landed) {
                guard landed != nil else { return }
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { landed = nil }
            }
        }
    }

    private func header(_ group: VaultGroup, index: Int, count: Int) -> some View {
        HStack(spacing: 3) {
            if let heading = group.heading { grip(heading) }
            VaultDisclosure(group: group, collapsed: $collapsed, style: style) { session.revealed = nil }
            if let id = group.id, renaming == id {
                VaultTextInput(value: binding(for: id).name, label: uiText("分组名称", "Group name"),
                               multiline: false, session: session, finishRename: {
                    if renaming == id { renaming = nil }
                })
                    .frame(maxWidth: .infinity).frame(height: 32)
                    .background(style.control, in: FoldShape()).id(id)
            } else {
                Text(group.name.isEmpty ? uiText("分组名称", "Group name") : group.name)
                    .font(.headline).foregroundStyle(group.name.isEmpty ? style.muted : style.ink)
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    .onTapGesture { renaming = group.id }
            }
            if collapsed.contains(group.id) {
                Text(uiText("\(group.fields.count) 个字段", "\(group.fields.count) fields")).font(.caption).foregroundStyle(style.muted)
            }
            Menu { fieldTypes(in: group.id) } label: { FoldIcon("plus", size: 17) }
                .vaultMenu(uiText("添加字段", "Add field"))
            if let id = group.id {
                Menu {
                    Button(uiText("重命名", "Rename")) { renaming = id }
                    Divider()
                    movement(id, groupID: nil, index: index, first: 1, count: count)
                    Divider()
                    Button(uiText("解除分组", "Ungroup")) {
                        collapsed.remove(nil)
                        collapsed.remove(id)
                        draft.ungroup(id)
                    }
                } label: { FoldIcon("ellipsis", size: 16) }
                .vaultMenu(uiText("分组选项", "Group options"))
            }
        }
    }

    private func actionMenu<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        Menu(content: content) {
            HStack(spacing: 4) {
                Text(title)
                FoldIcon("chevron.down", size: 13)
            }
        }.vaultMenu(title)
    }

    @ViewBuilder private func fieldTypes(in groupID: UUID?) -> some View {
        Button(uiText("文本", "Text")) { add(.init(""), to: groupID) }
        Button(uiText("密码", "Password")) { add(.init(uiText("密码", "Password"), hidden: true), to: groupID) }
        Button(uiText("网址", "URL")) { add(.init(uiText("网址", "URL"), .url), to: groupID) }
        Button(uiText("多行文本", "Multiline")) { add(.init("", .multiline), to: groupID) }
        Button(uiText("备注", "Notes")) { add(.init(uiText("备注", "Notes"), .multiline), to: groupID) }
    }

    private func add(_ field: VaultField, to groupID: UUID?) {
        collapsed.remove(groupID)
        draft.add(field, to: groupID)
        scrollTo = field.id
    }

    private func binding(for id: UUID) -> Binding<VaultField> {
        Binding(get: {
            draft.fields.first { $0.id == id } ?? VaultField("")
        }, set: { updated in
            if let index = draft.fields.firstIndex(where: { $0.id == id }) { draft.fields[index] = updated }
        })
    }

    private func row(_ field: VaultField, index: Int, group: VaultGroup, groups: [VaultGroup]) -> some View {
        let binding = binding(for: field.id)
        let masked = field.hidden && session.revealed != field.id
        return HStack(alignment: .top, spacing: 4) {
            grip(field)
            VaultTextInput(value: binding.name, label: uiText("字段名", "Label"), multiline: false, session: session)
                .frame(minWidth: 58, idealWidth: 88, maxWidth: 92).frame(height: 32)
            Divider().frame(height: 22).padding(.top, 5)
            if masked && field.kind != .multiline {
                SecureField(uiText("输入内容", "Value"), text: binding.value)
                    .padding(.leading, VaultTextInput.leadingInset)
                    .frame(maxWidth: .infinity).frame(height: 32)
            } else if masked {
                Button(field.value.isEmpty ? uiText("显示并输入", "Reveal to edit") : "••••••••••••") {
                    session.toggleReveal(field.id)
                }.buttonStyle(.plain).padding(.leading, VaultTextInput.leadingInset)
                    .frame(maxWidth: .infinity, alignment: .leading).frame(height: 32)
            } else {
                VaultTextInput(value: binding.value, label: uiText("输入内容", "Value"), multiline: field.kind == .multiline, session: session)
                    .frame(maxWidth: .infinity).frame(height: field.kind == .multiline ? 102 : 32)
            }
            if field.hidden {
                style.tool(masked ? "eye" : "eye.slash", label: masked ? uiText("显示", "Reveal") : uiText("隐藏", "Hide")) {
                    session.toggleReveal(field.id)
                }
            }
            Menu {
                Picker(uiText("类型", "Type"), selection: binding.kind) {
                    ForEach(VaultField.Kind.allCases.filter { $0 != .heading }, id: \.self) {
                        Text($0.label).tag($0)
                    }
                }
                Toggle(uiText("隐藏内容", "Conceal value"), isOn: Binding(get: { field.hidden }, set: {
                    session.revealed = nil
                    binding.wrappedValue.hidden = $0
                    if $0 { binding.wrappedValue.summary = false }
                }))
                Button(uiText("设为列表摘要", "Use as subtitle")) {
                    for i in draft.fields.indices { draft.fields[i].summary = draft.fields[i].id == field.id }
                }.disabled(!field.canSummarize)
                Divider()
                movement(field.id, groupID: group.id, index: index, first: 0, count: group.fields.count)
                if groups.count > 1 {
                    Menu(uiText("移至分组", "Move to group")) {
                        ForEach(groups.filter { $0.id != group.id }) { destination in
                            Button(destination.name.isEmpty ? uiText("新分组", "New group") : destination.name) {
                                move(field.id, to: destination.id, slot: destination.fields.count)
                            }
                        }
                    }
                }
                Divider()
                Button(uiText("移除", "Remove"), role: .destructive) {
                    if field.value.isEmpty { draft.fields.removeAll { $0.id == field.id } }
                    else { removing = field }
                }
            } label: { FoldIcon("ellipsis", size: 16) }
            .vaultMenu(uiText("字段选项", "Field options"))
        }
        .padding(6).background(style.control, in: FoldShape())
        .modifier(MoveFeedback(moving: drag?.id == field.id, arrived: landed == field.id, accent: style.accent))
    }

    @ViewBuilder private func movement(_ id: UUID, groupID: UUID?, index: Int, first: Int, count: Int) -> some View {
        Button(uiText("上移", "Move up")) { move(id, to: groupID, slot: index - 1) }.disabled(index == first)
        Button(uiText("下移", "Move down")) { move(id, to: groupID, slot: index + 2) }.disabled(index + 1 >= count)
    }

    private func move(_ id: UUID, to groupID: UUID?, slot: Int) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.17)) {
            if draft.fields.first(where: { $0.id == id })?.kind != .heading { collapsed.remove(groupID) }
            draft.move(id, to: groupID, slot: slot)
            landed = id
        }
    }

    private var movingGroup: Bool {
        guard let drag else { return false }
        return draft.fields.first { $0.id == drag.id }?.kind == .heading
    }

    private func dropTarget(_ groups: [VaultGroup]) -> VaultDrop? {
        guard let drag, CGRect(origin: .zero, size: viewport).contains(drag.point) else { return nil }
        return VaultDrop.target(at: drag.point, movingGroup: movingGroup, groups: groups, collapsed: collapsed, frames: frames)
    }

    private func grip(_ field: VaultField) -> some View {
        let id = field.id
        return GeometryReader { proxy in
            VaultGrip(origin: proxy.frame(in: .named("vaultRows")).origin,
                      label: uiText("拖动调整顺序", "Drag to reorder"), style: style) { point in
                drag = (id, point)
            } ended: { commit in
                if commit, let drop = dropTarget(draft.groups) { move(id, to: drop.groupID, slot: drop.slot) }
                drag = nil
            }
        }.frame(width: 26, height: 32)
    }

    @ViewBuilder private func dragOverlay(_ target: VaultDrop?, groups: [VaultGroup]) -> some View {
        if let drag, let field = draft.fields.first(where: { $0.id == drag.id }) {
            HStack(spacing: 8) {
                FoldIcon("grip.vertical", size: 16).foregroundStyle(style.accent)
                Text(field.name.isEmpty ? field.kind.label : field.name).lineLimit(1).font(.headline)
                Spacer(minLength: 0)
                if field.hidden { FoldIcon("lock", size: 15) }
                if let group = groups.first(where: { $0.id == field.id }) {
                    Text(uiText("\(group.fields.count) 个字段", "\(group.fields.count) fields")).font(.caption)
                }
            }
            .padding(.horizontal, 12).frame(width: 166, height: 40)
            .background(style.control, in: FoldShape())
            .overlay { FoldShape().strokeBorder(style.accent, lineWidth: 1.5) }
            .shadow(color: .black.opacity(0.16), radius: 8, y: 4)
            .offset(x: max(4, min(viewport.width - 170, drag.point.x + 12)),
                    y: max(2, min(viewport.height - 42, drag.point.y - 48)))
            .accessibilityHidden(true)
            if let line = target?.line {
                Capsule().fill(style.accent).frame(width: line.width, height: line.height)
                    .overlay(alignment: .leading) { Circle().fill(style.accent).frame(width: 7, height: 7) }
                    .offset(x: line.minX, y: line.minY)
            }
        }
    }
}

private struct MoveFeedback: ViewModifier {
    let moving: Bool
    let arrived: Bool
    let accent: Color

    func body(content: Content) -> some View {
        content.opacity(moving ? 0.28 : 1)
            .overlay { FoldShape().strokeBorder(arrived ? accent : .clear, lineWidth: 1.5).allowsHitTesting(false) }
    }
}

private extension View {
    func vaultMenu(_ label: String) -> some View {
        menuStyle(.button).buttonStyle(WorkspaceControlStyle(isMenu: true)).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(label)
    }
}

/// Keep keys byte-for-byte intact. Never send a selection to the standard copy, drag or Services paths.
struct VaultTextInput: NSViewRepresentable {
    static let leadingInset: CGFloat = 5

    @Binding var value: String
    let label: String
    let multiline: Bool
    let session: VaultSession
    var isTitle = false
    var finishRename: (() -> Void)?

    @Environment(\.workspaceTheme) private var theme

    final class Editor: NSTextView {
        var changed: ((String) -> Void)?
        var copyValue: ((String) -> Bool)?
        var finishRename: (() -> Void)?
        var multiline = false
        var placeholder = "" {
            didSet { if oldValue != placeholder { needsDisplay = true } }
        }
        var showsPlaceholder: Bool { string.isEmpty && !hasMarkedText() }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard showsPlaceholder, let font else { return }
            var origin = textContainerOrigin
            origin.x += textContainer?.lineFragmentPadding ?? 0
            (placeholder as NSString).draw(at: origin, withAttributes: [
                .font: font, .foregroundColor: NSColor.secondaryLabelColor,
            ])
        }

        override func resignFirstResponder() -> Bool {
            guard super.resignFirstResponder() else { return false }
            if let finishRename { DispatchQueue.main.async { finishRename() } }
            return true
        }

        override func didChangeText() {
            super.didChangeText()
            needsDisplay = true
            if !hasMarkedText() { changed?(string) }
        }

        override func insertNewline(_ sender: Any?) {
            if multiline { super.insertNewline(sender) } else { window?.selectNextKeyView(self) }
        }

        override func insertTab(_ sender: Any?) { window?.selectNextKeyView(self) }
        override func insertBacktab(_ sender: Any?) { window?.selectPreviousKeyView(self) }
        override func copy(_ sender: Any?) {
            guard selectedRange().length > 0 else { return }
            _ = copyValue?((string as NSString).substring(with: selectedRange()))
        }
        override func cut(_ sender: Any?) {
            guard selectedRange().length > 0,
                  copyValue?((string as NSString).substring(with: selectedRange())) == true else { return }
            insertText("", replacementRange: selectedRange())
        }
        override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool { false }
        override func menu(for event: NSEvent) -> NSMenu? {
            let menu = NSMenu()
            for (name, action) in [(uiText("复制", "Copy"), #selector(copy(_:))), (uiText("粘贴", "Paste"), #selector(paste(_:)))] {
                menu.addItem(withTitle: name, action: action, keyEquivalent: "").target = self
            }
            return menu
        }
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        let text = Editor()
        text.isRichText = false
        text.drawsBackground = false
        text.font = .systemFont(ofSize: isTitle ? 18 : 13, weight: isTitle ? .semibold : .regular)
        text.textContainerInset = NSSize(width: 0, height: 8)
        text.textContainer?.lineFragmentPadding = Self.leadingInset
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.disableAutomaticEditing()
        text.isContinuousSpellCheckingEnabled = false
        text.isGrammarCheckingEnabled = false
        text.writingToolsBehavior = .none
        text.allowsUndo = false
        scroll.documentView = text
        if finishRename != nil {
            DispatchQueue.main.async { [weak text] in
                guard let text, let window = text.window, window.makeFirstResponder(text) else { return }
                text.selectAll(nil)
            }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? Editor else { return }
        text.setAccessibilityLabel(label)
        text.placeholder = label
        text.textColor = theme.palette?.ink ?? .labelColor
        text.insertionPointColor = theme.palette?.accent ?? .controlAccentColor
        text.multiline = multiline
        text.changed = { value = $0 }
        text.copyValue = { session.copy($0) }
        text.finishRename = finishRename
        if !text.hasMarkedText(), text.string != value { text.string = value }
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: ()) {
        guard let text = scroll.documentView as? Editor else { return }
        text.changed = nil
        text.copyValue = nil
        text.finishRename = nil
        text.string = ""
    }
}
