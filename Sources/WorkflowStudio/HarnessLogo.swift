import SwiftUI

extension Harness {
    /// Brand color of each harness, used sparingly: the cards stay neutral so
    /// that a status color is always the first thing that reads.
    var tint: Color {
        switch self {
        case .fake: Palette.muted
        case .claude: Color(.sRGB, red: 0.851, green: 0.467, blue: 0.341)
        case .codex: Color(.sRGB, red: 0.478, green: 0.616, blue: 1)
        case .opencode: Color(.sRGB, red: 0.86, green: 0.87, blue: 0.88)
        }
    }

    var isReal: Bool { self != .fake }

    /// dw canonicalizes the ids it reports. A script can still use a short name.
    init?(scriptID: String) {
        self.init(rawValue: scriptID == "claude" ? Harness.claude.rawValue : scriptID)
    }

    fileprivate static let outlines: [Harness: Path] = [
        .claude: outline(claudeCode), .codex: outline(codexCloud), .opencode: outline(openCode)
    ]

    /// Absolute M, L, C and Z commands in a 24-point box.
    private static func outline(_ commands: String) -> Path {
        var path = Path()
        var numbers = commands.split(whereSeparator: { $0 == " " || $0.isNewline })[...]
        func point() -> CGPoint {
            let x = Double(numbers.removeFirst()) ?? 0
            let y = Double(numbers.removeFirst()) ?? 0
            return CGPoint(x: x, y: y)
        }
        while let command = numbers.popFirst() {
            switch command {
            case "M": path.move(to: point())
            case "L": path.addLine(to: point())
            case "C":
                let first = point(), second = point()
                path.addCurve(to: point(), control1: first, control2: second)
            default: path.closeSubpath()
            }
        }
        return path
    }

    // Official marks of Claude Code, Codex and OpenCode. Outlines from
    // @lobehub/icons-static-svg 1.107.0 (MIT), arcs converted to curves.
    private static let claudeCode = """
        M 20.998 10.949 L 24 10.949 L 24 14.051 L 21 14.051 L 21 17.079 L 19.513 17.079 L 19.513 20 L 18 20 L 18
        17.079 L 16.513 17.079 L 16.513 20 L 15 20 L 15 17.079 L 9 17.079 L 9 20 L 7.488 20 L 7.488 17.079 L 6
        17.079 L 6 20 L 4.487 20 L 4.487 17.079 L 3 17.079 L 3 14.05 L 0 14.05 L 0 10.95 L 3 10.95 L 3 5 L 20.998 5
        L 20.998 10.949 Z M 6 10.949 L 7.488 10.949 L 7.488 8.102 L 6 8.102 L 6 10.949 Z M 16.51 10.949 L 18 10.949
        L 18 8.102 L 16.51 8.102 L 16.51 10.949 Z
        """

