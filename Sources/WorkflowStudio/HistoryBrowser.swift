import Foundation
import Observation

@MainActor
@Observable
final class HistoryBrowser {
    private(set) var runs: [HistoryRun] = []
    private(set) var selection: HistoryRun?
    private(set) var inspection: RunInspection?
    private(set) var receipt: RunReceipt?
    private(set) var error: String?
    private(set) var inspectionError: String?
    private(set) var receiptError: String?
    private(set) var loading = false
    private(set) var inspecting = false
    private(set) var hasMore = false

    @ObservationIgnored private var historyTask: Task<Void, Never>?
    @ObservationIgnored private var inspectionTask: Task<Void, Never>?
    @ObservationIgnored private var limit = 40

    func load(runtime: RuntimeClient, storage: URL, journal: URL, focusing id: String?, retain: Bool, more: Bool) {
        historyTask?.cancel()
        inspectionTask?.cancel()
        inspecting = false
        loading = true
        error = nil
        let count = limit + (more ? 40 : 0)
        historyTask = Task {
            defer { if !Task.isCancelled { loading = false } }
            do {
                let result = try await runtime.json(RunHistory.self,
                    ["runs", "--journal-dir", journal.path, "--limit", String(count + 1)])
                try Task.checkCancellation()
                limit = count
                hasMore = result.runs.count > count
                runs = Array(result.runs.prefix(count))
                // The user can select another result while the CLI is refreshing.
                let preferred = id ?? (retain ? selection?.id : nil)
                let selected = runs.first { $0.id == preferred } ?? runs.first
                inspect(selected, runtime: runtime, storage: storage, journal: journal)
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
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
        inspectionError = run?.error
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
                    receiptError = "Le bilan enregistré sur ce Mac est illisible. Les appels du journal restent disponibles."
                }
                try Task.checkCancellation()
                inspection = snapshot
                receipt = saved
            } catch {
                if !Task.isCancelled { inspectionError = error.localizedDescription }
            }
        }
    }
}
