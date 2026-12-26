import AppKit

@MainActor
final class NoteDropFeedback: NSView {
    private let accent: NSColor
    private(set) var insertionIndex: Int?
    private(set) var marker = NSRect.zero

    init(editor: NoteTextView) {
        accent = editor.workspaceTheme.palette?.accent ?? .controlAccentColor
        super.init(frame: editor.bounds)
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(at index: Int, caret: NSRect, area: NSRect) {
        insertionIndex = index
        guard !area.isEmpty else { isHidden = true; return }
        isHidden = false
        frame = area
        let height = min(max(16, caret.height), 26)
        let x = min(max(3, caret.minX - area.minX), bounds.width - 3)
        let y = min(max(3, caret.midY - area.minY - height / 2), bounds.height - height - 3)
        marker = NSRect(x: x.rounded() - 1, y: y.rounded(), width: 2, height: height)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        accent.setFill()
        marker.fill()
        for y in [marker.minY, marker.maxY] {
            NSBezierPath(ovalIn: NSRect(x: marker.midX - 2.5, y: y - 2.5, width: 5, height: 5)).fill()
        }
    }
}
