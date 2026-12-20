import Darwin
import Foundation

struct StudioError: LocalizedError, Equatable {
    let message: String
    let line: Int?
    let needsRuntimeSetup: Bool
    let diagnostic: RuntimeError?
    let messageKey: String?
    let params: [String: String]
    let origin: String?
    let prefixKey: String?
    let prefixParams: [String: String]

    init(_ message: String, line: Int? = nil, needsRuntimeSetup: Bool = false, diagnostic: RuntimeError? = nil,
         key: String? = nil, params: [String: String] = [:], origin: String? = nil,
         prefixKey: String? = nil, prefixParams: [String: String] = [:]) {
        self.message = message
        self.line = line
        self.needsRuntimeSetup = needsRuntimeSetup
        self.diagnostic = diagnostic
        self.messageKey = key
        self.params = params
        self.origin = origin
        self.prefixKey = prefixKey
        self.prefixParams = prefixParams
    }
    init(_ diagnostic: RuntimeError) {
        self.init(diagnostic.description, line: diagnostic.issues?.compactMap(\.line).first, diagnostic: diagnostic)
    }
    init(cause: Error) {
        self = cause as? StudioError ?? StudioError(cause.localizedDescription, needsRuntimeSetup: cause is RuntimePathIssue)
    }

    var displayMessage: String {
        let message = diagnostic?.localizedDescription ?? AppLocalization.appMessage(message, key: messageKey, params: params, origin: origin)
        return prefixKey.map { AppLocalization.text($0, params: prefixParams) + message } ?? message
    }
    var errorDescription: String? { displayMessage }
}

struct RuntimeSettings: Codable, Hashable {
    /// Phoenix started on this Mac listens here (OTLP over HTTP and its interface).
    static let defaultTracesEndpoint = "http://127.0.0.1:6006"

    var cli = ""
    var node = ""
    /// Optional so settings saved by earlier versions still load.
    var tracesEnabled: Bool? = nil
    var tracesEndpoint: String? = nil

    var normalized: Self {
        let endpoint = tracesEndpoint?.trimmed
        return Self(cli: cli.trimmed, node: node.trimmed, tracesEnabled: tracesEnabled == true ? true : nil,
                    tracesEndpoint: endpoint?.isEmpty == false ? endpoint : nil)
    }

    /// Where dw sends traces (DW_TRACES_ENDPOINT), nil when they are off or the address is unusable.
    var tracesURL: URL? {
        guard tracesEnabled == true else { return nil }
        let text = tracesEndpoint?.trimmed.isEmpty == false ? tracesEndpoint!.trimmed : Self.defaultTracesEndpoint
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host?.isEmpty == false else { return nil }
        return url
    }
}

enum RuntimePathIssue: LocalizedError {
    case missingCLI, notExecutable, missingNode

    var title: String {
        switch self {
        case .missingCLI: AppLocalization.text("dw introuvable")
        case .notExecutable: AppLocalization.text("dw non exécutable")
        case .missingNode: AppLocalization.text("Node.js introuvable")
        }
    }

    var suggestion: String {
        switch self {
        case .missingCLI: AppLocalization.text("Choisis le fichier dw ou dist/cli.js dans le dossier du runtime.")
        case .notExecutable: AppLocalization.text("Choisis un fichier exécutable ou le script dist/cli.js.")
        case .missingNode: AppLocalization.text("Choisis l’exécutable node ou rétablis la détection automatique.")
        }
    }

    var errorDescription: String? { "\(title). \(suggestion)" }
}

/// Control commands and NDJSON events share the same versioned envelope.
/// Check it before interpreting a payload that may already have changed shape.
struct RuntimePayload<Value: Decodable>: Decodable {
    private enum Key: String, CodingKey { case version, seq }
    let value: Value
    let sequence: Int?

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Key.self)
        let version = try fields.decode(Int.self, forKey: .version)
        guard version == 1 else {
            throw StudioError("Format de dw incompatible (version {version}). Choisis un moteur compatible avec la version 1 dans Connexions.",
                              needsRuntimeSetup: true, key: "runtime.incompatibleVersion", params: ["version": String(version)])
        }
        sequence = try fields.decodeIfPresent(Int.self, forKey: .seq)
        value = try Value(from: decoder)
    }
}

struct RuntimeClient {
    let settings: RuntimeSettings
    let language: AppLocalization.Language
    let location: URL?
    private let environment: [String: String]

