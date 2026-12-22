import AppKit
import ZavebarKit

// Probe without starting another library, hotkey monitor or UI.
if CommandLine.arguments.dropFirst().first == "--check-screen-permission" {
    exit(CGPreflightScreenCaptureAccess() ? 0 : 1)
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()
