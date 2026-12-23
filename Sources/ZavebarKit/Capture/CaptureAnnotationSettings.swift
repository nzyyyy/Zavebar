import AppKit

@MainActor
final class CaptureAnnotationSettings {
    struct Row: Encodable, Equatable {
        let title: String
        let kind: String
        let value: String
        var tool: MarkupTool?
        var items: [String] = []
        var minimum: Int?
        var maximum: Int?
    }

    private let onChange: (Bool) -> Void
    private var category = 0

    init(onChange: @escaping (Bool) -> Void = { _ in }) {
        self.onChange = onChange
    }

    // During an active capture the inline inspector must not activate the settings window.
    func build(_ options: CaptureOptions) {
        let pages: [SettingsPage] = [.annotationGeneral, .behavior, .tools, .palette, .shortcuts]
        options.menu(uiText("设置分类", "Settings Categories"), items: [uiText("通用", "General"), uiText("工具行为", "Tool Behavior"), uiText("工具栏", "Toolbar"), uiText("色板", "Palette"), uiText("快捷键", "Shortcuts")], selected: category,
                     rebuild: true) { [weak self] in self?.category = $0 }
        let page = pages[category]
        for row in build(page) {
            if page == .tools && row.kind == "toggle" { continue }
            let change: (String) -> Void = { [weak self] value in
                try? self?.apply(title: row.title, value: value)
                self?.onChange(page == .tools)
            }
            switch row.kind {
            case "toggle": options.toggle(row.title, row.value == "true") { change(String($0)) }
            case "menu": options.menu(row.title, items: row.items, selected: Int(row.value) ?? 0, rebuild: true) { change(String($0)) }
            case "button": options.button(row.title, rebuild: true) { change("") }
            case "palette": options.palette(row.title, row.value, action: change)
            case "number":
                options.slider(row.title, CGFloat(Int(row.value) ?? 0), CGFloat(row.minimum ?? 0)...CGFloat(row.maximum ?? 999)) { change(String(Int($0))) }
            default: options.label(row.title)
            }
        }
    }

    private var activePreferenceTool: MarkupTool = .rectangle
    private var rows: [Row] = []
    private var actions: [String: (String) throws -> Void] = [:]

    func apply(title: String, value: String) throws {
        guard let action = actions[title] else { throw AppActionError.invalidRequest }
        try action(value)
    }

    func build(_ page: SettingsPage) -> [Row] {
        rows.removeAll()
        actions.removeAll()
        let preferences = CaptureAnnotationPreferences.current
        switch page {
        case .annotationGeneral:
            preference(uiText("截图记住上次工具", "Remember last screenshot tool"), \.rememberScreenshotTool)
            preference(uiText("贴图记住上次工具", "Remember last pin tool"), \.rememberPinTool)
            preference(uiText("记住组内最后使用的工具", "Remember last tool in each group"), \.rememberGroupTool)
            preference(uiText("用滚轮调整标注", "Adjust annotations with the scroll wheel"), \.scrollAdjusts)
            preference(uiText("标注可以延伸至选区外", "Allow annotations outside selection"), \.allowOutside)
            choices(uiText("二次编辑", "Re-edit annotations"), preferences.reediting) { CaptureAnnotationPreferences.current.reediting = $0 }
            preference(uiText("右键快速标注", "Quick markup on right-click"), \.quickMark)
            slider(uiText("快速标注边距", "Quick markup margin"), preferences.quickPadding, 0...999) { CaptureAnnotationPreferences.current.quickPadding = $0 }
            button(uiText("恢复默认行为", "Reset Behavior")) {
                let defaults = CaptureAnnotationPreferences()
                CaptureAnnotationPreferences.current.scrollAdjusts = defaults.scrollAdjusts
                CaptureAnnotationPreferences.current.allowOutside = defaults.allowOutside
                CaptureAnnotationPreferences.current.rememberScreenshotTool = defaults.rememberScreenshotTool
                CaptureAnnotationPreferences.current.rememberPinTool = defaults.rememberPinTool
            }
        case .behavior:
            preference(uiText("显示图形圆角与内径控制点", "Show corner and inner radius handles"), \.showShapeControls)
            preference(uiText("显示箭头弯曲控制点", "Show arrow bend handles"), \.showBend)
            preference(uiText("双击箭头编辑说明", "Double-click arrows to edit labels"), \.arrowNoteOnDoubleClick)
            preference(uiText("矩形橡皮擦可二次编辑", "Allow editing rectangular erasers"), \.eraseReediting)
            preference(uiText("荧光笔默认吸附 45°", "Snap highlighter to 45° by default"), \.highlightSnap)
            let angles: [CGFloat] = [0, 45, 30, 15, 10, 5]
            menu(uiText("画笔直线规则", "Straight brush strokes"), items: [uiText("自由角度", "Free angle"), "45°", "30°", "15°", "10°", "5°"],
                         selected: angles.firstIndex(of: preferences.angles) ?? 0) {
                CaptureAnnotationPreferences.current.angles = angles[$0]
            }
            menu(uiText("画笔光标", "Brush cursor"), items: [uiText("十字和圆点", "Crosshair and dot"), uiText("十字", "Crosshair"), uiText("圆点", "Dot")], selected: preferences.pencilCursor ?? 0) {
                CaptureAnnotationPreferences.current.pencilCursor = $0
            }
            slider(uiText("画笔最大宽度", "Max brush width"), CGFloat(preferences.pencilMax ?? 120), 1...999) {
                CaptureAnnotationPreferences.current.pencilMax = Int($0)
            }
            preference(uiText("删除序号时补号", "Renumber after deletion"), \.fillNumberGaps)
            preference(uiText("数字序号从零开始", "Start numbering at zero"), \.startAtZero)
            toggle(uiText("跨图片连续计数", "Continue numbering across images"), preferences.globalCount) {
                CaptureAnnotationPreferences.current.globalCount = $0
                if !$0 { CaptureAnnotationPreferences.current.nextNumbers = [:] }
            }
            preference(uiText("进入自动马赛克后处理隐私目标", "Redact on entering Auto Mosaic"), \.autoPrivacy)
            preference(uiText("截图时自动添加水印", "Watermark screenshots automatically"), \.automaticWatermark)
        case .tools:
            toolbarOptions()
        case .palette:
            paletteOptions(highlighter: false)
            paletteOptions(highlighter: true)
        case .shortcuts:
            shortcutOptions()
        case .style:
            slider(uiText("矩形线宽", "Rectangle line width"), CGFloat(preferences.sizes[.rectangle] ?? 3), 1...120) {
                CaptureAnnotationPreferences.current.sizes[.rectangle] = Int($0)
            }
            choices(uiText("矩形线型", "Rectangle line style"), preferences.styles[.rectangle]?.line ?? .solid) {
                CaptureAnnotationPreferences.current.styles[.rectangle, default: CaptureStyle()].line = $0
            }
            button(uiText("恢复默认样式", "Reset Styles")) {
                CaptureAnnotationPreferences.current.sizes[.rectangle] = nil
                CaptureAnnotationPreferences.current.styles[.rectangle]?.line = nil
            }
        default: break
        }
        return rows
    }

