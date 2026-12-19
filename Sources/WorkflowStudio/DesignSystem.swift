import SwiftUI

/// Shared colors for the studio, the editor chrome and the native sheets.
/// Neutral surfaces, white primary actions, and one color per state.
enum Palette {
    static let disabledOpacity = 0.8
    static let selectionOpacity = 0.14
    /// The window itself: title bar and sidebar share it without a seam.
    static let window = rgb(0x131518)
    static let background = rgb(0x111317)
    static let sidebar = rgb(0x16191D)
    static let panel = rgb(0x1A1E23)
    static let card = rgb(0x23272D)
    static let elevated = rgb(0x2C3138)
    static let line = rgb(0x31363D)
    static let muted = rgb(0xA6ABB4)
    static let ink = rgb(0xF0F1F3)
    static let primary = rgb(0xE4E5E7)
    static let accent = rgb(0x85B2FF)
    static let violet = rgb(0xB6ABF5)
    static let sky = rgb(0x7FB0FF)
    static let mint = rgb(0x7FDD94)
    static let amber = rgb(0xF5B95A)
    static let rose = rgb(0xFF7B7F)

    /// The work area is slightly lit from its lower edge.
    static let surface = LinearGradient(colors: [rgb(0x14171B), rgb(0x171C22), rgb(0x1A2129)],
                                        startPoint: .top, endPoint: .bottomTrailing)

