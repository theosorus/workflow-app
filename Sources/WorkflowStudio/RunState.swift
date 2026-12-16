import Foundation

struct LiveAgent: Identifiable {
    let call: AgentCall
    var status = "running"
    var input = 0
    var output = 0
    var activity: [String] = []
    var gaps: [String] = []
    var attempts: Int?
    var actualModel: String?
    var durationMs: Double?
    var cachedFrom: RunEvent.Source?
    var rerun: RunEvent.Rerun?
    var result: String?
    var error: String?
    var id: String { call.callId }

    mutating func consume(_ event: RunEvent) {
        switch event.type {
        case "agent.start": rerun = event.rerun
        case "agent.cached":
            status = "cached"
            cachedFrom = event.source
            for gap in event.originalPermissionGaps ?? [] where !gaps.contains(gap.message) {
                gaps.append(gap.message)
            }
        case "agent.end": status = event.status ?? "ok"
        case "agent.error":
            status = "error"
            error = event.error?.description
        case "agent.activity":
            if let line = event.activity?.summary, !line.isEmpty {
                if activity.count >= 400 { activity.removeFirst() }
                activity.append(String(line.prefix(16_000)))
            }
        case "permission.gap":
            if let message = event.message, !gaps.contains(message) { gaps.append(message) }
        default: break
        }
        if let model = event.harness?.model { actualModel = model }
        if let duration = event.durationMs { durationMs = duration }
        if let count = event.attempts { attempts = count }
        if let usage = event.usage, status != "cached" {
            input = usage.input
            output = usage.output
        }
    }
}

struct LiveRun {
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
    var result: String?
    var error: String?
    var errorLine: Int?
    var diagnostics = ""
    var warnings: [String] = []
    var logs: [String] = []
    private(set) var agents: [LiveAgent] = []
    private var agentIndex: [String: Int] = [:]
    private var finalUsage = false
    var reused: Int { agents.lazy.filter { $0.status == "cached" }.count }

    init(workflow: String, harness: Harness, budget: Int? = nil) {
        self.workflow = workflow
        self.harness = harness
        self.budget = budget
    }

    func agent(_ id: String?) -> LiveAgent? {
        guard let id, let index = agentIndex[id] else { return nil }
        return agents[index]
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
                finalUsage = true
            }
            if let failure = event.error {
                error = failure.description
                errorLine = failure.issues?.compactMap(\.line).first { $0 > 0 }
            }
            if event.type == "run.result" {
                status = event.status ?? "failed"
                result = event.result?.formatted
                warnings = (event.issues ?? []).compactMap { $0.error?.description }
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
        let previousInput = agents[index].input
        let previousOutput = agents[index].output
        agents[index].consume(event)
        if !finalUsage, event.usage != nil {
            input += agents[index].input - previousInput
            output += agents[index].output - previousOutput
        }
    }

    mutating func finish(exitCode: Int32, stopping: Bool) {
        if status == "running" {
            status = stopping ? "aborted" : "failed"
            if !stopping, error == nil {
                error = "Le runtime s’est arrêté avant le résultat final (code \(exitCode))."
            }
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
        }
    }
}

extension RuntimeClient {
    func inspection(of runID: String, journal: URL) async throws -> RunInspection {
        let snapshot = try await json(RunInspection.self, ["inspect", runID, "--journal-dir", journal.path, "--results"])
        guard snapshot.runId == runID else { throw StudioError("Ce journal ne correspond pas à l’exécution sélectionnée.") }
        return snapshot
    }
}
