import Foundation

/// Descriptive text is for the library only. Every template is a standalone
/// workflow that can also be opened in a text editor or run with dw.
enum WorkflowTemplate: String, CaseIterable, Identifiable {
    case audit = "audit-parcours"
    case release = "preparer-livraison"
    case notes = "synthese-notes"

    var id: String { rawValue }

    var title: String {
        let key = switch self {
        case .audit: "Audit d’un parcours"
        case .release: "Préparer une livraison"
        case .notes: "Synthèse de notes"
        }
        return AppLocalization.text(key)
    }

    var detail: String {
        let key = switch self {
        case .audit: "Croiser usage et accessibilité, puis prioriser les corrections."
        case .release: "Préparer les contrôles et une note de version."
        case .notes: "Extraire les décisions et vérifier le compte rendu."
        }
        return AppLocalization.text(key)
    }

    var icon: String {
        switch self {
        case .audit: "rectangle.and.text.magnifyingglass"
        case .release: "shippingbox"
        case .notes: "text.alignleft"
        }
    }

    var resource: URL? { Self.resource(rawValue, language: AppLocalization.language) }

    static func resource(_ name: String, language: AppLocalization.Language = AppLocalization.language) -> URL? {
        let localized = language == .en ? name + ".en" : name
        if let file = Bundle.main.url(forResource: localized, withExtension: "js") { return file }
        // A packaged app uses Contents/Resources. SwiftPM's generated accessor
        // traps if a distribution without a separate SwiftPM bundle calls it.
        guard Bundle.main.bundleURL.pathExtension != "app" else { return nil }
        return Bundle.module.url(forResource: localized, withExtension: "js", subdirectory: "Resources")
    }

    static func destination(in storage: URL, named title: String) throws -> URL {
        let directory = storage.appendingPathComponent("Workflows", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let words = title.lowercased().split { !$0.isLetter && !$0.isNumber }
        let stem = String(words.joined(separator: "-").prefix(48))
        let name = stem.isEmpty || stem.utf8.count > 200 ? "workflow" : stem
        var url = directory.appendingPathComponent(name + ".workflow.js")
        var suffix = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(name)-\(suffix).workflow.js")
            suffix += 1
        }
        return url
    }
}
