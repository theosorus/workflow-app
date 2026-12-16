import SwiftUI

struct LibraryView: View {
    let studio: Studio
    @Binding var query: String
    @State private var showExamples = false
    @State private var dropping = false

    var body: some View {
        GeometryReader { viewport in
            let compact = viewport.size.height < 620
            let extensive = studio.library.files.count > 1
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 17 : 28) {
                    if extensive {
                        HStack(spacing: 9) {
                            actions
                            Spacer()
                            Button { showExamples.toggle() } label: {
                                Label(showExamples ? "Masquer les exemples" : "Partir d’un exemple",
                                      systemImage: showExamples ? "chevron.up" : "square.on.square")
                            }
                            .buttonStyle(StudioButton())
                            .feedbackTarget("library.examples")
                        }
                        if showExamples { examples(compact: compact) }
                    } else {
                        welcome(compact: compact)
                    }
                    if !studio.library.files.isEmpty { files }
                    if !extensive && query.trimmed.isEmpty { examples(compact: compact) }
                    if studio.library.files.isEmpty {
                        Label("Tes créations et les scripts ouverts sur ce Mac apparaîtront ici.", systemImage: "square.grid.2x2")
                            .font(.system(size: 12)).foregroundStyle(Palette.muted)
                    }
                }
                .frame(maxWidth: 1_080)
                .padding(compact ? 18 : 32)
                .frame(maxWidth: .infinity)
            }
        }
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            studio.openScripts(urls)
        } isTargeted: { dropping = $0 }
        .overlay {
            if dropping {
                ZStack {
                    RoundedRectangle(cornerRadius: 16).fill(Palette.background.opacity(0.93))
                    RoundedRectangle(cornerRadius: 16).strokeBorder(Palette.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    VStack(spacing: 12) {
                        Image(systemName: "square.and.arrow.down").font(.system(size: 32)).foregroundStyle(Palette.accent)
                        Text("Ajouter à la bibliothèque").font(.system(size: 20, weight: .semibold))
                        Text("Ouvre tes scripts JavaScript à leur emplacement actuel.").foregroundStyle(Palette.muted)
                    }
                }
                .padding(16).allowsHitTesting(false)
            }
        }
        .onChange(of: studio.library.files.isEmpty) { if studio.library.files.isEmpty { query = "" } }
    }

    @ViewBuilder private var actions: some View {
        Button(action: studio.newBuilder) {
            Label("Créer avec le Builder", systemImage: "sparkles")
        }
        .buttonStyle(StudioButton(prominent: true))
        .feedbackTarget("library.create")
        .disabled(studio.builder.busy)
        Button(action: studio.createScript) {
            Label("Écrire un script…", systemImage: "chevron.left.forwardslash.chevron.right")
        }
        .buttonStyle(StudioButton())
        .feedbackTarget("library.script")
    }

    private func welcome(compact: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: compact ? 10 : 14) {
                Text("Créer un workflow")
                    .font(.system(size: compact ? 24 : 30, weight: .semibold))
                    .tracking(-0.6)
                    .accessibilityAddTraits(.isHeader)
                Text("Décris ton objectif au Builder, ajuste les agents dans le graphe et teste le résultat en simulation.")
                    .font(.system(size: 13)).lineSpacing(3)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 378, alignment: .leading)
                HStack(spacing: 8) { actions }
                .padding(.top, 5)
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            BranchIllustration()
                .aspectRatio(1.95, contentMode: .fit)
                .frame(maxWidth: compact ? 248 : 355)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, compact ? 22 : 32).padding(.vertical, compact ? 14 : 26)
        .frame(maxWidth: .infinity, minHeight: compact ? 154 : 224)
        .background {
            let tile = RoundedRectangle(cornerRadius: 18, style: .continuous)
            tile.fill(.linearGradient(colors: [Palette.panel, Palette.card, Palette.accent.opacity(0.16)],
                                      startPoint: .leading, endPoint: .trailing))
            tile.strokeBorder(Palette.accent.opacity(0.20))
        }
    }

    private func examples(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 14) {
            HStack(spacing: 10) {
                Text("Exemples prêts à essayer").font(.system(size: 17, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("Un clic crée une copie en simulation.").font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
            HStack(spacing: compact ? 10 : 14) {
                ForEach(WorkflowTemplate.allCases) { template in
                    TemplateCard(template: template, compact: compact) { studio.createWorkflow(from: template) }
                }
            }
        }
    }

    private var files: some View {
        let names = WorkflowFile.qualifiers(in: studio.library.files)
        let matches = studio.library.files.filter { $0.matches(query, qualifier: names[$0.id]) }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Text("Mes workflows").font(.system(size: 18, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(matches.count.formatted()).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.muted).monospacedDigit()
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Palette.card, in: Capsule())
                Spacer(minLength: 3)
                SearchField(text: $query, placeholder: "Rechercher un workflow", findShortcut: true)
                    .frame(maxWidth: 245)
                    .onSubmit { if let match = matches.first { studio.select(match) } }
                    .feedbackTarget("library.search")
            }
            if matches.isEmpty {
                VStack(spacing: 3) {
                    EmptyPanel(icon: "magnifyingglass", title: "Aucun résultat",
                               message: "Essaie un autre titre, un nom de fichier ou un dossier.")
                    Button("Effacer la recherche") { query = "" }.buttonStyle(StudioButton())
                        .feedbackTarget("library.clear")
                }
                .frame(maxWidth: .infinity)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(matches) { file in fileRow(file, qualifier: names[file.id]) }
                }
            }
        }
    }

    private func fileRow(_ file: WorkflowFile, qualifier: String?) -> some View {
        let harness = file.launch?.harness ?? .fake
        let missing = !FileManager.default.isReadableFile(atPath: file.path)
        let example = file.path == studio.storage.appendingPathComponent("prise-en-main.js").path
        let current = studio.selectedFile?.id == file.id
        return HStack(spacing: 6) {
            Button { studio.select(file) } label: {
                HStack(spacing: 13) {
                    Image(systemName: missing ? "exclamationmark.triangle" : "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(missing ? Palette.amber : Palette.sky)
                        .frame(width: 38, height: 38)
                        .background((missing ? Palette.amber : Palette.sky).opacity(0.1), in: RoundedRectangle(cornerRadius: 11))
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 7) {
                            Text(file.title).font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Palette.ink)
                            if current && studio.dirty { Text("Modifié").font(.system(size: 11)).foregroundStyle(Palette.amber) }
                            if example {
                                Text("Exemple").font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Palette.accent)
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(Palette.accent.opacity(0.09), in: Capsule())
                            }
                        }
                        .lineLimit(1)
                        Text(missing ? "Fichier introuvable · \(file.displayPath)" :
                             example ? "Découvre les branches et la boucle de relecture." : qualifier ?? file.displayPath)
                            .font(.system(size: 12))
                            .foregroundStyle(missing ? Palette.amber : Palette.muted)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    Label(harness.title, systemImage: harness == .fake ? "flask" : "cpu")
                        .font(.system(size: 12, weight: .medium))
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(harness == .fake ? Palette.sky : Palette.accent)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                }
                .padding(15).contentShape(Rectangle())
            }
            .buttonStyle(StudioPlainButton())
            .feedbackTarget("library.file.\(file.id)")
            .help("Ouvrir \(file.path)")
            .accessibilityHint("Ouvrir dans le studio")
            Menu { FileActions(studio: studio, file: file) } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 15))
                    .frame(width: 30, height: 32)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .padding(.trailing, 12)
            .accessibilityLabel("Actions pour \(file.title)")
        }
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12))
        .contextMenu { FileActions(studio: studio, file: file) }
    }
}

