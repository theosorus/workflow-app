import Foundation
import Observation

@MainActor
@Observable
final class HistoryBrowser {
    private(set) var runs: [HistoryRun] = []
    private(set) var selection: HistoryRun?
    private(set) var inspection: RunInspection?
    private(set) var receipt: RunReceipt?
    private(set) var issue: StudioError?
    private(set) var inspectionIssue: StudioError?
    var error: String? { issue?.displayMessage }
    var inspectionError: String? { inspectionIssue?.displayMessage }
    private(set) var receiptError: StudioError?
    private(set) var loading = false
    private(set) var inspecting = false
    private(set) var hasMore = false

    @ObservationIgnored private var historyTask: Task<Void, Never>?
    @ObservationIgnored private var inspectionTask: Task<Void, Never>?
    @ObservationIgnored private var limit = 40

    /// dw returns the most recent prefix. Grow it geometrically for searches so
    /// the same 40 journals are not decoded again for every page.
    func extendSearch(runtime: RuntimeClient, storage: URL, journal: URL) {
        guard hasMore, !loading else { return }
        load(runtime: runtime, storage: storage, journal: journal, focusing: nil, retain: true, more: true, search: true)
    }

    func load(runtime: RuntimeClient, storage: URL, journal: URL, focusing id: String?, retain: Bool,
              more: Bool, search: Bool = false) {
        historyTask?.cancel()
        if !more {
            inspectionTask?.cancel()
            inspecting = false
        }
        loading = true
        issue = nil
        let count = search ? max(160, 2 * limit) : limit + (more ? 40 : 0)
        historyTask = Task {
            defer { if !Task.isCancelled { loading = false } }
            do {
                let result = try await runtime.json(RunHistory.self,
                    ["runs", "--journal-dir", journal.path, "--limit", String(count + 1)])
                try Task.checkCancellation()
                limit = max(40, min(count, result.runs.count))
                hasMore = result.runs.count > count
                runs = Array(result.runs.prefix(count))
                // The user can select another result while the CLI is refreshing.
                let preferred = id ?? (retain ? selection?.id : nil)
                let selected = runs.first { $0.id == preferred } ?? runs.first
                if more, let selected, selected.id == selection?.id, selected.updatedAt == selection?.updatedAt,
                   inspection != nil || inspecting || inspectionError != nil {
                    selection = selected
                } else {
                    inspect(selected, runtime: runtime, storage: storage, journal: journal)
                }
            } catch {
                guard !Task.isCancelled else { return }
                issue = StudioError(cause: error)
                runs = []
                hasMore = false
                inspect(nil, runtime: runtime, storage: storage, journal: journal)
            }
        }
    }

    func inspect(_ run: HistoryRun?, runtime: RuntimeClient, storage: URL, journal: URL) {
        inspectionTask?.cancel()
        selection = run
        inspection = nil
        receipt = nil
        inspectionIssue = run?.error.map { StudioError($0) }
        receiptError = nil
        inspecting = false
        guard let run, run.error == nil else { return }
        inspecting = true
        inspectionTask = Task {
            defer { if !Task.isCancelled { inspecting = false } }
            do {
                let snapshot = try await runtime.inspection(of: run.runId, journal: journal)
                try Task.checkCancellation()
                var saved: RunReceipt?
                do {
                    saved = try await RunReceipt.read(for: snapshot, in: storage)
                } catch {
                    guard !Task.isCancelled else { return }
                    receiptError = StudioError("Le bilan enregistré sur ce Mac est illisible. Les appels du journal restent disponibles.",
                                               key: "history.receiptUnreadable")
                }
                try Task.checkCancellation()
                inspection = snapshot
                receipt = saved
            } catch {
                if !Task.isCancelled { inspectionIssue = StudioError(cause: error) }
            }
        }
    }
}
