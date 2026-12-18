import Foundation

/// JSON whose fields stay in the order the script returned them. A workflow
/// that returns { synthese, details } means the summary to be read first;
/// Foundation dictionaries lose that order.
indirect enum OrderedJSON {
    case null, boolean(Bool), number(String), text(String, raw: String)
    case array([OrderedJSON]), object([(key: String, raw: String, value: OrderedJSON)])

    init?(_ data: Data) {
        var parser = Parser(bytes: Array(data))
        guard let value = parser.value(depth: 0) else { return nil }
        parser.skipSpaces()
        guard parser.position == parser.bytes.count else { return nil }
        self = value
    }

    subscript(_ key: String) -> OrderedJSON? {
        guard case let .object(fields) = self else { return nil }
        return fields.last { $0.key == key }?.value
    }

    var isContainer: Bool {
        switch self {
        case .array, .object: true
        default: false
        }
    }

    /// Same layout as JSONEncoder.prettyPrinted, so copies and exports do not change style.
    var formatted: String {
        func write(_ value: OrderedJSON, indent: String) -> String {
            let inner = indent + "  "
            switch value {
            case .null: return "null"
            case .boolean(let value): return value ? "true" : "false"
            case .number(let raw): return raw
            case .text(_, let raw): return raw
            case .array(let items):
                if items.isEmpty { return "[\n\n\(indent)]" }
                return "[\n" + items.map { inner + write($0, indent: inner) }.joined(separator: ",\n") + "\n\(indent)]"
            case .object(let fields):
                if fields.isEmpty { return "{\n\n\(indent)}" }
                return "{\n" + fields.map { inner + $0.raw + " : " + write($0.value, indent: inner) }.joined(separator: ",\n") + "\n\(indent)}"
            }
        }
        return write(self, indent: "")
    }

    private struct Parser {
        let bytes: [UInt8]
        var position = 0

        private var current: UInt8? { position < bytes.count ? bytes[position] : nil }

        mutating func skipSpaces() {
            while let byte = current, byte == 32 || (9...13).contains(byte) { position += 1 }
        }

        private mutating func take(_ character: Character) -> Bool {
            skipSpaces()
            guard current == character.asciiValue else { return false }
            position += 1
            return true
        }

        mutating func value(depth: Int) -> OrderedJSON? {
            guard depth < 64 else { return nil }
            skipSpaces()
            switch current {
            case UInt8(ascii: "{"):
                position += 1
                var fields: [(key: String, raw: String, value: OrderedJSON)] = []
                if take("}") { return .object([]) }
                repeat {
                    skipSpaces()
                    guard let (key, raw) = string(), take(":"), let item = value(depth: depth + 1) else { return nil }
                    fields.append((key, raw, item))
                } while take(",")
                return take("}") ? .object(fields) : nil
            case UInt8(ascii: "["):
                position += 1
                var items: [OrderedJSON] = []
                if take("]") { return .array([]) }
                repeat {
                    guard let item = value(depth: depth + 1) else { return nil }
                    items.append(item)
                } while take(",")
                return take("]") ? .array(items) : nil
            case UInt8(ascii: "\""):
                return string().map { .text($0.0, raw: $0.1) }
            default:
                let start = position
                while let byte = current, byte > 32, ![UInt8(ascii: ","), UInt8(ascii: "]"), UInt8(ascii: "}")].contains(byte) { position += 1 }
                let word = String(decoding: bytes[start..<position], as: UTF8.self)
                switch word {
                case "null": return .null
                case "true": return .boolean(true)
                case "false": return .boolean(false)
                default: return Double(word) == nil ? nil : .number(word)
                }
            }
        }

        private mutating func string() -> (String, String)? {
            guard current == UInt8(ascii: "\"") else { return nil }
            let start = position
            position += 1
            while let byte = current, byte != UInt8(ascii: "\"") { position += byte == UInt8(ascii: "\\") ? 2 : 1 }
            guard current != nil else { return nil }
            position += 1
            let slice = Data(bytes[start..<position])
            guard let text = try? JSONDecoder().decode(String.self, from: slice) else { return nil }
            return (text, String(decoding: slice, as: UTF8.self))
        }
    }
}
