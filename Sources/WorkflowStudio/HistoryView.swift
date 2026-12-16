import SwiftUI

struct HistoryView: View {
    let studio: Studio

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let error = studio.historyError {
                Text(error).foregroundStyle(Palette.amber).padding(14)
            }
            if studio.loadingHistory {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if studio.history.isEmpty {
                EmptyPanel(icon: "clock", title: "Aucun run enregistré", message: "Les exécutions lancées depuis l’app apparaîtront ici.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(studio.history) { run in
                                Button { studio.inspect(run) } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(run.workflow ?? run.runId).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                        HStack {
                                            StatusMark(status: run.status)
                                            if run.simulated == true {
                                                Text("Simulation").foregroundStyle(Palette.muted)
                                            }
                                            Spacer()
                                            Text(run.date, style: .relative).lineLimit(1)
                                        }
                                        .font(.system(size: 11)).foregroundStyle(Palette.muted)
                                    }
                                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(studio.historySelection?.id == run.id ? Palette.card : Palette.panel,
                                                in: RoundedRectangle(cornerRadius: 7))
                                }
                                .buttonStyle(.plain)
                                .feedbackTarget("history.row.\(run.id)")
                            }
                        }.padding(12)
                    }
                    .frame(width: 258)
                    Divider().overlay(Palette.line)
                    if let inspection = studio.inspection {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(inspection.runId).font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Palette.muted).textSelection(.enabled)
                                if let run = studio.historySelection, studio.canResume(run) {
                                    Button { studio.showResume(run) } label: {
                                        Label("Reprendre le run", systemImage: "arrow.clockwise")
                                    }
                                    .buttonStyle(StudioButton())
                                    .disabled(studio.running)
                                    .feedbackTarget("history.resume")
                                }
                                if inspection.incompleteTail { Text("Les dernières lignes du journal sont incomplètes.").foregroundStyle(Palette.amber) }
                                if inspection.replayEntries.isEmpty { Text("Aucun appel agent dans ce journal.").foregroundStyle(Palette.muted) }
                                ForEach(inspection.replayEntries) { entry in
                                    DisclosureGroup {
                                        if let value = entry.value?.formatted { MonospaceBlock(text: value) }
                                        if let error = entry.error { Text(error.description).foregroundStyle(Palette.rose) }
                                        if let usage = entry.usage {
                                            Text("\(usage.input) jetons d’entrée · \(usage.output) jetons de sortie")
                                                .font(.system(size: 11)).foregroundStyle(Palette.muted)
                                        }
                                        Text("\(entry.slot) · \(entry.executor) · Génération \(entry.generation)")
                                            .font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.muted)
                                            .padding(.top, 8)
                                    } label: {
                                        HStack {
                                            Text(entry.label).lineLimit(1)
                                            Spacer()
                                            StatusMark(status: entry.status)
                                        }
                                    }
                                    .padding(12).background(Palette.panel, in: RoundedRectangle(cornerRadius: 8))
                                }
                            }
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        EmptyPanel(icon: "list.bullet.rectangle", title: "Détails du run", message: "Sélectionne une exécution dans la liste.")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
