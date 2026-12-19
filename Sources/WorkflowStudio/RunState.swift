import Foundation

struct LiveAgent: Identifiable {
    let call: AgentCall
    var status = "running"
    var input = 0
    var output = 0
    var cacheRead = 0
    var cacheWrite = 0
    var costUsd: Double?
    var activity: [String] = []
    private(set) var steps: [AgentStep] = []
    private(set) var startedAt: Date?
    /// The isolated copy that still holds the changes of this agent.
    private(set) var worktree: String?
    private(set) var isolated = false
    private(set) var editedFiles: [String] = []
    /// A refused or failed edit changed nothing: wait for the outcome of each call.
    private(set) var pendingEdits: [String: [String]] = [:]
    var gaps: [String] = []
    private(set) var gapDescriptors: [RuntimeError] = []
    var attempts: Int?
    var actualModel: String?
    private mutating func recordEdits(_ activity: RunEvent.Activity) {
        guard let id = activity.id else { return }
        if activity.kind == "tool-call" {
            let paths = AgentStep.editedFiles(activity)
            if !paths.isEmpty { pendingEdits[id] = paths }
        } else if activity.kind == "tool-result", let paths = pendingEdits.removeValue(forKey: id), activity.ok == true {
            for path in paths where !editedFiles.contains(path) { editedFiles.append(path) }
        }
    }

    /// A card has room for the model, not for its provider: the report keeps the full identifier.
    var shortModel: String? {
        guard let model = actualModel ?? call.model, let name = model.split(separator: "/").last.map(String.init) else { return nil }
        if call.harness == .claude && name.hasPrefix("claude-") { return String(name.dropFirst(7)) }
        // In OpenCode the provider is the account: the same model can work through one and be refused by another.
        if call.harness == .opencode, let provider = model.split(separator: "/").first, model.contains("/") { return "\(provider) · \(name)" }
        return name
    }
    var durationMs: Double?
    var cachedFrom: RunEvent.Source?
    var rerun: RunEvent.Rerun?
    var result: String?
    var structuredResult = false
    var error: String?
    private(set) var failure: RuntimeError?
    private(set) var errorDetail: String?
    private(set) var connectionProblem = false
    private(set) var errorCode: String?
    var displayError: String? {
        failure?.explained(by: call.harness) ?? error.map { AppLocalization.appMessage($0) }
    }
    var displayErrorDetail: String? {
        errorDetail.map(AppLocalization.original)
    }
    var displayGaps: [String] {
        guard gapDescriptors.count == gaps.count else { return gaps.map { AppLocalization.appMessage($0) } }
        return gapDescriptors.map(\.localizedDescription)
    }
    var id: String { call.callId }

