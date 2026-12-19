import Foundation

struct WorkflowInput: Decodable, Identifiable, Equatable {
    let name: String
    let defaultValue: JSONValue
    var id: String { name }

    var title: String {
        let words = name.replacingOccurrences(of: #"([\p{Ll}\d])(\p{Lu})"#, with: "$1 $2", options: .regularExpression)
            .replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    func accepts(_ value: JSONValue) -> Bool {
        switch (defaultValue, value) {
        case (.boolean, .boolean), (.text, .text): true
        case let (.number, .number(number)): number.isFinite && abs(number) <= 9_007_199_254_740_991
        default: false
        }
    }

    func parse(_ value: String) -> JSONValue? {
        switch defaultValue {
        case .text: return .text(value)
        case .boolean: return Bool(value).map(JSONValue.boolean)
        case .number:
            let decimal = value.trimmed.replacingOccurrences(of: ",", with: ".")
            guard let number = Double(decimal), accepts(.number(number)), !decimal.lowercased().contains("x") else { return nil }
            return .number(number)
        default: return nil
        }
    }
}

/// The submitted value is always JSON. Merely opening the form must never
/// serialize the script defaults or rewrite saved arguments on a resume.
struct WorkflowArguments: Equatable {
    let inputs: [WorkflowInput]
    private(set) var fields: [String: String]?
    var json: String

    init(inputs: [WorkflowInput]?, json: String) {
        self.inputs = inputs ?? []
        self.json = json
        fields = decodedFields
    }

    var decodedFields: [String: String]? {
        guard !inputs.isEmpty, Set(inputs.map(\.name)).count == inputs.count,
              let values = try? JSONDecoder().decode([String: JSONValue].self, from: Data(json.utf8)),
              LaunchOptions.validArguments(json, flatKeyCount: values.count),
              inputs.allSatisfy({ $0.accepts($0.defaultValue) }) else { return nil }
        var result: [String: String] = [:]
        for (name, value) in values {
            guard let field = inputs.first(where: { $0.name.utf8.elementsEqual(name.utf8) }),
                  field.accepts(value) else { return nil }
            result[name] = value.formatted
        }
        return result
    }

    func value(for input: WorkflowInput) -> String {
        fields?[input.name] ?? input.defaultValue.formatted
    }

    var issue: LaunchIssue? {
        guard let fields else { return nil }
        for input in inputs {
            if let text = fields[input.name], input.parse(text) == nil {
                return LaunchIssue(field: .input(input.name), message: "Saisis un nombre valide pour « {name} » ou rétablis la valeur par défaut.",
                                   key: "validation.inputNumber", params: ["name": .text(input.title)])
            }
        }
        return nil
    }

    mutating func set(_ value: String?, for input: WorkflowInput) {
        guard var updated = fields else { return }
        updated[input.name] = value
        fields = updated
        var values: [String: JSONValue] = [:]
        for descriptor in inputs {
            guard let text = updated[descriptor.name] else { continue }
            guard let parsed = descriptor.parse(text) else { return }
            values[descriptor.name] = parsed
        }
        json = values.isEmpty ? "{}" : JSONValue.object(values).formatted
    }

    mutating func toggleMode() {
        guard issue == nil else { return }
        fields = fields == nil ? decodedFields : nil
    }
}
