import AppKit
import SwiftUI

struct JavaScriptEditor: NSViewRepresentable {
    @Binding var text: String
    var readOnly = false
    var line: Int?

    func makeCoordinator() -> Coordinator { Coordinator(editor: self) }

    func makeNSView(context: Context) -> NSView {
        let surface = NSView()
        let scroll = NSScrollView()
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.backgroundColor = CodeTheme.background

        let view = CodeTextView(usingTextLayoutManager: false)
        view.isRichText = false
        view.importsGraphics = false
        view.isEditable = !readOnly
        view.isSelectable = true
        view.allowsUndo = !readOnly
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.smartInsertDeleteEnabled = false
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.containerSize = NSSize(width: 1, height: CGFloat.greatestFiniteMagnitude)
        view.textContainerInset = NSSize(width: 12, height: 12)
        view.backgroundColor = CodeTheme.background
        view.textColor = CodeTheme.text
        view.insertionPointColor = CodeTheme.text
        view.font = CodeTheme.font
        view.defaultParagraphStyle = CodeTheme.paragraph
        view.typingAttributes = CodeTheme.attributes
        view.selectedTextAttributes = [.backgroundColor: CodeTheme.selection]
        view.setAccessibilityLabel(readOnly ? "Aperçu du script JavaScript" : "Script JavaScript")

        scroll.documentView = view
        let gutter = LineNumberGutter(scroll: scroll, editor: view)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(gutter)
        surface.addSubview(scroll)
        NSLayoutConstraint.activate([
            gutter.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            gutter.topAnchor.constraint(equalTo: surface.topAnchor),
            gutter.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: gutter.trailingAnchor),
            scroll.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: surface.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: surface.bottomAnchor)
        ])

        view.delegate = context.coordinator
        context.coordinator.scrollView = scroll
        context.coordinator.gutter = gutter
        context.coordinator.update(scroll, view: view)
        return surface
    }

    func updateNSView(_ surface: NSView, context: Context) {
        guard let scroll = context.coordinator.scrollView, let view = scroll.documentView as? NSTextView else { return }
        context.coordinator.editor = self
        context.coordinator.update(scroll, view: view)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var editor: JavaScriptEditor
        private let undo = UndoManager()
        private var highlightTask: Task<Void, Never>?
        private var currentLine: Int?
        fileprivate weak var scrollView: NSScrollView?
        fileprivate weak var gutter: LineNumberGutter?

        init(editor: JavaScriptEditor) { self.editor = editor }

        deinit { highlightTask?.cancel() }

        func update(_ scroll: NSScrollView, view: NSTextView) {
            if view.isEditable == editor.readOnly {
                view.isEditable = !editor.readOnly
                view.allowsUndo = !editor.readOnly
                view.setAccessibilityLabel(editor.readOnly ? "Aperçu du script JavaScript" : "Script JavaScript")
            }

            if !view.string.utf8.elementsEqual(editor.text.utf8) {
                let selection = view.selectedRange()
                let origin = scroll.contentView.bounds.origin
                view.textStorage?.setAttributedString(NSAttributedString(string: editor.text, attributes: CodeTheme.attributes))
                let length = view.textStorage?.length ?? 0
                let location = min(selection.location, length)
                view.setSelectedRange(NSRange(location: location, length: min(selection.length, length - location)))
                view.typingAttributes = CodeTheme.attributes
                scroll.contentView.scroll(to: origin)
                scroll.reflectScrolledClipView(scroll.contentView)
                undo.removeAllActions()
                gutter?.readLines()
                highlight(view, delayed: false)
            }

            if editor.line != currentLine {
                currentLine = editor.line
                if let line = editor.line, let offset = gutter?.offset(of: line) {
                    let caret = NSRange(location: offset, length: 0)
                    DispatchQueue.main.async { [weak self, weak view] in
                        guard self?.currentLine == line, let view, let length = view.textStorage?.length,
                              offset <= length else { return }
                        view.setSelectedRange(caret)
                        view.scrollRangeToVisible(caret)
                    }
                }
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, !editor.readOnly else { return }
            gutter?.readLines()
            editor.text = view.string
            highlight(view, delayed: true)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            gutter?.needsDisplay = true
        }

        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        private func highlight(_ view: NSTextView, delayed: Bool) {
            highlightTask?.cancel()
            let source = view.string
            highlightTask = Task { [weak view] in
                if delayed {
                    try? await Task.sleep(for: .milliseconds(65))
                }
                guard !Task.isCancelled else { return }
                let scan = Task.detached(priority: .userInitiated) { JavaScriptSyntax.tokens(in: source) }
                let tokens = await withTaskCancellationHandler {
                    await scan.value
                } onCancel: {
                    scan.cancel()
                }
                guard !Task.isCancelled, let view, source.utf8.elementsEqual(view.string.utf8),
                      let layout = view.layoutManager, let storage = view.textStorage else { return }

                // Temporary display attributes leave text, typing state, copy and undo untouched.
                let range = NSRange(location: 0, length: storage.length)
                layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
                for token in tokens {
                    layout.addTemporaryAttribute(.foregroundColor, value: CodeTheme.color(for: token.kind),
                                                 forCharacterRange: token.range)
                }
            }
        }
    }
}

