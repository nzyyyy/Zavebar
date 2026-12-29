import SwiftUI

// Local sorting needs no system drag session. Each list owns its hit regions.
@MainActor @Observable
final class TodoReorder {
    enum Root: Hashable { case gutter(UUID), add, blank }
    enum Region: Hashable { case row(UUID), root(Root) }
    enum Target: Equatable {
        case row(TodoDropTarget), root(Root)

        var row: TodoDropTarget? { if case .row(let value) = self { return value }; return nil }
        var root: Root? { if case .root(let value) = self { return value }; return nil }
    }

    @ObservationIgnored var frames: [Region: CGRect] = [:]
    @ObservationIgnored var viewport: CGRect?
    @ObservationIgnored weak var anchor: NSView?
    private(set) var source: UUID?
    private(set) var title = ""
    private(set) var point = CGPoint.zero
    var cancelled = false

    func begin(_ item: LibraryRecord) {
        source = item.id
        title = item.title
        cancelled = false
    }

    func update(_ location: CGPoint) {
        point = location
        if let event = NSApp.currentEvent, event.type == .leftMouseDragged {
            _ = anchor?.autoscroll(with: event)
        }
    }

    func target(at point: CGPoint, tree: TodoTree) -> Target? {
        guard !cancelled, viewport?.contains(point) != false, let source, tree.byID[source] != nil,
              let (region, frame) = frames.first(where: { $0.value.contains(point) }) else { return nil }
        switch region {
        case .root(let root): return .root(root)
        case .row(let id):
            let target = TodoDropTarget(id: id, y: point.y - frame.minY)
            guard source != id, let destination = target.destination(in: tree),
                  destination.before != source, tree.canMove(source, to: destination.parent) else { return nil }
            return .row(target)
        }
    }

    func finish() {
        source = nil
        title = ""
        cancelled = false
    }
}

extension View {
    func todoRegion(_ region: TodoReorder.Region, in space: Namespace.ID, drag: TodoReorder) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: {
            drag.frames[region] = $0
        }
        .onDisappear { drag.frames[region] = nil }
    }
}

struct TodoScrollAnchor: NSViewRepresentable {
    let drag: TodoReorder
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        drag.anchor = view
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

// Keep pointer updates out of the list body.
struct TodoDragPreview: View {
    let drag: TodoReorder
    @Environment(\.workspaceTheme) private var theme

    var body: some View {
        if drag.source != nil && !drag.cancelled {
            Text(drag.title).lineLimit(1).foregroundStyle(theme.ink)
                .padding(.horizontal, 10).frame(height: 30)
                .background(theme.canvas, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.line))
                .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
                .frame(maxWidth: 180, alignment: .leading)
                .offset(x: min(drag.point.x + 10, max(0, (drag.viewport?.maxX ?? .infinity) - 180)), y: drag.point.y + 10)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
