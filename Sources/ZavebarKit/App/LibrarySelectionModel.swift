import AppKit
import Observation

/// 主内容库与快捷面板的筛选、查询、选择和多选状态。
@MainActor @Observable
final class LibrarySelectionModel {
    var mainFilter: LibrarySection? = .clipboard
    private var rangeAnchor: UUID?
    private var explicitlyCleared = false

    func clearSelection() {
        mainSelection = nil
        explicitlyCleared = true
    }
    var mainPrimarySelection: UUID?
    var mainSelectedIDs = Set<UUID>()
    var mainOptions = LibraryOptions()
    var mainQuery = ""
    var mainSelection: UUID? {
        get { mainPrimarySelection }
        set {
            explicitlyCleared = false
            rangeAnchor = nil
            mainPrimarySelection = newValue
            mainSelectedIDs = newValue.map { [$0] } ?? []
        }
    }
    var quickFilter: LibrarySection = .clipboard
    var quickKind: RecordKind?
    var quickQuery = ""
    var quickSelection: UUID?
    var quickDetailID: UUID?
    var quickTodoIDs: [UUID] = []
    var mainTodoIDs: [UUID] = []

    enum TodoCommand { case expand, collapse, child, below, root }
    var todoCommand: (id: UUID, quick: Bool, action: TodoCommand)?

    func handleTodoKey(_ event: NSEvent, quick: Bool) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags.isEmpty, navigateTodos(event.keyCode, quick: quick) { return true }
        guard let id = quick ? quickSelection : mainSelection,
              (quick ? quickTodoIDs : mainTodoIDs).contains(id) else { return false }
        let action: TodoCommand
        switch event.keyCode {
        case 123 where flags.isEmpty: action = .collapse
        case 124 where flags.isEmpty: action = .expand
        case 36, 76:
            guard flags == .command || flags == [.command, .shift] else { return false }
            action = flags.contains(.shift) ? .child : .below
        default: return false
        }
        todoCommand = (UUID(), quick, action)
        return true
    }

    func navigateTodos(_ key: UInt16, quick: Bool) -> Bool {
        let ids = quick ? quickTodoIDs : mainTodoIDs
        guard !ids.isEmpty, key == 125 || key == 126 else { return false }
        let selected = quick ? quickSelection : mainSelection
        let index = ids.firstIndex { $0 == selected }
        let next = key == 125 ? min((index ?? -1) + 1, ids.count - 1) : max((index ?? ids.count) - 1, 0)
        if quick { quickSelection = ids[next] }
        else { mainSelection = ids[next] }
        return true
    }

    func setSelectedIDs(_ ids: Set<UUID>, visible: [LibraryRecord]) {
        rangeAnchor = nil
        explicitlyCleared = ids.isEmpty
        mainSelectedIDs = ids
        adjustPrimary(visible: visible)
    }

    private func adjustPrimary(visible: [LibraryRecord]) {
        if let mainPrimarySelection, mainSelectedIDs.contains(mainPrimarySelection) { return }
        if mainSelectedIDs.count < 2 {
            mainPrimarySelection = mainSelectedIDs.first
        } else {
            mainPrimarySelection = visible.first { mainSelectedIDs.contains($0.id) }?.id ?? mainSelectedIDs.first
        }
    }

    func reconcile(visible: [LibraryRecord]) {
        mainSelectedIDs.formIntersection(visible.map(\.id))
        if let rangeAnchor, !mainSelectedIDs.contains(rangeAnchor) { self.rangeAnchor = nil }
        adjustPrimary(visible: visible)
        if !explicitlyCleared, mainSelectedIDs.isEmpty, let first = visible.first { mainSelection = first.id }
    }

    /// 内容库的单击/⌘/Shift 多选入口。
    func select(_ id: UUID, extending: Bool = false, toggling: Bool = false,
                visible: [LibraryRecord], isVisible: (UUID) -> Bool) {
        if !extending && !toggling {
            guard isVisible(id) else { return }
            mainSelection = id
            return
        }
        guard let index = visible.firstIndex(where: { $0.id == id }) else { return }
        explicitlyCleared = false
        if extending, let anchor = rangeAnchor ?? mainSelection,
           let anchorIndex = visible.firstIndex(where: { $0.id == anchor }) {
            rangeAnchor = anchor
            let range = anchorIndex <= index ? anchorIndex...index : index...anchorIndex
            mainSelectedIDs = Set(visible[range].map(\.id))
            mainPrimarySelection = id
        } else if toggling {
            rangeAnchor = nil
            if mainSelectedIDs.contains(id) {
                mainSelectedIDs.remove(id)
                explicitlyCleared = mainSelectedIDs.isEmpty
                adjustPrimary(visible: visible)
            } else {
                mainSelectedIDs.insert(id)
                mainPrimarySelection = id
            }
        } else {
            mainSelection = id
        }
    }
}