    /// Info.plist key that build-app.sh fills with the folder holding workflow-runtime,
    /// so an app installed outside the project, in /Applications, still finds its runtime.
    static let workspaceKey = "DWWorkspace"

    static func defaultRoots(bundle: Bundle = .main,
                             currentDirectory: String = FileManager.default.currentDirectoryPath) -> [URL] {
        var roots = [bundle.bundleURL, URL(fileURLWithPath: currentDirectory)]
        if let workspace = bundle.object(forInfoDictionaryKey: workspaceKey) as? String, workspace.hasPrefix("/") {
            roots.append(URL(fileURLWithPath: workspace, isDirectory: true))
        }
        return roots
    }

    init(settings: RuntimeSettings, language: AppLocalization.Language = AppLocalization.language,
         roots: [URL] = RuntimeClient.defaultRoots()) {
        let settings = settings.normalized
        self.settings = settings
        self.language = language
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: "DW_LANG")
        // The Connexions setting decides, not the environment the app was started from.
        environment.removeValue(forKey: "DW_TRACES_ENDPOINT")
        environment.removeValue(forKey: "DW_TRACES_SESSION")
        if let traces = settings.tracesURL { environment["DW_TRACES_ENDPOINT"] = traces.absoluteString }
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

    /// The harness command dw will find on the same search path.
    func executable(for harness: Harness) -> URL? {
        switch harness {
        case .fake: nil
        case .claude: Self.find("claude", path: environment["PATH"])
        case .codex: Self.find("codex", path: environment["PATH"])
        case .opencode: Self.find("opencode", path: environment["PATH"])
        }
    }

    var pathIssue: RuntimePathIssue? {
        guard let location else { return .missingCLI }
        if requiresNode { return nodeLocation == nil ? .missingNode : nil }
        return Self.executableFile(location) ? nil : .notExecutable
    }

    func start(_ arguments: [String], environment overrides: [String: String] = [:]) throws -> RuntimeJob {
        guard let location else { throw RuntimePathIssue.missingCLI }

        let process = Process()
        var localizedArguments = arguments
        var index = 0
        while index < localizedArguments.count {
            let argument = localizedArguments[index]
            if argument == "--lang" {
                localizedArguments.remove(at: index)
                if index < localizedArguments.count, !localizedArguments[index].hasPrefix("--") {
                    localizedArguments.remove(at: index)
                }
            } else if argument.hasPrefix("--lang=") {
                localizedArguments.remove(at: index)
            } else {
                index += 1
            }
        }
        localizedArguments.append(contentsOf: ["--lang", language.rawValue])
        process.environment = environment.merging(overrides) { _, override in override }
        process.environment?["DW_LANG"] = nil
        process.standardInput = FileHandle.nullDevice
        if requiresNode {
            guard let node = nodeLocation else { throw RuntimePathIssue.missingNode }
            process.executableURL = node
            process.arguments = [location.path] + localizedArguments
        } else {
            guard Self.executableFile(location) else { throw RuntimePathIssue.notExecutable }
            process.executableURL = location
            process.arguments = localizedArguments
        }
        return try RuntimeJob(process: process)
    }

