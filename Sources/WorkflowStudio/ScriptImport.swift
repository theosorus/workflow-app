import SwiftUI

/// One validation path for Finder, the library drop target and the open panel.
/// No copied files, generated models or executions on import.
struct ScriptImport {
    static let extensions = ["js", "mjs", "cjs"]
    private(set) var files: [WorkflowFile] = []
    private(set) var initialDocument: ScriptFile?
    private(set) var warningIssue: StudioError?
    var warning: String? { warningIssue?.displayMessage }

    init(_ urls: [URL]) {
        var seen = Set<String>()
        var issues: [StudioError] = []
        for url in urls {
            guard url.isFileURL, Self.extensions.contains(url.pathExtension.lowercased()) else {
                issues.append(StudioError("Choisis un fichier local au format .js, .mjs ou .cjs.", key: "import.invalidFile"))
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
                issues.append(issue.error(for: file))
            } catch {
                issues.append(StudioError(cause: error))
            }
        }
        if let first = issues.first {
            warningIssue = issues.count == 1 ? first : StudioError(
                first.message, line: first.line, needsRuntimeSetup: first.needsRuntimeSetup,
                diagnostic: first.diagnostic, key: first.messageKey, params: first.params, origin: first.origin,
                prefixKey: "import.ignored", prefixParams: ["count": AppLocalization.number(issues.count)]
            )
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
