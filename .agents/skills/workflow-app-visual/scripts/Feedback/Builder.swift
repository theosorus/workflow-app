import AppKit
import SwiftUI
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

@MainActor
private extension FeedbackHost {
    func typeMessage(_ message: String, replacing: Bool = false) throws {
        func findEditableText(in view: NSView) -> NSTextView? {
            if let editor = view as? NSTextView, editor.isEditable, !editor.isHiddenOrHasHiddenAncestor {
                return editor
            }
            return view.subviews.lazy.compactMap(findEditableText).first
        }
        guard let editor = findEditableText(in: view), window.makeFirstResponder(editor) else {
            throw StudioError("Le champ de saisie du Builder n’accepte pas le focus.")
        }
        if replacing { editor.setSelectedRange(NSRange(location: 0, length: (editor.string as NSString).length)) }
        editor.insertText(message, replacementRange: editor.selectedRange())
    }
}

@MainActor
func verifyCreation(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let name = "creation-\(resolution)"
    let root = storage.appendingPathComponent(name, isDirectory: true)
    let trace = FeedbackTrace(output: output, relativeOutput: name, size: resolution)
    let studio = Studio(storage: root)
    studio.configure(runtime)
    let host = FeedbackHost(studio: studio, size: size)
    defer { host.close() }
    let goal = "Préparer un plan de migration pour la bibliothèque 🪴."
    do {
        try trace.setup()
        try await wait("le workflow d’exemple") { !studio.analyzing }
        guard let sample = studio.selectedFile else { throw StudioError("Exemple absent.") }
        studio.removeFromLibrary(sample)
        try await trace.record("01-bibliotheque-vide", expecting: "La bibliothèque vide propose de créer", host: host) {
            try await wait("l’ouverture du parcours") { host.isEnabled("library.create") }
            return "Le bouton de création est accessible."
        }
        try await trace.record("02-demarrer", expecting: "Le Builder propose de décrire le besoin", host: host) {
            try await host.click("library.create")
            try await wait("l’ouverture du Builder") { studio.inBuilder && host.isEnabled("builder.input") }
            guard studio.builder.conversation.draft == nil, !host.isEnabled("builder.send"),
                  !host.isEnabled("builder.create"), host.isEnabled("builder.chooseModel"),
                  studio.builder.modelChoice.harness == .fake else {
                throw StudioError("L’état initial du Builder ne correspond pas à une nouvelle conversation.")
            }
            return "Nouvelle conversation en simulation. Envoi désactivé tant que le champ est vide."
        }
        try await trace.record("03-exemple", expecting: "Une amorce remplit le champ sans lancer de requête", host: host) {
            try await host.click("builder.starter.review")
            try await wait("le remplissage de la demande") { !studio.builder.input.isEmpty && host.isEnabled("builder.send") }
            guard !studio.builder.busy, studio.builder.conversation.messages.isEmpty else {
                throw StudioError("L’amorce a lancé une demande sans validation.")
            }
            guard studio.builder.conversation.constraints.contains(.readOnly) else {
                throw StudioError("L’amorce d’audit n’a pas demandé la lecture seule dans le cadrage.")
            }
            return "Lecture seule demandée. Amorce prête à modifier, aucun message transmis."
        }
        try await trace.record("03-saisir", expecting: "Le champ natif prend le texte, accents et emoji compris", host: host) {
            try host.typeMessage(goal, replacing: true)
            try await wait("la saisie de la demande") { studio.builder.input == goal && host.isEnabled("builder.send") }
            return "Demande saisie dans le champ natif."
        }
        try await trace.record("04-question", expecting: "L’envoi rend une question avec des choix cliquables", host: host) {
            try await host.click("builder.send")
            try await wait("la question du Builder") {
                !studio.builder.busy && !studio.builder.questions.isEmpty && host.isEnabled("builder.answer.0.0")
            }
            guard studio.builder.conversation.messages.first?.content == goal,
                  studio.builder.conversation.draft == nil else {
                throw StudioError("Demande perdue ou proposition créée avant la réponse.")
            }
            return "Le Builder a reçu le texte exact. Aucun script proposé avant le choix."
        }
        try await trace.record("05-proposition", expecting: "Le premier choix ouvre une proposition enregistrable", host: host) {
            try await host.click("builder.answer.0.0")
            try await wait("le graphe de la proposition") {
                !studio.builder.busy && !studio.builder.analyzing && host.isEnabled("builder.create")
            }
            guard studio.builder.graph != nil, studio.builder.conversation.hasProposal,
                  studio.builder.conversation.messages.count == 4,
                  studio.builder.conversation.messages[2].displayContent == "Une checklist à suivre",
                  host.isEnabled("builder.example.model"), host.isEnabled("builder.preview.read-only"),
                  !host.isEnabled("builder.apply"), studio.library.files.isEmpty else {
                throw StudioError(studio.builder.error ?? studio.builder.graphError ?? "La proposition de création est invalide.")
            }
            return "Proposition analysée, prête à enregistrer dans un nouveau fichier."
        }
        guard let draft = studio.builder.conversation.draft else { throw StudioError("Proposition absente.") }
        let firstConversation = studio.builder.selectedID
        try await trace.record("06-enregistrer", expecting: "Le fichier choisi est ajouté, sélectionné et relié à la conversation", host: host) {
            try await host.click("builder.create")
            try await wait("l’enregistrement du nouveau workflow") { !studio.inBuilder && !studio.analyzing }
            guard let target = studio.selectedFile?.url, studio.source == draft, draft.contains(#"mode: "read-only""#),
                  try String(contentsOf: target, encoding: .utf8) == draft, !studio.dirty,
                  !studio.builder.conversation.hasProposal, studio.graph != nil else {
                throw StudioError(studio.notice ?? studio.graphError ?? "Le workflow n’a pas été enregistré correctement.")
            }
            return "Création directe dans la bibliothèque. Fichier et graphe vérifiés."
        }
        guard let target = studio.selectedFile?.url else { throw StudioError("Fichier enregistré introuvable.") }
        let reopened = Studio(storage: root)
        let restored = FeedbackHost(studio: reopened, size: size)
        defer { restored.close() }
        try await trace.record("07-retrouver", expecting: "La bibliothèque rouverte permet d’itérer dans la conversation d’origine", host: restored) {
            try await wait("le workflow enregistré") { !reopened.analyzing }
            guard reopened.selectedFile?.url.resolvingSymlinksInPath().path == target.resolvingSymlinksInPath().path,
                  var options = reopened.selectedFile?.launch, options.harness == .fake, reopened.source == draft else {
                throw StudioError("Le workflow n’est pas sélectionné après réouverture.")
            }
            options.setEnabled(true, for: .codex)
            guard options.rules[.codex]?.permissions == .readOnly else {
                throw StudioError("La lecture seule ne suit pas le passage de la simulation à Codex.")
            }
            try await restored.click("workflow.iterate")
            try await wait("la réouverture de la proposition") { reopened.inBuilder && !reopened.builder.analyzing }
            guard reopened.builder.selectedID == firstConversation,
                  reopened.builder.conversation.messages.count == 4,
                  reopened.builder.graph != nil, !restored.isEnabled("builder.apply") else {
                throw StudioError("L’itération n’a pas retrouvé la bonne conversation.")
            }
            return "Même conversation, quatre messages et graphe du fichier enregistré."
        }
        let edit = "Ajoute une vérification de la migration."
        try await trace.record("08-reviser", expecting: "L’itération prépare une révision sans écrire", host: restored) {
            try restored.typeMessage(edit)
            try await restored.click("builder.send")
            try await wait("la proposition de révision") {
                !reopened.builder.busy && !reopened.builder.analyzing && restored.isEnabled("builder.apply")
            }
            guard reopened.builder.conversation.draft?.contains(edit) == true,
                  try String(contentsOf: target, encoding: .utf8) == draft else {
                throw StudioError(reopened.builder.error ?? "La révision n’est pas isolée du fichier d’origine.")
            }
            return "La demande est reprise en commentaire dans la révision simulée. Fichier intact."
        }
        try await trace.record("09-sauvegarder", expecting: "La révision appliquée puis enregistrée se retrouve sur disque", host: restored) {
            try await restored.click("builder.apply")
            try await wait("l’application de la révision") { !reopened.inBuilder && !reopened.analyzing }
            if reopened.dirty { try await restored.click("workflow.save") }
            try await wait("l’enregistrement de la révision") { !reopened.dirty }
            guard try String(contentsOf: target, encoding: .utf8).contains(edit) else {
                throw StudioError("Le fichier n’a pas conservé la révision.")
            }
            return "Le workflow révisé est enregistré."
        }
        try await trace.record("10-objectif", expecting: "L’agent créé reçoit la demande initiale et le choix de clarification", host: restored) {
            let agent = reopened.graph?.flattened.first(where: { $0.kind == .agent })
            guard let prompt = agent?.agent?.prompt?.text, prompt.contains(goal), prompt.contains("Une checklist à suivre") else {
                throw StudioError("Le prompt simulé a perdu une partie de la demande. Script enregistré \(draft)")
            }
            return "Le script reprend l’objectif et le choix."
        }
    } catch {
        trace.recordPreparationError(error)
    }
    return trace.result(scenario: "builder.creation")
}

@MainActor
private extension FeedbackHost {
    func commandReturn() throws -> Bool {
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false,
            keyCode: 36
        ) else { throw StudioError("NSEvent indisponible.") }
        return window.performKeyEquivalent(with: event)
    }

    func resizeThread(to size: CGSize) async throws {
        let previous = try control("builder.thread").frame
        resize(to: size)
        try await wait("la nouvelle taille de la conversation") {
            guard let current = try? self.control("builder.thread") else { return false }
            return self.view.bounds == self.bounds && current.frame != previous && self.showsThreadEnd
        }
    }

    var showsThreadEnd: Bool {
        guard let thread = try? control("builder.thread"), let bottom = try? control("builder.bottom") else { return false }
        return thread.frame.insetBy(dx: -1, dy: -1).contains(bottom.frame)
    }

    func visibleAnswer(_ identifier: String, minimumHeight: CGFloat = 1) -> Bool {
        guard let thread = try? control("builder.thread"), let answer = try? control(identifier) else { return false }
        return answer.isEnabled && thread.frame.contains(answer.frame) && answer.frame.height >= minimumHeight
    }
}

