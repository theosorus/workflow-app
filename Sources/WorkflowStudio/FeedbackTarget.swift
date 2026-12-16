import SwiftUI

struct FeedbackControl: Equatable {
    let frame: CGRect
    let isEnabled: Bool
}

private enum FeedbackCoordinateSpace {
    static let window = "workflow.feedback.window"
}

private struct FeedbackEnabledKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var measuresFeedbackControls: Bool {
        get { self[FeedbackEnabledKey.self] }
        set { self[FeedbackEnabledKey.self] = newValue }
    }
}

private struct FeedbackControlsKey: PreferenceKey {
    static let defaultValue: [String: [FeedbackControl]] = [:]

    static func reduce(value: inout [String: [FeedbackControl]], nextValue: () -> [String: [FeedbackControl]]) {
        value.merge(nextValue()) { previous, incoming in previous + incoming }
    }
}

private struct FeedbackTarget: ViewModifier {
    let identifier: String
    @Environment(\.measuresFeedbackControls) private var measuresControls
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .accessibilityIdentifier(identifier)
            .background {
                if measuresControls {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: FeedbackControlsKey.self,
                            value: [identifier: [
                                FeedbackControl(frame: proxy.frame(in: .named(FeedbackCoordinateSpace.window)), isEnabled: isEnabled)
                            ]]
                        )
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
    }
}

extension View {
    /// Apply before .disabled(...) so the measurement inherits the same
    /// enabled state as the control receiving mouse and keyboard events.
    func feedbackTarget(_ identifier: String) -> some View {
        modifier(FeedbackTarget(identifier: identifier))
    }

    func collectFeedbackControls(_ receive: @escaping ([String: [FeedbackControl]]) -> Void) -> some View {
        self
            .coordinateSpace(name: FeedbackCoordinateSpace.window)
            .environment(\.measuresFeedbackControls, true)
            .onPreferenceChange(FeedbackControlsKey.self, perform: receive)
    }
}
