import SwiftUI

/// A pair of paths meeting at a common output. The silhouette is repeated
/// on the library illustration and in the application icon.
struct FlowMark: View {
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 32
            context.scaleBy(x: scale, y: scale)
            let tile = RoundedRectangle(cornerRadius: 9, style: .continuous)
                .path(in: CGRect(x: 0, y: 0, width: 32, height: 32))
            context.fill(tile, with: .linearGradient(Gradient(colors: [Palette.accent, Palette.sky]),
                                                        startPoint: .zero, endPoint: CGPoint(x: 32, y: 32)))
            let style = StrokeStyle(lineWidth: 3.1, lineCap: .round, lineJoin: .round)
            var path = Path()
            path.move(to: CGPoint(x: 8, y: 9))
            path.addCurve(to: CGPoint(x: 24, y: 22), control1: CGPoint(x: 18, y: 9), control2: CGPoint(x: 14, y: 22))
            path.move(to: CGPoint(x: 8, y: 22))
            path.addCurve(to: CGPoint(x: 24, y: 9), control1: CGPoint(x: 18, y: 22), control2: CGPoint(x: 14, y: 9))
            context.stroke(path, with: .color(Palette.background), style: style)
            for p in [CGPoint(x: 8, y: 9), CGPoint(x: 8, y: 22), CGPoint(x: 24, y: 9), CGPoint(x: 24, y: 22)] {
                context.fill(Path(ellipseIn: CGRect(x: p.x - 2.65, y: p.y - 2.65, width: 5.3, height: 5.3)),
                             with: .color(Palette.background))
            }
        }
        .accessibilityHidden(true)
    }
}