private let longQuestions = [
    BuilderQuestion(prompt: "Peux-tu choisir la direction artistique pour toutes les pages de ce projet ?", choices: [
        "Laisser le champ libre à l’équipe design, tout en donnant la priorité à la lisibilité, à l’aération des écrans et à une palette aux tons particulièrement contrastés.",
        "Réutiliser la palette de l’application existante tout en adaptant la mise en page au format compact et aux fenêtres de grande taille.",
        "S’inspirer de l’interface macOS et proposer un thème clair et un thème sombre.",
        "Revenir à une mise en page centrée sur le travail éditorial.",
    ]),
    BuilderQuestion(prompt: "Faut-il revoir toute l’application ou donner la priorité à certains écrans ?", choices: [
        "Toutes les pages et tous les parcours.",
        "Seulement l’écran d’accueil, le premier parcours et les réglages de modèles et de connexions.",
        "Les pages liées à la création et à l’exécution des workflows.",
    ]),
    BuilderQuestion(prompt: "Peut-on réorganiser la navigation et les parcours tout en conservant les fonctionnalités existantes ?", choices: [
        "Oui, une refonte globale avec une navigation plus claire et les mêmes fonctionnalités.",
        "Non, changer uniquement les styles et conserver l’organisation actuelle.",
    ]),
]

