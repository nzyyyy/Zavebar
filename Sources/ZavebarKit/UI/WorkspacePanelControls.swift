import SwiftUI

@MainActor
final class FavoriteDropTarget {
    weak var view: NSView?

    func contains(_ sender: NSDraggingInfo) -> Bool {
        guard let view, view.window != nil, !view.isHiddenOrHasHiddenAncestor else { return false }
        return view.visibleRect.contains(view.convert(sender.draggingLocation, from: nil))
    }
}

struct FavoriteDropAnchor: NSViewRepresentable {
    let target: FavoriteDropTarget
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ nsView: NSView, context: Context) { target.view = nsView }
}

private struct SearchScopeCheckbox: ToggleStyle {
    let theme: WorkspaceTheme
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let box = RoundedRectangle(cornerRadius: 4, style: .continuous)
        let fill = configuration.isOn ? (hovered ? theme.brand : theme.accent)
            : (hovered ? theme.selection : theme.canvas)
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 5) {
                box.fill(fill)
                    .overlay {
                        if configuration.isOn {
                            FoldIcon("checkmark", size: 14).foregroundStyle(theme.onBrand)
                        } else {
                            box.strokeBorder(hovered ? theme.accent : theme.muted, lineWidth: 1.25)
                        }
                    }
                    .frame(width: 15, height: 15)
                configuration.label.foregroundStyle(configuration.isOn || hovered ? theme.accent : theme.ink)
            }
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.checkbox)
        }
    }
}

struct CategoryHover: ViewModifier {
    let ink: Color
    @State private var hovered = false

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .fill(ink.opacity(hovered ? 0.07 : 0))
                    .allowsHitTesting(false)
            }
            .onHover { hovered = $0 }
    }
}

@MainActor
extension WorkspacePanelStyle {
    func tool(_ name: String, label: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { FoldIcon(name) }
            .buttonStyle(WorkspaceControlStyle()).accessibilityLabel(label).help(label)
            .background(selected ? theme.selection : .clear, in: RoundedRectangle(cornerRadius: 9))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    func search(_ prompt: String, query: Binding<String>, host: (any QuickSearchHost)? = nil,
                origin: OperationOrigin = .quickPanel, allRecords: Binding<Bool>? = nil) -> some View {
        HStack(spacing: 6) {
            FoldIcon("magnifyingglass")
            if let host {
                QuickInput(controller: host.controller, note: nil, prompt: prompt, origin: origin,
                           getSearchValue: { [weak host] in host?.currentQuery ?? "" },
                           onSearch: { [weak host] query in host?.performSearch(query) },
                           onField: { [weak host] field in host?.searchField = field })
                if host.searchTooLong {
                    Text(uiText("内容过长，请缩短", "Content too long. Shorten it.")).font(.caption).foregroundStyle(theme.dangerColor)
                        .fixedSize().accessibilityLabel(uiText("搜索内容过长，请缩短", "Search too long. Shorten it."))
                }
                if !query.wrappedValue.isEmpty {
                    Button { query.wrappedValue = "" } label: { FoldIcon("xmark.circle.fill", size: 14) }
                        .buttonStyle(.plain).accessibilityLabel(uiText("清空搜索", "Clear Search"))
                }
                if let allRecords {
                    Rectangle().fill(line).frame(width: 1, height: 16).padding(.horizontal, 4)
                    Toggle(uiText("全库", "All records"), isOn: allRecords)
                        .toggleStyle(SearchScopeCheckbox(theme: theme))
                        .font(.system(size: 12, weight: .medium)).fixedSize()
                        .accessibilityLabel(LibrarySection.all.searchPrompt)
                        .help(LibrarySection.all.searchPrompt)
                }
            } else {
                TextField(prompt, text: query).literalInput(.zavebarSearch).textFieldStyle(.plain).foregroundStyle(ink)
                Spacer()
            }
        }
        .foregroundStyle(muted).padding(.horizontal, 12)
        .frame(height: 40)
        .background(canvas, in: RoundedRectangle(cornerRadius: 11))
        .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(line) }
        .overlay {
            if host?.searchFocused == true {
                RoundedRectangle(cornerRadius: 11).strokeBorder(accent, lineWidth: 2)
                    .padding(-2).allowsHitTesting(false)
            }
        }
    }

    private var categoryInset: CGFloat { isQuickPanel ? 7 : 6 }

