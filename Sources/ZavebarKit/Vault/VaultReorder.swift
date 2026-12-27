import SwiftUI

enum VaultRegion: Hashable {
    case field(UUID), group(UUID?)
}

struct VaultFrames: PreferenceKey {
    static let defaultValue: [VaultRegion: CGRect] = [:]

    static func reduce(value: inout [VaultRegion: CGRect], nextValue: () -> [VaultRegion: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

extension View {
    func vaultFrame(_ region: VaultRegion) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(key: VaultFrames.self, value: [region: proxy.frame(in: .named("vaultRows"))])
            }
        }
    }
}

struct VaultDrop: Equatable {
    let groupID: UUID?
    let slot: Int
    let line: CGRect

    static func target(at point: CGPoint, movingGroup: Bool, groups: [VaultGroup],
                       collapsed: Set<UUID?>, frames: [VaultRegion: CGRect]) -> Self? {
        func marker(_ frame: CGRect, y: CGFloat) -> CGRect {
            CGRect(x: frame.minX + 3, y: y - 1, width: max(0, frame.width - 6), height: 2)
        }
        let visible = groups.enumerated().compactMap { index, group -> (Int, VaultGroup, CGRect)? in
            guard let frame = frames[.group(group.id)], !movingGroup || group.id != nil else { return nil }
            return (index, group, frame)
        }
        guard let first = visible.first, let last = visible.last,
              point.y >= first.2.minY - 12, point.y <= last.2.maxY + 30 else { return nil }
        if movingGroup {
            let next = visible.first { point.y < $0.2.midY }
            let y = next.map { $0.2.minY - 6 } ?? (last.2.maxY + 6)
            return Self(groupID: nil, slot: next?.0 ?? groups.count, line: marker(first.2, y: y))
        }
        let (_, group, frame) = visible.first { point.y < $0.2.maxY + 6 } ?? last
        if !collapsed.contains(group.id) {
            for (index, row) in group.fields.enumerated() {
                guard let bounds = frames[.field(row.id)] else { return nil }
                if point.y < bounds.midY {
                    return Self(groupID: group.id, slot: index, line: marker(bounds, y: bounds.minY - 4))
                }
            }
            if let id = group.fields.last?.id, let bounds = frames[.field(id)] {
                return Self(groupID: group.id, slot: group.fields.count, line: marker(bounds, y: bounds.maxY + 4))
            }
        }
        return Self(groupID: group.id, slot: group.fields.count, line: marker(frame, y: frame.maxY - 4))
    }
}

// Local mouse tracking avoids starting a pasteboard drag or snapshotting a secret.
struct VaultGrip: NSViewRepresentable {
    let origin: CGPoint
    let label: String
    let style: WorkspacePanelStyle
    let changed: (CGPoint) -> Void
    let ended: (Bool) -> Void

    func makeNSView(context: Context) -> Handle { Handle() }

    func updateNSView(_ view: Handle, context: Context) {
        view.origin = origin
        view.toolTip = label
        view.setAccessibilityLabel(label)
        view.tint = NSColor(style.muted)
        view.highlight = NSColor(style.accent)
        view.fill = NSColor(style.theme.selection)
        view.changed = changed
        view.ended = ended
        view.needsDisplay = true
    }

    static func dismantleNSView(_ view: Handle, coordinator: ()) {
        view.ended = nil
        view.cancel()
    }

    final class Handle: NSView {
        var origin = CGPoint.zero
        var tint = NSColor.secondaryLabelColor
        var highlight = NSColor.controlAccentColor
        var fill = NSColor.selectedContentBackgroundColor
        var changed: ((CGPoint) -> Void)?
        var ended: ((Bool) -> Void)?
        private var start: CGPoint?
        private var dragging = false
        private var hovering = false
        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                            owner: self, userInfo: nil))
        }

        override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
        override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }

        override func draw(_ dirtyRect: NSRect) {
            if hovering {
                fill.setFill()
                NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 2), xRadius: 6, yRadius: 6).fill()
            }
            (hovering ? highlight : tint).setFill()
            for x in [-3, 3] {
                for y in [-5, 0, 5] {
                    NSBezierPath(ovalIn: CGRect(x: bounds.midX + CGFloat(x) - 1.4, y: bounds.midY + CGFloat(y) - 1.4,
                                                width: 2.8, height: 2.8)).fill()
                }
            }
        }

        override func mouseDown(with event: NSEvent) {
            start = event.locationInWindow
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            if !dragging {
                let p = event.locationInWindow
                guard hypot(p.x - start.x, p.y - start.y) >= 4 else { return }
                dragging = true
                (window as? LibraryWindow)?.draggingGrip = self
                NSCursor.closedHand.push()
            }
            autoscroll(with: event)
            updatePoint(event)
        }

        private func updatePoint(_ event: NSEvent) {
            let p = convert(event.locationInWindow, from: nil)
            changed?(CGPoint(x: origin.x + p.x, y: origin.y + p.y))
        }

        override func mouseUp(with event: NSEvent) {
            if dragging { updatePoint(event) }
            finish(commit: true)
        }

        func cancel() { finish(commit: false) }

        private func finish(commit: Bool) {
            start = nil
            guard dragging else { return }
            dragging = false
            (window as? LibraryWindow)?.draggingGrip = nil
            NSCursor.pop()
            ended?(commit)
        }
    }
}
