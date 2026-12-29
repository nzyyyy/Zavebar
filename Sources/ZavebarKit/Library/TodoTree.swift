import Foundation
import SwiftData

struct TodoTree {
    static let limit = 4
    let items: [LibraryRecord]
    let byID: [UUID: LibraryRecord]
    let children: [UUID?: [LibraryRecord]]

    init(_ records: [LibraryRecord]) {
        self.init(tasks: records.filter { $0.kind == .todo })
    }

    init(activeTodos: [LibraryRecord]) {
        // Read SwiftData properties once per task, not on every sort comparison.
        let keyed = activeTodos.filter { $0.deletedAt == nil }.map {
            (item: $0, pin: $0.pinnedAt ?? .distantPast, order: $0.todoOrder ?? -1, created: $0.createdAt)
        }
        let sorted = keyed.sorted { a, b in
            if a.pin != b.pin { return a.pin > b.pin }
            if a.order != b.order { return a.order < b.order }
            return a.created > b.created
        }
        self.init(tasks: sorted.map(\.item))
    }

    private init(tasks: [LibraryRecord]) {
        items = tasks
        byID = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        children = Dictionary(grouping: tasks, by: \.todoParentID)
    }

    func siblings(_ parent: UUID?) -> [LibraryRecord] { children[parent] ?? [] }

    func ancestors(_ id: UUID) -> [LibraryRecord] {
        var result = [LibraryRecord]()
        var current = byID[id]
        while let parent = current?.todoParentID.flatMap({ byID[$0] }), result.count < Self.limit {
            result.append(parent)
            current = parent
        }
        return result
    }

    func depth(_ id: UUID?) -> Int {
        guard let id else { return 0 }
        guard byID[id] != nil else { return Self.limit + 1 }
        return ancestors(id).count + 1
    }

    func root(of item: LibraryRecord) -> LibraryRecord { ancestors(item.id).last ?? item }

    func next(_ item: LibraryRecord) -> UUID? {
        siblings(item.todoParentID).drop(while: { $0.id != item.id }).dropFirst().first?.id
    }

    func visible(scope: UUID?, query: String, collapsed: Set<UUID>, options: LibraryOptions?) -> [LibraryRecord] {
        var result = [LibraryRecord]()
        func visit(_ item: LibraryRecord) {
            let start = result.count
            result.append(item)
            if !collapsed.contains(item.id) || !query.isEmpty || options?.favoritesOnly == true {
                for child in siblings(item.id) { visit(child) }
            }
            if result.count == start + 1 && (!item.containsText(query) || (options?.favoritesOnly == true && !item.isFavorite)) {
                result.removeLast()
            }
        }
        for item in siblings(scope) where options?.todoStatus.matches(item) != false { visit(item) }
        return result
    }

    func descendants(_ id: UUID) -> [LibraryRecord] {
        siblings(id).flatMap { [$0] + descendants($0.id) }
    }

    func includingDescendants(_ ids: Set<UUID>) -> Set<UUID> {
        ids.reduce(into: ids) { $0.formUnion(descendants($1).map(\.id)) }
    }

    func canMove(_ id: UUID, to parent: UUID?) -> Bool {
        guard id != parent, byID[id] != nil, depth(parent) < Self.limit else { return false }
        let subtree = descendants(id)
        guard !subtree.contains(where: { $0.id == parent }) else { return false }
        let height = (subtree.map { depth($0.id) }.max() ?? depth(id)) - depth(id) + 1
        return depth(parent) + height <= Self.limit
    }

    func place(_ item: LibraryRecord, under parent: UUID?, before target: UUID?) throws {
        var list = siblings(parent).filter { $0.id != item.id }
        let index = list.firstIndex { $0.id == target }
        guard target == nil || index != nil else { throw LibraryError.invalidRequest }
        list.insert(item, at: index ?? list.endIndex)
        if item.todoParentID != parent { item.todoParentID = parent }
        for (position, task) in list.enumerated() where task.todoOrder != position {
            task.todoOrder = position
        }
        if item.completedAt == nil, let parent, let root = byID[parent] {
            for task in [root] + ancestors(parent) where task.completedAt != nil { task.completedAt = nil }
        }
    }

    // Convert the legacy group table and embedded steps in one transaction.
    @discardableResult
    static func migrate(in context: ModelContext, records: [LibraryRecord]) throws -> Bool {
        let groups = try context.fetch(FetchDescriptor<TodoGroup>(sortBy: [SortDescriptor(\.position)]))
        var ids = Set(records.map(\.id))
        var tasks = records.filter { $0.kind == .todo }
        var changed = false
        func insert(_ id: UUID, _ title: String) throws -> LibraryRecord {
            guard ids.insert(id).inserted, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw BackupError.invalid
            }
            let item = try LibraryRecord(kind: .todo, isClipboard: false, title: title)
            item.id = id
            item.byteCount = title.utf8.count
            context.insert(item)
            tasks.append(item)
            changed = true
            return item
        }
        let start = tasks.filter { $0.todoGroupID == nil }.count
        for (index, group) in groups.enumerated() {
            let root = try insert(group.id, group.name)
            root.todoOrder = start + index
            context.delete(group)
        }
        for task in records where task.kind == .todo {
            if let group = task.todoGroupID {
                task.todoParentID = group
                task.todoGroupID = nil
                changed = true
            }
            guard let data = task.stepsData else { continue }
            for (index, step) in try JSONDecoder().decode([TodoStep].self, from: data).enumerated() {
                let child = try insert(step.id, step.title)
                child.todoParentID = task.id
                child.todoOrder = index
                child.deletedAt = task.deletedAt
                child.completedAt = step.done ? task.completedAt ?? task.touchedAt : nil
            }
            task.stepsData = nil
            changed = true
        }
        let tree = TodoTree(tasks)
        for task in tasks {
            if let parent = task.todoParentID {
                guard let ancestor = tree.byID[parent], task.deletedAt != nil || ancestor.deletedAt == nil,
                      tree.depth(task.id) <= limit else { throw BackupError.invalid }
            }
        }
        if changed { try context.save() }
        return changed
    }
}