    func pinnedHeading(_ count: Int) -> some View {
        HStack(spacing: 5) {
            Text(uiText("置顶", "Pinned"))
            Text("\(count)").monospacedDigit()
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(muted)
        .padding(.leading, categoryInset)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    func categories(_ tabs: [LibrarySection], favoriteDrop: FavoriteDropTarget, compact: Bool = false,
                    selection: Binding<LibrarySection>) -> some View {
        HStack(spacing: 3) {
            ForEach(tabs) { tab in
                let selected = tab == selection.wrappedValue
                if isQuickPanel && tab == .favorites {
                    Rectangle().fill(line).frame(width: 1, height: 16)
                }
                Button { selection.wrappedValue = tab } label: {
                    Group {
                        if isQuickPanel {
                            HStack(spacing: 4) {
                                if tab == .favorites { FoldIcon(tab.symbol, size: 15) }
                                if tab != .favorites || !compact {
                                    Text(tab.label).font(.system(size: compact ? 12 : 13, weight: selected ? .semibold : .medium))
                                        .lineLimit(1).minimumScaleFactor(0.9)
                                }
                            }
                            .padding(.horizontal, compact && tab != .clipboard ? 4 : categoryInset)
                            .frame(minWidth: 28)
                        } else {
                            FoldIcon(tab.symbol).frame(width: 32)
                        }
                    }
                    .frame(height: 32)
                    .foregroundStyle(selected ? accent : ink)
                    .background(selected ? theme.selection : .clear, in: RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(tab.label).help(tab.label)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .modifier(CategoryHover(ink: ink))
                .background {
                    if tab == .favorites { FavoriteDropAnchor(target: favoriteDrop) }
                }
            }
        }
    }

    func kindFilters(_ kinds: [RecordKind], selected: RecordKind?, select: @escaping (RecordKind?) -> Void) -> some View {
        HStack(spacing: 2) {
            if !isQuickPanel {
                kindButton(nil, selected: selected, select: select)
            }
            ForEach(kinds, id: \.self) { kind in
                kindButton(kind, selected: selected, select: select)
            }
            if !isQuickPanel { Spacer(minLength: 0) }
        }
    }

    private func kindButton(_ kind: RecordKind?, selected: RecordKind?, select: @escaping (RecordKind?) -> Void) -> some View {
        let active = kind == selected
        let title = kind?.filterLabel ?? uiText("全部", "All")
        return Button { select(active ? nil : kind) } label: {
            Group {
                if isQuickPanel, let kind {
                    FoldIcon(kind.symbol, size: 16).frame(width: 28, height: 32)
                } else {
                    Text(title).lineLimit(1).minimumScaleFactor(0.85)
                        .font(.system(size: 12, weight: active ? .semibold : .medium))
                        .padding(.horizontal, categoryInset).frame(height: 28)
                }
            }
            .foregroundStyle(active ? accent : muted)
            .background(active ? theme.selection : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(title).help(title)
        .accessibilityAddTraits(active ? .isSelected : [])
        .modifier(CategoryHover(ink: ink))
    }

    func emptySearch(scoped: Bool, searchAll: @escaping () -> Void, clear: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            FoldIcon("magnifyingglass", size: 26).foregroundStyle(muted).accessibilityHidden(true)
            Text(uiText("没有匹配的记录", "No matching records")).font(.system(size: 13, weight: .semibold))
            HStack(spacing: 6) {
                if scoped { Button(uiText("在全部记录中搜索", "Search all records"), action: searchAll) }
                Button(uiText("清除搜索", "Clear Search"), action: clear)
            }
            .buttonStyle(WorkspaceControlStyle()).font(.system(size: 12)).padding(.top, 4)
        }
        .padding(12).frame(maxWidth: .infinity)
        .background(control, in: RoundedRectangle(cornerRadius: theme.buttonRadius))
    }

    func message(_ text: String, symbol: String, loading: Bool = false) -> some View {
        HStack {
            if loading { ProgressView().controlSize(.small) }
            else { FoldIcon(symbol).accessibilityHidden(true) }
            Text(text)
        }
        .foregroundStyle(ink).padding(12)
        .background(control, in: RoundedRectangle(cornerRadius: theme.buttonRadius))
        .accessibilityElement(children: .combine)
    }

    func mark(_ kind: RecordKind) -> some View {
        let colors: (UInt32, UInt32) = switch kind {
        case .text: (0xdfe9fc, 0x365f9a)
        case .image: (0xdfd6fc, 0x6945ad)
        case .files: (0xf8d9d2, 0xa74036)
        case .todo: (0xeee9fc, 0x6945ad)
        case .note: (0xf9e7bb, 0x916128)
        }
        return FoldIcon(kind.symbol, size: 21)
            .foregroundStyle(Color(nsColor: WorkspaceTheme.Palette.color(colors.1)))
            .frame(width: 40, height: 42)
            .background(Color(nsColor: WorkspaceTheme.Palette.color(colors.0)), in: FoldShape())
    }

    func recordCount(_ total: Int, pinned: Int) -> String {
        let count = uiText("\(total) 条记录", "Records: \(total)")
        return pinned == 0 ? count : count + uiText(" · \(pinned) 条置顶", " · \(pinned) pinned")
    }

    func recordStatus(_ record: LibraryRecord) -> String {
        var labels: [String] = []
        if record.pinnedAt != nil && record.deletedAt == nil { labels.append(uiText("已置顶", "Pinned to top")) }
        if record.isFavorite { labels.append(uiText("已收藏", "Added to favorites")) }
        return labels.joined(separator: uiText("，", ", "))
    }

    private func rowBackground(pinned: Bool, selected: Bool, hovered: Bool) -> Color {
        if selected { return theme.selection }
        guard pinned else { return hovered ? ink.opacity(0.055) : .clear }
        let dark = theme.mode == .dark || (theme.mode == .native && scheme == .dark)
        return accent.opacity(dark ? (hovered ? 0.15 : 0.08) : (hovered ? 0.11 : 0.06))
    }

    func recordRow(_ record: LibraryRecord, store: LibraryStore, section: LibrarySection, hit: ImageOCRHit?, selected: Bool, hovered: Bool,
                   copyHovered: Bool, copyPressed: Bool = false, copied: Bool = false,
                   multi: Bool = false,
                   onCopyHover: ((Bool) -> Void)? = nil) -> some View {
        let pinned = record.pinnedAt != nil && record.deletedAt == nil
        let timeSize = isQuickPanel ? QuickRowTarget.copySize : CGSize(width: 40, height: 30)
        let summary = store.listSummary(for: record)
        let source = section.isAggregate ? record.section.label : ""
        let prefix = source.isEmpty ? "" : source + " · "
        let summaryFont = isQuickPanel ? Font.system(size: 11) : captionFont
        return HStack(spacing: 12) {
            RecordMark(record: record, store: store, style: self)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.displayTitle).font(titleFont).frame(height: 18)
                if let hit {
                    Text("\(prefix)\(uiText("图中文字 · ", "Image text · "))\(hit.before)\(Text(hit.match).bold().foregroundStyle(accent))\(hit.after)")
                        .font(summaryFont).foregroundStyle(muted).frame(height: 15)
                } else if !summary.isEmpty || !source.isEmpty {
                    Text(summary.isEmpty ? source : prefix + summary).font(summaryFont).foregroundStyle(muted).frame(height: 15)
                }
            }.lineLimit(1)
            Spacer(minLength: 0)
            if record.isFavorite && section != .favorites {
                FoldIcon("star.fill", size: 13).foregroundStyle(accent)
            }
            Group {
                if copied { FoldIcon("checkmark").accessibilityLabel(uiText("已复制", "Copied")) }
                else if copyHovered { FoldIcon("doc.on.doc") }
                else { Text(LibraryTime.string(for: record.touchedAt)).font(.custom("Menlo", size: 11)) }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(isQuickPanel && (copyHovered || copied) ? accent : muted)
            .scaleEffect(copyPressed ? 0.92 : 1)
            .frame(width: timeSize.width, height: timeSize.height)
            .background {
                if isQuickPanel && copyHovered {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(accent.opacity(copyPressed ? 0.22 : 0.12))
                        .frame(width: 30, height: 28)
                }
            }
            .contentShape(Rectangle()).onHover { onCopyHover?($0) }
        }
        .padding(.leading, PanelScrollStyling.rowLeadingInset)
        .padding(.trailing, QuickRowTarget.horizontalInset)
        .frame(height: metrics.height)
        .background(rowBackground(pinned: pinned, selected: selected, hovered: hovered))
        .overlay(alignment: .bottomTrailing) {
            if selected {
                Path { p in
                    p.addLines([CGPoint(x: 0, y: 12), CGPoint(x: 12, y: 0), CGPoint(x: 12, y: 12)])
                }.fill(accent).frame(width: 12, height: 12).allowsHitTesting(false)
            }
        }
        .clipShape(FoldShape(radius: 11))
        .contentShape(Rectangle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct RecordMark: View {
    let record: LibraryRecord
    let store: LibraryStore
    let style: WorkspacePanelStyle
    @State private var thumbnail: CGImage?

    var body: some View {
        let url = store.thumbnailURL(for: record)
        Group {
            if let thumbnail {
                Image(decorative: thumbnail, scale: 1).resizable().scaledToFill()
                    .frame(width: 40, height: 42).clipShape(FoldShape())
                    .accessibilityLabel(record.kind.label)
            } else {
                style.mark(record.kind).accessibilityLabel(record.kind.label)
            }
        }
        .task(id: url) {
            thumbnail = nil
            guard let url else { return }
            let name: String
            if let stored = record.imageName {
                name = stored
            } else {
                guard let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return }
                name = "\(url.path)-\(date.timeIntervalSince1970)"
            }
            let result = await RecordImageCache.shared.image(name: name, url: url, maximumPixelSize: 96)
            if !Task.isCancelled { thumbnail = result?.image }
        }
    }
}
