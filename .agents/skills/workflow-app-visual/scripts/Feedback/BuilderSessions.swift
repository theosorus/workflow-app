import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

// Keep the popover and the settings sheet inside a single invisible test window.
@MainActor
private struct BuilderSessionSurface: View {
    let studio: Studio
    @State private var choosing = false

    var body: some View {
        if studio.settingsOpen {
            RuntimeSheet(studio: studio, initialHarness: studio.settingsHarness)
        } else if choosing {
            BuilderModelChooser(studio: studio)
        } else {
            BuilderModeSummary(model: studio.builder.modelChoice) { choosing = true }
        }
    }
}

@MainActor
func verifyBuilderSessions(runtime: RuntimeSettings, storage: URL, output: URL) async -> FeedbackRun {
    let trace = FeedbackTrace(output: output, relativeOutput: "sessions-builder", size: "940x570")
    let studio = Studio(storage: storage.appendingPathComponent("sessions-builder", isDirectory: true))
    studio.configure(runtime)
    studio.newBuilder()
    let draft = "Vérifier le projet en lecture seule."
    studio.builder.input = draft
    let host = FeedbackHost(content: BuilderSessionSurface(studio: studio), size: CGSize(width: 940, height: 570))
    defer { host.close() }
    func key(_ harness: Harness) -> ModelCatalog.Key {
        ModelCatalog.Key(harness: harness, providerID: nil, revision: studio.profiles.revision, runtime: studio.library.settings)
    }
    do {
        try trace.setup()
        try await trace.record("01-invitation", expecting: "Choisir un modèle propose les sessions sans consulter de catalogue", host: host) {
            try await host.click("builder.chooseModel")
            try await wait("les applications disponibles") {
                HarnessProfiles.supported.allSatisfy { host.isEnabled("builder.model.harness." + $0.rawValue) }
            }
            guard HarnessProfiles.supported.allSatisfy({ studio.modelCatalog.state(for: key($0)) == nil }),
                  host.isEnabled("builder.model.simulation") else { throw StudioError("Une connexion a été consultée avant le choix.") }
            return "Les trois applications sont proposées. La simulation est active."
        }
        try await trace.record("02-codex", expecting: "Codex propose sa session locale et le catalogue de démonstration", host: host) {
            try await host.click("builder.model.harness.codex")
            try await wait("le catalogue de Codex") { host.isEnabled("builder.model.option.dw-fast") }
            guard host.menu(containing: "Session locale de Codex") != nil,
                  studio.builder.modelChoice.harness == .fake else { throw StudioError("Session incorrecte ou choix du modèle prématuré.") }
            return "Une consultation du catalogue ne change pas le modèle de la conversation."
        }
        try await trace.record("03-connexions", expecting: "Connexions ouvre le profil de la bonne application", host: host) {
            try await host.click("builder.model.connections")
            try await wait("les réglages de session") { studio.settingsOpen && host.isEnabled("connections.check.idle") }
            guard studio.settingsHarness == .codex, host.menu(containing: "Session locale de Codex") != nil,
                  studio.builder.input == draft, studio.builder.conversation.messages.isEmpty else {
                throw StudioError("Les réglages de Codex ou la demande ont été perdus.")
            }
            return "Le profil Codex est ouvert avec la session locale à vérifier. La demande est intacte."
        }
        // The preceding popover has been dismissed. Reopen it with the same conversation.
        studio.settingsOpen = false
        let next = FeedbackHost(content: BuilderSessionSurface(studio: studio), size: CGSize(width: 940, height: 570))
        defer { next.close() }
        try await trace.record("04-rouvrir", expecting: "L’invitation reste accessible au retour des réglages", host: next) {
            try await next.click("builder.chooseModel")
            try await wait("la liste des sessions") { next.isEnabled("builder.model.harness.claude-code") }
            return "La liste des sessions est à nouveau visible."
        }
        try await trace.record("05-retour", expecting: "Le retour permet de changer d’application sans choisir implicitement un modèle", host: next) {
            try await next.click("builder.model.harness.claude-code")
            try await wait("la session Claude Code") {
                next.menu(containing: "Session locale de Claude Code") != nil && next.isEnabled("builder.model.option.dw-fast")
            }
            try await next.click("builder.model.back")
            try await wait("la liste des applications") { next.isEnabled("builder.model.harness.codex") }
            guard studio.builder.modelChoice.harness == .fake else { throw StudioError("Un modèle a été choisi sans validation.") }
            return "La simulation est toujours active."
        }
        try await trace.record("06-modele", expecting: "Un clic explicite sélectionne un modèle sans envoyer la demande", host: next) {
            try await next.click("builder.model.harness.codex")
            try await next.click("builder.model.option.dw-balanced")
            try await wait("le choix explicite") { studio.builder.modelChoice.model == "dw-balanced" }
            guard studio.builder.modelChoice.harness == .codex, studio.builder.modelChoice.providerID == nil,
                  studio.builder.input == draft, studio.builder.conversation.messages.isEmpty, !studio.builder.busy else {
                throw StudioError("Le modèle ne correspond pas à la session ou une demande a été transmise.")
            }
            return "Codex et son modèle de démonstration sont sélectionnés pour cette conversation."
        }
        let active = FeedbackHost(content: BuilderModelChooser(studio: studio), size: CGSize(width: 380, height: 308))
        defer { active.close() }
        try await trace.record("07-simulation", expecting: "La simulation est réversible et préserve le brouillon", host: active) {
            try await active.click("builder.model.back")
            try await active.click("builder.model.simulation")
            try await wait("le retour en simulation") { studio.builder.modelChoice == BuilderModel() }
            guard studio.builder.input == draft else { throw StudioError("Le changement de session a effacé le texte.") }
            return "La simulation est de nouveau active, le brouillon est intact."
        }
    } catch { trace.recordPreparationError(error) }
    return trace.result(scenario: "builder.sessions")
}
