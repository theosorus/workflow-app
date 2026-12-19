import AppKit
import SwiftUI

/// A workflow keeps its text view and its native undo stack while the graph
/// or activity tab is open. A new document never adopts another file's edits.
@MainActor
final class ScriptEditorSession {
    private var document: ScriptDocument?

    fileprivate func open(_ documentKey: String?) -> ScriptDocument {
        if let document, document.documentKey == documentKey { return document }
        let next = ScriptDocument(documentKey: documentKey)
        document = next
        return next
    }
}

struct JavaScriptEditor: View {
    @Binding var text: String
    var readOnly = false
    var line: Int?
    var navigation = 0
    var errorLine: Int?
    var session: ScriptEditorSession?
    var documentID: String?
    var graph: WorkflowGraph?
    var revealNode: ((String) -> Void)?
    var compact = false
    var editorLabel: String?

    @State private var position = ScriptPosition()

    var body: some View {
        VStack(spacing: 0) {
            NativeEditor(editor: self, position: position)
            if !compact {
                Divider().overlay(Palette.line)
                EditorToolbar(position: position, readOnly: readOnly, graph: graph, revealNode: revealNode)
            }
        }
    }
}

@MainActor
@Observable
private final class ScriptPosition {
    var line = 1
    var column = 1
    var count = 1
    @ObservationIgnored weak var document: ScriptDocument?
}

private struct EditorToolbar: View {
    let position: ScriptPosition
    let readOnly: Bool
    let graph: WorkflowGraph?
    let revealNode: ((String) -> Void)?
    @State private var target: String?
    @FocusState private var editing: Bool

    private var destinations: [GraphNode] {
        guard let graph else { return [] }
        let candidates = graph.flattened.filter { $0.line == position.line && $0.kind != .lane }
        let agents = candidates.filter { $0.kind == .agent }
        return agents.isEmpty ? candidates : agents
    }

    private var graphLabel: some View {
        Label(AppLocalization.text("Voir dans le graphe"), systemImage: "point.3.connected.trianglepath.dotted")
            .foregroundStyle(Palette.sky)
            .padding(.horizontal, 8).frame(height: 27)    }