@MainActor
func multiQuestions(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let name = "multi-\(resolution)"
    let root = storage.appendingPathComponent(name, isDirectory: true)
    let trace = FeedbackTrace(output: output, relativeOutput: name, size: resolution)
    do {
        try trace.setup()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // An archived transcript must scroll directly to the active questions.
        let history = (1...32).flatMap { turn in
            [BuilderMessage(role: .user, content: "Étape \(turn). Vérifie la page suivante."),
             BuilderMessage(role: .assistant, content: "La page \(turn) est vérifiée. **Poursuivons le parcours.**")]
        }
        var conversation = BuilderConversation()
        conversation.messages = history + [
            .init(role: .user, content: "Refonte de la direction artistique et des parcours de l’application."),
            .init(role: .assistant, content: "Voici les trois points à préciser.", author: BuilderModel(),
                  questions: longQuestions, diagnostics: ["Exemple de diagnostic long qui mérite un détail séparé."]),
        ]
        let archive = WorkflowBuilder.Archive(conversations: [conversation], selected: conversation.id)
        try JSONEncoder().encode(archive).write(to: root.appendingPathComponent("Builder.json"))
        let studio = Studio(storage: root)
        studio.configure(runtime)
        let host = FeedbackHost(studio: studio, size: size)
        defer { host.close() }
        try await wait("l’exemple initial") { !studio.analyzing }
        try await trace.record("01-questions", expecting: "Les questions archivées sont affichées", host: host) {
            try await host.click("sidebar.builder")
            try await wait("la réouverture des questions") { studio.inBuilder && host.visibleAnswer("builder.answer.0.0") }
            guard host.visibleAnswer("builder.answer.0.0", minimumHeight: 44) else {
                throw StudioError("La première réponse ne laisse pas assez de place à son libellé sur deux lignes.")
            }
            return "Après 64 messages, les premières réponses sont visibles. Trois questions, neuf choix possibles."
        }
        try await trace.record("02-reponse-un", expecting: "La première réponse ne déclenche pas l’envoi", host: host) {
            try await host.click("builder.answer.0.0")
            try await wait("le premier choix") { studio.builder.selectedAnswers[0] != nil }
            guard !studio.builder.canSend else { throw StudioError("L’envoi est déjà possible.") }
            return "Premier choix conservé."
        }
        try await trace.record("03-reponse-deux", expecting: "Le défilement permet d’atteindre la deuxième question", host: host) {
            guard host.visibleAnswer("builder.answer.0.0") else {
                throw StudioError("Le défilement a quitté la question sélectionnée.")
            }
            try await host.click("builder.next")
            try await wait("la deuxième question") { host.visibleAnswer("builder.answer.1.0") }
            try await host.click("builder.answer.1.0")
            try await wait("le deuxième choix") { studio.builder.selectedAnswers[1] != nil }
            guard !studio.builder.canSend else { throw StudioError("L’envoi est déjà possible.") }
            return "Deuxième choix conservé."
        }
        try await trace.record("04-reponse-trois", expecting: "La dernière réponse active l’envoi groupé", host: host) {
            try await host.click("builder.next")
            try await wait("la troisième question") { host.visibleAnswer("builder.answer.2.0") }
            try await host.click("builder.answer.2.0")
            try await wait("le dernier choix") { studio.builder.selectedAnswers[2] != nil && host.isEnabled("builder.send") }
            return "Envoi groupé disponible."
        }
        try await trace.record("05-envoyer", expecting: "Le bouton d’envoi transmet les trois choix et le complément", host: host) {
            let extra = "Conserver tous les raccourcis utiles."
            try host.typeMessage(extra)
            try await wait("la saisie du complément") { studio.builder.input == extra }
            try await host.click("builder.send")
            try await wait("la proposition") { !studio.builder.busy && !studio.builder.analyzing && studio.builder.graph != nil }
            try await wait("le dernier message après ouverture de l’aperçu") { host.showsThreadEnd }
            let messages = studio.builder.conversation.messages
            guard messages.count == history.count + 4, let answer = messages.dropLast().last,
                  let shown = answer.displayContent, shown.contains(extra),
                  longQuestions.allSatisfy({ question in
                      answer.content.contains(question.prompt) && answer.content.contains(question.choices[0])
                          && !shown.contains(question.prompt) && shown.contains(question.choices[0])
                  }) else {
                throw StudioError("Une réponse ou le complément n’a pas été transmis.")
            }
            return "Les trois réponses et le complément sont bien présents dans le message."
        }
        try await trace.record("06-redimensionner", expecting: "La dernière réponse reste visible après réduction de la fenêtre", host: host) {
            try await host.resizeThread(to: CGSize(width: 1550, height: 1000))
            try await host.resizeThread(to: size)
            return "Fin de la discussion visible aux deux tailles."
        }
    } catch { trace.recordPreparationError(error) }
    return trace.result(scenario: "builder.questions")
}