    mutating func consume(_ event: RunEvent) {
        switch event.type {
        case "agent.start":
            rerun = event.rerun
            startedAt = event.ts.map { Date(timeIntervalSince1970: $0 / 1_000) } ?? Date()
        case "agent.cached":
            status = "cached"
            cachedFrom = event.source
            for gap in event.originalPermissionGaps ?? [] where !gaps.contains(gap.message) {
                gaps.append(gap.message)
                gapDescriptors.append(RuntimeError(code: gap.code ?? "PERMISSION_GAP", message: gap.message,
                                                   localizedMessage: gap.localizedMessage, messageKey: gap.messageKey,
                                                   params: gap.params, origin: gap.origin, locale: gap.locale))
            }
        case "agent.end":
            if let outcome = event.status, outcome == "ok" || outcome == "skipped" {
                status = outcome
            } else {
                status = "unfinished"
            }
        case "agent.error":
            status = "error"
            failure = event.error
            error = event.error?.description ?? AppLocalization.text("Le moteur n’a pas précisé la cause de l’échec.")
            errorDetail = event.error.flatMap { $0.advice(for: call.harness) == nil ? nil : $0.description }
            connectionProblem = event.error?.code == "AUTH"
            errorCode = event.error?.code
        case "agent.activity":
            if let line = event.activity?.summary, !line.isEmpty {
                if activity.count >= 400 { activity.removeFirst() }
                activity.append(String(line.prefix(16_000)))
            }
            if let reported = event.activity {
                AgentStep.append(reported, to: &steps)
                recordEdits(reported)
            }
        case "permission.gap":
            let message = event.message?.trimmed ?? ""
            let detail = message.isEmpty ? AppLocalization.text("Le moteur a signalé une limite de permissions sans la décrire.") : message
            if !gaps.contains(detail) {
                gaps.append(detail)
                gapDescriptors.append(RuntimeError(code: event.code ?? "PERMISSION_GAP", message: detail,
                                                   localizedMessage: event.localizedMessage,
                                                   messageKey: event.messageKey ?? (AppLocalization.has(detail, language: .fr) ? detail : nil),
                                                   params: event.params, origin: event.origin, locale: event.locale))
            }
        default: break
        }
        if let model = event.harness?.model { actualModel = model }
        if event.isolation == "worktree" { isolated = true }
        if let copy = event.worktree {
            isolated = true
            if copy.kept { worktree = copy.path }
        }
        if let duration = event.durationMs { durationMs = duration }
        if let count = event.attempts { attempts = count }
        if let usage = event.usage, status != "cached" {
            input = usage.input
            output = usage.output
            cacheRead = usage.cacheRead ?? 0
            cacheWrite = usage.cacheWrite ?? 0
            costUsd = usage.costUsd
        }
    }
}

struct LiveRun {
    enum Recovery { case runtime, settings, history }

    let workflow: String
    let harness: Harness
    var budget: Int?
    var id: String?
    var executionID: String?
    var generation: Int?
    var startedAt = Date()
    var durationMs: Double?
    var phase: String?
    var status = "running"
    var input = 0
    var output = 0
    var cacheRead = 0
    var cacheWrite = 0
    var costUsd: Double?
    var result: String?
    private(set) var structuredResult = false
    var error: String?
    private(set) var failure: RuntimeError?
    private(set) var errorSuffixKey: String?
    var errorLine: Int?
    var diagnostics = ""
    var warnings: [String] = []
    private(set) var warningDescriptors: [RuntimeError] = []
    private(set) var warningSuffixKeys: [String?] = []
    var displayError: String? {
        let message = failure?.explained(by: harness.isReal ? harness : nil) ?? error.map { AppLocalization.appMessage($0) }
        return message.map { $0 + (errorSuffixKey.map { AppLocalization.text($0) } ?? "") }
    }
    var displayWarnings: [String] {
        guard warningDescriptors.count == warnings.count, warningSuffixKeys.count == warnings.count else {
            return warnings.map { AppLocalization.appMessage($0) }
        }
        return warnings.indices.map { index in
            let suffix = warningSuffixKeys[index].map { AppLocalization.text($0) } ?? ""
            return warningDescriptors[index].localizedDescription + suffix
        }
    }
    var logs: [String] = []
    private(set) var agents: [LiveAgent] = []
    private var agentIndex: [String: Int] = [:]
    private var finalUsage = false
    private let resuming: String?
    private var lastSequence = -1
    private var endStatus: String?
    private var terminal: RunEvent?
    private var orderedResult: String?
    private var streamIssue: String?
    private var streamIssueDescriptor: RuntimeError?
    private(set) var recovery: Recovery?
    var journalID: String? { id ?? resuming }
    var reused: Int { agents.lazy.filter { $0.status == "cached" }.count }
    /// Finished agents that used tokens without saying what they cost (Codex, for one).
    var costMissing: Int {
        agents.lazy.filter { !["running", "cached"].contains($0.status) && $0.costUsd == nil && $0.input + $0.output > 0 }.count
    }

    init(workflow: String, harness: Harness, budget: Int? = nil, resuming: String? = nil) {
        self.workflow = workflow
        self.harness = harness
        self.budget = budget
        self.resuming = resuming
    }