    var body: some View {
        HStack(spacing: 5) {
            let nodes = destinations
            if let destination = nodes.first, let revealNode {
                if nodes.count == 1 {
                    Button { revealNode(destination.id) } label: { graphLabel }
                        .help(destination.displayTitle)
                        .accessibilityHint(destination.displayTitle)
                        .feedbackTarget("script.graph")
                } else {
                    Menu {
                        ForEach(nodes) { node in Button(node.displayTitle) { revealNode(node.id) } }
                    } label: { graphLabel }
                    .menuStyle(.borderlessButton).fixedSize()
                }
            } else {
                Label(AppLocalization.text(readOnly ? "Lecture seule" : "JavaScript"), systemImage: readOnly ? "lock" : "curlybraces")
                    .padding(.leading, 6).foregroundStyle(Palette.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
            if target != nil {
                let number = Int(target?.trimmed ?? "") ?? 0
                let valid = (1...max(1, position.count)).contains(number)
                Text("Ligne").foregroundStyle(Palette.muted)
                TextField("1…\(position.count)", text: Binding(get: { target ?? "" }, set: { target = $0 }))
                    .textFieldStyle(.plain).monospacedDigit()
                    .foregroundStyle(valid || target == "" ? Palette.ink : Palette.amber)
                    .padding(.horizontal, 6).frame(width: 78, height: 24)
                    .background(Palette.background, in: RoundedRectangle(cornerRadius: 5))
                    .focused($editing)
                    .accessibilityLabel(AppLocalization.text("Numéro de ligne, de 1 à {count}", params: ["count": AppLocalization.number(position.count)]))
                    .onSubmit {
                        guard let line = Int(target?.trimmed ?? ""), (1...position.count).contains(line) else { return }
                        position.document?.reveal(line)
                        target = nil
                    }
                    .onExitCommand {
                        target = nil
                        position.document?.focus()
                    }
                    .onAppear { editing = true }
                    .onChange(of: editing) { if !editing { target = nil } }
                    .feedbackTarget("script.line.field")
                Text(AppLocalization.text("sur {count}", params: ["count": AppLocalization.number(position.count)])).foregroundStyle(Palette.muted)
            } else {
                Button { target = "" } label: {
                    Text(AppLocalization.text("Ligne {line} · Col. {column}", params: [
                        "line": AppLocalization.number(position.line),
                        "column": AppLocalization.number(position.column),
                    ]))
                        .monospacedDigit().padding(.horizontal, 7).frame(height: 27)
                }
                .keyboardShortcut("l", modifiers: .command)
                .localizedHelp("Atteindre une ligne  ⌘L")
                .localizedAccessibilityLabel("Atteindre une ligne")
                .accessibilityValue(AppLocalization.text("Ligne {line} sur {count}, colonne {column}", params: [
                    "line": AppLocalization.number(position.line),
                    "count": AppLocalization.number(position.count),
                    "column": AppLocalization.number(position.column),
                ]))
                .feedbackTarget("script.line")
            }
            Divider().overlay(Palette.line).frame(height: 14)
            Button { position.document?.find() } label: {
                Image(systemName: "magnifyingglass").frame(width: 29, height: 27)
            }
            .keyboardShortcut("f", modifiers: .command)
            .localizedHelp("Rechercher dans le script  ⌘F")
            .localizedAccessibilityLabel("Rechercher dans le script")
            .feedbackTarget("script.find")
        }
        .buttonStyle(StudioPlainButton())
        .font(.system(size: 12, weight: .medium))
        .lineLimit(1)
        .frame(height: 36).padding(.horizontal, 8).background(Palette.panel)
    }
}

private struct NativeEditor: NSViewRepresentable {
    let editor: JavaScriptEditor
    let position: ScriptPosition

    func makeCoordinator() -> Coordinator {
        let document = editor.session?.open(editor.documentID) ?? ScriptDocument(documentKey: editor.documentID)
        return Coordinator(editor: editor, position: position, document: document)
    }

    func makeNSView(context: Context) -> NSView {
        let host = NSView()
        let coordinator = context.coordinator
        let document = coordinator.document
        document.frame = host.bounds
        document.autoresizingMask = [.width, .height]
        host.addSubview(document)
        document.view.delegate = coordinator
        position.document = document
        coordinator.update(mounting: true)
        return host
    }

    func updateNSView(_ host: NSView, context: Context) {
        context.coordinator.editor = editor
        context.coordinator.update()
    }

    static func dismantleNSView(_ host: NSView, coordinator: Coordinator) {
        coordinator.highlightTask?.cancel()
        let document = coordinator.document
        guard document.superview === host else { return }
        document.view.breakUndoCoalescing()
        document.view.delegate = nil
        document.removeFromSuperview()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var editor: JavaScriptEditor
        let position: ScriptPosition
        let document: ScriptDocument
        var highlightTask: Task<Void, Never>?
        private var pendingPosition = false

        init(editor: JavaScriptEditor, position: ScriptPosition, document: ScriptDocument) {
            self.editor = editor
            self.position = position
            self.document = document
        }

        deinit { highlightTask?.cancel() }

        func update(mounting: Bool = false) {
            let view = document.view
            if view.isEditable == editor.readOnly || mounting {
                view.isEditable = !editor.readOnly
                view.allowsUndo = !editor.readOnly
            }
            let accessibilityLabel = editor.editorLabel.map { AppLocalization.viewText($0) } ?? AppLocalization.text(
                editor.readOnly ? "Aperçu du script JavaScript" : "Script JavaScript"
            )
            if view.accessibilityLabel() != accessibilityLabel { view.setAccessibilityLabel(accessibilityLabel) }
            let changed = !view.string.utf8.elementsEqual(editor.text.utf8)
            if changed {
                let selection = view.selectedRange()
                let origin = editor.readOnly ? .zero : document.scroll.contentView.bounds.origin
                view.breakUndoCoalescing()
                view.textStorage?.setAttributedString(NSAttributedString(string: editor.text, attributes: CodeTheme.attributes))
                let source = editor.text as NSString
                var location = editor.readOnly ? 0 : min(selection.location, source.length)
                if location < source.length { location = source.rangeOfComposedCharacterSequence(at: location).location }
                view.setSelectedRange(NSRange(location: location, length: 0))
                view.typingAttributes = CodeTheme.attributes
                document.scroll.contentView.scroll(to: origin)
                document.undo.removeAllActions()
                document.gutter.readLines()
            }
            if changed || (mounting && document.tokens == nil) { highlight(delayed: false) }
            document.gutter.errorLine = editor.errorLine
            let jump = document.line != editor.line || document.navigation != editor.navigation || (changed && editor.readOnly)
            document.line = editor.line
            document.navigation = editor.navigation
            if mounting || jump {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.document.view.delegate === self else { return }
                    if !self.editor.readOnly && (!self.editor.compact || jump) { self.document.focus() }
                    if jump, let line = self.editor.line { self.document.reveal(line) }
                    self.updatePosition()
                }
            }
            if changed { updatePosition() }
        }

        func textDidChange(_ notification: Notification) {
            guard !editor.readOnly else { return }
            document.gutter.readLines()
            editor.text = document.view.string
            highlight(delayed: true)
            updatePosition()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            document.gutter.needsDisplay = true
            document.view.needsDisplay = true
            updatePosition()
        }

        func undoManager(for view: NSTextView) -> UndoManager? { document.undo }

        private func updatePosition() {
            guard !pendingPosition else { return }
            pendingPosition = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                pendingPosition = false
                let selection = document.view.selectedRange()
                let source = document.view.string as NSString
                let gutter = document.gutter
                let line = gutter.lineIndex(containing: selection.location) + 1
                guard let start = gutter.offset(of: line), start <= selection.location, selection.location <= source.length else { return }
                position.line = line
                position.count = gutter.count
                position.column = source.substring(with: NSRange(location: start, length: selection.location - start)).count + 1
            }
        }

        private func highlight(delayed: Bool) {
            highlightTask?.cancel()
            document.tokens = nil
            let source = document.view.string
            highlightTask = Task { [weak document] in
                if delayed { try? await Task.sleep(for: .milliseconds(65)) }
                guard !Task.isCancelled else { return }
                let scan = Task.detached(priority: .userInitiated) { JavaScriptSyntax.tokens(in: source) }
                let tokens = await withTaskCancellationHandler {
                    await scan.value
                } onCancel: {
                    scan.cancel()
                }
                guard !Task.isCancelled, let document, source.utf8.elementsEqual(document.view.string.utf8) else { return }
                document.tokens = tokens
                document.applyColors()
            }
        }
    }
}

