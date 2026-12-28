import SwiftUI

extension View {
    func workspaceMenu(_ label: String) -> some View {
        menuStyle(.button).buttonStyle(WorkspaceMenuButtonStyle()).menuIndicator(.hidden).fixedSize()
            .background(WorkspaceMenuHover())
            .accessibilityLabel(label)
    }
}

// Keep the hover background outside the menu label. SwiftUI can retain the
// pressed label after native menu tracking has consumed the mouse-up event.
private struct WorkspaceMenuButtonStyle: ButtonStyle {
    @Environment(\.workspaceTheme) private var theme
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(theme.ink)
            .padding(.horizontal, 7).frame(minWidth: 32, minHeight: 32)
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.45)
    }
}

struct WorkspaceMenuHover: NSViewRepresentable {
    @Environment(\.workspaceTheme) private var theme

    func makeNSView(context: Context) -> Target {
        let view = Target()
        view.addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInActiveApp, .inVisibleRect, .mouseEnteredAndExited],
                                            owner: view))
        NotificationCenter.default.addObserver(view, selector: #selector(Target.menuBegan(_:)),
                                               name: NSMenu.didBeginTrackingNotification, object: nil)
        NotificationCenter.default.addObserver(view, selector: #selector(Target.menuEnded(_:)),
                                               name: NSMenu.didEndTrackingNotification, object: nil)
        return view
    }

    func updateNSView(_ view: Target, context: Context) {
        view.fill = NSColor(theme.selection)
        view.needsDisplay = true
    }

    final class Target: NSView {
        var fill = NSColor.clear
        private(set) var hovered = false {
            didSet { if hovered != oldValue { needsDisplay = true } }
        }

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        // Only a real pointer entry may light a button. While AppKit tracks
        // the menu, ignore exits and crossings until the original menu closes.
        private weak var trackingMenu: NSMenu?

        override func mouseEntered(with event: NSEvent) {
            guard trackingMenu == nil, event.window === window,
                  bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
            hovered = true
        }

        override func mouseExited(with event: NSEvent) {
            if trackingMenu == nil { hovered = false }
        }

        @objc func menuBegan(_ notification: Notification) {
            if trackingMenu == nil { trackingMenu = notification.object as? NSMenu }
        }

        @objc func menuEnded(_ notification: Notification) {
            guard let trackingMenu, notification.object as? NSMenu === trackingMenu else { return }
            self.trackingMenu = nil
            guard hovered else { return }
            hovered = false
            displayIfNeeded()
        }

        override func draw(_ dirtyRect: NSRect) {
            guard hovered else { return }
            fill.setFill()
            NSBezierPath(cgPath: FoldShape().path(in: bounds).cgPath).fill()
        }
    }
}