    func agent(_ id: String?) -> LiveAgent? {
        guard let id, let index = agentIndex[id] else { return nil }
        return agents[index]
    }

    /// The CLI sends numbered events followed by one unnumbered run.result.
    /// A resumed journal has the same run ID but a fresh execution ID and sequence.
    mutating func receive(_ line: Data) -> RunEvent? {
        guard line.contains(where: { $0 > 32 }) else { return nil }
        do {
            let packet = try JSONDecoder().decode(RuntimePayload<RunEvent>.self, from: line)
            let event = packet.value
            let final = event.type == "run.result"
            // Invalid options or an unreadable script can fail before run.start.
            let earlyFailure = final && id == nil && event.runId == nil && event.executionId == nil
                && event.status == "failed" && event.error != nil
            if !earlyFailure {
                let expected = id ?? resuming
                guard let run = event.runId, !run.isEmpty, let execution = event.executionId, !execution.isEmpty,
                      expected == nil || expected == run, executionID == nil || executionID == execution,
                      id != nil || event.type == "run.start" else {
                    throw StudioError("Un événement ne correspond pas à cette exécution.", key: "runtime.eventRunMismatch")
                }
            }
            if final {
                // Keep the order of the fields, which the decoded event has lost.
                if event.result?.isContainer == true { orderedResult = OrderedJSON(line)?["result"]?.formatted }
                if let terminal {
                    if terminal.status != event.status || terminal.exitCode != event.exitCode || terminal.result != event.result {
                        noteIssue("dw a transmis des bilans contradictoires.", key: "runtime.contradictoryResults")
                    }
                    return nil
                }
                guard let code = event.exitCode, (0...255).contains(code),
                      let verdict = event.status, ["completed", "failed", "aborted"].contains(verdict) else {
                    throw StudioError("Le bilan de dw est incomplet.", key: "runtime.incompleteResult")
                }
                if !earlyFailure, endStatus != verdict {
                    noteIssue("La fin de l’exécution et le bilan de dw ne concordent pas.", key: "runtime.endResultMismatch")
                }
                terminal = event
                return event
            }
            guard let sequence = packet.sequence, sequence >= 0 else {
                throw StudioError("Un événement de dw n’est pas numéroté.", key: "runtime.unnumberedEvent")
            }
            // Repeated packets must not double usage, logs, or journal writes.
            guard sequence > lastSequence else { return nil }
            guard terminal == nil, endStatus == nil, event.type != "run.start" || id == nil else {
                throw StudioError("Les étapes de dw sont arrivées dans le désordre.", key: "runtime.eventsOutOfOrder")
            }
            if sequence != lastSequence + 1 { noteIssue("Des événements manquent dans le suivi.", key: "runtime.missingEvents") }
            lastSequence = sequence
            if event.type == "run.end" { endStatus = event.status }
            if (event.type.hasPrefix("agent.") || event.type == "permission.gap"), event.call == nil {
                throw StudioError("Un appel de dw ne précise pas l’agent concerné.", key: "runtime.eventAgentMissing")
            }
            if event.type == "permission.gap", event.message?.trimmed.isEmpty != false {
                noteIssue("Une limite de permissions n’est pas documentée par le moteur.", key: "runtime.undocumentedPermission")
            }
            consume(event)
            return event
        } catch {
            let issue = error as? StudioError
            if issue?.needsRuntimeSetup == true { recovery = .runtime }
            noteIssue(issue?.message ?? "Une partie du suivi de dw est illisible.",
                      key: issue?.messageKey ?? (issue == nil ? "runtime.unreadableStream" : nil),
                      params: issue?.params.mapValues(JSONValue.text) ?? [:], descriptor: issue?.diagnostic)
            return nil
        }
    }

    private mutating func noteIssue(_ message: String, key: String? = nil, params: [String: JSONValue] = [:],
                                    descriptor: RuntimeError? = nil) {
        if streamIssue == nil {
            streamIssue = message
            streamIssueDescriptor = descriptor ?? RuntimeError(message: message,
                messageKey: key ?? (AppLocalization.has(message, language: .fr) ? message : nil), params: params)
        }
    }