@MainActor
func resumeComposer(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let name = "composer-\(resolution)"
    let root = storage.appendingPathComponent(name, isDirectory: true)
    let trace = FeedbackTrace(output: output, relativeOutput: name, size: resolution)
    let studio = Studio(storage: root)
    studio.configure(runtime)
    let host = FeedbackHost(studio: studio, size: size)
    defer { host.close() }
    do {
        try trace.setup()
        try await wait("l’exemple initial") { !studio.analyzing }
        guard let sample = studio.selectedFile else { throw StudioError("Exemple absent.") }
        try await host.click("library.file.\(sample.id)")
        try await trace.record("01-iterer", expecting: "La conversation d’origine s’ouvre", host: host) {
            try await host.click("workflow.iterate")
            try await wait("l’itération") { !studio.builder.analyzing && studio.inBuilder }
            return "La conversation est prête."
        }
        let draft = "Lire le dépôt local et analyser l’impact de tous les changements 🔍."
        let original = studio.builder.selectedID
        try await trace.record("02-brouillon", expecting: "Le texte non envoyé est conservé dans le champ", host: host) {
            try host.typeMessage(draft)
            try await wait("la saisie") { studio.builder.input == draft }
            return "Texte non envoyé présent."
        }
        try await trace.record("03-nouvelle", expecting: "Une nouvelle conversation démarre sans texte", host: host) {
            try await host.click("builder.new")
            try await wait("le second échange") { studio.builder.selectedID != original && studio.builder.input.isEmpty }
            return "La seconde conversation est autonome."
        }
        try await trace.record("04-retour", expecting: "La première conversation a conservé le texte non envoyé", host: host) {
            try await host.click("navigation.back")
            try await wait("le retour au script") { !studio.inBuilder && host.isEnabled("workflow.iterate") }
            try await host.click("workflow.iterate")
            try await wait("la première conversation") { studio.builder.selectedID == original && !studio.builder.analyzing }
            guard studio.builder.input == draft else { throw StudioError("Le texte non envoyé a disparu au changement de conversation.") }
            return "Texte non envoyé retrouvé."
        }
    } catch { trace.recordPreparationError(error) }
    return trace.result(scenario: "builder.composer")
}

