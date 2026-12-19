import AppKit
import SwiftUI

struct StatusMark: View {
    let status: String

    private var style: (text: String, icon: String, color: Color) {
        switch status {
        case "running": ("En cours", "circle.dotted", Palette.sky)
        case "completed", "ok": ("Terminé", "checkmark.circle", Palette.mint)
        case "cached": ("Réutilisé", "arrow.counterclockwise.circle", Palette.mint)
        case "aborted": ("Arrêté", "stop.circle", Palette.amber)
        case "skipped": ("Ignoré", "forward.end.circle", Palette.muted)
        case "partial": ("Résultat partiel", "exclamationmark.circle", Palette.amber)
        case "incomplete", "unfinished": ("Incomplet", "exclamationmark.circle", Palette.amber)
        case "unconfirmed": ("Arrêt non confirmé", "exclamationmark.circle", Palette.amber)
        case "corrupt": ("Journal endommagé", "exclamationmark.circle", Palette.rose)
        case "unreadable": ("Illisible", "exclamationmark.circle", Palette.rose)
        default: ("Échec", "exclamationmark.circle", Palette.rose)
        }
    }

    var text: String { AppLocalization.text(style.text) }
    var icon: String { style.icon }
    var color: Color { style.color }

    var body: some View {
        HStack(spacing: 6) {
            if status == "running" { WorkSpinner() } else { Image(systemName: icon) }
            Text(text)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(color)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

struct RunNotice: View {
    let message: String
    var icon = "exclamationmark.triangle"
    var tint = Palette.amber

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon)
            Text(AppLocalization.viewText(message)).lineSpacing(2).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12).background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
    }
}

struct RunMetric: View {
    let name: String
    let value: String
    var icon: String? = nil
    var tint = Palette.muted

    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).foregroundStyle(tint).accessibilityHidden(true) }
            Text(AppLocalization.viewText(name)).foregroundStyle(Palette.muted)
            Text(value).monospacedDigit().fontWeight(.semibold).foregroundStyle(Palette.ink)
        }
        .font(.system(size: 12))
        .accessibilityElement(children: .combine)
        .fixedSize()
    }
}

struct ElapsedTime: View {
    let since: Date

    var body: some View {
        // Every clock ticks on the same whole second: one update for all of them.
        TimelineView(.periodic(from: .wholeSeconds, by: 1)) { time in
            let seconds = Int(max(0, time.date.timeIntervalSince(since)))
            let clock = String(format: "%d:%02d", seconds / 60 % 60, seconds % 60)
            Text(seconds < 3_600 ? clock : String(format: "%d:%02d:%02d", seconds / 3_600, seconds / 60 % 60, seconds % 60))
                .monospacedDigit().fixedSize()
        }
    }
}

func runDuration(_ milliseconds: Double) -> String {
    guard milliseconds.isFinite, milliseconds / 1_000 < Double(Int.max) else { return AppLocalization.text("duration.unknown") }
    let ms = max(0, milliseconds)
    if ms < 1_000 { return "\(AppLocalization.number(Int(ms))) ms" }
    if ms < 60_000 { return AppLocalization.number(ms / 1_000, fractionDigits: ms < 10_000 ? 1 : 0) + " s" }
    let seconds = Int(ms / 1_000)
    if seconds < 3_600 {
        return AppLocalization.text("duration.minutes", params: [
            "count": AppLocalization.number(seconds / 60),
            "seconds": AppLocalization.number(seconds % 60),
        ])
    }
    return AppLocalization.text("duration.hours", params: [
        "count": AppLocalization.number(seconds / 3_600),
        "minutes": AppLocalization.number((seconds % 3_600) / 60),
    ])
}

private struct ResultPasteboardKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    // A dedicated pasteboard lets the interaction tests exercise Copy without touching the user's clipboard.
    var resultPasteboard: String? {
        get { self[ResultPasteboardKey.self] }
        set { self[ResultPasteboardKey.self] = newValue }
    }
}

/// Only offer a formatted view when the complete result fits on screen in a
/// reasonable number of rows. Copy and export always use the original string.
enum ResultPreview {
    static let byteLimit = 60_000
    static let rowLimit = 400
    /// Unformatted text starts with an excerpt. The full text stays one click away.
    static let excerpt = 12_000

