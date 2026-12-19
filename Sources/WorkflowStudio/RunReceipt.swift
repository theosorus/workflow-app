import Foundation

/// What the studio displayed at the end of the most recent execution.
/// dw inspect supplies the per-agent results. The workflow's return value
/// and elapsed time only arrive on the live stream. Keep the warnings for
/// compatibility with journals predating per-call permission gaps.
struct RunReceipt: Codable {
    struct Permission: Codable {
        let agent: String
        let reused: Bool
        let gap: RuntimeError
    }

    let runID: String
    let executionID: String
    let status: String
    let result: String?
    let structuredResult: Bool?
    let error: String?
    let warnings: [String]
    let permissions: [String]
    let durationMs: Double?
    let input: Int
    let output: Int
    let errorDescriptor: RuntimeError?
    let errorSuffixKey: String?
    let warningDescriptors: [RuntimeError]?
    let warningSuffixKeys: [String?]?
    let permissionDescriptors: [Permission]?

    var displayError: String? {
        let message = errorDescriptor?.explained(by: nil) ?? error.map { AppLocalization.original($0) }
        return message.map { $0 + (errorSuffixKey.map { AppLocalization.text($0) } ?? "") }
    }

    var displayWarnings: [String] {
        guard let warningDescriptors, warningDescriptors.count == warnings.count else {
            return warnings.map(AppLocalization.original)
        }
        let suffixes = warningSuffixKeys ?? Array(repeating: nil, count: warnings.count)
        guard suffixes.count == warnings.count else { return warningDescriptors.map(\.localizedDescription) }
        return warnings.indices.map { index in
            let suffix = suffixes[index].map { AppLocalization.text($0) } ?? ""
            return warningDescriptors[index].localizedDescription + suffix
        }
    }

    var displayPermissions: [String] {
        guard let permissionDescriptors, permissionDescriptors.count == permissions.count else {
            return permissions.map(AppLocalization.original)
        }
        return permissionDescriptors.map { permission in
            AppLocalization.text("receipt.permission", params: [
                "agent": permission.agent,
                "context": permission.reused ? AppLocalization.text("receipt.reusedContext") : "",
                "message": permission.gap.localizedDescription,
            ])
        }
    }

    init?(_ run: LiveRun) {
        guard let id = run.id, let execution = run.executionID else { return nil }
        runID = id
        executionID = execution
        status = run.status
        result = run.result
        structuredResult = run.structuredResult
        error = run.error
        warnings = run.warnings
        permissions = run.agents.flatMap { agent in
            let context = agent.status == "cached" ? " · appel réutilisé" : ""
            return agent.gaps.map { message in "« \(agent.call.label) »\(context) · \(message)" }
        }
        durationMs = run.durationMs
        input = run.input
        output = run.output
        if let failure = run.failure {
            var params = failure.params ?? [:]
            if params["harness"] == nil, run.harness.isReal { params["harness"] = .text(run.harness.title) }
            errorDescriptor = RuntimeError(code: failure.code, message: failure.message, issues: failure.issues,
                                           localizedMessage: failure.localizedMessage, messageKey: failure.messageKey,
                                           params: params, origin: failure.origin, locale: failure.locale,
                                           name: failure.name, kind: failure.kind,
                                           retryable: failure.retryable, resetsAt: failure.resetsAt)
        } else {
            errorDescriptor = nil
        }
        warningDescriptors = run.warningDescriptors
        errorSuffixKey = run.errorSuffixKey
        warningSuffixKeys = run.warningSuffixKeys
        permissionDescriptors = run.agents.flatMap { agent in
            agent.gaps.indices.compactMap { index in
                guard agent.gapDescriptors.indices.contains(index) else { return nil }
                return Permission(agent: agent.call.label, reused: agent.status == "cached", gap: agent.gapDescriptors[index])
            }
        }
    }

    private static func url(in storage: URL, runID: String) -> URL {
        storage.appendingPathComponent("Results", isDirectory: true)
            .appendingPathComponent(LocalStorage.digest(runID) + ".json")
    }

    func save(in storage: URL) async throws {
        try LocalStorage.write(self, to: Self.url(in: storage, runID: runID))
    }

    static func read(for snapshot: RunInspection, in storage: URL) async throws -> Self? {
        guard let latest = snapshot.generations.last?.executionId else { return nil }
        let file = url(in: storage, runID: snapshot.runId)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let receipt = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
        guard receipt.runID == snapshot.runId, receipt.executionID == latest else { return nil }
        return receipt
    }
}
