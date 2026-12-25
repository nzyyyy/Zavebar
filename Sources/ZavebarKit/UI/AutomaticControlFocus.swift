import AppKit
import SwiftUI

extension NSWindow {
    func clearAutomaticControlFocus() {
        // Wait for SwiftUI to restore focus after rebuilding controls or dismissing a popover.
        let scheduledAt = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.async { [weak self] in
            guard let self, attachedSheet == nil, let responder = firstResponder as? NSView,
                  !(responder is NSTextView), !(responder is NSTextField) else { return }
            // A newer keyboard event may already have moved focus intentionally.
            if let event = NSApp.currentEvent, event.type == .keyDown, event.timestamp > scheduledAt { return }
            makeFirstResponder(nil)
        }
    }
}

struct PopoverFocusReset: NSViewRepresentable {
    final class Anchor: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.clearAutomaticControlFocus()
        }
    }

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {}
}
