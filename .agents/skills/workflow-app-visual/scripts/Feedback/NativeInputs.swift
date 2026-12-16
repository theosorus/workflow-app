import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

@MainActor
extension FeedbackHost {
    func menu(containing title: String) -> NSPopUpButton? {
        func find(_ view: NSView) -> NSPopUpButton? {
            if let menu = view as? NSPopUpButton, menu.itemTitles.contains(title), !menu.isHiddenOrHasHiddenAncestor {
                return menu
            }
            for child in view.subviews {
                if let menu = find(child) { return menu }
            }
            return nil
        }
        return find(view)
    }

    func choose(_ value: String, inMenuContaining key: String) throws {
        guard let popup = menu(containing: key), popup.itemTitles.contains(value), popup.isEnabled else {
            throw StudioError("Le sélecteur de « \(key) » ne propose pas « \(value) ».")
        }
        guard let menu = popup.menu else { throw StudioError("Menu natif absent.") }
        menu.performActionForItem(at: popup.indexOfItem(withTitle: value))
    }

    func replaceFocusedText(_ text: String) async throws {
        try await wait("le champ à corriger") { self.window.firstResponder is NSTextView }
        guard let editor = window.firstResponder as? NSTextView else {
            throw StudioError("Le contrôle actif n’est pas un éditeur de texte.")
        }
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
    }

    func enterText(_ text: String, into identifier: String) async throws {
        try await wait("le champ \(identifier)") { self.isEnabled(identifier) }
        let frame = try control(identifier).frame
        guard bounds.insetBy(dx: -1, dy: -1).contains(frame), !frame.isEmpty else {
            throw StudioError("Le champ \(identifier) est hors de la fenêtre.")
        }
        // NSTextField tracks mouse-up synchronously. Focus the measured field in this
        // test window and use AppKit's field editor without the system event queue.
        let point = CGPoint(x: frame.midX, y: bounds.height - frame.midY)
        guard let control = view.hitTest(point), window.makeFirstResponder(control) else {
            throw StudioError("Impossible de cibler le champ \(identifier).")
        }
        try await replaceFocusedText(text)
    }
}
