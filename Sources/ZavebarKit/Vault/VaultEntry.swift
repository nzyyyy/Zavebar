import Foundation

struct VaultField: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable {
        case text, multiline, url, heading

        var label: String {
            switch self {
            case .text: uiText("文本", "Text")
            case .multiline: uiText("多行文本", "Multiline")
            case .url: uiText("网址", "URL")
            case .heading: uiText("分组", "Group")
            }
        }
    }

    var id = UUID()
    var groupID: UUID?
    var name: String
    var value = ""
    var kind: Kind
    var hidden: Bool
    var summary = false
    var searchable = false

    init(_ name: String, _ kind: Kind = .text, hidden: Bool = false, summary: Bool = false) {
        self.name = name
        self.kind = kind
        self.hidden = hidden
        self.summary = summary
        self.searchable = summary && kind == .text
    }

    var canSummarize: Bool { !hidden && (kind == .text || kind == .url) }
    var website: URL? {
        guard kind == .url, !hidden, !value.isEmpty else { return nil }
        let input = value.contains("://") ? value : "https://" + value
        guard let url = URL(string: input, encodingInvalidCharacters: false),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.user == nil, url.password == nil, url.host?.isEmpty == false else { return nil }
        return url
    }
    var subtitle: String? {
        guard summary, canSummarize, !value.isEmpty else { return nil }
        return kind == .url ? website?.host : value
    }

    func matches(_ term: String) -> Bool {
        if name.localizedStandardContains(term) { return true }
        guard !hidden else { return false }
        if kind == .url { return website?.host?.localizedStandardContains(term) == true }
        return kind == .text && (searchable || summary) && value.localizedStandardContains(term)
    }
}

struct VaultGroup: Identifiable {
    let heading: VaultField?
    var fields: [VaultField]
    var id: UUID? { heading?.id }
    var name: String { heading?.name ?? uiText("未分组", "Ungrouped") }
}

