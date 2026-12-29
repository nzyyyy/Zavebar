import SwiftUI

struct TodoDraft: Identifiable {
    let id = UUID()
    var parent: UUID?
    var before: UUID?
    var editing: UUID?
    var text = ""
}

struct TodoFocus: ViewModifier {
    @Environment(\.workspaceTheme) private var theme
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content.focused($focused).focusEffectDisabled()
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: 7).stroke(theme.accent, lineWidth: 1.5)
                        .allowsHitTesting(false)
                }
            }
    }
}

// Let the field editor handle marked text before interpreting list commands.
struct TodoEditor: NSViewRepresentable {
    @Binding var text: String
    let prompt: String
    let selectTitle: Bool
    let submit: () -> Void
    let cancel: () -> Void
    let blur: () -> Void
    let indent: (Bool) -> Void

    final class Field: NSTextField, NSTextFieldDelegate {
        var editor: TodoEditor?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                DispatchQueue.main.async { [weak self] in
                    guard let self, let editor, let window else { return }
                    _ = window.makeFirstResponder(self)
                    if editor.selectTitle { selectText(nil) }
                    else { currentEditor()?.selectedRange = NSRange(location: stringValue.utf16.count, length: 0) }
                }
            }
        }

        func controlTextDidChange(_ obj: Notification) {
            guard (currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            editor?.text = stringValue
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let editor else { return }
            editor.text = stringValue
            DispatchQueue.main.async { editor.blur() }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard let editor, !textView.hasMarkedText() else { return false }
            editor.text = stringValue
            switch command {
            case #selector(NSResponder.insertNewline(_:)): editor.submit()
            case #selector(NSResponder.cancelOperation(_:)): editor.cancel()
            case #selector(NSResponder.insertTab(_:)): editor.indent(true)
            case #selector(NSResponder.insertBacktab(_:)): editor.indent(false)
            default: return false
            }
            return true
        }
    }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 14, weight: .medium)
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = field
        field.stringValue = text
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        field.editor = self
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
    }

    static func dismantleNSView(_ field: Field, coordinator: ()) {
        field.editor = nil
        field.delegate = nil
    }
}
