import SwiftUI

struct LibraryView: View {
    let studio: Studio
    @State private var query = ""

    var body: some View {
        GeometryReader { viewport in
            let compact = viewport.size.height < 620 || studio.library.files.count > 3
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 22 : 30) {
                    welcome(compact: compact)
                    files
                }
                .frame(maxWidth: 1_080)
                .padding(compact ? 22 : 32)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func welcome(compact: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: compact ? 10 : 14) {
                Text("Créer un workflow")
                    .font(.system(size: compact ? 24 : 30, weight: .semibold))
                    .tracking(-0.6)
                    .accessibilityAddTraits(.isHeader)
                Text("Décris ton objectif au Builder, ajuste les agents dans le graphe et simule le résultat avant de lancer.")
                    .font(.system(size: 13)).lineSpacing(3)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 378, alignment: .leading)
                HStack(spacing: 8) {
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
                .padding(.top, 5)
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            BranchIllustration()
                .aspectRatio(1.95, contentMode: .fit)
                .frame(maxWidth: compact ? 288 : 355)
                .accessibilityHidden(true)
        }
        .padding(compact ? 24 : 32)
        .frame(maxWidth: .infinity, minHeight: compact ? 176 : 224)
        .background {
            let tile = RoundedRectangle(cornerRadius: 18, style: .continuous)
            tile.fill(.linearGradient(colors: [Palette.panel, Palette.card, Palette.accent.opacity(0.16)],
                                      startPoint: .leading, endPoint: .trailing))
            tile.strokeBorder(Palette.accent.opacity(0.20))
        }
    }

    private var files: some View {
        let matches = studio.library.files.filter { $0.matches(query) }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Text("Mes workflows").font(.system(size: 18, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(studio.library.files.count.formatted()).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.muted).monospacedDigit()
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Palette.card, in: Capsule())
                Spacer(minLength: 3)
                if !studio.library.files.isEmpty {
                    SearchField(text: $query, placeholder: "Rechercher un workflow")
                        .frame(maxWidth: 235)
                        .feedbackTarget("library.search")
                }
            }
            if matches.isEmpty {
                let empty = studio.library.files.isEmpty
                VStack(spacing: 3) {
                    EmptyPanel(icon: empty ? "square.stack.3d.up" : "magnifyingglass",
                               title: empty ? "Ta bibliothèque est vide" : "Aucun résultat",
                               message: empty ? "Tes créations et les scripts que tu ouvres sur ce Mac apparaîtront ici."
                                              : "Essaie un autre titre ou un nom de fichier.")
                    if !empty {
                        Button("Effacer la recherche") { query = "" }.buttonStyle(StudioButton())
                    }
                }
                .frame(maxWidth: .infinity)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(matches) { file in fileRow(file) }
                }
            }
        }
    }

    private func fileRow(_ file: WorkflowFile) -> some View {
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
                             example ? "Découvre les branches et la boucle de relecture." : file.displayPath)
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