struct VaultEntry: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var title = ""
    var fields: [VaultField]
    var pinned = false

    // Only old vaults infer membership from positions. New writes keep the same
    // display order for older readers, but every grouped field owns its link.
    mutating func restoreLegacyGroups() {
        guard !fields.contains(where: { $0.groupID != nil }) else { return }
        var current: UUID?
        for i in fields.indices {
            if fields[i].kind == .heading { current = fields[i].id }
            else { fields[i].groupID = current }
        }
    }

    var groups: [VaultGroup] {
        let rows = Dictionary(grouping: fields.filter { $0.kind != .heading }, by: \.groupID)
        let loose = VaultGroup(heading: nil, fields: rows[nil] ?? [])
        return [loose] + fields.filter { $0.kind == .heading }.map {
            VaultGroup(heading: $0, fields: rows[$0.id] ?? [])
        }
    }

    var visibleGroups: [VaultGroup] {
        let all = groups
        return all.count > 1 && all[0].fields.isEmpty ? Array(all.dropFirst()) : all
    }

    private mutating func replaceGroups(_ groups: [VaultGroup]) {
        fields = groups.flatMap { group in
            (group.heading.map { [$0] } ?? []) + group.fields
        }
    }

    mutating func add(_ field: VaultField, to groupID: UUID?) {
        var layout = groups
        guard field.kind != .heading, let index = layout.firstIndex(where: { $0.id == groupID }) else { return }
        var field = field
        field.groupID = groupID
        layout[index].fields.append(field)
        replaceGroups(layout)
    }

    mutating func createGroup(named name: String, including ids: Set<UUID>) -> UUID {
        let heading = VaultField(name, .heading)
        let members = fields.filter { $0.kind != .heading && ids.contains($0.id) }
        fields.removeAll { $0.kind != .heading && ids.contains($0.id) }
        fields.append(heading)
        for var field in members {
            field.groupID = heading.id
            fields.append(field)
        }
        return heading.id
    }

    mutating func ungroup(_ id: UUID) {
        var layout = groups
        guard let index = layout.firstIndex(where: { $0.id == id }) else { return }
        let removed = layout.remove(at: index)
        for var field in removed.fields {
            field.groupID = nil
            layout[0].fields.append(field)
        }
        replaceGroups(layout)
    }

    // Slots denote insertion boundaries before removing the dragged item.
    mutating func move(_ id: UUID, to groupID: UUID?, slot: Int) {
        var layout = groups
        if let source = layout.firstIndex(where: { $0.id == id }) {
            guard groupID == nil, (1...layout.count).contains(slot) else { return }
            let group = layout.remove(at: source)
            layout.insert(group, at: source < slot ? slot - 1 : slot)
        } else {
            guard let target = layout.firstIndex(where: { $0.id == groupID }),
                  (0...layout[target].fields.count).contains(slot),
                  let source = layout.firstIndex(where: { $0.fields.contains { $0.id == id } }),
                  let index = layout[source].fields.firstIndex(where: { $0.id == id }) else { return }
            var row = layout[source].fields.remove(at: index)
            row.groupID = groupID
            layout[target].fields.insert(row, at: source == target && index < slot ? slot - 1 : slot)
        }
        replaceGroups(layout)
    }

    var subtitle: String? { fields.lazy.compactMap(\.subtitle).first }

    func matches(_ query: String) -> Bool {
        query.split(whereSeparator: \.isWhitespace).allSatisfy { word in
            let term = String(word)
            return title.localizedStandardContains(term) || fields.contains { $0.matches(term) }
        }
    }

    func emptyCopy() -> Self {
        let newIDs = Dictionary(uniqueKeysWithValues: fields.filter { $0.kind == .heading }.map { ($0.id, UUID()) })
        return Self(fields: fields.map { field in
            var copy = field
            copy.id = newIDs[field.id] ?? UUID()
            copy.groupID = field.groupID.flatMap { newIDs[$0] }
            copy.value = ""
            return copy
        })
    }

    mutating func apply(_ template: VaultTemplate) {
        // A template supplies empty slots. Never replace, relabel or unmask existing values.
        let retained = fields.filter { !$0.value.isEmpty || $0.kind == .heading }
        let additions = template.fields.filter { slot in
            !retained.contains { $0.name == slot.name }
        }
        fields = retained
        fields.insert(contentsOf: additions, at: fields.firstIndex { $0.kind == .heading } ?? fields.endIndex)
    }

    func normalized() throws -> Self {
        var entry = self
        let groupIDs = Set(fields.filter { $0.kind == .heading }.map(\.id))
        guard Set(fields.map(\.id)).count == fields.count,
              fields.allSatisfy({ field in
                  guard let parent = field.groupID else { return true }
                  return field.kind != .heading && groupIDs.contains(parent)
              }) else { throw VaultError.invalid }
        entry.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.fields.removeAll { $0.kind != .heading && $0.value.isEmpty }
        guard !entry.title.isEmpty, entry.fields.contains(where: { $0.kind != .heading }) else {
            throw VaultError.missing
        }
        for i in entry.fields.indices {
            entry.fields[i].name = entry.fields[i].name.trimmingCharacters(in: .whitespacesAndNewlines)
            let field = entry.fields[i]
            guard !field.name.isEmpty else { throw VaultError.unnamed }
            guard field.kind != .heading || (field.value.isEmpty && !field.hidden) else { throw VaultError.invalid }
            if !field.canSummarize {
                entry.fields[i].summary = false
                entry.fields[i].searchable = false
            }
        }
        return entry
    }
}

enum VaultTemplate: CaseIterable {
    case login, api, server, database, ssh, license, blank

    var label: String {
        switch self {
        case .login: uiText("账号密码", "Login")
        case .api: uiText("API 凭据", "API credentials")
        case .server: uiText("服务器", "Server")
        case .database: uiText("数据库", "Database")
        case .ssh: uiText("SSH 密钥", "SSH key")
        case .license: uiText("软件许可证", "Software license")
        case .blank: uiText("空白条目", "Blank item")
        }
    }

    var fields: [VaultField] {
        let account = VaultField(uiText("账号", "Username"), summary: true)
        let password = VaultField(uiText("密码", "Password"), hidden: true)
        let address = VaultField(uiText("主机地址", "Host"), summary: true)
        let port = VaultField(uiText("端口", "Port"))
        switch self {
        case .login: return [account, password, VaultField(uiText("网站", "Website"), .url, summary: true)]
        case .api:
            return [VaultField("API Key", hidden: true), VaultField("Secret Key", hidden: true),
                    VaultField(uiText("接口地址", "Endpoint"), .url, summary: true)]
        case .server: return [address, port, account, password]
        case .database: return [address, port, VaultField(uiText("数据库名", "Database")), account, password]
        case .ssh:
            return [VaultField(uiText("公钥", "Public key"), .multiline),
                    VaultField(uiText("私钥", "Private key"), .multiline, hidden: true),
                    VaultField(uiText("密钥口令", "Passphrase"), hidden: true)]
        case .license:
            return [VaultField(uiText("许可证密钥", "License key"), hidden: true),
                    VaultField(uiText("注册邮箱", "Email"), summary: true), VaultField(uiText("到期日期", "Expires"))]
        case .blank: return []
        }
    }
}
