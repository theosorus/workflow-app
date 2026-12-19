import SwiftUI

/// Keep runtime diagnostics out of the author's prose and transcript. Each
/// message owns its disclosure so earlier warnings remain available on reopen.
struct BuilderNotices: View {
    let message: BuilderMessage

    var body: some View {
        if let consulted = message.consulted, !consulted.isEmpty {
            let lookups = message.consultedLookups
            let reads = lookups?.filter { $0.kind == .read }.count
                ?? consulted.filter { $0.hasPrefix("Lit ") || $0.hasPrefix("Read ") }.count
            let searches = consulted.count - reads
            let readTitle = reads == 0 ? nil : AppLocalization.plural("builder.filesRead", count: reads)
            let searchTitle = searches == 0 ? nil : AppLocalization.plural("builder.searches", count: searches)
            let title = [AppLocalization.text("Structure explorée"), readTitle, searchTitle]
                .compactMap { $0 }.joined(separator: " · ")
            let entries = lookups?.map(\.display) ?? consulted
            Details(title: title, symbol: "folder", tint: Palette.muted,
                    entries: entries, target: "builder.consulted.\(message.id)")
        }
        if let warnings = message.permissionWarnings, !warnings.isEmpty {
            let entries = message.permissionWarningDescriptors?.map(\.localizedDescription)
                ?? warnings.map(AppLocalization.original)
            let title = AppLocalization.plural("builder.permissionWarnings", count: warnings.count)
            Details(title: title, symbol: "lock", tint: Palette.muted,
                    entries: entries, target: "builder.permissions.\(message.id)")
        }
        if let diagnostics = message.diagnostics, !diagnostics.isEmpty {
            let entries = message.diagnosticIssues?.map { issue in
                let text = issue.localized(parentCode: nil)
                return issue.line.map { AppLocalization.text("runtime.line", String($0), text) } ?? text
            } ?? diagnostics.map(AppLocalization.original)
            Details(title: AppLocalization.text("Diagnostics du Builder"), symbol: "info.circle", tint: Palette.muted,
                    entries: entries, target: "builder.diagnostics.\(message.id)")
        }
    }

    private struct Details: View {
        let title: String
        let symbol: String
        let tint: Color
        let entries: [String]
        let target: String
        @State private var expanded = false

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: symbol)
                        Text(title).fontWeight(.medium)
                        Spacer(minLength: 3)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(tint)
                    .padding(.horizontal, 10).frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(StudioPlainButton())
                .feedbackTarget(target)
                .accessibilityLabel(title)
                .accessibilityValue(AppLocalization.text(expanded ? "Déplié" : "Replié"))
                if expanded {
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(Array(entries.enumerated()), id: \.offset) { entry in
                            Text(entry.element).lineSpacing(2).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.horizontal, 10).padding(.bottom, 10)
                    .feedbackTarget(target + ".details")
                }
            }
            .font(.system(size: 12))
            .background(tint.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}
