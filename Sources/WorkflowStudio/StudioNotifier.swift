import AppKit
import UserNotifications

/// Runs and Builder turns take minutes. Tell the user when to come back, and
/// only when they are doing something else.
@MainActor
enum StudioNotifier {
    private static var available: Bool { Bundle.main.bundleURL.pathExtension == "app" && !NSApplication.shared.isActive }

    static func finished(_ run: LiveRun) {
        let body = switch run.status {
        case "completed": AppLocalization.text("Terminé. Le résultat est prêt.")
        case "aborted": AppLocalization.text("Exécution arrêtée.")
        case "partial": AppLocalization.text("Terminé avec un résultat partiel.")
        default: run.displayError ?? AppLocalization.text("L’exécution a échoué.")
        }
        post(title: run.workflow, body: body)
    }

    static func builderReplied(title: String, proposal: Bool) {
        let body = proposal
            ? AppLocalization.text("notification.proposalReady", params: ["title": title])
            : AppLocalization.text("notification.builderWaiting", params: ["title": title])
        post(title: "Builder", body: body)
    }

    private static func post(title: String, body: String) {
        guard available else { return }
        NSApplication.shared.requestUserAttention(.informationalRequest)
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = String(body.prefix(180))
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }
}
