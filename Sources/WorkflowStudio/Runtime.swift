import Foundation

struct StudioError: LocalizedError {
    let message: String
    let line: Int?
    init(_ message: String, line: Int? = nil) {
        self.message = message
        self.line = line
    }
    var errorDescription: String? { message }
}

struct RuntimeSettings: Codable, Hashable {
    var cli = ""
    var node = ""

    var normalized: Self {
        Self(cli: cli.trimmed, node: node.trimmed)
    }
}

enum RuntimePathIssue: LocalizedError {
    case missingCLI, notExecutable, missingNode

    var title: String {
        switch self {
        case .missingCLI: "dw introuvable"
        case .notExecutable: "dw non exécutable"
        case .missingNode: "Node.js introuvable"
        }
    }

    var suggestion: String {
        switch self {
        case .missingCLI: "Choisis le fichier dw ou dist/cli.js dans le dossier du runtime."
        case .notExecutable: "Choisis un fichier exécutable ou le script dist/cli.js."
        case .missingNode: "Choisis l’exécutable node ou rétablis la détection automatique."
        }
    }

    var errorDescription: String? { "\(title). \(suggestion)" }
}

struct RuntimeClient {
    let settings: RuntimeSettings
    let location: URL?
    private let environment: [String: String]

    init(settings: RuntimeSettings, roots: [URL] = [Bundle.main.bundleURL, URL(fileURLWithPath: FileManager.default.currentDirectoryPath)]) {
        let settings = settings.normalized
        self.settings = settings
        var environment = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let paths = [environment["PATH"], "/opt/homebrew/bin", "/usr/local/bin", home + "/.local/bin",
                     home + "/.volta/bin", home + "/.asdf/shims", "/usr/bin", "/bin"].compactMap { $0 }
        environment["PATH"] = paths.joined(separator: ":")
        environment["NO_COLOR"] = "1"
        self.environment = environment

        let explicit = settings.cli.isEmpty ? environment["WORKFLOW_DW"] : settings.cli
        if let explicit, !explicit.isEmpty {
            let url = URL(fileURLWithPath: NSString(string: explicit).expandingTildeInPath)
            self.location = Self.readableFile(url) ? url : nil
        } else {
            self.location = roots.lazy
                .flatMap { root in sequence(first: root.standardizedFileURL, next: Self.parent).prefix(8) }
                .map { $0.appendingPathComponent("workflow-runtime/dist/cli.js") }
                .first(where: Self.readableFile)
                ?? Self.find("dw", path: environment["PATH"])
        }
    }

    private var requiresNode: Bool {
        location?.pathExtension == "js" || location?.pathExtension == "mjs" || !settings.node.isEmpty
    }

    var nodeLocation: URL? {
        if settings.node.isEmpty { return Self.find("node", path: environment["PATH"]) }
        let url = URL(fileURLWithPath: NSString(string: settings.node).expandingTildeInPath)
        return Self.executableFile(url) ? url : nil
    }

    var pathIssue: RuntimePathIssue? {
        guard let location else { return .missingCLI }
        if requiresNode { return nodeLocation == nil ? .missingNode : nil }
        return Self.executableFile(location) ? nil : .notExecutable
    }

    func start(_ arguments: [String], environment overrides: [String: String] = [:]) throws -> RuntimeJob {
        guard let location else { throw RuntimePathIssue.missingCLI }

        let process = Process()
        process.environment = environment.merging(overrides) { _, override in override }
        process.standardInput = FileHandle.nullDevice
        if requiresNode {
            guard let node = nodeLocation else { throw RuntimePathIssue.missingNode }
            process.executableURL = node
            process.arguments = [location.path] + arguments
        } else {
            guard Self.executableFile(location) else { throw RuntimePathIssue.notExecutable }
            process.executableURL = location
            process.arguments = arguments
        }
        return try RuntimeJob(process: process)
    }

