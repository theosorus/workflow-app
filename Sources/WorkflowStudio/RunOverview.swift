import SwiftUI

/// Where a run stands at a glance: agents, time, tokens, cost and budget.
struct RunOverview: View {
    let run: LiveRun
    /// Graph steps that have not started yet. A parallel step can still launch several agents.
    let upcoming: Int

    private var running: Int { run.agents.lazy.filter { $0.status == "running" }.count }
    private var failed: Int { run.agents.lazy.filter { ["error", "unfinished", "aborted"].contains($0.status) }.count }
    private var finished: Int { run.agents.count - running }

    var body: some View {
        HStack(spacing: 1) {
            cell(AppLocalization.text("Agents"), target: "agents", help: agentDetail) {
                Text("\(finished) / \(run.agents.count + upcoming)").monospacedDigit()
            } detail: {
                Text(agentDetail)
            }
            cell(AppLocalization.text("Durée"), target: "duration") {
                if let duration = run.durationMs { Text(runDuration(duration)) }
                else { ElapsedTime(since: run.startedAt) }
            } detail: {
                Text(run.status == "running" ? (run.phase ?? AppLocalization.text("Démarrage…")) : finalStatus)
            }
            cell(AppLocalization.text("Jetons"), target: "tokens", help: tokenDetail) {
                Text(compact(run.input + run.output + run.cacheRead + run.cacheWrite))
            } detail: {
                Text(tokenDetail)
            }
            cell(AppLocalization.text("Coût"), target: "cost", help: costDetail) {
                Text(costValue)
            } detail: {
                Text(costDetail)
            }
            cell(AppLocalization.text("Budget"), target: "budget") {
                if let cap = run.budget, cap > 0 {
                    HStack(spacing: 8) {
                        Text(AppLocalization.text("graph.zoomValue", params: ["count": "\(Int((Double(run.output) / Double(cap) * 100).rounded()))"])).monospacedDigit()
                        ProgressView(value: min(1, Double(run.output) / Double(cap)))
                            .tint(run.output >= cap ? Palette.amber : Palette.mint)
                            .frame(maxWidth: 64)
                            .accessibilityHidden(true)
                    }
                } else {
                    Text(AppLocalization.text("Aucun"))
                }
            } detail: {
                if let cap = run.budget, cap > 0 {
                    Text(AppLocalization.text("{used} / {cap} en sortie", params: ["used": compact(run.output), "cap": compact(cap)]))
                } else {
                    Text(AppLocalization.text("Pas de plafond de jetons"))
                }
            }
        }
        .background(Palette.line)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line) }
    }

    private var agentDetail: String {
        let parts = [
            running > 0 ? AppLocalization.text("{count} en cours", params: ["count": "\(running)"]) : nil,
            failed > 0 ? AppLocalization.text("{count} en échec", params: ["count": "\(failed)"]) : nil,
            upcoming > 0 ? AppLocalization.text("{count} à venir", params: ["count": "\(upcoming)"]) : nil,
            run.reused > 0 ? AppLocalization.plural("run.reusedAgents", count: run.reused) : nil,
        ].compactMap { $0 }
        return parts.isEmpty ? AppLocalization.text("terminés") : parts.joined(separator: " · ")
    }

    private var tokenDetail: String {
        var parts = [AppLocalization.text("entrée {count}", params: ["count": compact(run.input)]),
                     AppLocalization.text("sortie {count}", params: ["count": compact(run.output)])]
        if run.cacheRead + run.cacheWrite > 0 {
            parts.append(AppLocalization.text("cache {count}", params: ["count": compact(run.cacheRead + run.cacheWrite)]))
        }
        return parts.joined(separator: " · ")
    }

    private var finalStatus: String {
        switch run.status {
        case "completed": AppLocalization.text("Terminé")
        case "partial": AppLocalization.text("Terminé avec des erreurs")
        case "aborted": AppLocalization.text("Arrêté")
        default: AppLocalization.text("Échec")
        }
    }

    private var costValue: String {
        guard let cost = run.costUsd else { return run.harness == .fake ? AppLocalization.text("0 $") : "—" }
        let amount = cost.formatted(.currency(code: "USD").precision(.fractionLength(cost < 1 ? 3 : 2)).locale(AppLocalization.locale))
        return run.costMissing > 0 ? "≥ \(amount)" : amount
    }

    private var costDetail: String {
        if run.harness == .fake { return AppLocalization.text("Simulation") }
        if run.costUsd == nil { return AppLocalization.text("Non communiqué par le harnais") }
        if run.costMissing > 0 { return AppLocalization.plural("run.costMissing", count: run.costMissing) }
        return AppLocalization.text("Annoncé par les harnais")
    }

    private func compact(_ value: Int) -> String {
        value.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)).locale(AppLocalization.locale))
    }

    private func cell<Value: View, Detail: View>(_ title: String, target: String, help: String = "", @ViewBuilder value: () -> Value,
                                                 @ViewBuilder detail: () -> Detail) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Palette.muted)
            value().font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink).lineLimit(1)
            detail().font(.system(size: 11.5)).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.tail)
                .help(help)
        }
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
        .padding(.horizontal, 13).padding(.vertical, 8)
        .background(Palette.panel)
        .accessibilityElement(children: .combine)
        .feedbackTarget("run.overview.\(target)")
    }
}
