import SwiftUI

/// One validation path for Finder, the library drop target and the open panel.
/// No copied files, generated models or executions on import.
struct ScriptImport {
    static let extensions = ["js", "mjs", "cjs"]
    private(set) var files: [WorkflowFile] = []
    private(set) var initialDocument: ScriptFile?
    private(set) var warning: String?

    init(_ urls: [URL]) {
        var seen = Set<String>()
        var issues: [String] = []
        for url in urls {
            guard url.isFileURL, Self.extensions.contains(url.pathExtension.lowercased()) else {
                issues.append(AppLocalization.text("Choisis un fichier local au format .js, .mjs ou .cjs."))
                continue
            }
            let fileURL = url.standardizedFileURL.resolvingSymlinksInPath()
            guard seen.insert(fileURL.path).inserted else { continue }
            let title = url.deletingPathExtension().lastPathComponent
            let file = WorkflowFile(path: fileURL.path, title: title)
            do {
                let document = try ScriptFile(at: fileURL)
                if files.isEmpty { initialDocument = document }
                files.append(file)
            } catch let issue as ScriptFileIssue {
                issues.append(issue.message(for: file))
            } catch {
                issues.append(error.localizedDescription)
            }
        }
        if let first = issues.first {
            warning = issues.count == 1 ? first : AppLocalization.text("import.ignored", params: ["count": AppLocalization.number(issues.count)]) + first
        }
    }
}

/// A Finder event can arrive while a launch sheet still owns another
/// document. Defer switching until that sheet (or the open alert) is gone.
struct IncomingScripts: ViewModifier {
    let studio: Studio
    @State private var incoming = [URL]()

    private var ready: [URL] {
        if studio.runSetup || studio.workflowSettingsOpen || studio.settingsOpen ||
            studio.searchOpen || studio.notice != nil { return [] }
        return incoming
    }

    func body(content: Content) -> some View {
        content
            .onOpenURL { incoming.append($0) }
            .onChange(of: ready) { _, urls in
                guard !urls.isEmpty else { return }
                incoming.removeAll()
                studio.openScripts(urls)
            }
    }
}