@MainActor
func recover(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let name = "erreur-\(resolution)"
    let root = storage.appendingPathComponent(name, isDirectory: true)
    let trace = FeedbackTrace(output: output, relativeOutput: name, size: resolution)
    let studio = Studio(storage: root)
    studio.configure(RuntimeSettings(cli: root.appendingPathComponent("dw-absent.js").path))
    let host = FeedbackHost(studio: studio, size: size)
    defer { host.close() }
    do {
        try trace.setup()
        try await wait("l’exemple initial") { !studio.analyzing }
        try await trace.record("01-demarrer", expecting: "Le Builder reste accessible", host: host) {
            try await host.click("sidebar.builder")
            try await wait("le Builder") { studio.inBuilder && host.isEnabled("builder.input") }
            return "Prêt à saisir un message."
        }
        try await trace.record("02-erreur", expecting: "Une erreur de connexion donne une action de reprise", host: host) {
            try host.typeMessage("Crée une synthèse.")
            try await wait("la saisie") { host.isEnabled("builder.send") }
            guard try host.commandReturn() else { throw StudioError("Le raccourci ⌘↩ n’a pas déclenché l’envoi.") }
            try await wait("l’échec de la requête") { studio.builder.error != nil && host.isEnabled("builder.retry") }
            return "Raccourci ⌘↩ actif. Action Réessayer visible."
        }
        try await trace.record("03-reprise", expecting: "Réessayer permet de reprendre après correction du chemin CLI", host: host) {
            studio.configure(runtime)
            try await host.click("builder.retry")
            try await wait("la question du Builder") { !studio.builder.busy && !studio.builder.questions.isEmpty }
            guard studio.builder.conversation.messages.count == 2 else { throw StudioError("Question dupliquée au deuxième essai.") }
            return "Question reçue. Aucun doublon de message."
        }
    } catch { trace.recordPreparationError(error) }
    return trace.result(scenario: "builder.reprise")
}

