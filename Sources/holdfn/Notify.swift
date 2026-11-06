import AppKit
import Foundation
import UserNotifications

/// User-visible notification.
///
/// A notification carries the icon of whatever posted it, so this is entirely
/// about identity. UserNotifications posts as holdfn and shows holdfn's own icon;
/// the AppleScript fallback posts as Script Editor and shows its icon — the
/// blank badge that kept turning up.
enum Notifications {
    /// A real .app, not the bare binary.
    ///
    /// Deliberately not `Bundle.main.bundleIdentifier != nil`, which was the
    /// old test and is always true here: holdfn embeds its Info.plist into the
    /// executable via -sectcreate, so `Bundle.main` reports an identifier even
    /// for the loose binary. Launch Services does not agree, and Launch
    /// Services is who UserNotifications asks.
    static var isBundled: Bool { Bundle.main.bundlePath.hasSuffix(".app") }

    /// Presents banners while holdfn is running. Without a delegate returning
    /// `.banner`, a notification posted by the running app is handed to
    /// Notification Center and never shown, which looks exactly like not
    /// posting at all.
    /// Stateless, and every method is a pure answer to the system, so shared
    /// use across threads is safe by construction rather than by locking.
    private final class Presenter: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable
    {
        func userNotificationCenter(
            _ center: UNUserNotificationCenter,
            willPresent notification: UNNotification
        ) async -> UNNotificationPresentationOptions {
            [.banner, .sound]
        }

        /// A button on a notification. The handler is the app's, on the main actor.
        func userNotificationCenter(
            _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
        ) async {
            let action = response.actionIdentifier
            await MainActor.run { Notifications.onAction?(action) }
        }
    }

    private static let presenter = Presenter()

    /// "Open Mic Check", on every failed-take notification (`Health.takeFailedCategory`).
    static let openMicCheckAction = "holdfn.open-mic-check"

    /// Set by the daemon: what a notification's button does.
    @MainActor static var onAction: ((String) -> Void)?

    private static var categories: Set<UNNotificationCategory> {
        [UNNotificationCategory(
            identifier: Health.takeFailedCategory,
            actions: [UNNotificationAction(
                identifier: openMicCheckAction, title: "Open Mic Check", options: [.foreground])],
            intentIdentifiers: [])]
    }

    /// Whether the system actually let us in. Read on every post, written from
    /// the authorization callback, so it lives behind a lock.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var granted = false
    /// Whether macOS has answered at all. Until it has, an alert is held
    /// rather than posted into nothing (`Health.holdAlerts`).
    nonisolated(unsafe) private static var decided = false

    static var isAuthorized: Bool {
        lock.lock()
        defer { lock.unlock() }
        return granted
    }

