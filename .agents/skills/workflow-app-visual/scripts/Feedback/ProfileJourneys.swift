import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

@MainActor
private struct ProfileJourneySurface: View {
    let studio: Studio

    var body: some View {
        if studio.settingsOpen {
            RuntimeSheet(studio: studio, initialHarness: studio.settingsHarness,
                         initialConnection: studio.settingsConnection, initialShowRuntime: studio.settingsShowsRuntime)
        } else {
            BuilderModelChooser(studio: studio)
        }
    }
}

@MainActor
func verifyProfileJourneys(runtime: RuntimeSettings, storage: URL, output: URL) async -> FeedbackRun {
    let trace = FeedbackTrace(output: output, relativeOutput: "profils", size: "760x530")
    let studio = Studio(storage: storage.appendingPathComponent("profils", isDirectory: true))
    studio.configure(runtime)
    studio.newBuilder()
    let draft = "Contrôler les tests du projet."
    studio.builder.input = draft
    let local = "Session locale de Codex"
    let paris = "Équipe · paris"
    let lyon = "Équipe · lyon"
    func surface() -> FeedbackHost {
        FeedbackHost(content: ProfileJourneySurface(studio: studio), size: CGSize(width: 760, height: 530))
    }
    func selected(_ host: FeedbackHost) -> String? {
        host.menu(containing: local)?.titleOfSelectedItem
    }
    do {
        try trace.setup()
        var profiles = HarnessProfiles()
        for identifier in ["paris", "lyon"] {
            var provider = HarnessProvider()
            provider.name = "Équipe"
            provider.identifier = identifier
            provider.baseURL = "https://\(identifier).example.invalid/v1"
            profiles[.codex].providers.append(provider)
        }
        try profiles.save(to: studio.storage)
        studio.profiles = profiles
        let lyonID = profiles[.codex].providers[1].id
        func loaded(_ id: UUID?) -> Bool {
            let key = ModelCatalog.Key(harness: .codex, providerID: id, revision: studio.profiles.revision,
                                       runtime: studio.library.settings)
            return studio.modelCatalog.model("dw-balanced", for: key) != nil
        }
        let first = surface()
        defer { first.close() }
        try await trace.record("01-homonymes", expecting: "Les deux profils du même nom restent distincts de la session locale", host: first) {
            try await first.click("builder.model.harness.codex")
            try await wait("les connexions Codex") { first.isEnabled("builder.model.option.dw-fast") }
            guard first.menu(containing: local)?.itemTitles == [local, paris, lyon] else {
                throw StudioError("Deux profils du même nom sont impossibles à distinguer.")
            }
            try first.choose(lyon, inMenuContaining: local)
            try await wait("le deuxième profil") { selected(first) == lyon && loaded(lyonID) && first.isEnabled("builder.model.option.dw-balanced") }
            return "Le menu distingue les comptes paris et lyon. Le second est sélectionné."
        }
        try await trace.record("02-ouvrir", expecting: "Connexions ouvre précisément le profil sélectionné", host: first) {
            try await first.click("builder.model.connections")
            try await wait("le profil demandé") { first.isEnabled("connections.test") }
            guard selected(first) == lyon, studio.settingsConnection == .profile(lyonID),
                  studio.builder.modelChoice == BuilderModel() else { throw StudioError("Le profil ou le modèle a changé.") }
            return "Le formulaire du deuxième compte est ouvert. Aucun appel au Builder."
        }
        // Dismissing the chooser closes its native host. Reopen the sheet with the same state.
        let settings = surface()
        defer { settings.close() }
        try await wait("le formulaire du deuxième compte") { selected(settings) == lyon && settings.isEnabled("connections.test") }
        try await trace.record("03-erreur", expecting: "La validation au clavier réaffiche le compte à corriger même après un changement de profil", host: settings) {
            try await settings.enterText("url-invalide", into: "connections.base-url")
            try await wait("la mise à jour du brouillon") { settings.isEnabled("connections.pending") }
            try settings.choose(paris, inMenuContaining: local)
            try await wait("le premier compte") { selected(settings) == paris }
            try settings.pressReturn(.command)
            try await wait("l’erreur du deuxième compte") { settings.isEnabled("connections.error") && selected(settings) == lyon }
            guard studio.profiles == profiles else { throw StudioError("Le brouillon incorrect a été enregistré.") }
            return "L’adresse incorrecte du profil lyon est signalée."
        }
        try await trace.record("04-corriger", expecting: "Le test du profil peut être fait avant de le sauvegarder", host: settings) {
            try await settings.replaceFocusedText("https://corrige.example.invalid/v1")
            try await wait("la correction") { !settings.isEnabled("connections.error") }
            try await settings.click("connections.test")
            try await wait("le test de la connexion") { settings.isEnabled("connections.check.success") }
            guard studio.profiles == profiles else { throw StudioError("Le test a modifié le compte permanent.") }
            return "Le catalogue simulé est disponible. Le nouveau réglage reste en brouillon."
        }
        try await trace.record("05-enregistrer", expecting: "⌘Entrée enregistre uniquement le compte modifié", host: settings) {
            try settings.pressReturn(.command)
            try await wait("l’enregistrement") { studio.profiles.revision != profiles.revision }
            let saved = try HarnessProfiles.load(from: studio.storage)[.codex].providers
            guard saved.count == 2, saved[0] == profiles[.codex].providers[0], saved[1].id == lyonID,
                  saved[1].baseURL == "https://corrige.example.invalid/v1" else {
                throw StudioError("Le mauvais profil a changé.")
            }
            return "Paris est intact et l’adresse de Lyon a été corrigée."
        }

        studio.settingsOpen = false
        let next = surface()
        defer { next.close() }
        try await trace.record("06-recherche", expecting: "La flèche vers le bas déplace le choix au deuxième résultat", host: next) {
            try await next.click("builder.model.harness.codex")
            try await wait("le menu des profils") { selected(next) == local }
            try next.choose(lyon, inMenuContaining: local)
            try await wait("le catalogue du second profil") { selected(next) == lyon && loaded(lyonID) && next.isEnabled("builder.model.option.dw-balanced") }
            try await next.enterText("dw-", into: "builder.catalog.search")
            try await wait("le filtre actif") { next.isEnabled("builder.catalog.clear") }
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: next.window.windowNumber,
                    context: nil, characters: "\u{f701}", charactersIgnoringModifiers: "\u{f701}",
                    isARepeat: false, keyCode: 125) else { throw StudioError("Flèche bas indisponible.") }
            next.window.sendEvent(event)
            return "La recherche est active avec les trois résultats du catalogue de démonstration."
        }
        try await trace.record("07-clavier", expecting: "Entrée choisit la ligne indiquée sans envoyer le brouillon", host: next) {
            try next.pressReturn()
            try await wait("la sélection du modèle polyvalent") { studio.builder.modelChoice.model == "dw-balanced" }
            guard studio.builder.modelChoice.providerID == lyonID, studio.builder.input == draft,
                  studio.builder.conversation.messages.isEmpty else { throw StudioError("Le profil ou la demande ont changé.") }
            return "Le modèle polyvalent est associé au profil lyon, sans appel réel."
        }
        let localSession = surface()
        defer { localSession.close() }
        try await trace.record("08-session-locale", expecting: "Une session locale explicitement demandée reste prioritaire sur tous les profils", host: localSession) {
            try await wait("la sélection mémorisée") { selected(localSession) == lyon }
            try localSession.choose(local, inMenuContaining: local)
            try await wait("la session locale") { selected(localSession) == local && loaded(nil) && localSession.isEnabled("builder.model.option.dw-fast") }
            try await localSession.click("builder.model.connections")
            try await wait("les réglages de la session") { localSession.isEnabled("connections.test") }
            guard selected(localSession) == local, !localSession.isEnabled("connections.base-url"),
                  studio.builder.modelChoice.providerID == lyonID else { throw StudioError("Erreur de ciblage de la session locale.") }
            return "Le compte actif de la conversation est intact pendant la consultation des réglages."
        }
        studio.settingsOpen = false
        studio.showConnections()
        let removal = surface()
        defer { removal.close() }
        try await trace.record("09-supprimer", expecting: "Les réglages du Builder ciblent son profil actif et demandent confirmation avant de le retirer", host: removal) {
            try await wait("le compte actif du Builder") { selected(removal) == lyon }
            try await removal.click("connections.remove")
            try await wait("la confirmation du retrait") { removal.isEnabled("connections.remove-confirm") }
            guard studio.profiles[.codex].providers.count == 2 else { throw StudioError("Retrait sans confirmation.") }
            return "Les deux comptes sont encore enregistrés."
        }
        try await trace.record("10-confirmer", expecting: "Changer de profil annule la confirmation et le retrait reste en brouillon jusqu’à l’enregistrement", host: removal) {
            try removal.choose(paris, inMenuContaining: local)
            try await wait("l’annulation de la confirmation") { selected(removal) == paris && !removal.isEnabled("connections.remove-confirm") }
            try removal.choose(lyon, inMenuContaining: local)
            try await wait("le compte à retirer") { selected(removal) == lyon }
            try await removal.click("connections.remove")
            try await removal.click("connections.remove-confirm")
            try await wait("le retrait non enregistré") { removal.isEnabled("connections.pending") && selected(removal) == local }
            guard studio.profiles[.codex].providers.count == 2 else { throw StudioError("Le compte a été retiré avant enregistrement.") }
            try await removal.click("connections.save")
            try await wait("le compte restant") { studio.profiles[.codex].providers == [profiles[.codex].providers[0]] }
            return "Seul le profil lyon a été supprimé."
        }

        studio.settingsOpen = false
        let missing = surface()
        defer { missing.close() }
        try await trace.record("11-retire", expecting: "Un compte absent laisse le choix d’une autre connexion", host: missing) {
            try await wait("le signalement du profil manquant") { missing.isEnabled("builder.catalog.missing") }
            guard !missing.isEnabled("builder.model.option.dw-balanced"), !missing.isEnabled("builder.catalog.refresh") else {
                throw StudioError("Le modèle du compte retiré est encore sélectionnable.")
            }
            try await missing.click("builder.model.connections")
            try await wait("la connexion retirée") { missing.isEnabled("connections.profile.missing") }
            guard !missing.isEnabled("connections.test") else { throw StudioError("Le mauvais compte pourrait être testé.") }
            return "Le profil retiré n’a pas été remplacé implicitement par un autre."
        }
        try await trace.record("12-remplacer", expecting: "Le menu permet de revenir à la session locale", host: missing) {
            try missing.choose(local, inMenuContaining: local)
            try await wait("la session de remplacement") { missing.isEnabled("connections.test") && selected(missing) == local }
            return "La session locale peut être testée après un choix explicite."
        }

        studio.settingsOpen = false
        studio.configure(RuntimeSettings(cli: storage.appendingPathComponent("absent.js").path))
        studio.showConnections()
        let engine = surface()
        defer { engine.close() }
        try await trace.record("13-moteur", expecting: "En l’absence de moteur, les réglages généraux ouvrent sa configuration", host: engine) {
            try await wait("le chemin du moteur manquant") { engine.isEnabled("connections.path.cli") && engine.isEnabled("connections.check.missing") }
            return "Le moteur manquant est signalé au bon endroit."
        }
        studio.settingsOpen = false
        studio.showConnections(for: .codex, providerID: nil)
        let explicit = surface()
        defer { explicit.close() }
        try await trace.record("14-cible-explicite", expecting: "Une demande de profil explicite garde la priorité même sans moteur", host: explicit) {
            try await wait("le profil demandé") { selected(explicit) == local && explicit.isEnabled("connections.configure") }
            try await explicit.click("connections.configure")
            try await wait("la configuration depuis le profil") { explicit.isEnabled("connections.path.cli") }
            return "Le profil local oriente vers le réglage du moteur."
        }
    } catch { trace.recordPreparationError(error) }
    return trace.result(scenario: "connections.profiles")
}
