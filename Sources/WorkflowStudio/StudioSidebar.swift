import SwiftUI

struct FlowMark: View {
    var body: some View {
        Canvas { context, size in
            context.withCGContext { canvas in
                StudioMark.paint(in: canvas, square: CGRect(origin: .zero, size: size))
            }
        }
        .accessibilityHidden(true)
    }
}

struct StudioSidebar: View {
    let studio: Studio
    let expanded: Bool
    @Binding var query: String
    @State private var lastViewport: SelectionViewport?
    @State private var unfolded: Set<String> = []

    private struct SelectionViewport: Equatable {
        let size: CGSize
        let visible: Bool
    }

    private let rowSpacing: CGFloat = 2

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 2) {
                action("Rechercher", "magnifyingglass", hint: "⌘K") { studio.searchOpen = true }
                    .feedbackTarget("navigation.search")
                    .keyboardShortcut("k", modifiers: .command)
                action("Tableau", "rectangle.split.3x1", selected: studio.area == .library) { studio.showLibrary() }
                    .feedbackTarget("sidebar.library")
                action("Builder", "sparkles", selected: studio.inBuilder, busy: studio.builder.busy) { studio.showBuilder() }
                    .feedbackTarget("sidebar.builder")
                action("Historique", "clock.arrow.circlepath", selected: studio.inHistory) { studio.loadHistory() }
                    .feedbackTarget("navigation.history")
            }
            .padding(.top, 2).padding(.bottom, 10)
            if expanded {
                files
            } else {
                VStack(spacing: 2) {
                    action("Créer avec le Builder", "plus") { studio.newBuilder() }
                        .feedbackTarget("sidebar.new")
                        .disabled(studio.builder.busy)
                    action("Ouvrir un script", "folder") { studio.openScript() }
                        .feedbackTarget("sidebar.open")
                    if let file = studio.selectedFile {
                        action(AppLocalization.text("Revenir à {title}", params: ["title": file.title]), "doc.text", selected: studio.area == .workflow) { studio.select(file) }
                            .feedbackTarget("sidebar.current")
                    }
                }
                Spacer()
            }
            connections
        }
        .padding(.horizontal, 8)
    }

    private var connections: some View {
        let problem = studio.runtime.pathIssue
        let installed = HarnessProfiles.supported.filter { studio.runtime.executable(for: $0) != nil }
        return Button { studio.showConnections() } label: {
            HStack(spacing: 9) {
                if expanded {
                    if problem == nil {
                        HStack(spacing: 5) {
                            ForEach(HarnessProfiles.supported) { harness in
                                HarnessLogo(harness: harness, size: 15)
                                    .opacity(installed.contains(harness) ? 1 : 0.25)
                                    .saturation(installed.contains(harness) ? 1 : 0)
                            }
                        }
                    } else {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(Palette.amber)
                    }
                    Text(problem?.title ?? AppLocalization.text("Connexions")).font(.system(size: 13)).foregroundStyle(Palette.ink).lineLimit(1)
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                }
                Image(systemName: "gearshape").font(.system(size: 14))
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 38)
        }
        .buttonStyle(StudioPlainButton())
        .padding(.vertical, 8)
        .help(problem?.errorDescription ?? AppLocalization.text("sidebar.connectionsHelp", params: [
            "harnesses": installed.isEmpty ? AppLocalization.text("sidebar.noHarness") : installed.map(\.title).joined(separator: ", "),
        ]))
        .localizedAccessibilityLabel("Connexions et runtime")
        .feedbackTarget("navigation.settings")
    }

    private func action(_ title: String, _ icon: String, selected: Bool = false, busy: Bool = false, hint: String? = nil,
                        _ action: @escaping () -> Void) -> some View {
        let text = AppLocalization.viewText(title)
        return Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 13.5)).frame(width: 18)
                if expanded {
                    Text(text).font(.system(size: 13)).foregroundStyle(Palette.ink).lineLimit(1)
                    Spacer(minLength: 0)
                    if busy { WorkSpinner() }
                    if let hint { Text(hint).font(.system(size: 11.5)).foregroundStyle(Palette.muted.opacity(0.8)) }
                }
            }
            .padding(.horizontal, expanded ? 9 : 0)
            .frame(maxWidth: .infinity, minHeight: 31)
            .overlay(alignment: .topTrailing) {
                if busy && !expanded { WorkSpinner(size: 10).padding(5) }
            }
        }
        .buttonStyle(StudioPlainButton(selected: selected))
        .help(hint.map { text + "  " + $0 } ?? text)
        .accessibilityLabel(text)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var files: some View {
        let files = studio.library.files
        let labels = WorkflowFile.qualifiers(in: files)
        let rowHeight: CGFloat = labels.isEmpty ? 32 : 40
        let matching = files.filter { $0.matches(query, qualifier: labels[$0.id]) }
        let selected = studio.area == .workflow ? studio.library.selected : nil
        let selectedIndex = matching.firstIndex { $0.id == selected }
        let visibleSelection = selectedIndex.map { matching[$0].id }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                SectionCaption(text: "Workflows").padding(.leading, 9)
                Spacer(minLength: 0)
                StudioIconButton(icon: "folder", label: "Ouvrir un script  ⌘O") { studio.openScript() }
                    .feedbackTarget("sidebar.open")
                StudioIconButton(icon: "plus", label: "Créer avec le Builder  ⌘N") { studio.newBuilder() }
                    .feedbackTarget("sidebar.new")
                    .disabled(studio.builder.busy)
            }
            if studio.area != .library && (files.count > 6 || !query.isEmpty) {
                SearchField(text: $query, placeholder: "Filtrer les workflows")
                    .feedbackTarget("sidebar.search")
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: rowSpacing) {
                        ForEach(matching) { file in
                            let runs = studio.recentRuns(of: file)
                            let open = !runs.isEmpty && (unfolded.contains(file.id) || selected == file.id)
                            fileRow(file, selected: selected == file.id, qualifier: labels[file.id], height: rowHeight,
                                    open: open, foldable: !runs.isEmpty && selected != file.id)
                            if open {
                                ForEach(runs.prefix(5)) { runRow($0) }
                            }
                        }
                        if matching.isEmpty {
                            Text(AppLocalization.viewText(query.trimmed.isEmpty ? "Aucun workflow enregistré" : "Aucun résultat"))
                                .font(.system(size: 12)).foregroundStyle(Palette.muted).padding(8)
                        }
                    }
                    // Follow a visible selection on resize, while respecting manual scrolling.
                    .onGeometryChange(for: SelectionViewport?.self) { geometry in
                        guard let selectedIndex, let frame = geometry.bounds(of: .scrollView) else { return nil }
                        let top = CGFloat(selectedIndex) * (rowHeight + rowSpacing)
                        return SelectionViewport(size: frame.size, visible: frame.minY <= top + 1 && frame.maxY >= top + rowHeight - 1)
                    } action: { current in
                        defer { lastViewport = current }
                        if let lastViewport, let current, lastViewport.size != current.size, lastViewport.visible,
                           !current.visible, let visibleSelection {
                            proxy.scrollTo(visibleSelection, anchor: .center)
                        }
                    }
                }
                .id(query.trimmed)
                .feedbackTarget("sidebar.files")
                .onChange(of: visibleSelection, initial: true) {
                    if let visibleSelection { proxy.scrollTo(visibleSelection, anchor: .center) }
                }
            }
        }
    }

    private func fileRow(_ file: WorkflowFile, selected: Bool, qualifier: String?, height: CGFloat,
                         open: Bool, foldable: Bool) -> some View {
        let missing = !FileManager.default.isReadableFile(atPath: file.path)
        let harnesses = missing ? [] : studio.harnesses(of: file)
        return Button { studio.select(file) } label: {
            HStack(spacing: 9) {
                Group {
                    if missing {
                        Image(systemName: "exclamationmark.circle").font(.system(size: 13)).foregroundStyle(Palette.rose)
                    } else {
                        HarnessLogo(harness: harnesses.first ?? .fake, size: 15)
                    }
                }
                .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.title).font(.system(size: 13)).foregroundStyle(Palette.ink).lineLimit(1)
                    if let detail = qualifier ?? (missing && height > 32 ? AppLocalization.text("Fichier introuvable") : nil) {
                        Text(detail).font(.system(size: 11)).foregroundStyle(missing ? Palette.rose : Palette.muted)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
                if studio.running && studio.liveRunPath == file.path {
                    WorkSpinner()
                } else if studio.dirty && studio.selectedFile?.id == file.id {
                    Circle().fill(Palette.amber).frame(width: 6, height: 6)
                }
            }
            .padding(.leading, 9).padding(.trailing, foldable ? 28 : 9)
            .frame(maxWidth: .infinity).frame(height: height)
        }
        .buttonStyle(StudioPlainButton(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help("\(file.title)\n\(file.path)")
        .contextMenu { FileActions(studio: studio, file: file) }
        .feedbackTarget("sidebar.file.\(file.id)")
        .overlay(alignment: .trailing) {
            if foldable {
                Button {
                    if open { unfolded.remove(file.id) } else { unfolded.insert(file.id) }
                } label: {
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Palette.muted).frame(width: 26, height: height).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppLocalization.text(open ? "sidebar.collapseRuns" : "sidebar.expandRuns", params: ["title": file.title]))
            }
        }
        .id(file.id)
    }

    private func runRow(_ run: HistoryRun) -> some View {
        let status = studio.displayedStatus(for: run)
        let mark = StatusMark(status: status)
        let current = studio.inHistory && studio.historySelection?.id == run.id
        return Button {
            if status == "running" { studio.showActiveRun() } else { studio.loadHistory(focusing: run.id) }
        } label: {
            HStack(spacing: 9) {
                Group {
                    if status == "running" { WorkSpinner(size: 11) }
                    else { Image(systemName: mark.icon).font(.system(size: 11.5)).foregroundStyle(mark.color) }
                }
                .frame(width: 18)
                Text(status == "completed" ? (run.simulated == true ? AppLocalization.text("Simulation") : AppLocalization.text("Exécution")) : mark.text)
                    .font(.system(size: 12.5)).lineLimit(1)
                Spacer(minLength: 0)
                Text(relativeAge(run.date)).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(Palette.muted.opacity(0.8))
            }
            .padding(.leading, 23).padding(.trailing, 9).frame(maxWidth: .infinity).frame(height: 28)
        }
        .buttonStyle(StudioPlainButton(selected: current))
        .help([mark.text, run.displayError, AppLocalization.date(run.date, dateStyle: .short, timeStyle: .short)].compactMap { $0 }.joined(separator: "\n"))
        .accessibilityLabel(AppLocalization.text("sidebar.runAccessibility", params: [
            "status": mark.text,
            "age": relativeAge(run.date),
        ]))
        .feedbackTarget("sidebar.run.\(run.id)")
    }
}

