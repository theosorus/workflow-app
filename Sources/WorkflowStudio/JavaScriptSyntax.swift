import Foundation

enum JavaScriptSyntax {
    enum Kind: Sendable {
        case keyword, literal, string, comment, number, regexp, workflow, property, delimiter
    }

    struct Token: Sendable {
        let kind: Kind
        let range: NSRange
    }

    static func tokens(in source: String) -> [Token] {
        var scanner = Scanner(source)
        return scanner.scan()
    }

    /// Tokens are non-overlapping and sorted by UTF-16 offset.
    static func tokens(_ tokens: [Token], intersecting range: NSRange) -> ArraySlice<Token> {
        guard range.length > 0 else { return [] }
        var lower = 0
        var upper = tokens.count
        while lower < upper {
            let mid = lower + (upper - lower) / 2
            if NSMaxRange(tokens[mid].range) <= range.location { lower = mid + 1 }
            else { upper = mid }
        }
        return tokens[lower...].prefix { $0.range.location < NSMaxRange(range) }
    }

    // The editor only tokenizes for display. Runtime validation stays with dw.
    private struct Scanner {
        private static let keywords: Set<String> = [
            "as", "async", "await", "break", "case", "catch", "class", "const",
            "continue", "debugger", "default", "delete", "do", "else", "export",
            "extends", "finally", "for", "from", "function", "get", "if", "import",
            "in", "instanceof", "let", "new", "of", "return", "set", "static", "super",
            "switch", "this", "throw", "try", "typeof", "var", "void", "while",
            "with", "yield"
        ]
        private static let expressionKeywords: Set<String> = [
            "await", "case", "delete", "in", "instanceof", "new", "of", "return",
            "throw", "typeof", "void", "yield"
        ]
        private static let literals: Set<String> = ["true", "false", "null", "undefined", "NaN", "Infinity"]
        private static let workflowAPI: Set<String> = ["agent", "parallel", "pipeline", "phase", "workflow", "log", "args", "meta", "budget"]
        private static let numberPrefixes: [UInt16: Int] = [120: 16, 88: 16, 111: 8, 79: 8, 98: 2, 66: 2]

        private enum TemplateFrame {
            case text
            case expression(braces: Int)
        }

        private let source: NSString
        private let units: [UInt16]
        private var index = 0
        private var tokens: [Token] = []
        private var templates: [TemplateFrame] = []
        private var expectsExpression = true
        private var afterDot = false
        private var regexpResumeOffset = 0

        init(_ source: String) {
            self.source = source as NSString
            units = Array(source.utf16)
        }

        mutating func scan() -> [Token] {
            while index < units.count, !Task.isCancelled {
                if case .text = templates.last {
                    templateSegment(from: index)
                } else {
                    codeToken()
                }
            }
            return tokens
        }

        private var current: UInt16? { unit(at: index) }
        private var next: UInt16? { unit(at: index + 1) }

        private func unit(at position: Int) -> UInt16? {
            guard position < units.count else { return nil }
            // Long strings and comments can otherwise outlive several edits.
            if position & 4095 == 0 && Task.isCancelled { return nil }
            return units[position]
        }

        private mutating func codeToken() {
            guard let character = current else { return }
            let start = index
            if Self.isSpace(character) {
                index += 1
                return
            }

            if (character == 47 && next == 47) || (index == 0 && character == 35 && next == 33) {
                index += 2
                while let unit = current, !Self.isNewline(unit) { index += 1 }
                append(.comment, from: start)
                return
            }

            if character == 47 && next == 42 {
                index += 2
                while current != nil {
                    if current == 42 && next == 47 {
                        index += 2
                        break
                    }
                    index += 1
                }
                append(.comment, from: start)
                return
            }

            if character == 39 || character == 34 {
                quoted(delimiter: character, from: start)
                expectsExpression = false
                afterDot = false
                return
            }

            if character == 96 {
                index += 1
                templates.append(.text)
                templateSegment(from: start)
                return
            }

            if character == 47 && expectsExpression && start >= regexpResumeOffset, let end = regexEnd() {
                index = end
                append(.regexp, from: start)
                expectsExpression = false
                afterDot = false
                return
            }

            if Self.isDecimal(character) || (character == 46 && next.map(Self.isDecimal) == true) {
                number(from: start)
                expectsExpression = false
                afterDot = false
                return
            }

            if Self.isNameStart(character) {
                name(from: start)
                return
            }

            punctuation(character)
        }

        private mutating func quoted(delimiter: UInt16, from start: Int) {
            index += 1
            while let character = current, !Self.isNewline(character) {
                if character == 92 {
                    skipEscape()
                } else {
                    index += 1
                    if character == delimiter { break }
                }
            }
            append(.string, from: start)
        }