struct StudioSidebar: View {
    let studio: Studio
    let expanded: Bool
    @Binding var query: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 5) {
                if !expanded { FlowMark().frame(width: 30, height: 30).padding(.bottom, 9) }
                action("Rechercher", "magnifyingglass", hint: "⌘K") { studio.searchOpen = true }
                    .feedbackTarget("navigation.search")
                action("Bibliothèque", "square.grid.2x2", selected: studio.area == .library) { studio.showLibrary() }
                    .feedbackTarget("sidebar.library")
                action("Builder", "sparkles", selected: studio.inBuilder, busy: studio.builder.busy) { studio.showBuilder() }
                    .feedbackTarget("sidebar.builder")
                action("Historique", "clock.arrow.circlepath", selected: studio.inHistory) { studio.loadHistory() }
                    .feedbackTarget("navigation.history")
            }
            .padding(.vertical, 13)
            Divider().overlay(Palette.line).padding(.horizontal, 5)
            if expanded {
                files
            } else {
                VStack(spacing: 5) {
                    action("Créer avec le Builder", "plus") { studio.newBuilder() }
                        .feedbackTarget("sidebar.new")
                        .disabled(studio.builder.busy)
                    action("Ouvrir un script", "folder") { studio.openScript() }
                        .feedbackTarget("sidebar.open")
                    if let file = studio.selectedFile {
                        action("Revenir à \(file.title)", "doc.text", selected: studio.area == .workflow) { studio.select(file) }
                            .feedbackTarget("sidebar.current")
                    }
                }
                .padding(.top, 12)
                Spacer()
            }
            Divider().overlay(Palette.line).padding(.horizontal, 5)
            Button { studio.showConnections() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "gearshape").font(.system(size: 15)).frame(width: 19)
                    if expanded {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Connexions").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.ink)
                            let detected = studio.runtime.location != nil
                            HStack(spacing: 5) {
                                Circle().fill(detected ? Palette.mint : Palette.amber).frame(width: 6, height: 6)
                                Text(detected ? "Runtime détecté" : "Runtime introuvable").font(.system(size: 11))
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, 9)
                .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(StudioPlainButton())
            .padding(.vertical, 8)
            .help("Connexions, ressources et runtime  ⌘,")
            .accessibilityLabel("Connexions et runtime")
            .feedbackTarget("navigation.settings")
        }
        .padding(.horizontal, 10)
        .background(Palette.sidebar)
    }

    private func action(_ title: String, _ icon: String, selected: Bool = false, busy: Bool = false, hint: String? = nil,
                        _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium)).frame(width: 19)
                    .overlay(alignment: .topTrailing) {
                        if busy { Circle().fill(Palette.mint).frame(width: 7, height: 7).offset(x: 3, y: -3) }
                    }
                if expanded {
                    Text(title)
                        .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Palette.accent : Palette.ink)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if let hint {
                        Text(hint).font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Palette.card, in: RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
            .padding(.horizontal, expanded ? 9 : 0)
            .frame(maxWidth: .infinity, minHeight: 35)
        }
        .buttonStyle(StudioPlainButton(selected: selected))
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 1) {
                SectionCaption(text: "Workflows").padding(.leading, 8)
                Spacer(minLength: 0)
                StudioIconButton(icon: "folder", label: "Ouvrir un script  ⌘O") { studio.openScript() }
                    .feedbackTarget("sidebar.open")
                StudioIconButton(icon: "plus", label: "Créer avec le Builder  ⌘N") { studio.newBuilder() }
                    .feedbackTarget("sidebar.new")
                    .disabled(studio.builder.busy)
            }
            .padding(.top, 9)
            if studio.library.files.count > 6 || !query.isEmpty {
                SearchField(text: $query, placeholder: "Filtrer les workflows")
            }
            ScrollView {
                LazyVStack(spacing: 4) {
                    let matching = studio.library.files.filter { $0.matches(query) }
                    ForEach(matching) { file in
                        let selected = studio.area == .workflow && studio.selectedFile?.id == file.id
                        Button { studio.select(file) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 9) {
                                Image(systemName: "doc.text").font(.system(size: 12, weight: .medium)).frame(width: 17)
                                Text(file.title)
                                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? Palette.ink : Palette.muted)
                                    .lineLimit(2).multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                                if studio.running && studio.liveRunPath == file.path {
                                    Image(systemName: "waveform").foregroundStyle(Palette.mint)
                                } else if studio.dirty && studio.selectedFile?.id == file.id {
                                    Circle().fill(Palette.amber).frame(width: 6, height: 6)
                                }
                            }
                            .padding(.horizontal, 9).padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: 34)
                        }
                        .buttonStyle(StudioPlainButton(selected: selected))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .help("\(file.title)\n\(file.path)")
                        .contextMenu { FileActions(studio: studio, file: file) }
                        .feedbackTarget("sidebar.file.\(file.id)")
                    }
                    if matching.isEmpty {
                        Text(query.trimmed.isEmpty ? "Aucun workflow enregistré" : "Aucun résultat")
                            .font(.system(size: 12)).foregroundStyle(Palette.muted).padding(8)
                    }
                }
            }
        }
    }
}

struct FileActions: View {
    let studio: Studio
    let file: WorkflowFile

    var body: some View {
        Button("Ouvrir le workflow") { studio.select(file) }
        Button("Afficher dans le Finder") { studio.revealScript(file) }
        Divider()
        Button("Retirer de la bibliothèque") { studio.removeFromLibrary(file) }
            .disabled(studio.running && studio.liveRunPath == file.path)
    }
}

extension WorkflowFile {
    func matches(_ query: String) -> Bool {
        let text = query.trimmed
        return text.isEmpty || title.localizedStandardContains(text) || url.lastPathComponent.localizedStandardContains(text)
    }

    var displayPath: String { NSString(string: path).abbreviatingWithTildeInPath }
}

struct SearchField: View {
    @Binding var text: String
    var placeholder: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .foregroundStyle(Palette.ink)
                .accessibilityLabel(placeholder)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).accessibilityLabel("Effacer la recherche")
            }
        }
        .font(.system(size: 12)).foregroundStyle(Palette.muted)
        .padding(.horizontal, 9).frame(height: 32)
        .background(Palette.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line).allowsHitTesting(false) }
    }
}
