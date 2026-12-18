import Foundation

/// A cheap reading of a script for lists. The graph of dw stays the reference
/// wherever the workflow itself is open.
struct ScriptProfile: Equatable {
    let harnesses: [Harness]
    let agents: Int
    /// At least one agent leaves its harness to the launch settings.
    let inherits: Bool

    init(source: String) {
        let code = source.replacingOccurrences(of: #"/\*[\s\S]*?\*/|(?m)^\s*//.*$"#, with: "", options: .regularExpression)
        func matches(_ pattern: String) -> [String] {
            guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
            let text = code as NSString
            return expression.matches(in: code, range: NSRange(location: 0, length: text.length)).map {
                text.substring(with: $0.range(at: $0.numberOfRanges - 1))
            }
        }
        let named = matches(#"\b(?:executor|harness)["']?\s*:\s*["'`]([a-z-]+)["'`]"#).compactMap(Harness.init(scriptID:))
        let used = Set(named.filter(\.isReal))
        harnesses = HarnessProfiles.supported.filter(used.contains)
        agents = matches(#"(?<![\w.$])(agent)\s*\("#).count
        inherits = named.count < agents
    }
}
