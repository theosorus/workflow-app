import AppKit
import Foundation

extension Harness {
    private var loginCommand: String? {
        switch self {
        case .claude: "claude auth login"
        case .codex: "codex login"
        case .opencode: "opencode auth login"
        case .fake: nil
        }
    }

    /// Signing in is interactive and belongs to the harness. Open its own command
    /// in Terminal instead of asking the user to remember it.
    func openLogin() throws {
        guard let loginCommand else { return }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("dynamic-workflow", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent("connexion-\(rawValue).command")
        let script = "#!/bin/zsh -l\nclear\necho 'Connexion à \(title)'\n\(loginCommand)\necho\necho 'Tu peux fermer cette fenêtre et relancer dans Dynamic Workflow.'\n"
        try Data(script.utf8).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        guard NSWorkspace.shared.open(file) else { throw StudioError("Ouvre un terminal et lance « \(loginCommand) ».") }
    }
}

/// dw reports why a harness refused an agent as a stable code. Say what to do
/// about it, and keep the original wording for whoever needs the details.
extension RuntimeError {
    func explained(by harness: Harness?) -> String { advice(for: harness) ?? description }

    /// Only for a problem the user can settle in the settings of that harness.
    var concernsConnection: Bool { ["AUTH", "BILLING", "MODEL"].contains(code) }

    func advice(for harness: Harness?) -> String? {
        let name = harness?.title ?? "Le harnais"
        switch code {
        case "AUTH":
            let login = switch harness {
            case .claude: "Lance « claude » puis /login"
            case .codex: "Lance « codex login »"
            case .opencode: "Lance « opencode auth login »"
            default: "Reconnecte-toi"
            }
            return "\(name) refuse la session ou la clé enregistrée. \(login) dans un terminal, ou choisis une autre connexion."
        case "USAGE_LIMIT": return "La limite d’utilisation de \(name) est atteinte. Change le harnais de cet agent ou reprends plus tard."
        case "BILLING": return "Le compte utilisé par \(name) n’a plus de crédit."
        case "MODEL": return "Ce modèle n’est pas accessible avec ton compte chez ce fournisseur, ou \(name) ne le connaît pas. Ta clé n’est pas en cause : choisis un autre modèle pour cet agent."
        case "PROVIDER": return "\(name) n’arrive pas à joindre son fournisseur. Vérifie ta connexion, puis relance cet agent."
        case "CONTEXT": return "La consigne et ses données dépassent ce que le modèle peut lire. Découpe cette étape."
        case "RUN_TIMEOUT": return "Le délai maximal est dépassé. Augmente-le au lancement si les agents ont besoin de plus de temps."
        case "PARTIAL_FAILURE": return "Au moins un agent n’a pas abouti. Le résultat des autres est conservé."
        case "STRUCTURED_OUTPUT": return "Le modèle de \(name) n’a pas répondu au format attendu, même après une nouvelle tentative. Réessaie, ou choisis un modèle plus fiable pour cette étape."
        case "WORKTREE": return "Cet agent doit travailler dans un worktree Git, mais le dossier de travail n’est pas un dépôt Git. Choisis un dépôt comme dossier, ou retire l’isolation de cet agent, puis relance-le."
        default: return nil
        }
    }
}
