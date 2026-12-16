import SwiftUI

struct TemplateCard: View {
    let template: WorkflowTemplate
    let compact: Bool
    let action: () -> Void
    @State private var hovered = false

    private var tint: Color {
        switch template {
        case .audit: Palette.sky
        case .release: Palette.accent
        case .notes: Palette.mint
        }
    }

    var body: some View {
        let tile = RoundedRectangle(cornerRadius: 13, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: compact ? 7 : 10) {
                HStack(spacing: 8) {
                    Image(systemName: template.icon)
                        .font(.system(size: compact ? 16 : 18, weight: .medium))
                        .frame(width: compact ? 22 : 32, height: compact ? 22 : 32)
                        .background(tint.opacity(compact ? 0 : 0.10), in: RoundedRectangle(cornerRadius: 8))
                    Spacer()
                    Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .background(tint.opacity(hovered ? 0.25 : 0.09), in: Circle())
                }
                .foregroundStyle(tint)
                Text(template.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.ink).lineLimit(1)
                Text(template.detail)
                    .font(.system(size: 12)).lineSpacing(2)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(2, reservesSpace: true)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .padding(compact ? 13 : 17)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(tile)
            .background {
                tile.fill(Palette.panel)
                tile.fill(.linearGradient(colors: [tint.opacity(hovered ? 0.12 : 0.045), .clear], startPoint: .topLeading, endPoint: .trailing))
                tile.strokeBorder(hovered ? tint.opacity(0.75) : Palette.line.opacity(0.76))
            }
        }
        .buttonStyle(StudioPlainButton())
        .onHover { hovered = $0 }
        .help("Créer une copie locale de « \(template.title) » en simulation")
        .accessibilityLabel("Créer depuis l’exemple « \(template.title) »")
        .accessibilityHint(template.detail + " Ouvre une copie en simulation.")
        .feedbackTarget("library.template." + template.id)
    }
}