private final class ScriptDocument: NSView {
    let documentKey: String?
    let scroll = NSScrollView()
    let view = CodeTextView(usingTextLayoutManager: false)
    let gutter: LineNumberGutter
    let undo = UndoManager()
    var navigation = 0
    var line: Int?
    var tokens: [JavaScriptSyntax.Token]? { didSet { colorBand = nil } }
    private var colorBand: NSRange?
    private var coloring = false

    init(documentKey: String?) {
        self.documentKey = documentKey
        gutter = LineNumberGutter(scroll: scroll, editor: view)
        super.init(frame: .zero)
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.backgroundColor = CodeTheme.background

        view.isRichText = false
        view.importsGraphics = false
        view.isSelectable = true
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
        view.layoutManager?.allowsNonContiguousLayout = true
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

        scroll.documentView = view
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(gutter)
        addSubview(scroll)
        NSLayoutConstraint.activate([
            gutter.leadingAnchor.constraint(equalTo: leadingAnchor),
            gutter.topAnchor.constraint(equalTo: topAnchor),
            gutter.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: gutter.trailingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        gutter.onScroll = { [weak self] in self?.applyColors() }
        view.gutter = gutter
    }

    required init?(coder: NSCoder) { nil }

    func focus() { window?.makeFirstResponder(view) }

    func find() {
        focus()
        let action = NSMenuItem()
        action.tag = Int(NSTextFinder.Action.showFindInterface.rawValue)
        view.performTextFinderAction(action)
    }

    func reveal(_ line: Int) {
        guard let offset = gutter.offset(of: line) else { return }
        if view.isEditable { focus() }
        view.setSelectedRange(NSRange(location: offset, length: 0))
        view.scrollRangeToVisible(view.selectedRange())
    }

    // Tokenize the complete JavaScript off the main actor so multiline strings
    // stay correct. Color only the current viewport and a margin for scrolling.
    func applyColors() {
        guard !coloring, let tokens, let layout = view.layoutManager, let storage = view.textStorage,
              let container = view.textContainer, !view.visibleRect.isEmpty else { return }
        coloring = true
        defer { coloring = false }
        let origin = view.textContainerOrigin
        let region = view.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        func characters(in rect: NSRect) -> NSRange {
            layout.characterRange(forGlyphRange: layout.glyphRange(forBoundingRect: rect, in: container), actualGlyphRange: nil)
        }
        if let colorBand {
            let visible = characters(in: region)
            if colorBand.location <= visible.location && NSMaxRange(colorBand) >= NSMaxRange(visible) { return }
        }
        let band = characters(in: region.insetBy(dx: 0, dy: -region.height * 2))
        colorBand = band
        layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: storage.length))
        for token in JavaScriptSyntax.tokens(tokens, intersecting: band) {
            layout.addTemporaryAttribute(.foregroundColor, value: CodeTheme.color(for: token.kind),
                                         forCharacterRange: NSIntersectionRange(token.range, band))
        }
    }
}