    func json<T: Decodable>(_ type: T.Type, _ arguments: [String], environment: [String: String] = [:]) async throws -> T {
        try Task.checkCancellation()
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
                    throw StudioError(error)
                }
                throw StudioError(diagnostics.isEmpty ? "dw s’est arrêté avec le code \(status)." : diagnostics,
                                  needsRuntimeSetup: true, key: diagnostics.isEmpty ? "runtime.exitStatus" : nil,
                                  params: ["status": String(status)], origin: diagnostics.isEmpty ? nil : "runtime")
            }
            do {
                switch arguments.first {
                case "graph", "runs", "inspect", "models", "builder":
                    return try JSONDecoder().decode(RuntimePayload<T>.self, from: output).value
                default:
                    return try JSONDecoder().decode(type, from: output)
                }
            } catch let error as StudioError {
                throw error
            } catch {
                throw StudioError("Réponse de dw illisible. Vérifie le moteur dans Connexions, puis réessaie.",
                                  needsRuntimeSetup: true, key: "runtime.unreadableResponse")
            }
        } onCancel: {
            job.stop()
        }
    }

    /// One authoring turn. dw streams what the Builder does, then its reply.
    func builderTurn(_ arguments: [String], environment: [String: String],
                     harness: Harness, progress: @MainActor (BuilderEvent) -> Void) async throws -> BuilderReply {
        try Task.checkCancellation()
        let job = try start(["builder"] + arguments + ["--format", "ndjson"], environment: environment)
        return try await withTaskCancellationHandler {
            var final: Data?
            var diagnostics = ""
            var status: Int32 = -1
            for await record in job.records {
                switch record {
                case let .line(line):
                    let event: BuilderEvent
                    do { event = try JSONDecoder().decode(RuntimePayload<BuilderEvent>.self, from: line).value }
                    catch let error as StudioError {
                        // Another version of dw. Nothing that follows can be trusted.
                        job.stop()
                        throw error
                    } catch { continue }
                    if event.type == "builder.result" { final = line } else { await progress(event) }
                case let .diagnostics(message): diagnostics = message
                case let .exit(code): status = code
                }
            }
            try Task.checkCancellation()
            guard let final else {
                throw StudioError(diagnostics.isEmpty ? "dw s’est arrêté avant la réponse du Builder (code \(status))." : diagnostics,
                                  needsRuntimeSetup: true, key: diagnostics.isEmpty ? "runtime.builderNoAnswer" : nil,
                                  params: ["status": String(status)], origin: diagnostics.isEmpty ? nil : "runtime")
            }
            if let failure = try? JSONDecoder().decode(Failure.self, from: final), let error = failure.error {
                throw StudioError(error)
            }
            do { return try JSONDecoder().decode(RuntimePayload<BuilderReply>.self, from: final).value }
            catch let error as StudioError { throw error }
            catch { throw StudioError("Réponse de dw illisible. Vérifie le moteur dans Connexions, puis réessaie.",
                                      needsRuntimeSetup: true, key: "runtime.unreadableResponse") }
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

    private let stopGrace: DispatchTimeInterval
    private let stopLock = NSLock()
    private var stopping = false

    // dw can spend up to 15 seconds confirming the shutdown of its agents.
    init(process: Process, stopGrace: DispatchTimeInterval = .seconds(20)) throws {
        self.process = process
        self.stopGrace = stopGrace
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        let (records, continuation) = AsyncStream<Record>.makeStream()
        self.records = records
        let drains = DispatchGroup()
        // A descendant can keep stdout or stderr open long after dw has exited.
        // Wake both readers on process exit so they only finish the queued bytes.
        let exit = Pipe()
        drains.enter()
        process.terminationHandler = { _ in
            try? exit.fileHandleForWriting.close()
            drains.leave()
        }

        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            drains.leave()
            continuation.finish()
            throw StudioError("Impossible de lancer dw. {message}", needsRuntimeSetup: true,
                              key: "runtime.launchFailed", params: ["message": error.localizedDescription])
        }
        try? output.fileHandleForWriting.close()
        try? errors.fileHandleForWriting.close()

        DispatchQueue.global(qos: .userInitiated).async(group: drains) {
            var buffer = Data()
            Self.drain(output.fileHandleForReading, exit: exit.fileHandleForReading) { bytes in
                // Search only the new bytes, even for multi-megabyte results.
                var start = bytes.startIndex
                while let newline = bytes[start...].firstIndex(of: 10) {
                    buffer.append(bytes[start..<newline])
                    continuation.yield(.line(buffer))
                    buffer = Data()
                    start = newline + 1
                }
                buffer.append(bytes[start...])
            }
            if !buffer.isEmpty { continuation.yield(.line(buffer)) }
        }
        DispatchQueue.global(qos: .utility).async(group: drains) {
            var tail = Data()
            Self.drain(errors.fileHandleForReading, exit: exit.fileHandleForReading) { bytes in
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
        stopLock.withLock {
            guard !stopping, process.isRunning else { return }
            stopping = true
            process.terminate()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + stopGrace) { [weak process] in
                guard let process, process.isRunning, process.processIdentifier > 1 else { return }
                // Only our child, never the process group or a provider daemon.
                _ = Darwin.kill(process.processIdentifier, SIGKILL)
            }
        }
    }

    private static func drain(_ handle: FileHandle, exit: FileHandle, receive: (Data) -> Void) {
        defer { try? handle.close() }
        var descriptors = [handle, exit].map { pollfd(fd: $0.fileDescriptor, events: Int16(POLLIN), revents: 0) }
        while true {
            let ready = poll(&descriptors, 2, -1)
            if ready < 0, errno == EINTR { continue }
            guard ready > 0 else { return }
            guard descriptors[0].revents != 0 else { return }
            let bytes = handle.availableData
            guard !bytes.isEmpty else { return }
            receive(bytes)
        }
    }
}
