import CryptoKit
import Foundation

enum LocalStorage {
    static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func write<Value: Encodable>(_ value: Value, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

/// Protect an unreadable local archive on its first subsequent save. Merely
/// opening the app should never alter it or create another recovery copy.
@MainActor
final class StudioArchive<Value: Codable> {
    private let url: URL
    private var needsRecovery = false

    init(directory: URL, filename: String) {
        url = directory.appendingPathComponent(filename)
    }

    func load() throws -> Value? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let value = try JSONDecoder().decode(Value.self, from: Data(contentsOf: url))
            needsRecovery = false
            return value
        } catch {
            needsRecovery = true
            let directory = url.deletingLastPathComponent().appendingPathComponent("Recovery")
            throw StudioError("Impossible de lire {file}. Avant le prochain enregistrement, l’original sera conservé dans {directory}.",
                              key: "archive.unreadable", params: [
                "file": url.lastPathComponent,
                "directory": directory.path,
            ])
        }
    }

    func save(_ value: Value) throws {
        if needsRecovery {
            let recovery = url.deletingLastPathComponent().appendingPathComponent("Recovery", isDirectory: true)
            let name = url.deletingPathExtension().lastPathComponent
            let copy = recovery.appendingPathComponent("\(name)-\(UUID().uuidString).json")
            do {
                let data = try Data(contentsOf: url)
                try FileManager.default.createDirectory(at: recovery, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                try data.write(to: copy, options: .withoutOverwriting)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
                needsRecovery = false
            } catch {
                throw StudioError("Copie de récupération impossible. {file} est intact. Les changements restent en mémoire.",
                                  key: "archive.recoveryFailed", params: [
                    "file": url.lastPathComponent,
                ])
            }
        }
        try LocalStorage.write(value, to: url)
    }
}
