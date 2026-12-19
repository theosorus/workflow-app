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
        let heading = AppLocalization.text("harness.connecting", params: ["harness": title])
        let closing = AppLocalization.text("harness.loginWindowClosing")
        let script = "#!/bin/zsh -l\nclear\necho '\(heading)'\n\(loginCommand)\necho\necho '\(closing)'\n"
        try Data(script.utf8).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        guard NSWorkspace.shared.open(file) else {
            throw StudioError("Ouvre un terminal et lance « {command} ».", key: "harness.openTerminal",
                              params: ["command": loginCommand])
        }
    }
}

/// dw reports why a harness refused an agent as a stable code. Say what to do
/// about it, and keep the original wording for whoever needs the details.
extension RuntimeError {
    func explained(by harness: Harness?) -> String {
        advice(for: harness) ?? localizedDescription
    }

    /// Only for a problem the user can settle in the settings of that harness.
    var concernsConnection: Bool { ["AUTH", "BILLING", "MODEL"].contains(code) }

    func advice(for harness: Harness?) -> String? {
        guard let code, AppLocalization.has("error.\(code)", language: AppLocalization.language) else { return nil }
        var params = self.params ?? [:]
        if params["harness"] == nil { params["harness"] = .text(harness?.title ?? AppLocalization.text("Le harnais")) }
        return AppLocalization.runtimeMessage(code: code, key: messageKey, params: params,
                                              localizedMessage: localizedMessage, locale: locale,
                                              origin: origin, original: message)
    }
}