private final class CodeTextView: NSTextView {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self,
           event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "f" {
            let command = NSMenuItem()
            command.tag = Int(NSTextFinder.Action.showFindInterface.rawValue)
            performTextFinderAction(command)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private final class LineNumberGutter: NSView {
    private weak var editor: NSTextView?
    private var offsets = [0]
    private lazy var columnWidth = widthAnchor.constraint(equalToConstant: 44)

    init(scroll: NSScrollView, editor: NSTextView) {
        self.editor = editor
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        columnWidth.isActive = true
        setAccessibilityElement(false)

        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrollChanged),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
    }

    required init?(coder: NSCoder) { nil }

    deinit { NotificationCenter.default.removeObserver(self) }

    override var isFlipped: Bool { true }

    func readLines() {
        guard let editor else { return }
        let source = editor.string as NSString
        offsets = [0]
        var position = 0
        while position < source.length {
            var end = 0
            var endOfText = 0
            source.getLineStart(nil, end: &end, contentsEnd: &endOfText,
                                for: NSRange(location: position, length: 0))
            if end > endOfText { offsets.append(end) }
            position = end
        }
        columnWidth.constant = max(44, CGFloat(String(offsets.count).count * 8 + 20))
        needsDisplay = true
    }

    func offset(of line: Int) -> Int? {
        guard line > 0, line <= offsets.count else { return nil }
        return offsets[line - 1]
    }

    @objc private func scrollChanged() { needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let visible = dirtyRect.intersection(bounds)
        guard !visible.isEmpty else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        visible.clip()
        CodeTheme.gutter.setFill()
        visible.fill()
        CodeTheme.separator.setFill()
        NSRect(x: bounds.maxX - 1, y: visible.minY, width: 1, height: visible.height).fill()
        drawNumbers()
    }

    private func drawNumbers() {
        guard let editor, let layout = editor.layoutManager, let container = editor.textContainer,
              let length = editor.textStorage?.length else { return }
        let origin = editor.textContainerOrigin
        let visible = editor.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
        let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let lastVisible = NSMaxRange(characters)
        let firstLine = lineIndex(containing: characters.location)
        let selected = lineIndex(containing: editor.selectedRange().location)

        for index in firstLine..<offsets.count {
            let offset = offsets[index]
            guard offset <= lastVisible else { break }
            let fragment: CGRect
            if offset < length {
                let glyph = layout.glyphIndexForCharacter(at: offset)
                fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            } else {
                fragment = layout.extraLineFragmentRect
            }
            let position = convert(CGPoint(x: 0, y: fragment.minY + origin.y), from: editor)
            let label = NSAttributedString(string: String(index + 1), attributes: [
                .font: CodeTheme.gutterFont, .foregroundColor: index == selected ? CodeTheme.text : CodeTheme.gutterText
            ])
            label.draw(at: CGPoint(x: bounds.maxX - label.size().width - 10,
                                   y: position.y + (fragment.height - label.size().height) / 2))
        }
    }

    private func lineIndex(containing offset: Int) -> Int {
        var left = 0
        var right = offsets.count
        while left + 1 < right {
            let middle = (left + right) / 2
            if offsets[middle] <= offset { left = middle } else { right = middle }
        }
        return left
    }
}

private enum CodeTheme {
    static let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    static let gutterFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    static let background = NSColor(srgbRed: 0.055, green: 0.070, blue: 0.085, alpha: 1)
    static let gutter = NSColor(srgbRed: 0.075, green: 0.091, blue: 0.110, alpha: 1)
    static let separator = NSColor(srgbRed: 0.17, green: 0.21, blue: 0.25, alpha: 1)
    static let text = NSColor(srgbRed: 0.89, green: 0.93, blue: 0.95, alpha: 1)
    static let gutterText = NSColor(srgbRed: 0.49, green: 0.58, blue: 0.64, alpha: 1)
    static let selection = NSColor(srgbRed: 0.19, green: 0.32, blue: 0.37, alpha: 1)
    private static let violet = NSColor(srgbRed: 0.76, green: 0.71, blue: 0.98, alpha: 1)
    private static let mint = NSColor(srgbRed: 0.61, green: 0.90, blue: 0.75, alpha: 1)
    private static let amber = NSColor(srgbRed: 0.98, green: 0.79, blue: 0.52, alpha: 1)
    private static let cyan = NSColor(srgbRed: 0.56, green: 0.84, blue: 0.98, alpha: 1)
    private static let blue = NSColor(srgbRed: 0.67, green: 0.78, blue: 0.88, alpha: 1)
    private static let comment = NSColor(srgbRed: 0.56, green: 0.64, blue: 0.70, alpha: 1)

    static let paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.defaultTabInterval = ceil(("    " as NSString).size(withAttributes: [.font: font]).width)
        style.tabStops = []
        return style
    }()

    static var attributes: [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: text, .paragraphStyle: paragraph, .ligature: 0]
    }

    static func color(for kind: JavaScriptSyntax.Kind) -> NSColor {
        switch kind {
        case .keyword: violet
        case .literal, .number, .regexp: amber
        case .string: mint
        case .comment: comment
        case .workflow, .delimiter: cyan
        case .property: blue
        }
    }
}