private final class CodeTextView: NSTextView {
    weak var gutter: LineNumberGutter?
    override func insertTab(_ sender: Any?) {
        if selectedRange().length == 0 || !shiftIndent(removing: false) { super.insertTab(sender) }
    }

    override func insertBacktab(_ sender: Any?) {
        if !shiftIndent(removing: true) { super.insertBacktab(sender) }
    }

    /// A plain NSTextView replaces a whole selected block with one tab.
    /// Edit its indentation as one operation and retain the line endings.
    private func shiftIndent(removing: Bool) -> Bool {
        guard isEditable, !hasMarkedText(), selectedRanges.count == 1 else { return false }
        let source = string as NSString
        let selection = selectedRange()
        let block = source.lineRange(for: selection)
        var start = block.location
        var edited = ""
        while start < NSMaxRange(block) {
            let range = source.lineRange(for: NSRange(location: start, length: 0))
            let line = source.substring(with: range)
            if removing {
                let count = line.first == "\t" ? 1 : line.prefix(2).prefix { $0 == " " }.count
                edited += line.dropFirst(count)
            } else {
                if line.first?.isNewline == false { edited += line.first == "\t" ? "\t" : "  " }
                edited += line
            }
            start = NSMaxRange(range)
        }
        let length = edited.utf16.count
        guard length != block.length else { return true }
        breakUndoCoalescing()
        insertText(edited, replacementRange: block)
        if selection.length > 0 {
            setSelectedRange(NSRange(location: block.location, length: length))
        } else {
            let caret = max(block.location, selection.location + length - block.length)
            setSelectedRange(NSRange(location: caret, length: 0))
        }
        return true
    }