    private static let codexCloud = """
        M 8.086 0.457 C 9.049 0.061 10.098 -0.082 11.132 0.042 C 12.465 0.195 13.653 0.762 14.696 1.742 C 14.725
        1.769 14.765 1.78 14.803 1.771 C 16.211 1.425 17.565 1.547 18.864 2.137 L 18.927 2.167 L 19.081 2.243 C
        20.438 2.946 21.411 4.013 21.999 5.441 C 22.277 6.12 22.417 6.829 22.42 7.567 C 22.44 8.117 22.379 8.666
        22.24 9.198 C 22.226 9.253 22.241 9.312 22.28 9.353 C 23.066 10.15 23.613 11.152 23.858 12.244 C 24.243
        14.145 23.848 15.859 22.675 17.384 L 22.493 17.604 C 21.716 18.494 20.696 19.137 19.559 19.455 C 19.509
        19.47 19.468 19.508 19.451 19.557 C 19.196 20.293 18.94 20.921 18.464 21.549 C 17.265 23.131 15.502 24.011
        13.516 24 C 11.933 23.992 10.53 23.413 9.306 22.264 C 9.268 22.229 9.215 22.217 9.166 22.232 C 8.648 22.399
        8.126 22.423 7.562 22.417 C 6.661 22.41 5.773 22.197 4.967 21.795 C 4.123 21.376 3.388 20.766 2.821 20.014 C
        2.618 19.745 2.417 19.492 2.27 19.193 C 2.067 18.781 1.902 18.352 1.775 17.91 C 1.509 16.907 1.503 15.852
        1.758 14.846 C 1.766 14.822 1.769 14.797 1.766 14.772 C 1.761 14.747 1.748 14.725 1.729 14.708 C 1.113
        14.084 0.641 13.333 0.349 12.506 C 0.155 11.997 0.043 11.461 0.016 10.917 C -0.032 10.201 0.031 9.482 0.204
        8.785 C 0.654 7.301 1.513 6.137 2.781 5.292 C 3.063 5.104 3.331 4.958 3.583 4.854 C 3.869 4.734 4.156 4.634
        4.444 4.55 C 4.486 4.538 4.519 4.505 4.531 4.463 C 4.749 3.678 5.125 2.945 5.635 2.31 C 6.315 1.464 7.132
        0.846 8.086 0.457 Z M 7.282 8.307 C 7.049 7.9 6.531 7.759 6.125 7.992 C 5.718 8.224 5.576 8.742 5.809 9.149
        L 7.503 12.114 L 5.815 14.962 C 5.6 15.363 5.739 15.862 6.131 16.094 C 6.522 16.326 7.027 16.207 7.275
        15.826 L 9.215 12.554 C 9.371 12.291 9.373 11.965 9.222 11.7 L 7.282 8.307 Z M 12.728 14.547 C 12.279 14.574
        11.929 14.945 11.929 15.395 C 11.929 15.844 12.279 16.215 12.728 16.242 L 17.576 16.242 C 18.028 16.22
        18.384 15.847 18.384 15.394 C 18.384 14.941 18.028 14.568 17.576 14.546 L 12.728 14.546 Z
        """

    private static let openCode = """
        M 16 6 L 8 6 L 8 18 L 16 18 L 16 6 Z M 20 22 L 4 22 L 4 2 L 20 2 L 20 22 Z
        """
}

/// The real logo of a harness, crisp at every zoom of the graph.
struct HarnessLogo: View {
    let harness: Harness
    var size: CGFloat = 20

    var body: some View {
        Group {
            if let outline = Harness.outlines[harness] {
                Canvas { context, canvas in
                    let scale = min(canvas.width, canvas.height) / 24
                    context.scaleBy(x: scale, y: scale)
                    context.fill(outline, with: shading, style: FillStyle(eoFill: true))
                }
            } else {
                Image(systemName: "flask")
                    .font(.system(size: size * 0.74, weight: .medium))
                    .foregroundStyle(harness.tint)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var shading: GraphicsContext.Shading {
        guard harness == .codex else { return .color(harness == .opencode ? .white : harness.tint) }
        return .linearGradient(
            Gradient(colors: [Color(.sRGB, red: 0.694, green: 0.655, blue: 1),
                              Color(.sRGB, red: 0.478, green: 0.616, blue: 1),
                              Color(.sRGB, red: 0.31, green: 0.36, blue: 1)]),
            startPoint: CGPoint(x: 12, y: 1), endPoint: CGPoint(x: 12, y: 23))
    }
}

/// Every harness a workflow or a run relies on, overlapped like avatars.
struct HarnessStack: View {
    let harnesses: [Harness]
    var size: CGFloat = 22

    var body: some View {
        HStack(spacing: -size * 0.24) {
            ForEach(harnesses) { harness in
                HarnessLogo(harness: harness, size: size * 0.6)
                    .frame(width: size, height: size)
                    .background(Palette.elevated, in: Circle())
                    .overlay { Circle().strokeBorder(Palette.panel, lineWidth: 1.5) }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(harnesses.map(\.title).joined(separator: ", "))
        .help(harnesses.map(\.title).joined(separator: " · "))
    }
}

/// Harnesses the user names in plain language. The Builder receives the text
/// itself; this only gives immediate feedback on what will be requested.
enum HarnessMention {
    private static let names: [(Harness, String)] = [
        (.claude, #"\bclaude(?:[ -]?code)?\b"#), (.codex, #"\bcodex\b"#), (.opencode, #"\bopen[ -]?code\b"#)
    ]

    static func all(in text: String) -> [Harness] {
        names.filter { text.range(of: $0.1, options: [.regularExpression, .caseInsensitive]) != nil }.map(\.0)
    }
}
