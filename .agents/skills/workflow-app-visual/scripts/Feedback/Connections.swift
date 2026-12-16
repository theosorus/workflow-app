import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

@MainActor
private struct ConnectionsSurface: View {
    let studio: Studio

    var body: some View {
        if studio.settingsOpen {
            RuntimeSheet(studio: studio, initialHarness: studio.settingsHarness)
        } else {
            StudioView(studio: studio)
        }
    }
}

@MainActor
func verifyConnections(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let name = "connexions-\(resolution)"
    let trace = FeedbackTrace(output: output, relativeOutput: name, size: resolution)
    let studio = Studio(storage: storage.appendingPathComponent(name, isDirectory: true))
    studio.configure(runtime)
    do {
        try trace.setup()
        try await wait("l’analyse de l’exemple") { !studio.analyzing }
        let host = FeedbackHost(content: ConnectionsSurface(studio: studio), size: size)
        defer { host.close() }
        try await trace.record("ouvrir", expecting: "Une session locale est proposée sans prétendre que le fournisseur est connecté", host: host) {
            try await host.click("navigation.settings")
            try await wait("la session locale") { host.isEnabled("connections.check.idle") && host.isEnabled("connections.test") }
            return "Accès non vérifié. Aucun test automatique à l’ouverture."
        }
        try await trace.record("session", expecting: "Tester la session locale lit le catalogue de démonstration", host: host) {
            try await host.click("connections.test")
            try await wait("le catalogue de démonstration") { host.isEnabled("connections.check.success") }
            return "Un catalogue est disponible."
        }
        try await trace.record("personnaliser", expecting: "Un profil Codex modifié reste en brouillon", host: host) {
            try await host.click("connections.harness.codex")
            try await wait("l’ouverture du profil Codex") { host.isEnabled("connections.check.idle") }
            try await host.click("connections.add")
            try await host.enterText("adresse-invalide", into: "connections.base-url")
            try host.pressReturn()
            try await wait("le profil à enregistrer") { host.isEnabled("connections.pending") && host.isEnabled("connections.check.idle") }
            guard studio.profiles[.codex].providers.isEmpty else { throw StudioError("Une modification a été sauvegardée sans confirmation.") }
            return "Le brouillon est modifiable et le test de la session précédente a disparu."
        }
        try await trace.record("erreur-profil", expecting: "Le bouton Enregistrer ramène au bon profil et au champ invalide", host: host) {
            try await host.click("connections.harness.opencode")
            try await wait("le changement de profil") { !host.isEnabled("connections.base-url") }
            try await host.click("connections.save")
            try await wait("l’adresse à corriger") { host.isEnabled("connections.error") && host.isEnabled("connections.base-url") }
            guard studio.profiles[.codex].providers.isEmpty else { throw StudioError("Le profil invalide a été enregistré.") }
            return "Le formulaire Codex redevient visible après une erreur depuis OpenCode."
        }
        let validURL = "http://127.0.0.1:1234/v1"
        try await trace.record("corriger", expecting: "L’URL se corrige au clavier puis le test vérifie les réglages non enregistrés", host: host) {
            try await host.replaceFocusedText(validURL)
            try await wait("la correction du champ") { !host.isEnabled("connections.error") }
            try await host.click("connections.test")
            try await wait("le catalogue après correction") { host.isEnabled("connections.check.success") }
            guard studio.profiles[.codex].providers.isEmpty else { throw StudioError("Le test a enregistré un profil.") }
            return "Le test lit les modèles sans enregistrer le profil."
        }
        try await trace.record("moteur", expecting: "Le moteur local peut être testé indépendamment du fournisseur", host: host) {
            try await host.click("connections.tab.runtime")
            try await wait("les chemins du moteur local") { host.isEnabled("connections.path.cli") }
            try await host.click("connections.test")
            try await wait("l’analyse locale") { host.isEnabled("connections.check.success") }
            return "dw a analysé un exemple sans lancer d’agent."
        }
        try await trace.record("enregistrer", expecting: "Le profil est conservé dans la bibliothèque temporaire", host: host) {
            try await host.click("connections.tab.profiles")
            try await wait("le retour au profil") { host.isEnabled("connections.base-url") }
            try await host.click("connections.save")
            try await wait("l’enregistrement de la connexion") { studio.profiles[.codex].providers.count == 1 }
            let saved = try HarnessProfiles.load(from: studio.storage)
            guard saved[.codex].providers.first?.baseURL == validURL, saved[.opencode].providers.isEmpty else {
                throw StudioError("L’adresse enregistrée ou le profil ne correspondent pas au choix.")
            }
            return "Le fichier de profils contient uniquement le profil Codex attendu."
        }
    } catch {
        trace.recordPreparationError(error)
    }
    return trace.result(scenario: "connections.setup")
}
