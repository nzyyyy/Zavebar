import SwiftUI

struct TodoCheck: View {
    let done: Bool
    let label: String
    let action: () -> Void
    @Environment(\.workspaceTheme) private var theme
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Circle().fill(done ? theme.accent : hovered ? theme.selection : .clear)
                .overlay(Circle().stroke(done || hovered ? theme.accent : theme.muted, lineWidth: 1.3))
                .overlay {
                    if done || hovered {
                        FoldIcon("checkmark", size: 14).foregroundStyle(done ? theme.canvas : theme.accent)
                    }
                }
                .frame(width: 16, height: 16)
                .frame(width: 24, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).modifier(TodoFocus()).onHover { hovered = $0 }
        .accessibilityLabel(label)
        .accessibilityValue(done ? uiText("已完成", "Completed") : uiText("未完成", "Open"))
    }
}

struct TodoCompletion: View {
    let store: LibraryStore
    let record: LibraryRecord
    var primary = false
    @State private var confirming = false

    private func toggle() {
        if record.completedAt != nil {
            store.setTodoDone(record, false)
        } else if store.todoTree.descendants(record.id).contains(where: { $0.completedAt == nil }) {
            confirming = true
        } else {
            store.setTodoDone(record, true)
        }
    }

    var body: some View {
        let done = record.completedAt != nil
        let title = done ? uiText("重新打开", "Reopen") : uiText("完成", "Complete")
        Group {
            if primary {
                Button(action: toggle) {
                    HStack { FoldIcon(done ? "arrow.uturn.backward" : "checkmark"); Text(title) }
                }.buttonStyle(WorkspaceControlStyle(primary: true)).modifier(TodoFocus())
            } else {
                TodoCheck(done: done, label: title + " " + record.title, action: toggle)
            }
        }
        .alert(uiText("同时完成剩余子待办？", "Complete remaining subtasks too?"), isPresented: $confirming) {
            Button(uiText("全部完成", "Complete All")) {
                store.setTodoDone(record, true)
            }
            Button(uiText("取消", "Cancel"), role: .cancel) {}
        }
    }
}

struct TodoDetail: View {
    let controller: AppController
    let record: LibraryRecord
    let origin: OperationOrigin
    private var store: LibraryStore { controller.store }
    @Environment(\.workspaceTheme) private var theme
    @State private var title: String?
    @FocusState private var editingTitle: Bool

    var body: some View {
        PanelScrollView(margin: 24) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    TodoCompletion(store: store, record: record)
                    TextField(uiText("标题", "Title"), text: Binding(get: { title ?? record.title }, set: {
                        title = $0
                        store.editTodo(record, title: $0)
                    }), axis: .vertical)
                    .font(theme.titleFont(23))
                    .focused($editingTitle).focusEffectDisabled()
                    .onChange(of: editingTitle) { _, active in if !active { title = nil } }
                    .onSubmit { title = nil }
                }
                TextField(uiText("添加备注", "Add notes"), text: Binding(get: { record.body }, set: {
                    store.editTodo(record, body: $0)
                }), axis: .vertical).font(.system(size: 15)).lineLimit(2...).focusEffectDisabled()
                let tree = store.todoTree
                if record.deletedAt == nil, tree.depth(record.id) < TodoTree.limit {
                    WorkspaceDivider().padding(.vertical, 6)
                    let children = tree.siblings(record.id)
                    if !children.isEmpty {
                        HStack {
                            Text(uiText("子待办", "Subtasks")).font(theme.titleFont(16))
                            Spacer()
                            Text("\(children.filter { $0.completedAt != nil }.count)/\(children.count)")
                                .foregroundStyle(theme.muted).monospacedDigit()
                        }
                    }
                    TodoList(controller: controller, library: origin == .manager, scope: record.id, detail: true)
                        .id(record.id)
                }
                if let date = record.completedAt {
                    Text(uiText("完成于 ", "Completed ") + date.formatted()).font(.caption).foregroundStyle(theme.muted)
                }
            }.textFieldStyle(.plain).padding(.vertical, 14)
        }
    }
}
