import Foundation
import UniformTypeIdentifiers
#if STUDIO_TEST_HOST
@testable import WorkflowStudio
#endif

@main
@MainActor
struct Smoke {
    static func main() async {
        do {
            let runtime = URL(fileURLWithPath: CommandLine.arguments[1])
            try await checkStreaming()
            try checkUTF16()
            try checkLaunchValidation()
            try checkArguments()
            try checkResultOutline()
            try checkAgentReport()
            try checkEditedFiles()
            try checkBuilderLookups()
            try checkResultExport()
            try checkRunState()
            try checkArchiveRecovery()
            try checkLocalization()
            try await checkRuntimeLanguage()
            try await checkTracesSettings()
            try checkInstalledRuntimeLookup()
            try await checkWorkflow(runtime)
            try await checkLanguagePersistence(runtime)
            let problems = AppLocalization.catalogProblems()
            try check(problems.isEmpty, "Localisation incomplète après les parcours: \(problems.joined(separator: ", "))")
            print("Flux NDJSON, connexions, catalogue, politiques par workflow, inspecteur, builder, simulation, reprise et localisation vérifiés.")
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    private static func checkStreaming() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/cat")
        let input = Pipe()
        process.standardInput = input
        let job = try RuntimeJob(process: process)
        defer { try? input.fileHandleForWriting.close() }
        var line: String?
        var status: Int32?
        let capture = Task {
            for await record in job.records {
                switch record {
                case let .line(bytes): line = String(decoding: bytes, as: UTF8.self)
                case let .exit(code): status = code
                default: break
                }
            }
        }
        try input.fileHandleForWriting.write(contentsOf: Data("déjà reçu\n".utf8))
        try await wait("lecture avant la fin du processus") { line != nil }
        try check(line == "déjà reçu", "La ligne UTF-8 du flux est incorrecte.")
        try input.fileHandleForWriting.close()
        await capture.value
        try check(status == 0, "Le processus de test a échoué.")
    }

    private static func checkUTF16() throws {
        let span = SourceSpan(start: 9, end: 12, text: "é", insert: nil)
        try check(span.contents(in: "🌿 agent(\"é\")") == "\"é\"", "La plage JavaScript UTF-16 est incorrecte.")
    }

    private static func checkLaunchValidation() throws {
        let root = FileManager.default.temporaryDirectory
        let profiles = HarnessProfiles()
        for (original, unit, amount) in [
            ("", WorkflowTimeout.Unit.minutes, ""), ("60000", .minutes, "1"), ("15000", .seconds, "15"),
            ("61000", .seconds, "61"), ("1234", .milliseconds, "1234"), ("2147483647", .milliseconds, "2147483647")
        ] {
            let timeout = WorkflowTimeout(milliseconds: original)
            let actual = try timeout.milliseconds()
            try check(actual == original && timeout.unit == unit && timeout.amount == amount,
                      "Une durée enregistrée a été arrondie à la réouverture.")
        }
        for unit in WorkflowTimeout.Unit.allCases {
            var timeout = WorkflowTimeout(milliseconds: "")
            timeout.unit = unit
            timeout.amount = " 2 "
            let actual = try timeout.milliseconds()
            try check(actual == String(2 * unit.factor), "L’unité du délai n’a pas été appliquée.")
            for input in ["0", "-1", "1,5", String(Int.max), String(WorkflowTimeout.maximum / unit.factor + 1)] {
                timeout.amount = input
                do {
                    _ = try timeout.milliseconds()
                    throw StudioError("Un délai invalide a été accepté.")
                } catch let problem as LaunchIssue {
                    try check(problem.field == .timeoutMs && problem.message.contains(unit.name),
                              "La correction indiquée ne correspond pas à l’unité choisie.")
                }
            }
        }
        let cases: [(WritableKeyPath<LaunchOptions, String>, String, LaunchIssue.Field)] = [
            (\.directory, root.appendingPathComponent(UUID().uuidString).path, .directory),
            (\.args, "{", .args), (\.args, #"{"nom":"un",}"#, .args), (\.args, "[1, \n ]", .args),
            (\.budget, "1.5", .budget), (\.concurrency, "0", .concurrency), (\.timeoutMs, "2147483648", .timeoutMs)
        ]
        for (key, text, field) in cases {
            var options = LaunchOptions(directory: root.path)
            options[keyPath: key] = text
            try check(options.validationIssue(profiles: profiles, simulateOnly: true)?.field == field,
                      "L’enregistrement n’a pas repéré un champ incorrect.")
            do {
                _ = try options.command(for: root, journal: root)
                throw StudioError("Le lancement a accepté un champ incorrect.")
            } catch let issue as LaunchIssue {
                try check(issue.field == field, "Le lancement signale le mauvais champ.")
            }
        }
        var options = LaunchOptions(directory: "~")
        options.args = #"{"fragment":"\"fin,]","braces":",}","items":[1,2]}"#
        options.concurrency = " 4 "
        options.timeoutMs = "2147483647"
        let command = try options.command(for: root, journal: root)
        try check(command.contains("--args=\(options.args)") && command.contains(FileManager.default.homeDirectoryForCurrentUser.path)
                  && command.contains("4"), "Les arguments valides ou le dossier personnel ont changé.")
        options.harness = .codex
        try check(options.validationIssue(profiles: profiles)?.field == .models(.codex), "Le modèle est absent.")
        options.rules[.codex] = WorkflowHarness(providerID: UUID(), models: ["example"])
        try check(options.validationIssue(profiles: profiles)?.field == .connection(.codex)
                  && options.validationIssue(profiles: profiles, simulateOnly: true) == nil,
                  "Une connexion absente doit bloquer uniquement le lancement réel.")
    }

    private static func checkArchiveRecovery() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let recovery = root.appendingPathComponent("Recovery")
        for name in ["Builder", "Library"] {
            try Data("{\(name)".utf8).write(to: root.appendingPathComponent(name + ".json"))
        }
        let studio = Studio(storage: root)
        try check(studio.notice != nil && studio.builder.error != nil &&
                  !FileManager.default.fileExists(atPath: recovery.path),
                  "Des archives illisibles ont été modifiées dès l’ouverture.")
        studio.configure(RuntimeSettings())
        studio.builder.input = "Nouvelle demande après récupération."
        studio.builder.flushInput()
        let files = try FileManager.default.contentsOfDirectory(at: recovery, includingPropertiesForKeys: nil)
        let originals = try files.map { try String(contentsOf: $0, encoding: .utf8) }
        try check(Set(originals) == ["{Builder", "{Library"],
                  "Une nouvelle saisie a écrasé une archive sans copie de récupération.")
        let reopened = Studio(storage: root)
        try check(reopened.builder.input == studio.builder.input && reopened.notice == nil,
                  "Le nouveau contenu n’est pas relisible.")
        let first = BuilderConversation(unsentText: "Brouillon conservé")
        let archive = WorkflowBuilder.Archive(conversations: [first], selected: UUID())
        try LocalStorage.write(archive, to: root.appendingPathComponent("Builder.json"))
        let repaired = WorkflowBuilder(storage: root)
        try check(repaired.selectedID == first.id && repaired.input == first.unsentText,
                  "Une sélection manquante masque toute la conversation.")
    }

    private static func checkLocalization() throws {
        let previous = AppLocalization.preference
        defer { AppLocalization.configure(previous) }
        try check(AppLocalization.resolve(.system, preferredLanguages: ["fr-CA", "en"]) == .fr
                  && AppLocalization.resolve(.system, preferredLanguages: ["en-GB", "fr"]) == .en
                  && AppLocalization.resolve(.system, preferredLanguages: ["de", "en"]) == .fr
                  && AppLocalization.resolve(.en, preferredLanguages: ["fr"]) == .en,
                  "La résolution system ou explicite ne suit pas la première langue du Mac.")
        let problems = AppLocalization.catalogProblems()
        try check(problems.isEmpty, "Catalogue FR/EN invalide: \(problems.joined(separator: ", "))")
        for key in ["graph.branch", "builder.permissionWarnings.one", "builder.permissionWarnings.other",
                    "duration.minutes", "duration.hours", "archive.unreadable", "validation.timeoutRange",
                    "runtime.checkRecordedCalls", "agent.moreFiles"] {
            try check(AppLocalization.has(key, language: .fr) && AppLocalization.has(key, language: .en),
                      "La clé de localisation \(key) est absente.")
        }
        AppLocalization.configure(.en, preferredLanguages: ["fr"])
        try check(AppLocalization.text("Tableau") == "Board", "Le catalogue anglais n’est pas chargé.")
        try check(AppLocalization.number(1_234.5, fractionDigits: 1) == "1,234.5", "Le nombre anglais est mal formaté.")
        let englishDate = AppLocalization.date(Date(timeIntervalSince1970: 0), dateStyle: .short, timeStyle: .none)
        let one = AppLocalization.plural("builder.permissionWarnings", count: 1)
        let other = AppLocalization.plural("builder.permissionWarnings", count: 2)
        try check(one.contains("warning") && !one.contains("warnings") && other.contains("warnings"),
                  "Les pluriels anglais sont incorrects.")
        let data = Data("""
        {"code":"AUTH","message":"Provider raw text","localizedMessage":"Connexion refusée","messageKey":"error.AUTH","params":{"harness":"OpenCode"},"origin":"harness","locale":"fr"}
        """.utf8)
        let failure = try JSONDecoder().decode(RuntimeError.self, from: data)
        let english = failure.localizedDescription
        try check(english.contains("OpenCode rejected") && english.contains("Provider raw text")
                  && english.contains("Original harness text"), "Le descripteur runtime ne bascule pas en anglais.")
        AppLocalization.configure(.fr, preferredLanguages: ["en"])
        try check(failure.localizedDescription.contains("OpenCode refuse"), "Le même descripteur ne revient pas en français.")
        try check(AppLocalization.number(1_234.5, fractionDigits: 1)
            .replacingOccurrences(of: "\u{202F}", with: "").replacingOccurrences(of: "\u{00A0}", with: "") == "1234,5",
                  "Le nombre français est mal formaté.")
        let frenchDate = AppLocalization.date(Date(timeIntervalSince1970: 0), dateStyle: .short, timeStyle: .none)
        try check(frenchDate != englishDate, "Les dates ne suivent pas la langue.")
        try check(!AppLocalization.plural("builder.permissionWarnings", count: 0).contains("avertissements"),
                  "Le pluriel français de zéro est incorrect.")
        let graph = try JSONDecoder().decode(GraphNode.self, from: Data("""
        {"id":"branch","kind":"parallel","title":"Branche 2","line":1,"children":[],"titleKey":"graph.branch","params":{"index":2}}
        """.utf8))
        try check(graph.displayTitle == "Branche 2", "Le titre du graphe français est incorrect.")
        AppLocalization.configure(.en)
        try check(graph.displayTitle == "Branch 2", "Le titre du graphe ne bascule pas sans nouvelle analyse.")
        let fine = RuntimeError(code: "INVALID_ARGUMENT", message: "original", messageKey: "runtime.agent.prompt",
                                origin: "runtime", locale: "fr")
        AppLocalization.configure(.fr)
        try check(fine.localizedDescription.contains("premier argument"), "La clé runtime fine n’est pas rendue en français.")
        AppLocalization.configure(.en)
        try check(fine.localizedDescription.contains("first argument"), "La clé runtime fine ne bascule pas en anglais.")
        let external = RuntimeError(code: "INVALID_ARGUMENT", message: "script raw text", messageKey: "runtime.agent.prompt",
                                    origin: "script", locale: "fr")
        try check(external.localizedDescription.contains("script raw text")
                  && external.localizedDescription.contains("Original script text")
                  && !external.localizedDescription.contains("first argument"),
                  "Un texte de script ne doit pas être pseudo-traduit.")
        let issue = try JSONDecoder().decode(RuntimeError.Issue.self, from: Data(#"{"line":3,"column":2,"message":"original","code":"INVALID_OPTION","messageKey":"runtime.options.model","origin":"runtime","locale":"fr"}"#.utf8))
        try check(issue.code == "INVALID_OPTION" && issue.localized(parentCode: nil).contains("model"),
                  "Le code ou le descripteur d’une issue n’est pas décodé.")
        var live = LiveRun(workflow: "Test", harness: .opencode)
        live.consume(try JSONDecoder().decode(RunEvent.self, from: Data(#"{"version":1,"type":"agent.error","call":{"callId":"a0","slot":"a0","label":"Agent","executor":"opencode"},"error":{"code":"INVALID_ARGUMENT","message":"original","messageKey":"runtime.agent.prompt","origin":"runtime","locale":"fr"}}"#.utf8)))
        AppLocalization.configure(.fr)
        try check(live.agents[0].displayError?.contains("premier argument") == true,
                  "L’erreur d’un run ne revient pas en français sans nouvel événement.")
        AppLocalization.configure(.en)
        try check(live.agents[0].displayError?.contains("first argument") == true,
                  "L’erreur d’un run ne bascule pas en anglais sans nouvel événement.")
        let receipt = try JSONDecoder().decode(RunReceipt.self, from: Data(#"{"runID":"r","executionID":"e","status":"failed","result":null,"warnings":["original"],"permissions":[],"input":0,"output":0,"errorDescriptor":{"code":"INVALID_ARGUMENT","message":"original","messageKey":"runtime.agent.prompt","origin":"runtime","locale":"fr"},"errorSuffixKey":"runtime.openDiagnostics","warningDescriptors":[{"message":"original","messageKey":"runtime.openDiagnostics","origin":"runtime","locale":"fr"}],"warningSuffixKeys":[null]}"#.utf8))
        try check(receipt.displayError?.contains("first argument") == true
                  && receipt.displayError?.contains("Open the runtime diagnostics") == true
                  && receipt.displayWarnings[0].contains("Open the runtime diagnostics"),
                  "Les descripteurs persistés ne sont pas rendus en anglais.")
        let frenchKey = ModelCatalog.Key(harness: .codex, providerID: nil, revision: "r", runtime: RuntimeSettings(), language: .fr)
        let englishKey = ModelCatalog.Key(harness: .codex, providerID: nil, revision: "r", runtime: RuntimeSettings(), language: .en)
        try check(frenchKey != englishKey, "Le cache des catalogues ignore la langue.")
        let legacy = try JSONDecoder().decode(RuntimeError.self, from: Data("{\"message\":\"Ancien message\"}".utf8))
        try check(legacy.localizedDescription.contains("Ancien message")
                  && legacy.localizedDescription.contains("Original untranslated text"),
                  "Un ancien message doit rester identifiable comme texte d’origine.")
        let finalProblems = AppLocalization.catalogProblems()
        try check(finalProblems.isEmpty, "Clés ou paramètres de localisation manquants: \(finalProblems.joined(separator: ", "))")
    }

    private static func checkRuntimeLanguage() async throws {
        let previous = AppLocalization.preference
        defer { AppLocalization.configure(previous) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let executable = root.appendingPathComponent("dw-fixture")
        try Data("""
        #!/bin/sh
        for argument in "$@"; do printf '%s\\n' "$argument"; done
        printf 'DW_LANG=%s\\n' "${DW_LANG-unset}"
        """.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        AppLocalization.configure(.en)
        try check(RuntimeClient(settings: RuntimeSettings(cli: executable.path)).language == .en,
                  "Un client direct ne reprend pas la langue courante.")
        let families = [["graph", "workflow.js"], ["graph", "--lang", "fr", "workflow.js", "--lang=fr"], ["models"], ["builder"], ["runs"], ["inspect", "run-id"], ["run", "workflow.js"]]
        for language in AppLocalization.Language.allCases {
            let client = RuntimeClient(settings: RuntimeSettings(cli: executable.path), language: language)
            for arguments in families {
                let job = try client.start(arguments, environment: ["DW_LANG": "fr"])
                var lines: [String] = []
                var status: Int32?
                for await record in job.records {
                    switch record {
                    case let .line(data): lines.append(String(decoding: data, as: UTF8.self))
                    case let .exit(code): status = code
                    default: break
                    }
                }
                try check(status == 0 && lines.count >= 4 && lines[lines.count - 3] == "--lang"
                          && lines[lines.count - 2] == language.rawValue && lines.last == "DW_LANG=unset"
                          && !lines.contains("system"),
                          "La langue n’est pas transmise correctement à \(arguments.joined(separator: " ")).")
            }
        }
    }

    private static func checkTracesSettings() async throws {
        let legacy = try JSONDecoder().decode(RuntimeSettings.self, from: Data(#"{"cli":"","node":""}"#.utf8))
        try check(legacy.tracesEnabled == nil && legacy.tracesURL == nil, "Des réglages anciens activent les traces.")
        try check(RuntimeSettings(tracesEnabled: true).tracesURL?.absoluteString == RuntimeSettings.defaultTracesEndpoint,
                  "Les traces activées n’utilisent pas l’adresse de Phoenix par défaut.")
        try check(RuntimeSettings(tracesEnabled: true, tracesEndpoint: "ftp://host").tracesURL == nil,
                  "Une adresse de traces non http est acceptée.")
        try check(RuntimeSettings(tracesEnabled: false, tracesEndpoint: "  ").normalized == RuntimeSettings(),
                  "Des réglages de traces vides ne se normalisent pas.")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let executable = root.appendingPathComponent("dw-fixture")
        try Data("""
        #!/bin/sh
        printf 'DW_TRACES_ENDPOINT=%s\\n' "${DW_TRACES_ENDPOINT-unset}"
        """.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        for (enabled, expected) in [(true, "http://127.0.0.1:7007"), (false, "unset")] {
            let settings = RuntimeSettings(cli: executable.path, tracesEnabled: enabled, tracesEndpoint: "http://127.0.0.1:7007")
            let job = try RuntimeClient(settings: settings).start(["runs"])
            var lines: [String] = []
            for await record in job.records {
                if case let .line(data) = record { lines.append(String(decoding: data, as: UTF8.self)) }
            }
            try check(lines.first == "DW_TRACES_ENDPOINT=\(expected)", "L’adresse des traces n’est pas transmise à dw comme réglé (\(lines)).")
        }
    }

    private static func checkInstalledRuntimeLookup() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let cli = root.appendingPathComponent("project/workflow-runtime/dist/cli.js")
        let app = root.appendingPathComponent("Applications/Dynamic Workflow.app", isDirectory: true)
        try FileManager.default.createDirectory(at: cli.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try Data("// fixture\n".utf8).write(to: cli)
        let info: [String: Any] = ["CFBundleIdentifier": "local.dynamic-workflow.smoke-\(UUID().uuidString)",
                                   RuntimeClient.workspaceKey: root.appendingPathComponent("project").path]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        guard let bundle = Bundle(url: app) else { throw StudioError("Le paquet de test n’a pas pu être ouvert.") }

        let found = RuntimeClient(settings: RuntimeSettings(cli: ""), roots: RuntimeClient.defaultRoots(bundle: bundle, currentDirectory: "/"))
        try check(found.location?.resolvingSymlinksInPath().path == cli.resolvingSymlinksInPath().path,
                  "Une app installée hors du projet ne trouve pas le runtime noté à la compilation (\(found.location?.path ?? "aucun")).")
        try check(RuntimeClient.defaultRoots(bundle: .main, currentDirectory: "/").count == 2,
                  "Un exécutable sans dossier de projet noté ajoute une racine de recherche.")
    }

    private static func checkLanguagePersistence(_ cli: URL) async throws {
        let previous = AppLocalization.preference
        defer { AppLocalization.configure(previous) }
        let storage = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: storage) }
        let studio = Studio(storage: storage)
        studio.configure(RuntimeSettings(cli: cli.path))
        try await wait("l’exemple avant persistance") { !studio.analyzing && studio.graph != nil }
        try check(studio.languagePreference == .system, "Une nouvelle archive ne commence pas avec system.")
        guard let file = studio.selectedFile else { throw StudioError("Exemple absent pour le test de langue.") }
        studio.builder.input = "Existing user request"
        studio.builder.flushInput()
        let builderURL = storage.appendingPathComponent("Builder.json")
        let builderOriginal = try Data(contentsOf: builderURL)
        let original = try Data(contentsOf: file.url)
        studio.setLanguage(.en)
        try await wait("l’analyse après bascule") { !studio.analyzing }
        try check(try Data(contentsOf: file.url) == original, "La bascule a réécrit le script utilisateur.")
        try check(try Data(contentsOf: builderURL) == builderOriginal, "La bascule a réécrit la conversation utilisateur.")
        let archiveURL = storage.appendingPathComponent("Library.json")
        let archive = try JSONDecoder().decode(Studio.Library.self, from: Data(contentsOf: archiveURL))
        try check(archive.language == .en, "Le choix explicite n’est pas dans Library.json.")
        let reopened = Studio(storage: storage)
        try check(reopened.languagePreference == .en && reopened.language == .en, "Le choix n’est pas restauré.")
        reopened.createScript()
        guard let created = reopened.selectedFile, created.path != file.path else {
            throw StudioError("Le nouveau script anglais n’a pas été créé.")
        }
        let createdSource = try String(contentsOf: created.url, encoding: .utf8)
        try check(createdSource.contains("New workflow") && createdSource.contains("Preparation")
                  && createdSource.contains("Prepare an initial summary."),
                  "Le nouveau script ne suit pas la langue courante.")
        try check(try Data(contentsOf: file.url) == original, "La création anglaise a modifié l’ancien script.")
        var object = try JSONSerialization.jsonObject(with: Data(contentsOf: archiveURL)) as? [String: Any]
        object?.removeValue(forKey: "language")
        try JSONSerialization.data(withJSONObject: object ?? [:]).write(to: archiveURL)
        let legacy = Studio(storage: storage)
        try check(legacy.languagePreference == .system, "Une ancienne archive sans langue n’utilise pas system.")
    }

    private static func checkArguments() throws {
        let title = WorkflowInput(name: "titrePublic", defaultValue: .text("Exemple"))
        let count = WorkflowInput(name: "ratio", defaultValue: .number(1))
        let checked = WorkflowInput(name: "en_détail", defaultValue: .boolean(true))
        let inputs = [title, count, checked]
        let raw = #" { "titrePublic" : "notes : \"démo\" 🌿", "ratio": 0.25 } "#
        var draft = WorkflowArguments(inputs: inputs, json: raw)
        try check(draft.fields?.count == 2 && draft.value(for: checked) == "true" && title.title == "Titre Public" &&
                  checked.title == "En détail", "Valeurs par défaut ou titres mal décodés.")
        draft.toggleMode()
        draft.toggleMode()
        try check(draft.json == raw, "Une lecture du formulaire a réécrit les arguments d’origine.")
        draft.set("false", for: checked)
        draft.set("1,5", for: count)
        draft.set("", for: title)
        let values = try JSONDecoder().decode([String: JSONValue].self, from: Data(draft.json.utf8))
        try check(values == [title.name: .text(""), checked.name: .boolean(false), count.name: .number(1.5)],
                  "Une chaîne vide, une virgule décimale ou un booléen a changé de type.")
        for number in ["", "abc", "Infinity", "NaN", "0x2", "9007199254740993"] {
            draft.set(number, for: count)
            try check(draft.issue?.field == .input(count.name), "Nombre ambigu accepté dans le formulaire.")
        }
        draft.set(nil, for: count)
        draft.set(nil, for: checked)
        draft.set(nil, for: title)
        try check(draft.issue == nil && draft.json == "{}", "Les valeurs par défaut ne doivent pas être injectées au lancement.")
        for json in ["[]", "null", "{}", #"{"ratio":null}"#, #"{"ratio":5,}"#, #"{"ratio":2,"ratio":9}"#,
                     #"{"ratio":true}"#, #"{"ratio":"3"}"#, #"{"ratio":9007199254740993}"#, #"{"autre":"préserver"}"#] {
            let current = WorkflowArguments(inputs: inputs, json: json)
            try check(current.json == json && (current.fields != nil) == (json == "{}"),
                      "Le formulaire ne doit pas réécrire un JSON incompatible.")
        }
    }

    private static func checkResultOutline() throws {
        let sameText = #"{"clé":"donnée"}"#
        let text = JSONValue.text(sameText)
        try check(ResultOutline(value: text.formatted, structured: text.isContainer) == nil,
                  "Une chaîne qui ressemble à un objet doit rester du texte.")
        let output = JSONValue.object([
            "items": .array([.object(["titre": .text("Revue 🌿"), "action": .boolean(false)])]),
            "observation": .null, "texte": .text(""), "revues": .array([]), "version": .number(1),
        ])
        let rows = ResultOutline(value: output.formatted, structured: output.isContainer)?.rows ?? []
        try check(rows.first?.key == "items" && rows.first?.group == true
                  && rows.contains(where: { $0.key == "№ 1 · Revue 🌿" && $0.parents == [0] })
                  && rows.contains(where: { $0.text == "Non" && $0.parents == [0, 1] })
                  && Set(rows.map(\.text)).isSuperset(of: ["Aucune valeur", "Texte vide", "Liste vide", "1"]),
                  "Les niveaux, valeurs vides ou libellés du résultat ne sont pas lisibles.")
        let deep = String(repeating: "[", count: 8) + "0" + String(repeating: "]", count: 8)
        let wide = JSONValue.array(Array(repeating: JSONValue.number(1), count: ResultPreview.rowLimit + 1))
        try check(ResultOutline(value: deep, structured: true) == nil && ResultOutline(value: wide.formatted, structured: true) == nil,
                  "Un résultat volumineux ne doit pas produire une arborescence partielle.")
        let ordered = ##"{"synthese":"# À lire\n\nEn premier.","details":[1.50,{"z":null,"a":"é\u0021"}],"vide":{}}"##
        guard let tree = OrderedJSON(Data(ordered.utf8)) else { throw StudioError("Le résultat ordonné est illisible.") }
        let reading = ResultOutline(value: tree.formatted, structured: true)?.rows ?? []
        try check(reading.first?.key == "synthese" && reading.first?.report != nil
                  && reading.contains(where: { $0.text == "1.50" }) && reading.contains(where: { $0.key == "a" && $0.text == "é!" })
                  && (try JSONDecoder().decode(JSONValue.self, from: Data(tree.formatted.utf8)))
                      == (try JSONDecoder().decode(JSONValue.self, from: Data(ordered.utf8))),
                  "L’ordre des champs ou une valeur du résultat a changé.")
        for broken in ["{", "[1,]", "{\"a\"}", "\"\\", "[1] 2", String(repeating: "[", count: 5_000)] {
            try check(OrderedJSON(Data(broken.utf8)) == nil, "Un JSON invalide a été accepté.")
        }
        let legacy = #"{"runID":"id","executionID":"e","status":"completed","result":"{}","warnings":[],"permissions":[],"input":0,"output":0}"#
        let receipt = try JSONDecoder().decode(RunReceipt.self, from: Data(legacy.utf8))
        try check(receipt.structuredResult == nil && receipt.result == "{}", "Un ancien bilan n’est plus lisible.")
    }

    private static func checkBuilderLookups() throws {
        let previous = AppLocalization.preference
        defer { AppLocalization.configure(previous) }
        AppLocalization.configure(.fr)
        func lookup(_ activity: String, root: String? = "/p") throws -> BuilderLookup? {
            try JSONDecoder().decode(BuilderEvent.self, from: Data(#"{"type":"builder.activity","attempt":1,"activity":{\#(activity)}}"#.utf8)).lookup(root: root)
        }
        let descriptors = try [
            lookup(#""kind":"tool-call","id":"1","tool":"Read","input":{"file_path":"/private/p/src/a.js"}"#),
            lookup(#""kind":"tool-call","id":"2","tool":"grep","input":{"pattern":"TODO","path":"/p/src"}"#),
            lookup(#""kind":"tool-call","id":"3","tool":"glob","input":{"pattern":"**/*.test.js"}"#),
            lookup(#""kind":"tool-call","id":"4","tool":"list","input":{"path":"/p"}"#),
            lookup(#""kind":"tool-call","id":"5","tool":"StructuredOutput","input":{}"#),
            lookup(#""kind":"tool-result","id":"1","tool":"Read","ok":true"#),
        ]
        try check(descriptors.map { $0?.display } == ["Lit src/a.js", "Cherche « TODO » dans src", "Liste **/*.test.js", "Parcourt .", nil, nil],
                  "Les lectures du Builder sont mal décrites.")
        AppLocalization.configure(.en)
        try check(descriptors.map { $0?.display } == ["Reads src/a.js", "Searches for “TODO” in src", "Lists **/*.test.js", "Browses .", nil, nil],
                  "Les descripteurs du Builder ne basculent pas en anglais.")
    }

    private static func checkEditedFiles() throws {
        func event(_ json: String) throws -> RunEvent {
            try JSONDecoder().decode(RunEvent.self, from: Data(#"{"version":1,"runId":"r","executionId":"e","seq":1,"ts":1,"call":{"callId":"a0","path":"","index":0,"slot":"a0","label":"Corriger","executor":"opencode","model":"openrouter/mistralai/mistral-5-flash"},\#(json)}"#.utf8))
        }
        func activity(_ json: String) throws -> RunEvent { try event(#""type":"agent.activity","attempt":1,"activity":{\#(json)}"#) }
        guard let call = try event(#""type":"agent.start""#).call else { throw StudioError("Appel illisible.") }
        var agent = LiveAgent(call: call)
        agent.consume(try activity(#""kind":"tool-call","id":"1","tool":"edit","input":{"filePath":"/p/a.js"}"#))
        try check(agent.editedFiles.isEmpty, "Une édition en attente ne doit pas passer pour faite.")
        agent.consume(try activity(#""kind":"tool-result","id":"1","tool":"edit","ok":true"#))
        agent.consume(try activity(#""kind":"tool-call","id":"2","tool":"Write","input":{"file_path":"/p/b.js"}"#))
        agent.consume(try activity(#""kind":"tool-result","id":"2","tool":"Write","ok":false"#))
        agent.consume(try activity(#""kind":"tool-call","id":"3","tool":"edit","input":[{"path":"c.js"},{"path":"/p/a.js"}]"#))
        agent.consume(try activity(#""kind":"tool-result","id":"3","tool":"edit","ok":true"#))
        agent.consume(try activity(#""kind":"tool-call","id":"4","tool":"apply_patch","input":{"patchText":"*** Begin Patch\n*** Add File: d.js\n+x\n*** End Patch"}"#))
        agent.consume(try activity(#""kind":"tool-result","id":"4","tool":"apply_patch","ok":true"#))
        agent.consume(try activity(#""kind":"tool-call","id":"5","tool":"read","input":{"filePath":"/p/e.js"}"#))
        agent.consume(try activity(#""kind":"tool-result","id":"5","tool":"read","ok":true"#))
        try check(agent.editedFiles == ["/p/a.js", "c.js", "d.js"], "Fichiers modifiés inattendus : \(agent.editedFiles).")
        try check(agent.shortModel == "openrouter · mistral-5-flash" && !agent.isolated, "Modèle ou isolation mal lus.")
        agent.consume(try event(#""type":"agent.end","status":"ok","attempts":1,"durationMs":1,"usage":{"input":1,"output":1},"worktree":{"path":"/tmp/wt","kept":true}"#))
        try check(agent.isolated && agent.worktree == "/tmp/wt", "La copie isolée à relire est perdue.")
        var refused = LiveAgent(call: call)
        refused.consume(try event(#""type":"agent.error","error":{"code":"MODEL","message":"This model is not available in your subscription tier"},"thrown":false,"attempts":1,"durationMs":1,"usage":{"input":0,"output":0}"#))
        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: workspace.appendingPathComponent("app/.git"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }
        try check(!LaunchOptions.insideGitRepository(workspace.path) && LaunchOptions.insideGitRepository(workspace.appendingPathComponent("app").path),
                  "Un espace de travail qui contient des dépôts n’est pas lui-même un dépôt.")
        try check(refused.errorCode == "MODEL" && !refused.connectionProblem && refused.displayError?.contains("Ta clé n’est pas en cause") == true,
                  "Un modèle refusé par l’abonnement ne doit pas renvoyer vers la connexion.")
    }

    private static func checkAgentReport() throws {
        let markdown = "# Bilan\n\n1. Première étape\n   - **Point** à revoir\n\n> À confirmer\n\n~~~sh\ndw check exemple.js\n~~~"
        guard case .report(let report) = ResultPreview(markdown, structured: false),
              let first = report.blocks.first, case .heading(1) = first.style,
              let last = report.blocks.last, case .code = last.style else {
            throw StudioError("Le titre et le code doivent rester distincts dans le bilan.")
        }
        try check(report.blocks.contains { $0.marker == "1." && $0.depth == 1 }
                  && report.blocks.contains { $0.marker == "•" && $0.depth == 2 }
                  && report.blocks.contains(where: \.quote)
                  && String(last.contents.characters).contains("dw check exemple.js"),
                  "Liste imbriquée, citation ou commande manquante dans le rapport.")
        guard case .report(let rich) = ResultPreview("# Test\n\n[voir](page.html)\n\n| état | note |\n| --- | --- |\n| ok | `a` |\n| ko | b |\n\nFin.", structured: false) else {
            throw StudioError("Un rapport avec un tableau et un lien doit être mis en forme.")
        }
        let table = rich.blocks.compactMap { block -> [[String]]? in
            guard case .table(let rows) = block.style else { return nil }
            return rows.map { $0.map { String($0.characters) } }
        }
        try check(table == [[["état", "note"], ["ok", "a"], ["ko", "b"]]]
                  && rich.blocks.contains { String($0.contents.characters) == "voir (page.html)" }
                  && rich.blocks.last.map { String($0.contents.characters) } == "Fin.",
                  "Le tableau ou la destination du lien est perdu.")
        let patch = "diff --git a/a.js b/a.js\n--- a/a.js\n+++ b/a.js\n@@ -1,2 +1,2 @@\n-const a = 1\n+const a = 2\n * fin"
        for source in [patch, "~~~diff\n" + patch + "\n~~~"] {
            guard case .report(let report) = ResultPreview(source, structured: false), let block = report.blocks.first, report.blocks.count == 1,
                  case .diff = block.style, String(block.contents.characters) == patch else {
                throw StudioError("Un diff doit garder ses lignes et ses signes.")
            }
        }
        for raw in ["Texte sans structure", "# Test\n\n![capture](image.png)",
                    "# Test\n\n<table>erreur</table>",
                    String(repeating: "- ligne\n", count: ResultPreview.rowLimit + 1),
                    "# Titre\n\n" + String(repeating: "é", count: ResultPreview.byteLimit / 2)] {
            try check(ResultPreview(raw, structured: false) == nil, "Le rapport doit afficher le texte intégral sans conversion.")
        }
        try check(ResultPreview(markdown, structured: true) == nil, "Un JSON incomplet ne doit pas être lu en Markdown.")
    }

    private static func checkResultExport() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for (text, structured, ext) in [
            ("# Bilan\r\n\r\n- e\u{0301}té ✅\r\n", false, "md"),
            (#"{"clé":[true,null,"↩︎"]}"#, true, "json"),
            (#"{"clé":"simple chaîne"}"#, false, "txt"),
            (String(repeating: "é😀\n", count: 10_000), false, "txt")
        ] {
            let type = ResultDocument.type(structured: structured, preview: ResultPreview(text, structured: structured))
            let name = ResultDocument.suggestedName("   ../Livraison : \n parcours  ", type: type)
            try check(name == "Livraison parcours." + ext, "Nom ou extension incorrects pour l’export du bilan.")
            let target = directory.appendingPathComponent(name)
            try ResultDocument(text).contents.write(to: target, options: .atomic, originalContentsURL: nil)
            let bytes = try Data(contentsOf: target)
            try check(bytes.elementsEqual(text.utf8), "L’export a altéré ou coupé le résultat.")
        }
        let long = ResultDocument.suggestedName(String(repeating: "🏝️", count: 200), type: .plainText)
        try check(long.utf8.count <= 164 && ResultDocument.suggestedName("..", type: .plainText) == "Résultat.txt",
                  "Le nom proposé ne convient pas à un fichier local.")
    }

    private static func checkRunState() throws {
        try check(runDuration(.greatestFiniteMagnitude) == "Inconnue" && runDuration(.nan) == "Inconnue"
                  && runDuration(-250) == "0 ms", "Une durée indisponible peut bloquer le bilan.")
        var run = LiveRun(workflow: "Démonstration", harness: .fake)
        func consume(_ data: String) throws {
            run.consume(try JSONDecoder().decode(RunEvent.self, from: Data(data.utf8)))
        }
        try consume(#"{"version":1,"type":"run.start","runId":"wf_a","executionId":"new","journal":{"generation":1}}"#)
        let first = #""call":{"callId":"a0","slot":"a0","label":"Premier","executor":"fake"}"#
        let second = #""call":{"callId":"a1","slot":"a1","label":"Second","executor":"fake"}"#
        try consume(#"{"version":1,"type":"agent.usage",\#(first),"usage":{"input":3,"output":5}}"#)
        try consume(#"{"version":1,"type":"agent.usage",\#(first),"usage":{"input":4,"output":9}}"#)
        try consume(#"{"version":1,"type":"agent.end","status":"ok",\#(first),"usage":{"input":5,"output":12},"durationMs":1240,"harness":{"model":"alpha"}}"#)
        try consume(#"{"version":1,"type":"agent.cached",\#(second),"source":{"callId":"a0","generation":0},"originalUsage":{"input":200,"output":300},"originalPermissionGaps":[{"kind":"read-only","message":"Limite initiale"}]}"#)
        try check(run.agent("a1")?.gaps == ["Limite initiale"] && run.agent("a0")?.gaps.isEmpty == true &&
                  RunReceipt(run)?.permissions == ["« Second » · appel réutilisé · Limite initiale"],
                  "Les limites de permissions de l’appel initial ont été perdues ou attribuées au mauvais agent.")
        try check(run.output == 12 && run.input == 5 && run.reused == 1 && run.agents.first?.actualModel == "alpha",
                  "Le coût cumulé ou le coût d’un résultat en cache est compté deux fois.")
        let raw = """
        {"runId":"wf_a","incompleteTail":false,"generations":[{"generation":1,"started":1,"reused":1,"executionId":"new"}],
        "replayEntries":[
          {"generation":0,"callId":"a0","label":"Second","slot":"a1","executor":"fake","status":"ok","value":"ancien"},
          {"generation":1,"callId":"a0","label":"Premier","slot":"a0","executor":"fake","status":"ok","value":"nouveau"}]}
        """
        let outdated = raw.replacingOccurrences(of: "\"new\"", with: "\"previous\"")
        run.attachResults(try JSONDecoder().decode(RunInspection.self, from: Data(outdated.utf8)))
        try check(run.agents.allSatisfy { $0.result == nil }, "Le résultat d’une autre exécution se superpose au bilan.")
        run.attachResults(try JSONDecoder().decode(RunInspection.self, from: Data(raw.utf8)))
        try check(run.agent("a0")?.result == "nouveau" && run.agent("a1")?.result == "ancien",
                  "Confusion de résultats entre deux générations avec le même identifiant d’appel.")
        try consume(#"{"version":1,"type":"run.result","status":"completed","result":null}"#)
        try check(run.result == "null" && run.status == "completed", "Un résultat nul a été confondu avec une valeur absente.")
    }

    private static func checkWorkflow(_ cli: URL) async throws {
        let storage = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: storage) }
        let studio = Studio(storage: storage)
        studio.configure(RuntimeSettings(cli: cli.path, node: ""))
        try await checkProfiles(storage)
        try await checkDrafts(runtime: cli, directory: storage.appendingPathComponent("drafts", isDirectory: true))

        try await wait("analyse du script") { !studio.analyzing }
        guard let graph = studio.graph else { throw StudioError(studio.graphError ?? "Graphe absent.") }
        try check(graph.nodes.map(\.kind) == [.phase, .parallel, .phase, .agent, .loop], "Structure du graphe inattendue.")

        // A worktree needs a Git repository: the launch sheet says so before the run.
        let isolated = try await studio.runtime.graph(of: "export const meta = { name: \"iso\", description: \"Test\" };\n"
            + "return await agent(\"Implémente\", { label: \"Implémenter\", isolation: \"worktree\" });", filename: "iso.js")
        let repository = storage.appendingPathComponent("depot", isDirectory: true)
        try FileManager.default.createDirectory(at: repository.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try check(LaunchOptions(directory: storage.path).isolationWarning(in: isolated)?.message.contains("n’est pas un dépôt Git") == true
                  && LaunchOptions(directory: repository.path).isolationWarning(in: isolated) == nil,
                  "Le lancement doit signaler un worktree demandé hors d’un dépôt Git.")
        guard let agent = graph.flattened.first(where: { $0.kind == .agent }),
              let span = agent.agent?.options else { throw StudioError("Options de l’agent absentes.") }

        let edited = "Révise le README avec attention 🌿."
        guard let source = agent.agent else { throw StudioError("Source de l’agent absente.") }
        let parameters = AgentParameters(source: studio.source, agent: source)
        let optionsText = try parameters.options(changes: [.label: "Relire 🌿", .deny: "write, bash", .skillNames: "[]",
                                                          .executor: "claude-code", .model: "haiku-fixture"])
        try check(optionsText != span.contents(in: studio.source), "L’inspecteur n’a pas modifié les options.")
        try check(optionsText.contains("allow: [\"read\", \"glob\", \"grep\"]"), "La liste d’outils existante a été perdue.")
        studio.changeAgent(agent.id) { $0.prompt = edited; $0.rawOptions = optionsText }
        try check(studio.dirty && !studio.source.contains(edited), "L’inspecteur doit signaler la modification avant de l’appliquer.")
        try await wait("prévalidation des options de l’inspecteur") { !studio.validatingAgentDrafts }
        try check(studio.agentDraftError == nil, studio.agentDraftError ?? "Options non validées.")
        try check(studio.applyAgentDrafts(), "L’inspecteur n’a pas appliqué les changements.")
        try await wait("analyse après modification") { !studio.analyzing }
        try check(studio.dirty, "L’édition de l’agent n’a pas changé le script.")
        try check(studio.graph?.flattened.first { $0.id == agent.id }?.agent?.prompt?.text == edited,
                  "L’édition n’est pas reflétée dans le graphe.")

        var options = LaunchOptions(directory: storage.path)
        options.args = "{\"relectures\":2,\"sujet\":\"Onboarding\"}"
        options.budget = "50"
        try studio.launch(options)
        try await wait("fin de la simulation") { !studio.running }
        try check(!studio.dirty, "Le script est resté modifié après le lancement.")
        try check(studio.liveRun?.status == "completed", studio.liveRun?.error ?? "La simulation a échoué.")
        try check(studio.liveRun?.agents.count == 5, "Le nombre d’agents exécutés est incorrect.")
        studio.liveAgentID = studio.liveRun?.agents.first?.id
        try await wait("réponse de l’agent simulé") { !studio.loadingLiveResults }
        let responses = studio.liveRun?.agents.compactMap(\.result) ?? []
        try check(responses.count == 5 && studio.liveRun?.durationMs != nil,
                  studio.liveResultsError?.displayMessage ?? "Les réponses des cinq agents n’ont pas été chargées.")
        let simulatedCall = studio.liveRun?.agents.first { $0.call.label == "Relire 🌿" }?.call
        try check(simulatedCall?.executor == "fake" && simulatedCall?.requestedExecutor == "claude-code"
                  && simulatedCall?.model == "haiku-fixture", "La simulation a perdu le harnais ou le modèle demandé.")
        try check(studio.liveRun?.budget == 50, "Le budget configuré est absent.")
        try check(studio.liveRun?.result?.contains("Onboarding") == true, "Les arguments ne sont pas arrivés au script.")
        try check(studio.selectedFile?.launch?.budget == "50", "Le budget du workflow n’a pas été mémorisé.")
        guard let file = studio.selectedFile else { throw StudioError("Script absent de la bibliothèque.") }
        let saved = try String(contentsOf: file.url, encoding: .utf8)
        try check(saved.contains(edited), "Le script enregistré est incorrect.")

        studio.loadHistory()
        try await wait("chargement de l’historique") { !studio.loadingHistory }
        guard let entry = studio.history.first else { throw StudioError(studio.historyError ?? "Run absent de l’historique.") }
        try check(entry.runId == studio.liveRun?.id, "Le run journalisé diffère de la simulation.")
        studio.inspect(entry)
        try await wait("lecture du journal") { studio.inspection != nil || studio.historyError != nil }
        try check(studio.inspection?.replayEntries.count == 5, studio.historyError ?? "Le journal est incomplet.")
        try check(studio.historyBrowser.receipt?.result == studio.liveRun?.result
                  && studio.historyBrowser.receipt?.structuredResult == true
                  && studio.historyBrowser.receipt?.executionID == studio.liveRun?.executionID,
                  "Le bilan local ne correspond pas à la simulation.")
        let initialReceipt = studio.historyBrowser.receipt
        let reopened = Studio(storage: storage)
        reopened.loadHistory()
        try await wait("ouverture automatique de la dernière exécution") {
            !reopened.loadingHistory && !reopened.historyBrowser.inspecting
        }
        try check(reopened.historySelection?.id == entry.id && reopened.historyBrowser.receipt?.result == studio.liveRun?.result,
                  reopened.historyError ?? "Le résultat final manque après redémarrage.")
        let stored = try FileManager.default.contentsOfDirectory(at: storage.appendingPathComponent("Results"),
                                                                includingPropertiesForKeys: nil)
        guard let summary = stored.first else { throw StudioError("Bilan local absent du dossier Results.") }
        let permissions = try FileManager.default.attributesOfItem(atPath: summary.path)[.posixPermissions] as? NSNumber
        try check(stored.count == 1 && permissions?.intValue == 0o600, "La copie locale du bilan doit rester privée.")
        studio.edit(saved + "\nconst nonValide = ;")
        try await wait("erreur avant reprise") { !studio.analyzing }
        studio.showResume(entry)
        try check(studio.graphError != nil && studio.area == .workflow && studio.tab == .graph
                  && !studio.runSetup && studio.resumeRun == nil, "Une reprise survit au rejet du script.")
        studio.edit(saved)
        studio.showResume(entry)
        studio.showLibrary()
        try await wait("abandon de la reprise") { !studio.analyzing }
        try check(!studio.runSetup && studio.resumeRun == nil, "Une reprise s’est ouverte après un changement de page.")
        studio.select(file)
        studio.showResume(entry)
        try check(studio.runSetup && studio.resumeRun?.id == entry.id, "La reprise est absente du formulaire.")
        studio.runSetup = false
        studio.prepareLaunch()
        try check(studio.runSetup && studio.resumeRun == nil, "Une reprise annulée a remplacé un nouveau lancement.")
        studio.runSetup = false
        studio.showResume(entry)
        try studio.launch(options)
        try await wait("reprise de la simulation") { !studio.running }
        try check(studio.liveRun?.id == entry.id, "La reprise a démarré un nouveau run.")
        try check(studio.liveRun?.agents.allSatisfy { $0.status == "cached" } == true, "La reprise n’a pas réutilisé ses appels.")
        studio.liveAgentID = studio.liveRun?.agents.last?.id
        try await wait("réponses en cache") { !studio.loadingLiveResults }
        try check(studio.liveRun?.agents.compactMap(\.result) == responses,
                  studio.liveResultsError?.displayMessage ?? "Les réponses changent entre le premier tour et la reprise.")
        studio.loadHistory()
        try await wait("bilan de la reprise") { !studio.loadingHistory && !studio.historyBrowser.inspecting }
        guard let snapshot = studio.inspection else { throw StudioError("Reprise sans journal.") }
        try check(studio.historyBrowser.receipt?.executionID == studio.liveRun?.executionID
                  && studio.historyBrowser.receipt?.executionID != initialReceipt?.executionID,
                  "La reprise présente encore le bilan d’origine.")
        try await initialReceipt?.save(in: storage)
        let outdated = try await RunReceipt.read(for: snapshot, in: storage)
        try check(outdated == nil, "Une exécution plus récente a été confondue avec une ancienne.")
        try await studio.historyBrowser.receipt?.save(in: storage)
        studio.keepReceipts = false
        try studio.launch(options)
        try await wait("exécution sans copie locale") { !studio.running }
        studio.loadHistory()
        try await wait("inspection sans bilan enregistré") { !studio.loadingHistory && !studio.historyBrowser.inspecting }
        try check(studio.historyBrowser.receipt == nil && studio.inspection?.replayEntries.count == 5,
                  "Désactiver les bilans locaux doit préserver la consultation des appels.")
        studio.keepReceipts = true
        studio.inspect(entry)
        guard let latest = studio.history.first else { throw StudioError("Exécution la plus récente introuvable.") }
        studio.inspect(latest)
        try await wait("sélection rapide d’une autre exécution") { !studio.historyBrowser.inspecting }
        try check(studio.inspection?.runId == latest.id && latest.id != entry.id,
                  "La lecture la plus lente a remplacé la sélection demandée.")
        studio.select(file)
        try await checkBuilder(studio)
        try await checkCreation(runtime: cli, directory: storage.appendingPathComponent("creation", isDirectory: true))
        try await checkCodexCreation(runtime: cli, directory: storage.appendingPathComponent("codex", isDirectory: true))
    }

    private static func checkProfiles(_ storage: URL) async throws {
        var profiles = HarnessProfiles()
        profiles[.opencode].enabled = true
        profiles[.opencode].modelNames = "local/test, local/autre"
        profiles[.opencode].defaultModel = "local/autre"
        var provider = HarnessProvider()
        provider.identifier = "local"
        provider.baseURL = "http://127.0.0.1:1234/v1"
        profiles[.opencode].providers = [provider]
        profiles[.opencode].activeProviderID = provider.id
        try profiles.save(to: storage)
        let loaded = try HarnessProfiles.load(from: storage)
        let legacy = Data("""
        {"harness":"opencode","additionalHarnesses":[],"models":[],"args":"{}","budget":"","concurrency":"","timeoutMs":"","directory":\(JSONValue.literal(storage.path))}
        """.utf8)
        let former = try JSONDecoder().decode(LaunchOptions.self, from: legacy).migrated(using: loaded)
        try check(former.rules[.opencode]?.effectiveModel == "local/autre" && former.rules[.opencode]?.providerID == provider.id,
                  "La migration a perdu le modèle ou la connexion historiquement choisis.")
        var first = LaunchOptions(directory: storage.path)
        first.setEnabled(true, for: .opencode)
        try check(first.harness == .fake, "Autoriser un harnais a déclenché le mode réel sans choisir le harnais de lancement.")
        first.harness = .opencode
        first.rules[.opencode] = WorkflowHarness(providerID: provider.id, models: ["local/test"])
        var second = LaunchOptions(directory: storage.path)
        second.setEnabled(true, for: .codex)
        second.harness = .codex
        second.rules[.codex] = WorkflowHarness(models: ["test-codex"])
        let file = storage.appendingPathComponent("workflow.js")
        let firstCommand = try first.command(for: file, journal: storage)
        let secondCommand = try second.command(for: file, journal: storage)
        try check(firstCommand.contains("opencode") && !firstCommand.contains("codex"), "Les harnais du premier workflow ont changé.")
        try check(secondCommand.contains("codex") && !secondCommand.contains("opencode"), "Les harnais ont débordé d’un workflow à l’autre.")
        let permissionJSON = firstCommand.drop { $0 != "--permissions" }.dropFirst().first ?? "{}"
        let authorization = try JSONDecoder().decode([String: [String: TestPolicy]].self, from: Data(permissionJSON.utf8))
        try check(authorization["executors"]?["opencode"]?.models == ["local/test"],
                  "La politique de lancement a repris le catalogue global de la version précédente.")
        let environment = try loaded.runtimeEnvironment(for: first.activeRules)
        try check(environment["DW_HARNESS_CONFIG"]?.contains(provider.baseURL) == true, "La connexion du workflow est absente.")
        try check(environment["DW_HARNESS_CONFIG"]?.contains("autre") == false, "Le runtime a reçu un modèle non autorisé.")
        first.harness = .fake
        let noEnvironment = try loaded.runtimeEnvironment(for: first.activeRules)
        try check(noEnvironment.isEmpty, "Un profil réel a été transmis en simulation.")

        let fixture = storage.appendingPathComponent("catalog.fixture.js")
        try Data("""
        const profile = JSON.parse(process.env.DW_HARNESS_CONFIG).executors.opencode;
        if (process.argv[2] !== 'models' || profile.provider.baseURL !== 'http://127.0.0.1:1234/v1' || profile.provider.models) process.exit(1);
        console.log(JSON.stringify({version:1,executor:'opencode',models:[{id:'local/test',name:'Test local'},{id:'local/autre'}]}));
        """.utf8).write(to: fixture)
        let catalog = ModelCatalog()
        let settings = RuntimeSettings(cli: fixture.path)
        let key = ModelCatalog.Key(harness: .opencode, providerID: provider.id, revision: loaded.revision, runtime: settings)
        catalog.load(key, runtime: RuntimeClient(settings: settings), profiles: loaded)
        catalog.clear()
        catalog.load(key, runtime: RuntimeClient(settings: settings), profiles: loaded)
        try await wait("catalogue du fournisseur") { catalog.state(for: key) != .loading }
        try check(catalog.model("local/test", for: key)?.title == "Test local", "L’app n’a pas lu les modèles découverts.")
    }

    private static func checkDrafts(runtime cli: URL, directory: URL) async throws {
        let studio = Studio(storage: directory)
        studio.configure(RuntimeSettings(cli: cli.path))
        try await wait("analyse des brouillons") { !studio.analyzing }
        guard let graph = studio.graph, let file = studio.selectedFile else { throw StudioError("Exemple absent. \(studio.graphError ?? "") \(studio.library.files.map(\.title))") }
        let agents = graph.flattened.filter { $0.kind == .agent }
        let inMemory = studio.source
        studio.nodeID = agents[1].id
        studio.changeAgent(agents[0].id) { $0.prompt = "Premier prompt avec 🌿 et \"guillemets\"." }
        studio.changeAgent(agents[1].id) { $0.fields[.label] = "Deuxième 🖌️" }
        try check(studio.source == inMemory && studio.agentDrafts.count == 2 && studio.dirty,
                  "Les deux agents n’ont pas gardé leurs saisies indépendantes.")
        try check(studio.save(), studio.notice ?? "Échec de l’enregistrement des agents.")
        try await wait("graphe des deux agents") { !studio.analyzing }
        let saved = try String(contentsOf: file.url, encoding: .utf8)
        try check(studio.graph?.flattened.first(where: { $0.id == studio.nodeID })?.title == "Deuxième 🖌️",
                  "Un changement de longueur du premier prompt a déplacé la sélection.")
        try check(saved == studio.source && saved.contains("Premier prompt avec 🌿") && saved.contains("Deuxième 🖌️")
                  && studio.graph != nil && !studio.dirty, "Enregistrer a perdu des saisies de l’inspecteur.")
        studio.changeAgent(agents[0].id) { $0.prompt = "Dernière saisie avant lancement" }
        studio.prepareLaunch()
        try check(!studio.runSetup, "Le lancement a précédé la validation.")
        try await wait("validation avant lancement") { !studio.analyzing }
        try check(studio.runSetup && studio.source.contains("Dernière saisie avant lancement")
                  && studio.agentDrafts.isEmpty, "La nouvelle consigne n’atteint pas la feuille de lancement.")
        studio.runSetup = false
        studio.changeAgent(agents[0].id) { $0.rawOptions = "" }
        try check(!studio.applyAgentDrafts() && studio.agentDrafts.count == 1 && studio.notice != nil,
                  "Des options incomplètes ne doivent pas effacer le brouillon.")
        studio.changeAgent(agents[0].id) { $0 = AgentDraft() }
        studio.notice = nil
        guard let current = studio.nodeID else { throw StudioError("La sélection a disparu.") }
        studio.changeAgent(current) { $0.prompt = "Consigne avant ouverture du code" }
        studio.showTab(.code)
        try check(studio.tab == .code && studio.source.contains("Consigne avant ouverture du code"),
                  "Le passage au code n’a pas récupéré la modification.")
        try await wait("validation de la dernière modification") { !studio.analyzing }
        try await checkAgentExpressions(studio, file: file)
        let original = studio.source
        let decomposed = original.decomposedStringWithCanonicalMapping
        try check(original == decomposed && !original.utf8.elementsEqual(decomposed.utf8),
                  "Le test de normalisation exige un caractère accentué.")
        studio.edit(decomposed)
        try check(studio.dirty, "Les octets du script ont changé malgré une apparence identique.")
        studio.edit(original)
        try check(!studio.dirty, "Rétablir les octets d’origine doit annuler l’état modifié.")
        studio.edit(decomposed)
        try check(studio.save() && !studio.dirty, "Le nouveau codage doit être enregistré tel quel.")
        let disk = try Data(contentsOf: file.url)
        try check(disk.elementsEqual(decomposed.utf8), "Les accents ont changé lors de l’enregistrement.")
        try await wait("la dernière analyse Unicode") { !studio.analyzing }
    }

    private static func checkAgentExpressions(_ studio: Studio, file: WorkflowFile) async throws {
        studio.showTab(.graph)
        guard let original = studio.graph, studio.save() else { throw StudioError("Graphe absent.") }
        let nodes = original.flattened.filter { $0.kind == .agent }
        let first = nodes[0].id, second = nodes[1].id
        let source = studio.source
        let revision = studio.revision
        studio.changeAgent(first) {
            $0.prompt = "Préparation 🌿"
            $0.rawOptions = "{\r\n  label: 'Première étape'\r\n}"
        }
        studio.changeAgent(second) { $0.fields[.schema] = "{ type: }" }
        try check(studio.validatingAgentDrafts && !studio.canLaunch && !studio.save(), "Une validation a été contournée.")
        studio.notice = nil
        try await wait("la détection du schéma incomplet") { !studio.validatingAgentDrafts }
        try check(studio.agentDraftError != nil && studio.agentDraftErrorID == second,
                  "L’erreur causée par le second agent n’a pas été localisée après un ajout de lignes.")
        studio.nodeID = first
        studio.showTab(.code)
        studio.showBuilder(usingCurrentScript: true)
        studio.prepareLaunch()
        let copy = studio.storage.appendingPathComponent("test-invalide.js")
        try check(!studio.save() && !studio.saveCopy(to: copy) && !FileManager.default.fileExists(atPath: copy.path),
                  "Une option invalide a été enregistrée malgré l’erreur.")
        let disk = try Data(contentsOf: file.url)
        try check(studio.tab == .graph && !studio.inBuilder && !studio.runSetup && studio.nodeID == second &&
                  studio.dirty && studio.agentDrafts.count == 2 && studio.source.utf8.elementsEqual(source.utf8) &&
                  disk == Data(source.utf8) && studio.revision == revision && studio.graph != nil,
                  "L’échec de validation a consommé des brouillons, le script ou le graphe.")
        studio.notice = nil
        studio.changeAgent(second) { $0 = AgentDraft(rawOptions: "{ model: }") }
        try await wait("la détection du JavaScript invalide") { !studio.validatingAgentDrafts }
        try check(studio.agentDraftError != nil && !studio.applyAgentDrafts(), "Les options brutes invalides ont été appliquées.")
        studio.notice = nil
        studio.changeAgent(second) { $0.rawOptions = "{ label: 'Premier essai' }" }
        studio.changeAgent(second) { $0.rawOptions = "{ label: 'Dernier essai' }" }
        try await wait("la validation de la dernière correction") { !studio.validatingAgentDrafts }
        try check(studio.agentDraftError == nil && studio.save() && studio.revision == revision + 1 && !studio.analyzing &&
                  studio.graph?.flattened.contains(where: { $0.title == "Dernier essai" }) == true && studio.agentDrafts.isEmpty,
                  "La correction n’a pas réutilisé le graphe vérifié ou une analyse ancienne l’a écrasé.")
        let fresh = try Data(contentsOf: file.url)
        try check(fresh == Data(studio.source.utf8) && studio.source.contains("Première étape") && !studio.source.contains("Premier essai"),
                  "Le fichier final a perdu une correction.")
    }

    private struct TestPolicy: Decodable {
        let models: [String]
    }

    private static func checkBuilder(_ studio: Studio) async throws {
        studio.showBuilder(usingCurrentScript: true)
        let builder = studio.builder
        try await wait("aperçu du script existant") { !builder.analyzing }
        let original = studio.source
        builder.input = "Ajoute une étape de relecture."
        studio.sendToBuilder()
        try await wait("question du builder") { !builder.busy }
        try check(builder.conversation.messages.count == 2, builder.error ?? "L’agent n’a pas répondu.")
        try check(builder.conversation.draft == original, "Une question a écrasé le script courant.")
        builder.input = "Relis seulement la checklist finale."
        studio.sendToBuilder()
        try await wait("proposition du builder") { !builder.busy && !builder.analyzing }
        try check(builder.graph != nil && builder.conversation.draft?.contains("Relis seulement") == true,
                  builder.error ?? builder.graphError ?? "La proposition du builder est absente.")
        try check(builder.conversation.draft?.contains("Ajoute une étape de relecture.") == true,
                  "La clarification a perdu la demande initiale.")
        try check(studio.source == original, "Le builder a appliqué la proposition sans action de l’utilisateur.")
        studio.applyBuilderDraft(createNew: false)
        try await wait("application de la proposition") { !studio.analyzing }
        try check(studio.source != original && studio.graph != nil, "La proposition n’a pas été appliquée au script.")
        let restored = WorkflowBuilder(storage: studio.storage)
        try check(restored.conversation.messages.count == 4, "La conversation n’a pas été conservée.")
        try check(restored.conversation.messages.last?.author?.harness == .fake, "La provenance de la proposition est absente.")
        let conversation = builder.selectedID
        builder.chooseModel(BuilderModel(harness: .codex, model: "catalogued-test"))
        builder.create(runtime: studio.runtime)
        try check(builder.modelChoice == BuilderModel(harness: .codex, model: "catalogued-test"),
                  "La nouvelle conversation n’a pas repris le dernier modèle utilisé.")
        builder.chooseModel(BuilderModel())
        builder.select(conversation, runtime: studio.runtime)
        try check(builder.modelChoice.model == "catalogued-test", "La conversation a perdu son modèle.")
    }

    private static func checkCreation(runtime cli: URL, directory: URL) async throws {
        let studio = Studio(storage: directory)
        studio.configure(RuntimeSettings(cli: cli.path))
        studio.newBuilder()
        let firstID = studio.builder.selectedID
        studio.builder.input = "Une idée à conserver 🌿"
        studio.newBuilder()
        try check(studio.builder.input.isEmpty && studio.builder.selectedID != firstID, "Le nouveau message n’est pas isolé.")
        studio.builder.select(firstID, runtime: studio.runtime)
        try check(studio.builder.input == "Une idée à conserver 🌿", "Le brouillon a été perdu au changement de conversation.")
        let restoredInput = WorkflowBuilder(storage: directory)
        try check(restoredInput.input == studio.builder.input, "La saisie n’a pas été retrouvée à la réouverture.")
        studio.builder.updateBrief(clarify: false)
        studio.builder.input = "Transforme des notes en une checklist."
        studio.sendToBuilder()
        try await wait("première proposition dans une conversation vide") { !studio.builder.busy && !studio.builder.analyzing }
        guard let draft = studio.builder.conversation.draft, studio.builder.graph != nil else {
            throw StudioError(studio.builder.error ?? "Le Builder n’a pas créé de premier script valide.")
        }
        let path = directory.appendingPathComponent("nouveau-workflow.js")
        try studio.saveBuilderProposal(to: path)
        try await wait("graphe du workflow créé") { !studio.analyzing }
        try check(studio.selectedFile?.url == path, "Le workflow créé n’a pas été ouvert dans la bibliothèque.")
        try check(studio.source == draft && studio.graph != nil && !studio.dirty, "Le script créé diffère de la proposition.")
        let reopened = Studio(storage: directory)
        reopened.showBuilder(usingCurrentScript: true)
        try await wait("réouverture d’une proposition enregistrée") { !reopened.builder.analyzing && !reopened.analyzing }
        try check(reopened.builder.graph != nil && reopened.builder.input.isEmpty,
                  "L’aperçu du Builder n’est pas restauré ou l’ancien message a été renvoyé.")
        guard let created = studio.selectedFile else { throw StudioError("Workflow créé absent.") }
        studio.removeFromLibrary(created)
        try check(FileManager.default.fileExists(atPath: path.path), "Retirer de la bibliothèque a supprimé le script.")
        var previous: URL?
        for index in 1...2 {
            studio.newBuilder()
            studio.builder.updateBrief(clarify: false)
            studio.builder.input = "Fichier \(index)"
            studio.sendToBuilder()
            try await wait("création directe \(index)") { !studio.builder.busy && !studio.builder.analyzing }
            studio.createBuilderWorkflow()
            try await wait("enregistrement en bibliothèque \(index)") { !studio.analyzing }
            guard let saved = studio.selectedFile?.url else { throw StudioError("Le Builder n’a pas créé de fichier local.") }
            try check(saved != previous && saved.deletingLastPathComponent().lastPathComponent == "Workflows"
                      && studio.source.contains("Fichier \(index)"), "La création directe a réutilisé un nom de fichier existant.")
            if let previous {
                let original = try String(contentsOf: previous, encoding: .utf8)
                try check(original.contains("Fichier 1"), "L’ancien script du même nom a été écrasé.")
            }
            previous = saved
        }
    }

    private static func checkCodexCreation(runtime cli: URL, directory: URL) async throws {
        let draft = """
        export const meta = { name: "Avec Codex", description: "Workflow de test" };
        await agent("Premier");
        await agent("Deuxième", { dw: { permissions: { mode: "read-only" } } });
        return await agent("Choix explicite", { dw: { executor: "opencode" } });
        """
        let fixture = """
        const { spawnSync } = require('node:child_process');
        const { readFileSync } = require('node:fs');
        const args = process.argv.slice(2);
        if (args[0] === 'builder') {
          const request = JSON.parse(readFileSync(args[args.indexOf('--request') + 1].slice(1), 'utf8'));
          if (request.messages.length === 1) {
            console.log(JSON.stringify({version: 1, type: 'builder.result', message: 'Deux choix', questions: [
              {prompt: 'Quel périmètre ?', choices: ['Tout le projet', 'Un écran']},
              {prompt: 'Quel livrable ?', choices: ['Une checklist', 'Une synthèse']},
            ]}));
          } else {
            const answer = request.messages.at(-1).content;
            if (!['Tout le projet', 'Une synthèse', 'Avec des exemples.'].every(choice => answer.includes(choice))) {
              throw new Error('Les deux choix et le complément libre doivent arriver ensemble.');
            }
            console.log(JSON.stringify({version: 1, type: 'builder.result', message: 'Proposition', script: \(JSONValue.literal(draft))}));
          }
        } else {
          const result = spawnSync(process.execPath, [\(JSONValue.literal(cli.path)), ...args], {stdio: 'inherit'});
          process.exitCode = result.status ?? 1;
        }
        """
        try await withTemporaryFile("builder-fixture.js", contents: Data(fixture.utf8)) { url in
            let studio = Studio(storage: directory)
            studio.configure(RuntimeSettings(cli: url.path))
            studio.newBuilder()
            studio.builder.chooseModel(BuilderModel(harness: .codex, model: "modele-codex"))
            studio.builder.input = "Crée le workflow."
            studio.sendToBuilder()
            try await wait("clarification du Builder") { !studio.builder.busy }
            try check(studio.builder.questions.count == 2 && !studio.builder.canSend, "La clarification n’attend pas les choix.")
            studio.builder.chooseAnswer("Tout le projet", to: 0)
            try check(!studio.builder.canSend, "Un seul choix déclenche l’envoi avant la deuxième réponse.")
            let pending = studio.builder.selectedID
            studio.newBuilder()
            studio.builder.select(pending, runtime: studio.runtime)
            try check(studio.builder.selectedAnswers[0] == "Tout le projet", "La sélection a été perdue avant l’envoi.")
            studio.builder.chooseAnswer("Une synthèse", to: 1)
            try check(studio.builder.canSend, "Les choix ne peuvent pas être envoyés sans texte.")
            studio.builder.input = "Avec des exemples."
            studio.sendToBuilder()
            try await wait("affectation des agents depuis le Builder") { !studio.builder.busy && !studio.builder.analyzing }
            let answer = studio.builder.conversation.messages[2]
            try check(answer.displayContent == "1. Tout le projet\n2. Une synthèse\n\nAvec des exemples."
                      && answer.requestContent.contains("Quel périmètre ?"),
                      "L’affichage des choix a perdu leur contexte ou leur position.")
            let routes = studio.builder.graph?.flattened.compactMap { $0.agent?.executor }
            try check(routes == ["codex", "codex", "opencode"], studio.builder.error ?? "Codex n’a pas été affecté aux agents.")
            let path = directory.appendingPathComponent("codex-workflow.js")
            try studio.saveBuilderProposal(to: path)
            guard let options = studio.selectedFile?.launch else { throw StudioError("Réglages du lancement absents.") }
            try check(options.harness == .codex && options.rules[.codex]?.effectiveModel == "modele-codex",
                      "Le lancement n’a pas repris le harnais et le modèle du Builder.")
            try await wait("validation du workflow Codex") { !studio.analyzing }
            try studio.launch(options, simulateOnly: true)
            try await wait("simulation du workflow Codex") { !studio.running }
            let simulatedAgents = studio.liveRun?.agents.map(\.call.executor)
            try check(studio.liveRun?.status == "completed" && simulatedAgents == ["fake", "fake", "fake"]
                      && studio.selectedFile?.launch?.harness == .codex,
                      "La simulation a changé le harnais du workflow ou n’a pas abouti.")
        }
    }

    private static func check(_ value: Bool, _ message: String) throws {
        if !value { throw StudioError(message) }
    }

    private static func wait(_ step: String, until condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let end = clock.now.advanced(by: .seconds(6))
        while !condition() && clock.now < end { try await Task.sleep(for: .milliseconds(20)) }
        if !condition() { throw StudioError("Délai dépassé pour \(step).") }
    }
}
