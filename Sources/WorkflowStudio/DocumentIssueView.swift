import SwiftUI

struct DocumentIssueView: View {
    let studio: Studio
    let issue: ScriptFileIssue
    @State private var confirmingReload = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15)).foregroundStyle(Palette.amber)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(issue.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.amber)
                Text(message).font(.system(size: 12)).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Enregistrer une copie…") { studio.saveCopy() }
                .buttonStyle(StudioButton()).fixedSize()
                .feedbackTarget("document.copy")
            switch issue {
            case .modified:
                Button("Recharger") {
                    if studio.dirty { confirmingReload = true }
                    else { studio.reloadDocument() }
                }
                .buttonStyle(StudioButton(prominent: true)).fixedSize()
                .feedbackTarget("document.reload")
                .confirmationDialog("Remplacer les modifications locales par la version du disque ?",
                                    isPresented: $confirmingReload, titleVisibility: .visible) {
                    Button("Recharger sans enregistrer", role: .destructive) {
                        studio.reloadDocument(discardingChanges: true)
                    }
                    Button("Annuler", role: .cancel) {}
                } message: {
                    Text("Tu peux d’abord enregistrer une copie pour conserver tes modifications.")
                }
            case .missing:
                Button("Restaurer ici", action: studio.restoreDocument)
                    .buttonStyle(StudioButton(prominent: true)).fixedSize()
                    .localizedHelp("Écrire la version en mémoire à l’emplacement d’origine si le fichier est toujours absent")
                    .feedbackTarget("document.restore")
            case .invalidEncoding, .unreadable:
                Button("Réessayer", action: studio.refreshDocument)
                    .buttonStyle(StudioButton()).feedbackTarget("document.retry")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 15).padding(.vertical, 11)
        .background(Palette.amber.opacity(0.09))
        .feedbackTarget("document.issue")
    }

    private var message: String {
        let key = switch issue {
        case .modified where studio.dirty: "Tes modifications sont en mémoire. Le fichier d’origine est intact."
        case .modified: "Recharge la dernière version pour reprendre le travail."
        case .missing: "Le script est en mémoire. Choisis où le conserver avant de le lancer."
        case .invalidEncoding: "Enregistre la version sur disque en UTF-8, puis réessaie."
        case .unreadable: "Vérifie les droits d’accès au fichier. Le script reste en mémoire."
        }
        return AppLocalization.text(key)
    }
}
