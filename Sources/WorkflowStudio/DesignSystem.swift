import SwiftUI

/// Shared colors for the studio, the editor chrome and the native sheets.
enum Palette {
    static let background = rgb(0x0E1018)
    static let sidebar = rgb(0x141620)
    static let panel = rgb(0x191C28)
    static let card = rgb(0x222635)
    static let elevated = rgb(0x2A3042)
    static let line = rgb(0x343A50)
    static let muted = rgb(0xABB3CB)
    static let ink = rgb(0xF3F3FC)
    static let accent = rgb(0xB7ACFF)
    static let violet = rgb(0xC7A2FF)
    static let sky = rgb(0x7BD8FF)
    static let mint = rgb(0x71E5BD)
    static let amber = rgb(0xFFC479)
    static let rose = rgb(0xFF93A4)

    private static func rgb(_ value: Int) -> Color {
        Color(.sRGB, red: Double((value >> 16) & 255) / 255,
              green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
}

struct StudioButton: ButtonStyle {
    var prominent = false
    var tint = Palette.accent

    func makeBody(configuration: Configuration) -> some View {
        Face(label: configuration.label, pressed: configuration.isPressed, prominent: prominent, tint: tint)
    }

    private struct Face: View {
        let label: ButtonStyleConfiguration.Label
        let pressed: Bool
        let prominent: Bool
        let tint: Color
        @Environment(\.isEnabled) private var enabled
        @Environment(\.colorSchemeContrast) private var contrast
        @State private var hovered = false

        var body: some View {
            let active = prominent && enabled
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
            label
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .frame(minHeight: 32)
                .foregroundStyle(active ? Palette.background : enabled ? Palette.ink : Palette.muted)
                .background {
                    shape.fill(active ? tint : enabled && hovered ? Palette.elevated : Palette.card)
                    if active {
                        shape.fill(.linearGradient(colors: [.white.opacity(hovered ? 0.25 : 0.12), .clear],
                                                   startPoint: .top, endPoint: .bottom))
                    }
                }
                .overlay {
                    shape.strokeBorder(contrast == .increased ? Palette.muted : .white.opacity(active ? 0.20 : hovered ? 0.20 : 0.08))
                        .allowsHitTesting(false)
                }
                .contentShape(shape)
                .opacity(!enabled ? 0.65 : pressed ? 0.76 : 1)
                .onHover { hovered = $0 }
        }
    }
}

/// A quiet row or icon button with the native focus ring and an explicit hit area.
struct StudioPlainButton: ButtonStyle {
    var selected = false
    var tint = Palette.accent

    func makeBody(configuration: Configuration) -> some View {
        Face(label: configuration.label, pressed: configuration.isPressed, selected: selected, tint: tint)
    }

    private struct Face: View {
        let label: ButtonStyleConfiguration.Label
        let pressed: Bool
        let selected: Bool
        let tint: Color
        @Environment(\.isEnabled) private var enabled
        @State private var hovered = false

        var body: some View {
            label
                .foregroundStyle(selected ? tint : (hovered && enabled ? Palette.ink : Palette.muted))
                .background {
                    let fill = selected ? tint.opacity(0.14) : hovered && enabled ? Color.white.opacity(0.06) : .clear
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fill)
                }
                .contentShape(Rectangle())
                .opacity(!enabled ? 0.5 : pressed ? 0.7 : 1)
                .onHover { hovered = $0 }
        }
    }
}

struct StudioIconButton: View {
    let icon: String
    let label: String
    var selected = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 32, height: 32)
        }
        .buttonStyle(StudioPlainButton(selected: selected))
        .help(label)
        .accessibilityLabel(label)
    }
}

struct SectionCaption: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.9)
            .foregroundStyle(Palette.muted)
    }
}

struct EmptyPanel: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 21, weight: .medium)).foregroundStyle(Palette.accent)
                .frame(width: 48, height: 48)
                .background(Palette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 14))
                .accessibilityHidden(true)
            Text(title).font(.system(size: 16, weight: .semibold))
            Text(message).font(.system(size: 13)).foregroundStyle(Palette.muted)
                .lineSpacing(2).textSelection(.enabled)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 440)
        .padding(20)
    }
}

struct MonospaceBlock: View {
    let text: String

    var body: some View {
        Text(text)
            .textSelection(.enabled)
            .font(.system(size: 12, design: .monospaced))
            .lineSpacing(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(11).background(Palette.background, in: RoundedRectangle(cornerRadius: 8))
    }
}
