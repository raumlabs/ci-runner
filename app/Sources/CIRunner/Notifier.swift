import AppKit
import RunnerCore
import UserNotifications

/// Notifications for finished and failed jobs and for setup that needs the person, each as the
/// settings allow. Clicking a job's notification opens its run on GitHub; a failed job's also offers
/// "Try Again".
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private var lastJobEnd: TimeInterval?
    private var askedForPermission = false
    private var attentionShown = false
    var onAction: ((MenuAction) -> Void)?

    static let failedCategory = "job-failed"
    static let retryAction = "retry"

    override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
        registerCategories()
    }

    /// The buttons, in the language chosen now. Called again when the language changes.
    func registerCategories() {
        let retry = UNNotificationAction(identifier: Self.retryAction, title: L.tryAgain, options: [])
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: Self.failedCategory, actions: [retry], intentIdentifiers: [], options: []),
        ])
    }

    func jobs(_ recent: [JobRecord]) {
        guard let newest = recent.first else { return }
        guard let last = lastJobEnd else { lastJobEnd = newest.ended; return }
        let fresh = recent.filter { $0.ended > last }
        lastJobEnd = max(last, newest.ended)
        for job in fresh.reversed() {
            if job.failed, Prefs.d.bool(forKey: Prefs.notifyFailed) {
                var info: [String: Any] = ["url": job.url, "repo": job.repo]
                if let run = job.runID { info["run"] = run }
                post(job.title, L.failed, info: info, category: job.runID == nil ? nil : Self.failedCategory)
            } else if job.succeeded, Prefs.d.bool(forKey: Prefs.notifyDone) {
                post(job.title, L.finishedIn(Format.duration(job.ended - job.started)), info: ["url": job.url], category: nil)
            }
        }
    }

    func attention(_ needed: Bool, _ text: String) {
        if !needed { attentionShown = false; return }
        guard !attentionShown, Prefs.d.bool(forKey: Prefs.notifyAttention) else { return }
        attentionShown = true
        post("ci-runner", text, info: [:], category: nil)
    }

    /// A note from the app itself, such as an update it installed.
    func note(_ text: String) {
        post("ci-runner", text, info: [:], category: nil)
    }

    private func post(_ title: String, _ body: String, info: [String: Any], category: String?) {
        let center = UNUserNotificationCenter.current()
        let send = {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.userInfo = info
            if let category { content.categoryIdentifier = category }
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
        if askedForPermission { send(); return }
        askedForPermission = true
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in if granted { send() } }
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let url = info["url"] as? String ?? ""
        let repo = info["repo"] as? String ?? ""
        let run = info["run"] as? Int
        let action = response.actionIdentifier
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if action == Self.retryAction, let run {
                    self.onAction?(.rerun(repo: repo, runID: run, url: url))
                } else if !url.isEmpty {
                    self.onAction?(.open(url))
                }
            }
        }
        completionHandler()
    }
}