    mutating func appendWarning(_ message: String, descriptor: RuntimeError? = nil, suffixKey: String? = nil) {
        warnings.append(message)
        let key = AppLocalization.has(message, language: .fr) ? message : nil
        warningDescriptors.append(descriptor ?? RuntimeError(message: message, messageKey: key))
        warningSuffixKeys.append(suffixKey)
    }

    mutating func consume(_ event: RunEvent) {
        if let runId = event.runId { id = runId }
        if let executionId = event.executionId { executionID = executionId }
        if let journal = event.journal { generation = journal.generation }
        switch event.type {
        case "run.start":
            budget = event.budget
            if let time = event.ts { startedAt = Date(timeIntervalSince1970: time / 1_000) }
        case "phase": phase = event.title
        case "log":
            if let message = event.message {
                if logs.count >= 400 { logs.removeFirst() }
                logs.append(message)
            }
        case "run.end", "run.result":
            if let duration = event.durationMs { durationMs = duration }
            if let usage = event.usage {
                input = usage.input
                output = usage.output
                cacheRead = usage.cacheRead ?? 0
                cacheWrite = usage.cacheWrite ?? 0
                if let cost = usage.costUsd { costUsd = cost }
                finalUsage = true
            }
            if let failure = event.error {
                self.failure = failure
                error = failure.description
                if failure.explained(by: harness.isReal ? harness : nil) != failure.description, failure.code != "PARTIAL_FAILURE" { diagnostics = [diagnostics, failure.description].filter { !$0.isEmpty }.joined(separator: "\n") }
                errorLine = failure.issues?.compactMap(\.line).first { $0 > 0 }
            }
            if event.type == "run.result" {
                status = event.status ?? "failed"
                result = orderedResult ?? event.result?.formatted
                structuredResult = event.result?.isContainer == true
                let issues = (event.issues ?? []).compactMap(\.error)
                warnings = issues.map(\.description)
                warningDescriptors = issues
                warningSuffixKeys = Array(repeating: nil, count: issues.count)
                if (event.exitCode ?? 0) != 0 && status == "completed" { status = "partial" }
            }
        default: break
        }

        guard let call = event.call else { return }
        let index: Int
        if let existing = agentIndex[call.callId] {
            index = existing
        } else {
            index = agents.endIndex
            agentIndex[call.callId] = index
            agents.append(LiveAgent(call: call))
        }
        // Usage events are cumulative per call. Cached calls only describe prior costs.
        let previous = agents[index]
        agents[index].consume(event)
        if agents[index].status == "unfinished" {
            noteIssue("Le moteur n’a pas précisé l’état final d’un agent.", key: "runtime.agentFinalStateMissing")
        }
        if !finalUsage, event.usage != nil {
            let agent = agents[index]
            input += agent.input - previous.input
            output += agent.output - previous.output
            cacheRead += agent.cacheRead - previous.cacheRead
            cacheWrite += agent.cacheWrite - previous.cacheWrite
            if agent.costUsd != nil || previous.costUsd != nil {
                costUsd = (costUsd ?? 0) + (agent.costUsd ?? 0) - (previous.costUsd ?? 0)
            }
        }
    }