    private func preference(_ title: String, _ key: WritableKeyPath<CaptureAnnotationPreferences, Bool>) {
        toggle(title, CaptureAnnotationPreferences.current[keyPath: key]) {
            CaptureAnnotationPreferences.current[keyPath: key] = $0
        }
    }

    private func paletteOptions(highlighter: Bool) {
        let key = highlighter ? \CaptureAnnotationPreferences.highlighterPalette : \CaptureAnnotationPreferences.palette
        let colors = CaptureAnnotationPreferences.current[keyPath: key] ?? MarkupDocument.colors.map(CaptureColor.init)
        palette(highlighter ? uiText("荧光笔色板", "Highlighter Palette") : uiText("常用色板", "Standard Palette"), colors.map(\.hex).joined(separator: " ")) { text in
            let parts = text.split { $0.isWhitespace || $0 == "," || $0 == "，" }.map(String.init)
            let values = parts.compactMap { CaptureColor(hex: $0) }
            guard !values.isEmpty, values.count == parts.count, values.count <= 10 else { throw AppActionError.invalidRequest }
            CaptureAnnotationPreferences.current[keyPath: key] = values
        }
        button(highlighter ? uiText("恢复荧光笔色板", "Reset Highlighter Palette") : uiText("恢复常用色板", "Reset Standard Palette")) {
            CaptureAnnotationPreferences.current[keyPath: key] = nil
        }
    }

