import SwiftUI

/// Shared colors for the studio, the editor chrome and the native sheets.
enum Palette {
    static let disabledOpacity = 0.8
    static let selectionOpacity = 0.14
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
                .opacity(!enabled ? Palette.disabledOpacity : pressed ? 0.76 : 1)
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
                    let fill = selected ? tint.opacity(Palette.selectionOpacity) : hovered && enabled ? Color.white.opacity(0.06) : .clear
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fill)
                }
                .contentShape(Rectangle())
                .opacity(!enabled ? Palette.disabledOpacity : pressed ? 0.8 : 1)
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
        .accessibilityAddTraits(selected ? .isSelected : [])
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

extension View {
    func studioTab(selected: Bool) -> some View {
        buttonStyle(StudioPlainButton(selected: selected))
            .overlay(alignment: .bottom) {
                if selected {
                    Capsule().fill(Palette.accent).frame(height: 2)
                        .padding(.horizontal, 9)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Preserve an editable native child while exposing the purpose of a hidden or split label.
    func studioControlLabel(_ name: String) -> some View {
        accessibilityElement(children: .contain).accessibilityLabel(name)
    }

    func studioProseField(_ name: String) -> some View {
        modifier(ProseNavigation(name: name))
    }
}

/// Buttons on the main Tab path also activate with Space when full keyboard access is off.
struct StudioKeyButton<Label: View>: View {
    var inTabOrder = true
    let action: () -> Void
    @ViewBuilder var label: () -> Label
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action, label: label)
            .overlay { FocusOutline() }
            .focusable(inTabOrder && enabled)
            .focusEffectDisabled()
            .onKeyPress(keys: [.space, .return]) { event in
                guard inTabOrder, enabled, event.modifiers.isEmpty else { return .ignored }
                action()
                return .handled
            }
    }

    private struct FocusOutline: View {
        @Environment(\.isFocused) private var focused
        var body: some View {
            if focused {
                RoundedRectangle(cornerRadius: 9).strokeBorder(Palette.accent, lineWidth: 2)
                    .padding(-3).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}

/// Resolve the containing window locally, even in a sheet or a second Studio window.
/// Code editors intentionally keep the default indentation behavior.
private struct ProseNavigation: ViewModifier {
    let name: String
    @State private var anchor = WindowAnchor()

    func body(content: Content) -> some View {
        content
            .background { Anchor(owner: anchor).allowsHitTesting(false).accessibilityHidden(true) }
            .onKeyPress(keys: [.tab, KeyEquivalent("\u{19}")], phases: [.down, .repeat]) { event in
                guard event.modifiers.isDisjoint(with: [.command, .control, .option]),
                      let window = anchor.view?.window else { return .ignored }
                if event.modifiers.contains(.shift) || event.key.character == "\u{19}" {
                    window.selectPreviousKeyView(nil)
                } else {
                    window.selectNextKeyView(nil)
                }
                return .handled
            }
            .studioControlLabel(name)
    }

    private final class WindowAnchor {
        weak var view: NSView?
    }

    private struct Anchor: NSViewRepresentable {
        let owner: WindowAnchor
        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            owner.view = view
            return view
        }
        func updateNSView(_ view: NSView, context: Context) {}
    }
}