/// The Builder works on a project folder: chosen, dropped, or gone since.
@MainActor
func builderFolder(runtime: RuntimeSettings, storage: URL, output: URL, size: CGSize) async -> FeedbackRun {
    let resolution = "\(Int(size.width))x\(Int(size.height))"
    let name = "builder-folder-\(resolution)"
    let root = storage.appendingPathComponent(name, isDirectory: true)
    let trace = FeedbackTrace(output: output, relativeOutput: name, size: resolution)
    let studio = Studio(storage: root.appendingPathComponent("studio", isDirectory: true))
    studio.configure(runtime)
    let host = FeedbackHost(studio: studio, size: size)
    defer { host.close() }
    let project = root.appendingPathComponent("boutique", isDirectory: true)
    do {
        try trace.setup()
        try FileManager.default.createDirectory(at: project.appendingPathComponent("src"), withIntermediateDirectories: true)
        try Data(#"{"name":"boutique","scripts":{"test":"node --test"}}"#.utf8).write(to: project.appendingPathComponent("package.json"))
        try Data("export const total = () => 0;\n".utf8).write(to: project.appendingPathComponent("src/panier.js"))
        try await wait("le workflow d’exemple") { !studio.analyzing }
        try await host.click("library.create")
        try await wait("l’ouverture du Builder") { studio.inBuilder && host.isEnabled("builder.input") }
        try await trace.record("01-deposer", expecting: "Un fichier déposé désigne le projet qui le contient", host: host) {
            guard studio.builder.adopt(dropped: project.appendingPathComponent("src/panier.js")),
                  studio.builder.conversation.directory == project.path else {
                throw StudioError("Le dossier retenu est \(studio.builder.conversation.directory ?? "absent").")
            }
            guard host.isEnabled("builder.folder") else { throw StudioError("Le dossier n’apparaît pas dans la demande.") }
            return "Dossier retenu : \(project.lastPathComponent)."
        }
        try await trace.record("02-envoyer", expecting: "La demande part avec le dossier du projet", host: host) {
            try host.typeMessage("Corrige les bugs et vérifie avec les tests.")
            try await wait("la saisie") { host.isEnabled("builder.send") }
            try await host.click("builder.send")
            try await wait("la réponse") { !studio.builder.busy && studio.builder.conversation.messages.count == 2 }
            guard studio.builder.error == nil else { throw StudioError(studio.builder.error ?? "") }
            return "Réponse reçue, dossier conservé : \(studio.builder.conversation.directory == project.path)."
        }
        try await trace.record("03-introuvable", expecting: "Un dossier disparu bloque l’envoi et dit quoi faire", host: host) {
            try FileManager.default.moveItem(at: project, to: root.appendingPathComponent("ailleurs"))
            try host.typeMessage("Ajoute une relecture.")
            try await wait("la saisie") { host.isEnabled("builder.send") }
            try await host.click("builder.send")
            try await wait("l’explication") { studio.builder.error?.contains("introuvable") == true }
            guard studio.builder.conversation.messages.count == 2, !studio.builder.busy else {
                throw StudioError("La demande est partie sans son dossier.")
            }
            return studio.builder.error ?? ""
        }
    } catch { trace.recordPreparationError(error) }
    return trace.result(scenario: "builder.dossier")
}
