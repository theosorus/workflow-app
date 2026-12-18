import Darwin
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    FileHandle.standardError.write(Data("Usage: ExportLocalization.swift catalog.xcstrings output-directory\n".utf8))
    exit(2)
}

let input = URL(fileURLWithPath: arguments[1])
let output = URL(fileURLWithPath: arguments[2], isDirectory: true)
let files = FileManager.default

func escaped(_ value: String) -> String {
    value.replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
        .replacingOccurrences(of: "\n", with: "\\n")
        .replacingOccurrences(of: "\r", with: "\\r")
        .replacingOccurrences(of: "\t", with: "\\t")
}

func placeholders(_ value: String) -> [String] {
    guard let regex = try? NSRegularExpression(pattern: #"\{([A-Za-z0-9_.-]+)\}"#) else { return [] }
    let range = NSRange(value.startIndex..., in: value)
    return regex.matches(in: value, range: range).compactMap { match in
        guard let range = Range(match.range(at: 1), in: value) else { return nil }
        return String(value[range])
    }
}

func nativeEntry(key: String, value: String) -> (String, String)? {
    let names = placeholders(key)
    guard !names.isEmpty else { return nil }
    var nativeKey = key
    var nativeValue = value
    for name in names {
        nativeKey = nativeKey.replacingOccurrences(of: "{\(name)}", with: "%@")
    }
    for (index, name) in names.enumerated() {
        nativeValue = nativeValue.replacingOccurrences(of: "{\(name)}", with: "%\(index + 1)$@")
    }
    return (nativeKey, nativeValue)
}

do {
    let data = try Data(contentsOf: input)
    let object = try JSONSerialization.jsonObject(with: data)
    guard let root = object as? [String: Any], let strings = root["strings"] as? [String: Any] else {
        throw NSError(domain: "Localization", code: 1, userInfo: [NSLocalizedDescriptionKey: "Catalogue invalide"])
    }
    try files.createDirectory(at: output, withIntermediateDirectories: true)
    var catalogs: [String: [String: String]] = [:]
    let staticKeys = Set(strings.keys)
    for language in ["fr", "en"] {
        var values: [String: String] = [:]
        for (key, rawEntry) in strings {
            guard let entry = rawEntry as? [String: Any], let localizations = entry["localizations"] as? [String: Any] else {
                throw NSError(domain: "Localization", code: 2, userInfo: [NSLocalizedDescriptionKey: "Entrée invalide: \(key)"])
            }
            var translated: [String: String] = [:]
            for locale in ["fr", "en"] {
                guard let localization = localizations[locale] as? [String: Any],
                      let unit = localization["stringUnit"] as? [String: Any],
                      let value = unit["value"] as? String, !value.isEmpty else {
                    throw NSError(domain: "Localization", code: 3, userInfo: [NSLocalizedDescriptionKey: "Traduction \(locale) manquante: \(key)"])
                }
                translated[locale] = value
            }
            guard placeholders(translated["fr"]!).sorted() == placeholders(translated["en"]!).sorted() else {
                throw NSError(domain: "Localization", code: 4, userInfo: [NSLocalizedDescriptionKey: "Paramètres différents: \(key)"])
            }
            values[key] = translated[language]!
            if let native = nativeEntry(key: key, value: translated[language]!), !staticKeys.contains(native.0) {
                values[native.0] = native.1
            }
        }
        catalogs[language] = values
    }
    for (language, values) in catalogs {
        let directory = output.appendingPathComponent("\(language).lproj", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let content = values.sorted { $0.key < $1.key }.map { key, value in
            "\"\(escaped(key))\" = \"\(escaped(value))\";\n"
        }.joined()
        try Data(content.utf8).write(to: directory.appendingPathComponent("Localizable.strings"))
    }
    let copied = output.appendingPathComponent("Localizable.xcstrings")
    if files.fileExists(atPath: copied.path) { try files.removeItem(at: copied) }
    try files.copyItem(at: input, to: copied)
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