    /// The app bundle is waiting on the person's answer. Never true for the
    /// bare binary, which has nobody to ask.
    static var isUndecided: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isBundled && !decided
    }

    private static func setAuthorized(_ value: Bool, decided answered: Bool = true) {
        lock.lock()
        granted = value
        decided = answered
        lock.unlock()
    }

    /// Ask once, at startup, and say what happened.
    ///
    /// The old code requested authorization inside every post, on a background
    /// thread, and quietly fell back to AppleScript whenever the answer was
    /// anything but yes. An unanswered request is not a denial — but it took
    /// the same branch, so every notification came out wearing Script Editor's
    /// icon and nothing ever said why.
    ///
    /// `onDecided` runs on the main actor once the answer is in, which is when
    /// held alerts can go out.
    static func prepare(onDecided: @escaping @MainActor @Sendable () -> Void = {}) {
        guard isBundled else {
            FileHandle.standardError.write(Data(
                "notifications: running outside the app bundle — alerts will use the generic script icon\n"
                    .utf8))
            return
        }
        // After the run loop is going, not before. UNUserNotificationCenter
        // answers "Notifications are not allowed for this application" when it
        // is asked by an app that has not finished launching — which is what
        // it did here, because this used to be called on the line above
        // NSApplication.run().
        DispatchQueue.main.async {
            let center = UNUserNotificationCenter.current()
            center.delegate = presenter
            center.setNotificationCategories(categories)
            center.requestAuthorization(options: [.alert, .sound]) { ok, error in
                setAuthorized(ok)
                Task { @MainActor in onDecided() }
                if let error {
                    // "Notifications are not allowed for this application" is
                    // what a refusal looks like from here, and it is the
                    // common case — so say where to change it rather than
                    // leaving a sentence nobody can act on.
                    FileHandle.standardError.write(Data(
                        "notifications: \(error.localizedDescription) — System Settings → Notifications → HoldFn. The menu and any ntfy push still carry alerts.\n"
                            .utf8))
                } else if !ok {
                    FileHandle.standardError.write(Data(
                        "notifications: not allowed — System Settings → Notifications → HoldFn\n".utf8
                    ))
                }
            }
        }
    }

    /// The same request, synchronously, for the CLI — which has no run loop
    /// for `prepare()` to defer onto and exits before any callback could fire.
    /// Semaphores here for the same reason they are elsewhere in this
    /// codebase: see RunBlocking.swift.
    @discardableResult
    static func prepareBlocking() -> Bool {
        guard isBundled else { return false }
        let center = UNUserNotificationCenter.current()
        center.delegate = presenter
        let done = DispatchSemaphore(value: 0)
        let box = Box<Bool>(false)
        center.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            box.value = ok
            done.signal()
        }
        done.wait()
        setAuthorized(box.value)
        return box.value
    }

    /// Read the system's answer without asking for anything, synchronously.
    static func statusBlocking() -> UNAuthorizationStatus {
        guard isBundled else { return .notDetermined }
        let done = DispatchSemaphore(value: 0)
        let box = Box<UNAuthorizationStatus>(.notDetermined)
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            box.value = settings.authorizationStatus
            done.signal()
        }
        done.wait()
        return box.value
    }

    /// Post and wait for the system to take it. Without the wait the CLI is
    /// gone before the request is delivered and nothing ever appears.
    static func postBlocking(title: String, body: String) -> Error? {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let done = DispatchSemaphore(value: 0)
        let box = Box<Error?>(nil)
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        ) { error in
            box.value = error
            done.signal()
        }
        done.wait()
        return box.value
    }

    /// Somewhere for a callback to put its answer that Swift 6 will allow a
    /// @Sendable closure to write to.
    private final class Box<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }

    /// Re-read the system's answer. Authorization can be switched on or off
    /// in System Settings at any time, so the startup result goes stale.
    /// `onDecided` runs on the main actor when this read is what settled it —
    /// the answer given in System Settings rather than in the prompt.
    static func refresh(onDecided: @escaping @MainActor @Sendable () -> Void = {}) {
        guard isBundled else { return }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let wasUndecided = isUndecided
            let status = settings.authorizationStatus
            setAuthorized(status == .authorized, decided: status != .notDetermined)
            if wasUndecided, status != .notDetermined { Task { @MainActor in onDecided() } }
        }
    }

    /// Current authorization, for diagnostics.
    static func status(_ completion: @escaping @Sendable (UNAuthorizationStatus) -> Void) {
        guard isBundled else { return completion(.notDetermined) }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            completion(settings.authorizationStatus)
        }
    }

    static func name(of status: UNAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "not determined"
        case .denied: return "denied"
        case .authorized: return "authorized"
        case .provisional: return "provisional"
        case .ephemeral: return "ephemeral"
        @unknown default: return "unknown"
        }
    }
}

func notifyUser(title: String, body: String, category: String? = nil) {
    // The bare binary has no identity to ask permission for, so it borrows
    // osascript's. The app never does: an undecided or refused permission is
    // an answer to respect, not a reason to post as Script Editor — which is
    // what put blank-icon banners over the welcome window before anyone had
    // been asked anything. Health holds alerts until the answer is in, and
    // the menu and the ntfy push carry them either way.
    guard Notifications.isBundled else {
        notifyViaAppleScript(title: title, body: body)
        return
    }
    guard Notifications.isAuthorized else {
        logStamped("notification not posted (notifications are off for HoldFn): \(title)")
        return
    }
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    if let category { content.categoryIdentifier = category }
    UNUserNotificationCenter.current().add(
        UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
    ) { error in
        if let error {
            logStamped("notification failed (\(error.localizedDescription)): \(title)")
        }
    }
}

/// Keeps notifications working for a terminal-launched holdfn. The icon is
/// osascript's rather than ours, which is the cost of having no bundle.
private func notifyViaAppleScript(title: String, body: String) {
    func quoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
    let script = "display notification \(quoted(body)) with title \(quoted(title))"
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    task.arguments = ["-e", script]
    try? task.run()
}

/// The fallback, reachable by name for `notify --test`, which needs to post one
/// deliberately rather than as a consequence of failure.
func notifyViaAppleScriptForTest() {
    notifyViaAppleScript(title: "HoldFn — test", body: "Fallback notification.")
}