struct FileActions: View {
    let studio: Studio
    let file: WorkflowFile

    var body: some View {
        Button("Ouvrir le workflow") { studio.select(file) }
        Button("Afficher dans le Finder") { studio.revealScript(file) }
        Divider()
        Button("Retirer du tableau") { studio.removeFromLibrary(file) }
            .disabled(studio.running && studio.liveRunPath == file.path)
    }
}

extension WorkflowFile {
    func matches(_ query: String, qualifier: String? = nil) -> Bool {
        let text = query.trimmed
        return text.isEmpty || title.localizedStandardContains(text) || url.lastPathComponent.localizedStandardContains(text)
            || url.deletingLastPathComponent().lastPathComponent.localizedStandardContains(text)
            || qualifier?.localizedStandardContains(text) == true
            || (text.contains("/") && path.localizedStandardContains(text))
    }

    func scriptLabel(in files: [WorkflowFile]) -> String {
        let name = url.lastPathComponent
        guard let qualifier = Self.qualifiers(in: files)[id] else { return name }
        return qualifier == name || qualifier.hasSuffix("/" + name) ? qualifier : qualifier + "/" + name
    }

    // Use the shortest distinguishing suffix for workflows with identical titles.
    // If the script names are also identical, the parent folders carry the distinction.
    static func qualifiers(in files: [WorkflowFile]) -> [String: String] {
        var labels: [String: String] = [:]
        for group in Dictionary(grouping: files, by: \.title).values where group.count > 1 {
            let sameName = Set(group.map { $0.url.lastPathComponent }).count == 1
            let paths = group.map { $0.url.pathComponents.dropLast(sameName ? 1 : 0) }
            var depth = 1
            var names = paths.map { $0.last ?? "" }
            while Set(names).count < group.count && paths.contains(where: { $0.count > depth }) {
                depth += 1
                names = paths.map { $0.suffix(depth).joined(separator: "/") }
            }
            for (file, name) in zip(group, names) { labels[file.id] = name }
        }
        return labels
    }

    var displayPath: String { NSString(string: path).abbreviatingWithTildeInPath }
}

struct SearchField: View {
    @Binding var text: String
    var placeholder: String
    var findShortcut = false
    @FocusState private var searching: Bool

    var body: some View {
        let placeholder = AppLocalization.viewText(self.placeholder)
        HStack(spacing: 6) {
            if findShortcut {
                Button { searching = true } label: {
                    Image(systemName: "magnifyingglass").frame(width: 18, height: 26)
                }
                .buttonStyle(.plain).keyboardShortcut("f", modifiers: .command)
                .accessibilityLabel(placeholder).help(placeholder + "  ⌘F")
            } else {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
            }
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .focused($searching)
                .foregroundStyle(Palette.ink)
                .accessibilityLabel(placeholder)
                .onKeyPress(.escape) {
                    if !text.isEmpty { text = "" } else { searching = false }
                    return .handled
                }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).localizedAccessibilityLabel("Effacer la recherche")
            }
        }
        .font(.system(size: 12)).foregroundStyle(Palette.muted)
        .padding(.horizontal, 9).frame(height: 32)
        .background(Palette.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line).allowsHitTesting(false) }
    }
}
