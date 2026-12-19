import Darwin
import Foundation

enum ScriptFileIssue: Error {
    case modified, missing, unreadable, invalidEncoding

    var title: String {
        let key = switch self {
        case .modified: "Ce fichier a changé sur le disque"
        case .missing: "Le fichier a été déplacé ou supprimé"
        case .unreadable: "Impossible de lire le fichier"
        case .invalidEncoding: "Le fichier n’est plus encodé en UTF-8"
        }
        return AppLocalization.text(key)
    }

    func message(for file: WorkflowFile) -> String {
        error(for: file).displayMessage
    }

    func error(for file: WorkflowFile) -> StudioError {
        let name = file.url.lastPathComponent
        let key = switch self {
        case .modified: "script.modified"
        case .missing: "script.missing"
        case .unreadable: "script.unreadable"
        case .invalidEncoding: "script.invalidEncoding"
        }
        return StudioError(key, key: key, params: ["name": name])
    }
}

struct ScriptFile {
    let data: Data
    let text: String

    init(at url: URL) throws {
        let bytes: Data
        do {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw ScriptFileIssue.unreadable
            }
            bytes = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            throw ScriptFileIssue.missing
        } catch {
            throw ScriptFileIssue.unreadable
        }
        guard let text = String(data: bytes, encoding: .utf8) else { throw ScriptFileIssue.invalidEncoding }
        self.data = bytes
        self.text = text
    }
}

/// Keep an eye on the open document, including replacement via atomic writes.
/// If the path vanishes, its parent can notify us when it becomes available again.
@MainActor
final class ScriptFileObserver {
    private var source: DispatchSourceFileSystemObject?
    private var pending: Task<Void, Never>?

    func watch(_ url: URL, onChange: @escaping @MainActor () -> Void) {
        stop()
        var descriptor = Darwin.open(url.path, O_EVTONLY | O_CLOEXEC)
        if descriptor == -1 { descriptor = Darwin.open(url.deletingLastPathComponent().path, O_EVTONLY | O_CLOEXEC) }
        guard descriptor != -1 else { return }
        let handle = descriptor
        let changes = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: handle, eventMask: [.delete, .write, .rename, .attrib, .revoke], queue: .main
        )
        changes.setCancelHandler { Darwin.close(handle) }
        changes.setEventHandler { [weak self] in
            guard let self else { return }
            pending?.cancel()
            pending = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.pending = nil
                self.watch(url, onChange: onChange)
                onChange()
            }
        }
        source = changes
        changes.resume()
    }

    func stop() {
        source?.cancel()
        source = nil
        pending?.cancel()
        pending = nil
    }

    deinit {
        source?.cancel()
        pending?.cancel()
    }
}
