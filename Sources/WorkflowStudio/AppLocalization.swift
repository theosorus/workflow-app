import Foundation

enum AppLocalization {
    enum Language: String, Codable, CaseIterable {
        case fr, en

        var locale: Locale { Locale(identifier: self == .fr ? "fr-FR" : "en-US") }
        var tag: String { rawValue.uppercased() }
    }

    enum Preference: String, Codable, CaseIterable {
        case system, fr, en

        var explicitLanguage: Language? { Language(rawValue: rawValue) }
    }

    private struct Catalog: Decodable {
        let strings: [String: Entry]
    }

    private struct Entry: Decodable {
        let localizations: [String: Localization]?
    }

    private struct Localization: Decodable {
        let stringUnit: StringUnit?
    }

    private struct StringUnit: Decodable {
        let value: String?
    }

    private static let lock = NSLock()
    private static var storedPreference: Preference = .system
    private static var resolvedLanguage: Language = .fr
    private static var loaded = false
    private static var entries: [String: [String: String]] = [:]
    private static var missingKeys: Set<String> = []
    private static var missingParameters: Set<String> = []

    static var preference: Preference { lock.withLock { storedPreference } }
    static var language: Language { lock.withLock { resolvedLanguage } }
    static var locale: Locale { language.locale }

    static func resolve(_ preference: Preference, preferredLanguages: [String]) -> Language {
        if let explicit = preference.explicitLanguage { return explicit }
        guard let first = preferredLanguages.first else { return .fr }
        let base = first.replacingOccurrences(of: "_", with: "-").split(separator: "-").first?.lowercased()
        if base == "en" { return .en }
        return .fr
    }

    static func configure(_ preference: Preference, preferredLanguages: [String] = Locale.preferredLanguages) {
        let resolved = resolve(preference, preferredLanguages: preferredLanguages)
        lock.withLock {
            storedPreference = preference
            resolvedLanguage = resolved
        }
    }

    static func text(_ key: String, _ arguments: String...) -> String {
        text(key, arguments)
    }

    static func text(_ key: String, _ arguments: [String]) -> String {
        let template = value(for: key, language: language) ?? value(for: key, language: .fr)
        if template == nil {
            _ = lock.withLock { missingKeys.insert(key) }
        }
        if let template { validateArguments(key, template, count: arguments.count) }
        return interpolate(template ?? key, arguments)
    }

    static func viewText(_ key: String, params: [String: String] = [:]) -> String {
        guard has(key, language: language) || has(key, language: .fr) else { return key }
        return text(key, params: params)
    }

    static func text(_ key: String, params: [String: String]) -> String {
        let template = value(for: key, language: language) ?? value(for: key, language: .fr)
        if template == nil {
            _ = lock.withLock { missingKeys.insert(key) }
        }
        if let template { validateParameters(key, template, params) }
        return params.reduce(template ?? key) { result, pair in
            result.replacingOccurrences(of: "{\(pair.key)}", with: pair.value)
        }
    }

    static func text(_ key: String, language: Language, params: [String: String] = [:]) -> String {
        let template = value(for: key, language: language) ?? value(for: key, language: .fr)
        if template == nil {
            _ = lock.withLock { missingKeys.insert(key) }
        }
        if let template { validateParameters(key, template, params) }
        return params.reduce(template ?? key) { result, pair in
            result.replacingOccurrences(of: "{\(pair.key)}", with: pair.value)
        }
    }

    static func plural(_ key: String, count: Int) -> String {
        plural(key, count: count, params: [:])
    }

    static func plural(_ key: String, count: Int, params: [String: String]) -> String {
        let one = language == .fr ? count == 0 || count == 1 : count == 1
        var values = params
        values["count"] = number(count)
        return text("\(key).\(one ? "one" : "other")", params: values)
    }

    static func parameters(_ params: [String: JSONValue]?) -> [String: String] {
        params?.mapValues(formatParameter) ?? [:]
    }

    static func appMessage(_ message: String, key: String? = nil, params: [String: String] = [:], origin: String? = nil) -> String {
        let resolved = key ?? ((has(message, language: language) || has(message, language: .fr)) ? message : nil)
        return runtimeMessage(code: nil, key: resolved, params: params.mapValues(JSONValue.text),
                              localizedMessage: nil, locale: nil, origin: origin, original: message)
    }

    static func catalogProblems() -> [String] {
        loadCatalogIfNeeded()
        return lock.withLock {
            guard !entries.isEmpty else { return ["Catalog Localizable.xcstrings introuvable"] }
            var problems: [String] = []
            for (key, localizations) in entries {
                guard let fr = localizations["fr"], let en = localizations["en"] else {
                    problems.append("Traduction fr/en manquante: \(key)")
                    continue
                }
                if fr.isEmpty || en.isEmpty { problems.append("Traduction vide: \(key)") }
                if placeholders(fr) != placeholders(en) { problems.append("Paramètres différents: \(key)") }
            }
            for missing in missingKeys {
                problems.append("Clé utilisée absente: \(missing)")
            }
            for missing in missingParameters {
                problems.append("Paramètre manquant: \(missing)")
            }
            return problems.sorted()
        }
    }