    private static func rgb(_ value: Int) -> Color {
        Color(.sRGB, red: Double((value >> 16) & 255) / 255,
              green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
}

struct StudioButton: ButtonStyle {
    var prominent = false
    var tint = Palette.primary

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
                    if active && hovered { shape.fill(.white.opacity(0.22)) }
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

    func makeBody(configuration: Configuration) -> some View {
        Face(label: configuration.label, pressed: configuration.isPressed, selected: selected)
    }

    private struct Face: View {
        let label: ButtonStyleConfiguration.Label
        let pressed: Bool
        let selected: Bool
        @Environment(\.isEnabled) private var enabled
        @State private var hovered = false

        var body: some View {
            label
                .foregroundStyle(selected || (hovered && enabled) ? Palette.ink : Palette.muted)
                .background {
                    let fill = selected ? Color.white.opacity(0.09) : hovered && enabled ? Color.white.opacity(0.05) : .clear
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
        let text = AppLocalization.viewText(label)
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 32, height: 32)
        }
        .buttonStyle(StudioPlainButton(selected: selected))
        .help(text)
        .accessibilityLabel(text)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SectionCaption: View {
    let text: String

    var body: some View {
        Text(AppLocalization.viewText(text))
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.muted)
    }
}

struct EmptyPanel: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 20, weight: .regular)).foregroundStyle(Palette.muted)
                .frame(width: 44, height: 44)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line) }
                .accessibilityHidden(true)
            Text(AppLocalization.viewText(title)).font(.system(size: 16, weight: .semibold))
            Text(AppLocalization.viewText(message)).font(.system(size: 13)).foregroundStyle(Palette.muted)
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
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Preserve an editable native child while exposing the purpose of a hidden or split label.
    func studioControlLabel(_ name: String) -> some View {
        accessibilityElement(children: .contain).accessibilityLabel(AppLocalization.viewText(name))
    }

    func studioProseField(_ name: String) -> some View {
        modifier(ProseNavigation(name: name))
    }

    func localizedHelp(_ text: String) -> some View {
        help(AppLocalization.viewText(text))
    }

    func localizedAccessibilityLabel(_ text: String) -> some View {
        accessibilityLabel(AppLocalization.viewText(text))
    }

    func localizedAccessibilityHint(_ text: String) -> some View {
        accessibilityHint(AppLocalization.viewText(text))
    }

    func localizedAccessibilityValue(_ text: String) -> some View {
        accessibilityValue(AppLocalization.viewText(text))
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
                    .feedbackTarget("focus.outline")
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

/// A card of the board, the graph or a run. Only a state that needs the user
/// colors the whole card; everything else keeps its color in the footer.
struct StudioCard: ViewModifier {
    var tone: Color? = nil
    /// The brand of the harness, as a faint light on the corner of its logo.
    var brand: Color? = nil
    var selected = false
    var hovered = false
    var radius: CGFloat = 12
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let edge = tone.map { $0.opacity(selected || hovered ? 0.95 : 0.6) }
            ?? (selected ? (brand ?? Palette.ink).opacity(0.95) : hovered || contrast == .increased ? Palette.muted.opacity(0.75)
                : brand?.opacity(0.34) ?? Color.white.opacity(0.11))
        content
            .background {
                shape.fill(hovered ? Palette.elevated : Palette.card)
                if let brand, tone == nil {
                    shape.fill(.linearGradient(colors: [brand.opacity(selected ? 0.18 : 0.1), brand.opacity(0.01)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                if let tone { shape.fill(tone.opacity(0.11)) }
                if selected { shape.fill(.white.opacity(0.035)) }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(edge, lineWidth: selected ? 1.5 : 1).allowsHitTesting(false) }
            .contentShape(shape)
    }
}

extension View {
    func studioCard(tone: Color? = nil, brand: Color? = nil, selected: Bool = false, hovered: Bool = false, radius: CGFloat = 12) -> some View {
        modifier(StudioCard(tone: tone, brand: brand, selected: selected, hovered: hovered, radius: radius))
    }
}

/// The short radial spinner used next to any ongoing work. Core Animation runs
/// it in the render server: a SwiftUI timeline here re-rendered and laid out the
/// whole window ten times a second, a full core for as long as a run lasted.
struct WorkSpinner: View {
    var size: CGFloat = 12
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SpinnerLayer(size: size, color: NSColor(Palette.sky), animated: !reduceMotion)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct SpinnerLayer: NSViewRepresentable {
    let size: CGFloat
    let color: NSColor
    let animated: Bool

    func makeNSView(context: Context) -> SpinnerView { SpinnerView() }
    func updateNSView(_ view: SpinnerView, context: Context) { view.configure(size: size, color: color, animated: animated) }
}

final class SpinnerView: NSView {
    private let replicator = CAReplicatorLayer()
    private let ray = CALayer()
    private var shown: (size: CGFloat, color: NSColor, animated: Bool)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(replicator)
        replicator.addSublayer(ray)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(size: CGFloat, color: NSColor, animated: Bool) {
        if let shown, shown.size == size, shown.color == color, shown.animated == animated { return }
        shown = (size, color, animated)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Eight rays from 46 % to 90 % of the radius, each fading after the previous one.
        let radius = size / 2
        let width = max(1, size / 9)
        replicator.frame = CGRect(x: 0, y: 0, width: size, height: size)
        replicator.instanceCount = 8
        replicator.instanceTransform = CATransform3DMakeRotation(-.pi / 4, 0, 0, 1)
        ray.bounds = CGRect(x: 0, y: 0, width: width, height: radius * 0.44)
        ray.position = CGPoint(x: radius, y: radius + radius * 0.68)
        ray.cornerRadius = width / 2
        ray.backgroundColor = color.cgColor
        ray.removeAllAnimations()
        if animated {
            replicator.instanceDelay = 0.1
            replicator.instanceAlphaOffset = 0
            ray.opacity = 0.3
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0.3
            fade.duration = 0.8
            fade.repeatCount = .infinity
            ray.add(fade, forKey: "fade")
        } else {
            replicator.instanceDelay = 0
            replicator.instanceAlphaOffset = -0.1
            ray.opacity = 1
        }
        CATransaction.commit()
    }
}

extension Date {
    /// A fixed origin so that periodic timelines share their ticks.
    static let wholeSeconds = Date(timeIntervalSinceReferenceDate: 0)
}

/// "14 min", "2 h", "3 j". The exact date stays available in the help tag.
func relativeAge(_ date: Date, now: Date = Date()) -> String {
    let seconds = max(0, now.timeIntervalSince(date))
    switch seconds {
    case ..<60: return AppLocalization.text("age.justNow")
    case ..<3_600: return AppLocalization.plural("age.minutes", count: Int(seconds / 60))
    case ..<86_400: return AppLocalization.plural("age.hours", count: Int(seconds / 3_600))
    default: return AppLocalization.plural("age.days", count: Int(seconds / 86_400))
    }
}
