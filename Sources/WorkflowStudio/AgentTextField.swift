import SwiftUI

/// SwiftUI TextField can coalesce canonically equivalent strings. Read the
/// AppKit field editor while the replacement's original UTF-8 is still present.
struct AgentTextField: NSViewRepresentable {
    let field: AgentField
    let placeholder: String
    @Binding var text: String
    @Binding var editing: Bool

    func makeNSView(context: Context) -> NSTextField {
        let input = NSTextField(string: text)
        input.delegate = context.coordinator
        input.drawsBackground = false
        input.isBordered = false
        input.usesSingleLineMode = true
        input.lineBreakMode = .byTruncatingTail
        input.textColor = NSColor(Palette.ink)
        input.font = field == .label ? .systemFont(ofSize: 14, weight: .semibold) : .monospacedSystemFont(ofSize: 12, weight: .regular)
        input.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        input.setContentHuggingPriority(.defaultLow, for: .horizontal)
        updateLabel(input)
        return input
    }

    func updateNSView(_ input: NSTextField, context: Context) {
        context.coordinator.owner = self
        updateLabel(input)
        input.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [.foregroundColor: NSColor(Palette.muted)])
        input.isEnabled = context.environment.isEnabled
        let editor = input.currentEditor() as? NSTextView
        if editor?.hasMarkedText() != true, !(editor?.string ?? input.stringValue).utf8.elementsEqual(text.utf8) {
            input.stringValue = text
        }
        if editing, editor == nil {
            DispatchQueue.main.async { [weak input] in
                guard let input, editing, input.currentEditor() == nil else { return }
                input.window?.makeFirstResponder(input)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(owner: self) }

    private func updateLabel(_ input: NSTextField) {
        let label = field == .label ? AppLocalization.text("Nom de l’agent") : field.title
        if input.accessibilityLabel() != label { input.setAccessibilityLabel(label) }
        if input.cell?.accessibilityLabel() != label { input.cell?.setAccessibilityLabel(label) }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var owner: AgentTextField

        init(owner: AgentTextField) { self.owner = owner }

        func controlTextDidBeginEditing(_ notification: Notification) { owner.editing = true }
        func controlTextDidEndEditing(_ notification: Notification) { owner.editing = false }

        func controlTextDidChange(_ notification: Notification) {
            guard let input = notification.object as? NSTextField else { return }
            let value = input.currentEditor()?.string ?? input.stringValue
            if !value.utf8.elementsEqual(owner.text.utf8) { owner.text = value }
        }
    }
}

extension AgentTextField {
    func styled() -> some View {
        padding(.horizontal, 8).frame(height: 30)
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(editing ? Palette.accent : Palette.line)
                    .allowsHitTesting(false)
            }
            .feedbackTarget("agent.input.\(field.rawValue)")
    }
}
