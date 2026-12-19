import SwiftUI
import UniformTypeIdentifiers

/// The contents are always the full original text, regardless of the active
/// preview, collapsed fields or the size of the excerpt on screen.
struct ResultDocument: FileDocument {
    static let markdown = UTType(filenameExtension: "md", conformingTo: .plainText) ?? .plainText
    static var readableContentTypes: [UTType] { [.plainText, .json, markdown] }
    let text: String

    init(_ text: String) { self.text = text }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents, let decoded = String(data: bytes, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        text = decoded
    }

    var contents: FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { contents }

    static func type(structured: Bool, preview: ResultPreview?) -> UTType {
        if structured { return .json }
        if case .report = preview { return markdown }
        return .plainText
    }

    static func suggestedName(_ subject: String, type: UTType) -> String {
        let separators = CharacterSet.controlCharacters.union(.whitespacesAndNewlines)
            .union(CharacterSet(charactersIn: "/:\\"))
        let cleaned = subject.components(separatedBy: separators).filter { !$0.isEmpty }.joined(separator: " ")
        var stem = ""
        for character in cleaned {
            guard stem.utf8.count + character.utf8.count <= 160 else { break }
            stem.append(character)
        }
        stem = stem.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return (stem.isEmpty ? AppLocalization.text("Résultat") : stem) + "." + (type.preferredFilenameExtension ?? "txt")
    }
}

struct ExportResultButton: View {
    let value: String
    let subject: String
    let type: UTType
    let target: String
    @State private var exporting = false
    @State private var failure = false

    var body: some View {
        Button { exporting = true } label: {
            ViewThatFits(in: .horizontal) {
                Label("Exporter", systemImage: "arrow.down.doc").fixedSize()
                Image(systemName: "arrow.down.doc")
            }
        }
        .buttonStyle(StudioButton())
        .accessibilityLabel(AppLocalization.text("result.exportAccessibility", params: ["subject": subject]))
        .help(AppLocalization.text("result.exportHelp", params: ["extension": type.preferredFilenameExtension ?? "txt"]))
        .disabled(value.isEmpty)
        .feedbackTarget(target + ".export")
        .fileExporter(isPresented: $exporting, document: ResultDocument(value), contentType: type,
                      defaultFilename: ResultDocument.suggestedName(subject, type: type)) { result in
            if case .failure = result { failure = true }
        }
        .alert("Impossible d’enregistrer le résultat", isPresented: $failure) {
            Button("Fermer", role: .cancel) {}
        } message: {
            Text("Essaie un autre dossier ou copie le texte intégral.")
        }
    }
}