    mutating func finish(exitCode: Int32, stopping: Bool) {
        // The CLI can report success before the process exits with a different code.
        if let terminal {
            consume(terminal)
            if terminal.exitCode != Int(exitCode) {
                noteIssue("dw a quitté avec le code \(exitCode), différent du code indiqué dans le bilan.",
                          key: "runtime.exitStatusMismatch", params: ["exitCode": .number(Double(exitCode)),
                                                                       "reported": .number(Double(terminal.exitCode ?? -1))])
            }
            if status == "completed", agents.contains(where: { $0.status == "running" }) {
                noteIssue("Des agents n’ont pas transmis leur état final.", key: "runtime.agentsFinalStateMissing")
            }
            if status == "failed", error == nil {
                error = "Le moteur a signalé un échec sans en préciser la cause."
                failure = RuntimeError(message: error ?? "", messageKey: "runtime.failureCauseMissing")
            }
            if terminal.error?.code == "INVALID_ARGS", errorLine == nil { recovery = resuming == nil ? .settings : .history }
            if terminal.error?.code == "STOP_UNCONFIRMED" {
                if journalID != nil { recovery = .history }
                status = "unconfirmed"
                appendWarning("Vérifie les modifications du projet et l’historique avant toute reprise.")
            }
            self.terminal = nil
        } else if status == "running" {
            // The journal may already record all calls as completed even when
            // the final return value was lost on the way back to the app.
            status = stopping ? "unconfirmed" : endStatus == "completed" ? "partial" : "failed"
            if journalID != nil, recovery == nil, errorLine == nil { recovery = .history }
            if stopping {
                if let error { appendWarning(error, descriptor: failure) }
                error = harness == .fake
                    ? "Le moteur n’a pas confirmé l’arrêt de la simulation. Consulte l’historique avant de relancer."
                    : "Le moteur n’a pas confirmé l’arrêt des agents. Vérifie les modifications du projet avant de reprendre."
            } else if error == nil {
                if journalID == nil { recovery = .runtime }
                let base = streamIssue ?? (exitCode == 0 ? "dw a quitté sans résultat final." : "dw a quitté sans résultat final (code \(exitCode)).")
                error = base
                failure = streamIssueDescriptor ?? RuntimeError(message: base,
                    messageKey: exitCode == 0 ? "runtime.noFinalResult" : "runtime.noFinalResultWithCode",
                    params: exitCode == 0 ? [:] : ["exitCode": .number(Double(exitCode))])
                errorSuffixKey = journalID != nil ? "runtime.checkRecordedCallsBeforeResume"
                    : diagnostics.isEmpty ? nil : "runtime.openDiagnostics"
                streamIssue = nil
                streamIssueDescriptor = nil
            }
        }
        if let streamIssue {
            if status == "completed" { status = "partial" }
            if journalID != nil, recovery == nil, errorLine == nil { recovery = .history }
            appendWarning(streamIssue + (journalID == nil ? "" : " Vérifie les appels enregistrés."), descriptor: streamIssueDescriptor,
                          suffixKey: journalID == nil ? nil : "runtime.checkRecordedCalls")
        }
        if durationMs == nil { durationMs = max(0, Date().timeIntervalSince(startedAt) * 1_000) }
        for index in agents.indices where agents[index].status == "running" {
            agents[index].status = status == "aborted" ? "aborted" : "unfinished"
        }
    }

    /// The journal identifies each saved call by its own generation and call ID.
    /// A resumed execution can reuse results from several earlier generations.
    mutating func attachResults(_ snapshot: RunInspection) {
        guard id == snapshot.runId, let executionID,
              let latest = snapshot.generations.last, latest.executionId == executionID else { return }
        var values: [String: JSONValue] = [:]
        for entry in snapshot.replayEntries where entry.status == "ok" { values[entry.id] = entry.value }
        for index in agents.indices where agents[index].result == nil {
            let agent = agents[index]
            let key: String
            if let source = agent.cachedFrom {
                key = "\(source.generation)/\(source.callId)"
            } else if agent.status == "ok" {
                key = "\(latest.generation)/\(agent.id)"
            } else { continue }
            agents[index].result = values[key]?.formatted
            agents[index].structuredResult = values[key]?.isContainer == true
        }
    }
}

extension RuntimeClient {
    func inspection(of runID: String, journal: URL) async throws -> RunInspection {
        let snapshot = try await json(RunInspection.self, ["inspect", runID, "--journal-dir", journal.path, "--results"])
        guard snapshot.runId == runID else { throw StudioError("Ce journal ne correspond pas à l’exécution sélectionnée.", key: "runtime.journalRunMismatch") }
        return snapshot
    }
}