    func json<T: Decodable>(_ type: T.Type, _ arguments: [String], environment: [String: String] = [:]) async throws -> T {
        let job = try start(arguments + ["--format", "json"], environment: environment)
        return try await withTaskCancellationHandler {
            var output = Data()
            var diagnostics = ""
            var status: Int32 = -1
            for await record in job.records {
                switch record {
                case let .line(line):
                    output.append(line)
                    output.append(10)
                case let .diagnostics(message): diagnostics = message
                case let .exit(code): status = code
                }
            }
            try Task.checkCancellation()
            if status != 0 {
                if let failure = try? JSONDecoder().decode(Failure.self, from: output), let error = failure.error {
                    throw StudioError(error.description, line: error.issues?.compactMap(\.line).first)
                }
                throw StudioError(diagnostics.isEmpty ? "dw s’est arrêté avec le code \(status)." : diagnostics)
            }
            do {
                return try JSONDecoder().decode(type, from: output)
            } catch {
                throw StudioError("La réponse de dw est incompatible avec l’application. Recompile le runtime du projet.")
            }
        } onCancel: {
            job.stop()
        }
    }

    private static func readableFile(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && !directory.boolValue
            && FileManager.default.isReadableFile(atPath: url.path)
    }

    private static func executableFile(_ url: URL) -> Bool {
        readableFile(url) && FileManager.default.isExecutableFile(atPath: url.path)
    }

    private static func find(_ command: String, path: String?) -> URL? {
        path?.split(separator: ":").lazy
            .map { URL(fileURLWithPath: String($0)).appendingPathComponent(command) }
            .first(where: Self.executableFile)
    }

    private static func parent(_ url: URL) -> URL? {
        let parent = url.deletingLastPathComponent()
        return parent.path == url.path ? nil : parent
    }

    func graph(of source: String, filename: String = "workflow.js") async throws -> WorkflowGraph {
        try await withTemporaryFile(filename, contents: Data(source.utf8)) { path in
            var graph = try await json(WorkflowGraph.self, ["graph", path.path])
            guard graph.version == 1 else { throw StudioError("Cette version du graphe demande une mise à jour de l’application.") }
            graph.source = source
            return graph
        }
    }
}

func withTemporaryFile<T>(_ name: String, contents: Data, use: (URL) async throws -> T) async throws -> T {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent(name)
    try contents.write(to: file)
    return try await use(file)
}

final class RuntimeJob: @unchecked Sendable {
    enum Record: Sendable {
        case line(Data)
        case diagnostics(String)
        case exit(Int32)
    }

    let records: AsyncStream<Record>
    private let process: Process

    init(process: Process) throws {
        self.process = process
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        let (records, continuation) = AsyncStream<Record>.makeStream()
        self.records = records
        let drains = DispatchGroup()
        drains.enter()
        process.terminationHandler = { _ in drains.leave() }

        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            drains.leave()
            continuation.finish()
            throw StudioError("Impossible de lancer dw. \(error.localizedDescription)")
        }
        try? output.fileHandleForWriting.close()
        try? errors.fileHandleForWriting.close()

        DispatchQueue.global(qos: .userInitiated).async(group: drains) {
            var buffer = Data()
            Self.drain(output.fileHandleForReading) { bytes in
                buffer.append(bytes)
                var start = buffer.startIndex
                while let newline = buffer[start...].firstIndex(of: 10) {
                    continuation.yield(.line(buffer.subdata(in: start..<newline)))
                    start = newline + 1
                }
                if start > buffer.startIndex { buffer.removeSubrange(..<start) }
            }
            if !buffer.isEmpty { continuation.yield(.line(buffer)) }
        }
        DispatchQueue.global(qos: .utility).async(group: drains) {
            var tail = Data()
            Self.drain(errors.fileHandleForReading) { bytes in
                tail.append(bytes)
                if tail.count > 65_536 { tail.removeFirst(tail.count - 65_536) }
            }
            let message = String(decoding: tail, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !message.isEmpty { continuation.yield(.diagnostics(message)) }
        }
        drains.notify(queue: .global(qos: .utility)) {
            continuation.yield(.exit(process.terminationStatus))
            continuation.finish()
        }
    }

    func stop() {
        if process.isRunning { process.terminate() }
    }

    private static func drain(_ handle: FileHandle, receive: (Data) -> Void) {
        while true {
            let bytes = handle.availableData
            guard !bytes.isEmpty else { return }
            receive(bytes)
        }
    }
}