    override func insertNewline(_ sender: Any?) {
        guard isEditable, !hasMarkedText(), selectedRanges.count == 1 else { return super.insertNewline(sender) }
        let source = string as NSString
        let selection = selectedRange()
        var start = 0, end = 0, contentEnd = 0
        source.getLineStart(&start, end: &end, contentsEnd: &contentEnd, for: NSRange(location: selection.location, length: 0))
        let before = source.substring(with: NSRange(location: start, length: selection.location - start))
        let indent = before.prefix { $0 == " " || $0 == "\t" }
        if end == contentEnd, start > 0 {
            source.getLineStart(nil, end: &end, contentsEnd: &contentEnd, for: NSRange(location: start - 1, length: 0))
        }
        let newline = end > contentEnd ? source.substring(with: NSRange(location: contentEnd, length: end - contentEnd)) : "\n"
        insertText(newline + indent, replacementRange: selection)
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let gutter, let layout = layoutManager, let container = textContainer,
              let length = textStorage?.length else { return }
        let origin = textContainerOrigin
        let glyphs = layout.glyphRange(forBoundingRect: rect.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
        let drawn = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        func drawLine(_ offset: Int, color: NSColor) {
            guard offset >= drawn.location, offset <= NSMaxRange(drawn) else { return }
            let fragment = offset < length
                ? layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: offset), effectiveRange: nil)
                : layout.extraLineFragmentRect
            color.setFill()
            NSRect(x: 0, y: fragment.minY + origin.y, width: bounds.width, height: fragment.height).intersection(rect).fill()
        }
        if let line = gutter.errorLine, let offset = gutter.offset(of: line) {
            drawLine(offset, color: CodeTheme.amber.withAlphaComponent(0.12))
        }
        let selection = selectedRange()
        if selection.length == 0 && gutter.lineIndex(containing: selection.location) + 1 != gutter.errorLine {
            drawLine(selection.location, color: CodeTheme.accent.withAlphaComponent(0.09))
        }
    }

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
    var count: Int { offsets.count }
    var onScroll: (() -> Void)?
    var errorLine: Int? {
        didSet {
            if errorLine != oldValue {
                needsDisplay = true
                editor?.needsDisplay = true
            }
        }
    }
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

    @objc private func scrollChanged() {
        needsDisplay = true
        onScroll?()
    }

    override func mouseDown(with event: NSEvent) {
        guard let editor else { return }
        let point = editor.convert(event.locationInWindow, from: nil)
        let line = lineIndex(containing: editor.characterIndexForInsertion(at: point))
        let end = offset(of: line + 2) ?? editor.string.utf16.count
        window?.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: offsets[line], length: end - offsets[line]))
    }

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
            let error = errorLine == index + 1
            let tint = error ? CodeTheme.amber : index == selected ? CodeTheme.accent : CodeTheme.gutterText
            if error || index == selected {
                tint.withAlphaComponent(0.13).setFill()
                NSRect(x: 0, y: position.y, width: bounds.width, height: fragment.height).fill()
                tint.setFill()
                NSRect(x: bounds.maxX - 3, y: position.y, width: 3, height: fragment.height).fill()
            }
            let label = NSAttributedString(string: String(index + 1), attributes: [
                .font: CodeTheme.gutterFont, .foregroundColor: tint
            ])
            label.draw(at: CGPoint(x: bounds.maxX - label.size().width - 10,
                                   y: position.y + (fragment.height - label.size().height) / 2))
        }
    }

    func lineIndex(containing offset: Int) -> Int {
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
    static let background = NSColor(Palette.background)
    static let gutter = NSColor(Palette.sidebar)
    static let separator = NSColor(Palette.line)
    static let text = NSColor(Palette.ink)
    static let gutterText = NSColor(Palette.muted).withAlphaComponent(0.8)
    static let accent = NSColor(Palette.accent)
    static let selection = accent.withAlphaComponent(0.25)
    static let amber = NSColor(Palette.amber)
    private static let mint = NSColor(Palette.mint)
    private static let cyan = NSColor(Palette.sky)
    private static let blue = cyan.blended(withFraction: 0.53, of: text) ?? cyan
    private static let comment = NSColor(Palette.muted)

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
        case .keyword: accent
        case .literal, .number, .regexp: amber
        case .string: mint
        case .comment: comment
        case .workflow, .delimiter: cyan
        case .property: blue
        }
    }
}