    case fields(ResultOutline)
    case report(AgentReport)

    init?(_ value: String, structured: Bool) {
        if structured {
            guard let outline = ResultOutline(value: value, structured: true) else { return nil }
            self = .fields(outline)
        } else {
            guard let report = AgentReport(value) else { return nil }
            self = .report(report)
        }
    }
}

struct ResultCard: View {
    enum Kind { case workflow, agent }
    let kind: Kind
    let subject: String
    let value: String
    let target: String
    let structured: Bool
    private var title: String { AppLocalization.viewText(kind == .workflow ? "Résultat du workflow" : "Réponse de l’agent") }
    @Environment(\.resultPasteboard) private var pasteboard
    @State private var expanded = false
    @State private var copied: Bool?
    @State private var showSource = false
    @State private var formatted: ResultPreview?

    var body: some View {
        let raw = formatted == nil || showSource
        let shortened = raw && !expanded && value.utf8.count > ResultPreview.excerpt
        let preview = shortened ? String(value.prefix(ResultPreview.excerpt)) : value
        let canExpand = raw && (expanded || preview.utf8.count < value.utf8.count)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "text.alignleft").foregroundStyle(kind == .workflow ? Palette.mint : Palette.sky)
                    .accessibilityHidden(true)
                ViewThatFits(in: .horizontal) {
                    Text(title).fixedSize()
                    Text(AppLocalization.text(kind == .workflow ? "Résultat" : "Réponse")).fixedSize()
                }
                .font(.system(size: 15, weight: .semibold)).layoutPriority(1)
                .accessibilityLabel(title).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if formatted != nil {
                    Button { showSource.toggle() } label: {
                        Label(AppLocalization.text(showSource ? "Lecture" : structured ? "JSON" : "Source"),
                              systemImage: showSource ? "list.bullet" : structured ? "curlybraces" : "text.alignleft")
                    }
                    .buttonStyle(StudioButton())
                    .fixedSize()
                    .help(AppLocalization.text(showSource ? "Lire le résultat mis en forme" : "Afficher le texte original"))
                    .feedbackTarget(target + ".toggle")
                }
                ExportResultButton(value: value, subject: subject,
                                   type: ResultDocument.type(structured: structured, preview: formatted), target: target)
                Button(action: copy) {
                    Label(AppLocalization.text(copied == true ? "Copié" : "Copier"),
                          systemImage: copied == true ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(StudioButton())
                .fixedSize()
                .feedbackTarget(target)
                .accessibilityLabel(copied == true ? AppLocalization.text("Copié")
                                      : AppLocalization.text("result.copyContent", params: ["title": title]))
                .localizedHelp("Copier le texte intégral")
                .disabled(value.isEmpty)
            }
            if copied == false {
                RunNotice(message: "Impossible de copier le texte. Sélectionne-le pour le copier manuellement.")
            }
            if value.isEmpty {
                Text("Le texte renvoyé est vide.").font(.system(size: 13)).foregroundStyle(Palette.muted)
            } else if let formatted, !showSource {
                switch formatted {
                case .fields(let outline):
                    ResultTree(outline: outline, target: target)
                case .report(let report):
                    AgentReportView(report: report)
                        .background { Color.clear.feedbackTarget(target + ".report").accessibilityHidden(true) }
                }
            } else {
                MonospaceBlock(text: preview)
                    .feedbackTarget(target + ".text")
            }
            if canExpand {
                Button(AppLocalization.text(expanded ? "Réduire" : "Afficher tout le texte")) { expanded.toggle() }
                    .buttonStyle(StudioButton())
                    .feedbackTarget(target + ".expand")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12))
        .task(id: copied) {
            guard copied == true else { return }
            do {
                try await Task.sleep(for: .seconds(2))
                copied = nil
            } catch {}
        }
        .onChange(of: value, initial: true) { resetPreview() }
        .onChange(of: structured) { resetPreview() }
    }

    private func resetPreview() {
        formatted = ResultPreview(value, structured: structured)
        copied = nil
        expanded = false
        showSource = false
    }

    private func copy() {
        let board = pasteboard.map { NSPasteboard(name: .init($0)) } ?? .general
        board.clearContents()
        copied = board.setString(value, forType: .string)
    }
}
