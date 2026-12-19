import SwiftUI

struct TemplateCard: View {
    let template: WorkflowTemplate
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: template.icon).font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Palette.muted).frame(width: 20, height: 18)
                VStack(alignment: .leading, spacing: 4) {
                    Text(template.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                    Text(template.detail).font(.system(size: 11.5)).foregroundStyle(Palette.muted).lineSpacing(1)
                        .lineLimit(2, reservesSpace: true).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "plus").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(hovered ? Palette.ink : Palette.muted)
            }
            .multilineTextAlignment(.leading).padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .studioCard(hovered: hovered)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(AppLocalization.text("Créer une copie locale de « {title} » en simulation", params: ["title": template.title]))
        .accessibilityLabel(AppLocalization.text("Créer depuis l’exemple « {title} »", params: ["title": template.title]))
        .accessibilityHint(template.detail + " Ouvre une copie en simulation.")
        .feedbackTarget("library.template.\(template.id)")
    }
}