        private mutating func templateSegment(from start: Int) {
            while let character = current {
                if character == 92 {
                    skipEscape()
                } else if character == 96 {
                    index += 1
                    templates.removeLast()
                    append(.string, from: start)
                    expectsExpression = false
                    afterDot = false
                    return
                } else if character == 36 && next == 123 {
                    append(.string, from: start)
                    let opening = index
                    index += 2
                    append(.delimiter, from: opening)
                    templates[templates.count - 1] = .expression(braces: 0)
                    expectsExpression = true
                    afterDot = false
                    return
                } else {
                    index += 1
                }
            }
            append(.string, from: start)
        }

        private mutating func skipEscape() {
            if next == 13 && unit(at: index + 2) == 10 {
                index += 3
            } else {
                index = min(index + 2, units.count)
            }
        }

        private mutating func regexEnd() -> Int? {
            var end = index + 1
            var inCharacterClass = false
            while let character = unit(at: end), !Self.isNewline(character) {
                if character == 92 {
                    guard let escaped = unit(at: end + 1), !Self.isNewline(escaped) else { break }
                    end += 2
                    continue
                }
                if character == 91 { inCharacterClass = true }
                if character == 93 { inCharacterClass = false }
                if character == 47 && !inCharacterClass {
                    end += 1
                    while let flag = unit(at: end), Self.isNamePart(flag) { end += 1 }
                    return end
                }
                end += 1
            }
            // Avoid scanning the same malformed line again for each slash.
            regexpResumeOffset = end + 1
            return nil
        }

        private mutating func number(from start: Int) {
            if current == 48, let prefix = next, let radix = Self.numberPrefixes[prefix] {
                index += 2
                consumeDigits(radix: radix)
                if current == 110 { index += 1 }
            } else {
                consumeDigits(radix: 10)
                let fraction = current == 46
                if fraction {
                    index += 1
                    consumeDigits(radix: 10)
                }
                if current == 101 || current == 69 {
                    index += 1
                    if current == 43 || current == 45 { index += 1 }
                    consumeDigits(radix: 10)
                } else if !fraction && current == 110 {
                    index += 1
                }
            }
            append(.number, from: start)
        }

        private mutating func consumeDigits(radix: Int) {
            while let character = current {
                if character == 95 {
                    index += 1
                    continue
                }
                let value: Int
                switch character {
                case 48...57: value = Int(character - 48)
                case 65...70: value = Int(character - 65) + 10
                case 97...102: value = Int(character - 97) + 10
                default: return
                }
                guard value < radix else { return }
                index += 1
            }
        }

        private mutating func name(from start: Int) {
            while let character = current, Self.isNamePart(character) { index += 1 }
            let word = source.substring(with: NSRange(location: start, length: index - start))
            let property = endsInPropertyColon()
            if property {
                append(.property, from: start)
            } else if !afterDot {
                if Self.workflowAPI.contains(word) { append(.workflow, from: start) }
                else if Self.literals.contains(word) { append(.literal, from: start) }
                else if Self.keywords.contains(word) { append(.keyword, from: start) }
            }
            expectsExpression = !property && !afterDot && Self.expressionKeywords.contains(word)
            afterDot = false
        }

        private func endsInPropertyColon() -> Bool {
            // A colon also occurs after a label. Both are good anchors for the reader.
            var lookahead = index
            while let character = unit(at: lookahead), character == 32 || character == 9 { lookahead += 1 }
            return unit(at: lookahead) == 58
        }

        private mutating func punctuation(_ character: UInt16) {
            let start = index
            index += 1
            if character == 46 && current == 46 && next == 46 {
                index += 2
                expectsExpression = true
                afterDot = false
                return
            }
            if (character == 43 || character == 45) && current == character {
                index += 1
                afterDot = false
                return
            }
            if case let .expression(braces) = templates.last {
                if character == 123 {
                    templates[templates.count - 1] = .expression(braces: braces + 1)
                } else if character == 125 {
                    if braces == 0 {
                        templates[templates.count - 1] = .text
                        append(.delimiter, from: start)
                    } else {
                        templates[templates.count - 1] = .expression(braces: braces - 1)
                    }
                }
            }
            afterDot = character == 46
            expectsExpression = !afterDot && character != 41 && character != 93 && character != 125
        }

        private mutating func append(_ kind: Kind, from start: Int) {
            guard index > start else { return }
            tokens.append(Token(kind: kind, range: NSRange(location: start, length: index - start)))
        }

        private static func isDecimal(_ character: UInt16) -> Bool { (48...57).contains(character) }

        private static func isNameStart(_ character: UInt16) -> Bool {
            (65...90).contains(character) || (97...122).contains(character) ||
                character == 95 || character == 36 || (character >= 128 && !isSpace(character))
        }

        private static func isNamePart(_ character: UInt16) -> Bool { isNameStart(character) || isDecimal(character) }

        private static func isNewline(_ character: UInt16) -> Bool {
            character == 10 || character == 13 || character == 0x2028 || character == 0x2029
        }

        private static func isSpace(_ character: UInt16) -> Bool {
            switch character {
            case 9...13, 32, 0x00a0, 0x1680, 0x2000...0x200a, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff: true
            default: false
            }
        }
    }
}