    private func toolbarOptions() {
        let groups = CaptureAnnotationPreferences.current.groups ?? CaptureToolbar.defaultGroups
        let tools = MarkupTool.allCases
        let visible = groups.flatMap { $0 }
        for tool in visible + tools.filter({ !visible.contains($0) }) {
            toggle(tool.title, visible.contains(tool), tool: tool) { enabled in
                var updated = groups
                if enabled {
                    guard !updated.joined().contains(tool) else { return }
                    let siblings = CaptureToolbar.defaultGroups.first { $0.contains(tool) } ?? []
                    if let i = updated.firstIndex(where: { $0.contains(where: siblings.contains) }) {
                        updated[i].append(tool)
                    } else { updated.append([tool]) }
                } else {
                    updated = updated.map { $0.filter { $0 != tool } }
                }
                Self.saveGroups(updated)
            }
        }

        menu(uiText("工具", "Tool"), items: tools.map(\.title), selected: tools.firstIndex(of: activePreferenceTool) ?? 0) { [weak self] in
            self?.activePreferenceTool = tools[$0]
        }
        let tool = activePreferenceTool
        let index = groups.firstIndex(where: { $0.contains(tool) })
        menu(uiText("所在分组", "Group"), items: [uiText("隐藏", "Hide")] + groups.compactMap { $0.first?.title } + [uiText("新建独立分组", "New Group")],
                     selected: index.map { $0 + 1 } ?? 0) { selection in
            var updated = groups
            if let index { updated[index].removeAll { $0 == tool } }
            if selection == groups.count + 1 { updated.append([tool]) }
            else if selection > 0 { updated[selection - 1].append(tool) }
            Self.saveGroups(updated)
        }
        if let index {
            button(uiText("设为组内首项", "Make First in Group")) {
                var updated = groups
                updated[index].removeAll { $0 == tool }
                updated[index].insert(tool, at: 0)
                Self.saveGroups(updated)
            }
            if let item = groups[index].firstIndex(of: activePreferenceTool), item > 1 {
                button(uiText("在组内前移", "Move Earlier in Group")) {
                    var updated = groups
                    updated[index].swapAt(item, item - 1)
                    Self.saveGroups(updated)
                }
            }
            if let item = groups[index].firstIndex(of: activePreferenceTool), item > 0, item + 1 < groups[index].count {
                button(uiText("在组内后移", "Move Later in Group")) {
                    var updated = groups
                    updated[index].swapAt(item, item + 1)
                    Self.saveGroups(updated)
                }
            }
            if index > 0 {
                button(uiText("整组左移", "Move Group Left")) {
                    var updated = groups
                    updated.swapAt(index, index - 1)
                    Self.saveGroups(updated)
                }
            }
            if index + 1 < groups.count {
                button(uiText("整组右移", "Move Group Right")) {
                    var updated = groups
                    updated.swapAt(index, index + 1)
                    Self.saveGroups(updated)
                }
            }
        }
        button(uiText("恢复工具栏布局", "Reset Toolbar")) { Self.saveGroups(CaptureToolbar.defaultGroups) }
    }

    private static func saveGroups(_ groups: [[MarkupTool]]) {
        CaptureAnnotationPreferences.current.groups = groups.filter { !$0.isEmpty }
    }

    private func shortcutOptions() {
        let keys: [(String, UInt16)] = [("1",18),("2",19),("3",20),("4",21),("5",23),("6",22),("7",26),
                                        ("8",28),("9",25),("0",29),("-",27),("=",24),("[",33),("]",30),
                                        (";",41),("'",39),(",",43),(".",47),("/",44)]
        for tool in MarkupTool.allCases {
            let shortcuts = CaptureAnnotationPreferences.current.shortcuts ?? CaptureCanvas.defaultShortcuts
            let index = keys.firstIndex { $0.1 == shortcuts[tool] }.map { $0 + 1 } ?? 0
            menu(tool.title, items: [uiText("无", "None")] + keys.map { "⇧ " + $0.0 }, selected: index) { choice in
                var updated = shortcuts
                updated[tool] = nil
                if choice > 0 {
                    let key = keys[choice - 1].1
                    updated = updated.filter { $0.value != key }
                    updated[tool] = key
                }
                CaptureAnnotationPreferences.current.shortcuts = updated
            }
        }
        button(uiText("恢复默认快捷键", "Reset Shortcuts")) { CaptureAnnotationPreferences.current.shortcuts = nil }
    }

    private func toggle(_ title: String, _ value: Bool, tool: MarkupTool? = nil, action: @escaping (Bool) -> Void) {
        rows.append(Row(title: title, kind: "toggle", value: String(value), tool: tool))
        actions[title] = {
            guard let enabled = Bool($0) else { throw AppActionError.invalidRequest }
            action(enabled)
        }
    }

    private func menu(_ title: String, items: [String], selected: Int, action: @escaping (Int) -> Void) {
        rows.append(Row(title: title, kind: "menu", value: String(selected), items: items))
        actions[title] = {
            guard let i = Int($0), items.indices.contains(i) else { throw AppActionError.invalidRequest }
            action(i)
        }
    }

    private func choices<T: CaptureStyleOption>(_ title: String, _ value: T, action: @escaping (T) -> Void) {
        let items = Array(T.allCases)
        menu(title, items: items.map(\.title), selected: items.firstIndex(of: value) ?? 0) { action(items[$0]) }
    }

    private func slider(_ title: String, _ value: CGFloat, _ range: ClosedRange<CGFloat>, action: @escaping (CGFloat) -> Void) {
        rows.append(Row(title: title, kind: "number", value: String(Int(value)), minimum: Int(range.lowerBound), maximum: Int(range.upperBound)))
        actions[title] = {
            guard let i = Int($0), range.contains(CGFloat(i)) else { throw AppActionError.invalidRequest }
            action(CGFloat(i))
        }
    }

    private func palette(_ title: String, _ value: String, action: @escaping (String) throws -> Void) {
        rows.append(Row(title: title, kind: "palette", value: value))
        actions[title] = action
    }

    private func button(_ title: String, action: @escaping () -> Void) {
        rows.append(Row(title: title, kind: "button", value: ""))
        actions[title] = { _ in action() }
    }
}
