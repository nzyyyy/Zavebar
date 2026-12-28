import SwiftUI

struct VaultGroupForm: View {
    let fields: [VaultField]
    let initialMember: UUID?
    let session: VaultSession
    let style: WorkspacePanelStyle
    let create: (String, Set<UUID>) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var selected: Set<UUID> = []

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(uiText("新建分组", "New group")).font(.headline)
            VaultTextInput(value: $name, label: uiText("分组名称", "Group name"), multiline: false,
                           session: session, focusOnCreation: true, submit: submit)
                .frame(height: 34).background(style.control, in: FoldShape())
            if !fields.isEmpty {
                HStack {
                    Text(uiText("选择字段", "Select fields")).foregroundStyle(style.muted)
                    Spacer()
                    let all = selected.count == fields.count
                    Button(all ? uiText("取消全选", "Deselect all") : uiText("全选", "Select all")) {
                        selected = all ? [] : Set(fields.map(\.id))
                    }.buttonStyle(WorkspaceControlStyle())
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(fields) { field in
                            Toggle(isOn: Binding(get: { selected.contains(field.id) }, set: { checked in
                                if checked { selected.insert(field.id) } else { selected.remove(field.id) }
                            })) {
                                HStack {
                                    FoldIcon(field.hidden ? "lock" : field.kind == .url ? "link" :
                                        field.kind == .multiline ? "line.3.horizontal" : "textformat", size: 15)
                                    Text(field.name.isEmpty ? field.kind.label : field.name).lineLimit(1)
                                }
                            }.toggleStyle(.checkbox).frame(height: 30)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                }.frame(height: CGFloat(min(fields.count, 7)) * 30)
            }
            HStack {
                Spacer()
                Button(uiText("取消", "Cancel")) { dismiss() }
                    .buttonStyle(WorkspaceControlStyle()).keyboardShortcut(.cancelAction)
                Button(uiText("创建", "Create"), action: submit)
                    .buttonStyle(WorkspaceControlStyle(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty)
            }
        }
        .padding(16).frame(width: 302).foregroundStyle(style.ink).background(style.canvas)
        .onAppear { if let initialMember { selected = [initialMember] } }
    }

    private func submit() {
        guard !trimmed.isEmpty else { return }
        create(trimmed, selected)
    }
}
