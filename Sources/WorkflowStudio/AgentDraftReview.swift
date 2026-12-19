import Foundation
import Observation

/// Raw options and schemas are JavaScript expressions. Only dw can validate the
/// candidate script. The editor and the file keep their last state until then.
@MainActor @Observable
final class AgentDraftReview {
    private enum State {
        case idle
        case checking
        case accepted(WorkflowGraph)
        case rejected(StudioError, agentID: String?)
    }

    private var state = State.idle
    @ObservationIgnored private var task: Task<Void, Never>?

    var checking: Bool {
        if case .checking = state { return true }
        return false
    }

    var graph: WorkflowGraph? {
        if case let .accepted(graph) = state { return graph }
        return nil
    }

    var error: String? {
        issue?.displayMessage
    }

    var issue: StudioError? {
        if case let .rejected(issue, _) = state { return issue }
        return nil
    }

    var errorID: String? {
        if case let .rejected(_, id) = state { return id }
        return nil
    }

    func reset() {
        task?.cancel()
        task = nil
        state = .idle
    }

    func schedule(_ drafts: [String: AgentDraft], graph: WorkflowGraph, runtime: RuntimeClient, filename: String) {
        reset()
        let editable = drafts.filter { $0.value.containsJavaScript }
        guard !editable.isEmpty, let source = graph.source else { return }
        state = .checking
        task = Task { [weak self] in
            var preview: AgentDraft.Preview?
            do {
                try await Task.sleep(for: .milliseconds(220))
                let candidate = try AgentDraft.preview(drafts, in: source, graph: graph)
                preview = candidate
                let fresh = try await runtime.graph(of: candidate.source, filename: filename)
                try Task.checkCancellation()
                self?.state = .accepted(fresh)
            } catch {
                guard !Task.isCancelled else { return }
                let issue = StudioError(cause: error)
                let agent = preview?.agentID(at: issue.line)
                    ?? (editable.count == 1 ? editable.keys.first : nil)
                self?.state = .rejected(issue, agentID: agent)
            }
        }
    }
}
