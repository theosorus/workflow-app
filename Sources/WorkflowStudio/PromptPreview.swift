import SwiftUI

/// Keep expressions read-only and tied to the same UTF-16 source ranges as
/// the inspector. Older runtimes only provide the original JavaScript.
struct PromptPreview: View {
    let agent: AgentSource
    let source: String
    @Binding var showCode: Bool

    var body: some View {
        if !showCode, let preview = formatted {
            Text(preview)
                .textSelection(.enabled)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(11)
                .background(Palette.background, in: RoundedRectangle(cornerRadius: 8))
                .feedbackTarget("agent.prompt.preview")
            Text(previewContainsExpressions
                 ? "Le script remplit les éléments entre chevrons à l’exécution."
                 : "Le script assemble ce texte à l’exécution.")
                .font(.system(size: 12)).foregroundStyle(Palette.muted)
        } else {
            if let expression = agent.prompt {
                MonospaceBlock(text: expression.contents(in: source))
                    .feedbackTarget("agent.prompt.expression")
            }
            Text("Le script calcule la consigne. Utilise « Voir la ligne » pour la modifier.")
                .font(.system(size: 12)).foregroundStyle(Palette.muted)
        }
    }

    private var previewContainsExpressions: Bool {
        agent.promptPreview?.contains { if case .expression = $0 { true } else { false } } == true
    }

    private var formatted: AttributedString? {
        guard let parts = agent.promptPreview, !parts.isEmpty, let prompt = agent.prompt else { return nil }
        var value = AttributedString()
        for part in parts {
            switch part {
            case .text(let text):
                value += AttributedString(text)
            case .expression(let span):
                guard span.start >= prompt.start, span.end <= prompt.end, span.range(in: source) != nil else { return nil }
                let expression = span.contents(in: source)
                guard !expression.isEmpty else { return nil }
                let label = expression.count > 52 ? String(expression.prefix(51)) + "…" : expression
                var token = AttributedString("‹\(label)›")
                token.foregroundColor = Palette.sky
                token.font = .system(size: 12, weight: .medium, design: .monospaced)
                value += token
            }
        }
        return value
    }
}
