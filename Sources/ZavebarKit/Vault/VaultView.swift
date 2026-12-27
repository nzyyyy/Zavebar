import SwiftUI

struct VaultView: View {
    @Bindable var session: VaultSession
    let style: WorkspacePanelStyle
    let width: CGFloat
    let sidebar: Bool
    let toggleSidebar: () -> Void
    @State private var confirmDelete = false
    @State private var collapsed: Set<UUID?> = []
    @FocusState private var searching: Bool

    private var theme: WorkspaceTheme { style.theme }
    private var gate: Bool { session.file == nil || session.restoring != nil }

    var body: some View {
        HStack(spacing: 0) {
            if gate {
                unlock.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .topLeading) { header }
            } else {
                list.frame(width: width).background(style.control)
                Group {
                    if let id = session.draft?.id {
                        // SwiftUI may still read a disappearing editor after lock or save.
                        VaultEditor(session: session, draft: Binding(
                            get: { session.draft ?? VaultEntry(id: id, fields: []) },
                            set: { if session.draft?.id == id { session.draft = $0 } }
                        ), style: style).id(id)
                    } else if let item = session.current {
                        detail(item)
                    } else {
                        Button(uiText("新建条目", "New item")) { create() }
                            .buttonStyle(WorkspaceControlStyle(primary: true))
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(style.canvas)
        .disabled(session.busy)
        .overlay(alignment: .bottom) {
            if let message = session.error ?? session.notice {
                HStack {
                    Text(message).fixedSize(horizontal: false, vertical: true)
                    if session.error != nil {
                        Button { session.error = nil } label: { FoldIcon("xmark", size: 13) }
                            .buttonStyle(.plain).accessibilityLabel(uiText("关闭", "Dismiss"))
                    }
                }.padding(12).background(theme.brand, in: FoldShape()).foregroundStyle(theme.onBrand)
                    .padding(.horizontal, 18).padding(.bottom, session.draft == nil ? 18 : 68)
            }
        }
        .alert(uiText("永久删除此条目？", "Permanently delete this item?"), isPresented: $confirmDelete,
               presenting: session.current) { entry in
            Button(uiText("删除", "Delete"), role: .destructive) { session.delete(entry.id) }
            Button(uiText("取消", "Cancel"), role: .cancel) {}
        } message: { _ in Text(uiText("不会移入最近删除，无法撤销。", "This skips Recently Deleted and cannot be undone.")) }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in session.lock() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)) { _ in session.lock() }
        .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name("com.apple.screenIsLocked"))) { _ in session.lock() }
        .onChange(of: gate) { _, _ in confirmDelete = false }
    }

    private var header: some View {
        HStack(spacing: 5) {
            style.tool("sidebar.left", label: uiText("切换边栏", "Toggle sidebar"), action: toggleSidebar)
            Text(uiText("保险箱", "Vault")).font(.system(size: 18, weight: .semibold)).fixedSize()
            Spacer()
            if !gate {
                Menu {
                    Button(uiText("导出加密备份…", "Export encrypted backup…")) { Task { await session.exportBackup() } }
                    Button(uiText("导出备份密钥…", "Export backup key…")) { Task { await session.exportBackup(keyOnly: true) } }
                    Divider()
                    Button(uiText("从备份合并…", "Merge backup…")) { session.chooseBackup() }
                } label: { FoldIcon("ellipsis") }
                .menuStyle(.button).buttonStyle(WorkspaceControlStyle(isMenu: true)).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(uiText("保险箱选项", "Vault options")).disabled(session.draft != nil)
                style.tool("lock", label: uiText("锁定", "Lock")) { session.lock() }
                style.tool("plus", label: uiText("新建条目", "New item")) { create() }
                    .disabled(session.draft != nil).keyboardShortcut("n")
            }
        }.padding(.horizontal, 14).frame(height: 58).padding(.top, sidebar ? 0 : 29)
    }

    private var unlock: some View {
        let restore = session.restoring != nil
        let new = !session.exists && !restore
        let action = restore ? (session.exists ? uiText("合并备份", "Merge backup") : uiText("恢复备份", "Restore backup"))
            : new ? uiText("创建保险箱", "Create vault") : uiText("解锁", "Unlock")
        return VStack(spacing: 14) {
            FoldIcon("lock", size: 27).foregroundStyle(theme.accent).frame(width: 56, height: 56)
                .background(theme.selection, in: FoldShape(radius: 15))
            Text(restore ? action : new ? uiText("保险箱", "Vault") : uiText("保险箱已锁定", "Vault locked"))
                .font(.system(size: 21, weight: .semibold))
            Group {
                if session.needsLegacyPassword {
                    Text(uiText("此文件由旧版加密。请输入一次原保险箱密码。", "Enter the old vault password once to migrate this file."))
                } else if session.needsBackupKey {
                    Text(uiText("本机没有对应密钥，请选择备份时导出的 .zavekey 文件。", "Select the .zavekey file exported for this backup."))
                } else if restore && session.exists {
                    Text(uiText("保留本机条目，冲突的条目将另存副本。", "Keep local items and save conflicts as copies."))
                } else {
                    Text(uiText("使用触控 ID 或 Mac 登录密码验证身份", "Use Touch ID or your Mac login password"))
                }
            }.foregroundStyle(style.muted).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if session.needsLegacyPassword {
                SecureField(uiText("原保险箱密码", "Old vault password"), text: $session.legacyPassword)
                    .textFieldStyle(.roundedBorder).onSubmit { submit() }
            }
            Button { submit() } label: {
                if session.busy { ProgressView().controlSize(.small) }
                else { Text(session.needsBackupKey ? uiText("选择备份密钥…", "Choose backup key…") : action).frame(minWidth: 84) }
            }.buttonStyle(WorkspaceControlStyle(primary: true)).keyboardShortcut(.defaultAction)
            if restore {
                Button(uiText("取消", "Cancel")) { session.resetImport() }
            } else if new {
                Button(uiText("从备份恢复…", "Restore from backup…")) { session.chooseBackup() }
            }
        }.frame(width: 340).controlSize(.large).buttonStyle(.link)
    }

    private func submit() {
        if session.needsBackupKey {
            let panel = NSOpenPanel()
            panel.message = uiText("选择 .zavekey 备份密钥", "Choose the .zavekey backup key")
            guard panel.runModal() == .OK, let key = panel.url, session.restoring != nil else { return }
            Task { await session.unlock(backupKeyURL: key) }
        } else {
            Task { await session.unlock() }
        }
    }

    private func create() {
        session.edit(VaultEntry(fields: VaultTemplate.login.fields))
    }

    private var list: some View {
        let rows = session.rows
        let current = session.current?.id
        return VStack(spacing: 10) {
            header
            style.search(uiText("搜索保险箱", "Search vault"), query: $session.query)
                .focused($searching).padding(.horizontal, 16)
                .disabled(session.draft != nil)
                .onChange(of: session.query) { _, _ in session.select(nil) }
                .background {
                    Button("") { searching = true }.keyboardShortcut("f").hidden()
                }
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(rows) { item in
                            let selected = session.draft == nil && current == item.id
                            Button { session.select(item.id) } label: {
                                HStack(spacing: 12) {
                                    badge(item, size: 36)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.title).font(.system(size: 14, weight: .semibold))
                                        if let subtitle = item.subtitle {
                                            Text(subtitle).font(.system(size: 12)).foregroundStyle(style.muted)
                                        }
                                    }.lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: 0)
                                    if item.pinned { FoldIcon("pin.fill", size: 14).foregroundStyle(style.accent) }
                                }.padding(.horizontal, 11).frame(height: 64)
                                    .background(selected ? theme.selection : .clear, in: FoldShape())
                                    .contentShape(Rectangle()).modifier(CategoryHover(ink: style.ink))
                            }.buttonStyle(.plain).disabled(session.draft != nil).id(item.id)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }.padding(.horizontal, 9)
                }
                .onChange(of: current) { _, id in if let id { reader.scrollTo(id) } }
                .overlay {
                    if rows.isEmpty {
                        Text(session.query.isEmpty ? uiText("还没有条目", "No items yet") : uiText("没有匹配的条目", "No matching items"))
                            .foregroundStyle(style.muted)
                    }
                }
            }
            Text(uiText("\(rows.count) 个条目", "\(rows.count) items")).foregroundStyle(style.muted)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 18).padding(.bottom, 14)
        }
    }

    private func badge(_ item: VaultEntry, size: CGFloat) -> some View {
        Text(String(item.title.prefix(1)).uppercased()).font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(theme.onBrand).frame(width: size, height: size)
            .background(theme.brand, in: FoldShape()).accessibilityHidden(true)
    }

    private func detail(_ item: VaultEntry) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    badge(item, size: 48)
                    Text(item.title).font(.system(size: 20, weight: .semibold)).lineLimit(2)
                    Spacer()
                    style.tool(item.pinned ? "pin.fill" : "pin", label: item.pinned ? uiText("取消置顶", "Unpin") : uiText("置顶", "Pin")) {
                        var updated = item
                        updated.pinned.toggle()
                        session.save(updated)
                    }
                    Button(uiText("编辑", "Edit")) { session.edit(item) }.buttonStyle(WorkspaceControlStyle())
                    Menu {
                        Button(uiText("使用此结构新建", "New from this layout")) { session.edit(item.emptyCopy()) }
                        Divider()
                        Button(uiText("删除条目…", "Delete item…"), role: .destructive) { confirmDelete = true }
                    } label: { FoldIcon("ellipsis") }
                    .menuStyle(.button).buttonStyle(WorkspaceControlStyle(isMenu: true)).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(uiText("条目选项", "Item options"))
                }.padding(.bottom, 14)
                let grouped = item.fields.contains { $0.kind == .heading }
                ForEach(item.visibleGroups) { group in
                    VStack(spacing: 8) {
                        if grouped {
                            HStack(spacing: 4) {
                                VaultDisclosure(group: group, collapsed: $collapsed, style: style) { session.revealed = nil }
                                Text(group.name).font(.headline)
                                Spacer()
                                if collapsed.contains(group.id) {
                                    Text(uiText("\(group.fields.count) 个字段", "\(group.fields.count) fields"))
                                        .font(.caption).foregroundStyle(style.muted)
                                }
                            }
                        }
                        if !grouped || !collapsed.contains(group.id) {
                            ForEach(group.fields) { field in valueRow(field) }
                        }
                    }
                    .padding(grouped ? 8 : 0)
                    .vaultGroupBorder(style, visible: grouped)
                }
            }.padding(26)
        }.id(item.id).onDisappear { collapsed.removeAll() }
    }

    private func valueRow(_ field: VaultField) -> some View {
        let masked = field.hidden && session.revealed != field.id
        return HStack(spacing: 6) {
            Text(field.name).foregroundStyle(style.muted).frame(width: 90, alignment: .leading)
            Text(masked ? "••••••••••••" : field.value)
                .font(.system(size: 14, design: field.hidden || field.kind == .multiline ? .monospaced : .default))
                .frame(maxWidth: .infinity, alignment: .leading).privacySensitive()
                .accessibilityLabel(masked ? uiText("已隐藏", "Hidden") : field.value)
            if field.hidden {
                style.tool(masked ? "eye" : "eye.slash", label: masked ? uiText("显示", "Reveal") : uiText("隐藏", "Hide")) {
                    session.toggleReveal(field.id)
                }
            } else if let url = field.website {
                style.tool("arrow.up.right", label: uiText("打开网站", "Open website")) { NSWorkspace.shared.open(url) }
            }
            style.tool(session.copied == field.id ? "checkmark" : "doc.on.doc", label: uiText("复制", "Copy") + " " + field.name) {
                session.copy(field.value, id: field.id)
            }
        }.padding(.horizontal, 14).padding(.vertical, 11).background(style.control, in: FoldShape())
    }
}

struct VaultDisclosure: View {
    let group: VaultGroup
    @Binding var collapsed: Set<UUID?>
    let style: WorkspacePanelStyle
    let conceal: () -> Void

    var body: some View {
        let closed = collapsed.contains(group.id)
        let label = closed ? uiText("展开", "Expand") : uiText("收起", "Collapse")
        return style.tool(closed ? "chevron.right" : "chevron.down", label: label + " " + group.name) {
            if closed { collapsed.remove(group.id) }
            else { conceal(); collapsed.insert(group.id) }
        }
    }
}

extension View {
    func vaultGroupBorder(_ style: WorkspacePanelStyle, visible: Bool, active: Bool = false) -> some View {
        let shape = FoldShape(radius: 14)
        return background(active ? style.theme.selection.opacity(0.4) : .clear, in: shape)
            .overlay {
                if visible {
                    shape.strokeBorder(active ? style.accent : style.line, lineWidth: active ? 1.5 : 1)
                        .allowsHitTesting(false)
                }
            }
    }
}