    static func number(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.locale = language.locale
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    static func number(_ value: Double, fractionDigits: Int = 0) -> String {
        let formatter = NumberFormatter()
        formatter.locale = language.locale
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = fractionDigits
        formatter.maximumFractionDigits = fractionDigits
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    static func date(_ value: Date, dateStyle: DateFormatter.Style = .long, timeStyle: DateFormatter.Style = .short) -> String {
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.dateStyle = dateStyle
        formatter.timeStyle = timeStyle
        return formatter.string(from: value)
    }

    static func original(_ message: String) -> String {
        guard !message.isEmpty else { return message }
        return message + "\n" + text("origin.untranslated")
    }

    static func runtimeMessage(code: String?, key: String?, params: [String: JSONValue]?, localizedMessage: String?,
                               locale: String?, origin: String?, original message: String) -> String {
        var values = parameters(params)
        let generic = code.map { "error.\($0)" }
        let external = origin == "harness" || origin == "script" || origin == "user"
        let keys = (external ? [generic] : [key, generic]).compactMap { $0 }
        if values["harness"] == nil, keys.contains(where: { key in
            value(for: key, language: language)?.contains("{harness}") == true
                || value(for: key, language: .fr)?.contains("{harness}") == true
        }) {
            values["harness"] = text("Le harnais")
        }
        var result: String?
        if let matched = keys.first(where: { has($0, language: language) }) {
            result = text(matched, params: values)
        } else if let localizedMessage, normalized(locale) == language.rawValue {
            result = localizedMessage
        } else if let matched = keys.first(where: { has($0, language: .fr) }) {
            result = text(matched, params: values)
        }
        guard var display = result else { return original(message) }
        if external, !message.isEmpty, message != display {
            let key = "origin.\(origin!)"
            let suffix = has(key, language: language)
                ? text(key, params: ["message": message])
                : text("origin.external", params: ["origin": origin!, "message": message])
            display += "\n" + suffix
        }
        return display
    }

    static func has(_ key: String, language: Language) -> Bool {
        value(for: key, language: language) != nil
    }

    private static func normalized(_ locale: String?) -> String? {
        locale?.replacingOccurrences(of: "_", with: "-").split(separator: "-").first?.lowercased()
    }

    private static func placeholderOccurrences(_ value: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"\{[A-Za-z0-9_.-]+\}|%(?:\d+\$)?@"#) else { return [] }
        let range = NSRange(value.startIndex..., in: value)
        return regex.matches(in: value, range: range).compactMap { match in
            Range(match.range, in: value).map { String(value[$0]) }
        }
    }

    private static func placeholders(_ value: String) -> [String] {
        placeholderOccurrences(value).sorted()
    }

    private static func validateParameters(_ key: String, _ template: String, _ params: [String: String]) {
        for placeholder in placeholderOccurrences(template) {
            if placeholder == "%@" || placeholder.contains("$@") {
                recordMissingParameter(key, placeholder)
            } else if placeholder.hasPrefix("{") {
                let name = String(placeholder.dropFirst().dropLast())
                if params[name] == nil { recordMissingParameter(key, placeholder) }
            }
        }
    }

    private static func validateArguments(_ key: String, _ template: String, count: Int) {
        var sequential = 1
        for placeholder in placeholderOccurrences(template) {
            if placeholder == "%@" {
                if sequential > count { recordMissingParameter(key, placeholder) }
                sequential += 1
            } else if placeholder.hasPrefix("%"), let number = Int(placeholder.dropFirst().dropLast(2)), number > count {
                recordMissingParameter(key, placeholder)
            }
        }
    }

    private static func recordMissingParameter(_ key: String, _ placeholder: String) {
        _ = lock.withLock { missingParameters.insert("\(key) \(placeholder)") }
    }

    private static func formatParameter(_ value: JSONValue) -> String {
        switch value {
        case .null: return text("value.null")
        case let .boolean(value): return text(value ? "value.true" : "value.false")
        case let .number(value): return number(value, fractionDigits: value.rounded() == value ? 0 : 2)
        case let .text(value): return value
        case .array, .object: return value.formatted
        }
    }

    private static func interpolate(_ template: String, _ arguments: [String]) -> String {
        var result = template
        for (index, argument) in arguments.enumerated() {
            result = result.replacingOccurrences(of: "%\(index + 1)$@", with: argument)
        }
        for argument in arguments {
            guard let range = result.range(of: "%@") else { break }
            result.replaceSubrange(range, with: argument)
        }
        return result
    }

    private static func value(for key: String, language: Language) -> String? {
        loadCatalogIfNeeded()
        return lock.withLock { entries[key]?[language.rawValue] }
    }

    private static func loadCatalogIfNeeded() {
        lock.lock()
        if loaded {
            lock.unlock()
            return
        }
        loaded = true
        let url = Bundle.main.url(forResource: "Localizable", withExtension: "xcstrings")
            ?? Bundle.module.url(forResource: "Localizable", withExtension: "xcstrings", subdirectory: "Resources")
        if let url, let data = try? Data(contentsOf: url), let catalog = try? JSONDecoder().decode(Catalog.self, from: data) {
            entries = catalog.strings.mapValues { entry in
                (entry.localizations ?? [:]).compactMapValues { $0.stringUnit?.value }
            }
        }
        lock.unlock()
    }
}