/// Drawn at the available width so the visual remains sharp in a split window.
private struct BranchIllustration: View {
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 340, size.height / 174)
            context.scaleBy(x: scale, y: scale)
            var dots = Path()
            for x in stride(from: CGFloat(8), through: 340, by: 16) {
                for y in stride(from: CGFloat(6), through: 173, by: 16) {
                    dots.addEllipse(in: CGRect(x: x, y: y, width: 1.7, height: 1.7))
                }
            }
            context.fill(dots, with: .color(Palette.accent.opacity(0.19)))
            let start = CGPoint(x: 43, y: 87), end = CGPoint(x: 297, y: 87)
            let upper = CGPoint(x: 170, y: 40), lower = CGPoint(x: 170, y: 134)
            for (mid, tint) in [(upper, Palette.sky), (lower, Palette.accent)] {
                var wire = Path()
                wire.move(to: start)
                wire.addCurve(to: mid, control1: CGPoint(x: 102, y: 87), control2: CGPoint(x: 100, y: mid.y))
                wire.addCurve(to: end, control1: CGPoint(x: 240, y: mid.y), control2: CGPoint(x: 238, y: 87))
                context.stroke(wire, with: .color(tint.opacity(0.75)), lineWidth: 2.2)
                for x: CGFloat in [102.375, 237.625] {
                    let y = (start.y + mid.y) / 2
                    context.fill(Path(ellipseIn: CGRect(x: x - 3, y: y - 3, width: 6, height: 6)), with: .color(tint))
                }
            }
            for (point, color, symbol) in [(start, Palette.accent, "text.alignleft"), (upper, Palette.sky, "sparkles"),
                                           (lower, Palette.accent, "sparkles"), (end, Palette.mint, "checkmark")] {
                let box = CGRect(x: point.x - 28, y: point.y - 27, width: 56, height: 54)
                let path = RoundedRectangle(cornerRadius: 16, style: .continuous).path(in: box)
                context.drawLayer { layer in
                    layer.addFilter(.shadow(color: color.opacity(0.18), radius: 11))
                    layer.fill(path, with: .color(Palette.sidebar))
                }
                context.fill(path, with: .linearGradient(Gradient(colors: [color.opacity(0.15), .clear]),
                                                          startPoint: box.origin, endPoint: CGPoint(x: box.maxX, y: box.maxY)))
                context.stroke(path, with: .color(color.opacity(0.63)), lineWidth: 1.4)
                context.draw(Text(Image(systemName: symbol)).font(.system(size: 22, weight: .semibold)).foregroundColor(color),
                             at: point)
            }
        }
    }
}
