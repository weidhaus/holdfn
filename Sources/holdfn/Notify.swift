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

        /// A button on a notification, or the notification itself clicked
        /// (`UNNotificationDefaultActionIdentifier`), with the category it was
        /// posted in. The handler is the app's, on the main actor.
        func userNotificationCenter(
            _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
        ) async {
            let action = response.actionIdentifier
            let category = response.notification.request.content.categoryIdentifier
            await MainActor.run { Notifications.onAction?(action, category) }
        }
    }

    private static let presenter = Presenter()

    /// "Open Mic Check", on every failed-take notification (`Health.takeFailedCategory`).
    static let openMicCheckAction = "holdfn.open-mic-check"

    /// "HoldFn 1.2.18 is available": clicked, Sparkle's update window.
    static let updateCategory = "holdfn.update"
    /// "HoldFn couldn't install 1.2.18": clicked, the download.
    static let updateFailedCategory = "holdfn.update-failed"

    /// Set by the daemon: what a notification's button, or a click on it,
    /// does — the action, then the category.
    @MainActor static var onAction: ((String, String) -> Void)?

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
                        "notifications: \(error.localizedDescription) — System Settings → Notifications → HoldFn. The menu still carries alerts.\n"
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

    /// Take a problem's banner back: from Notification Center, and from
    /// the banners waiting for a take's microphone to close.
    static func withdraw(_ id: String) {
        Banners.drop(id)
        guard isBundled else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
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

/// `duringTake` posts it even while a take's microphone is open, which
/// otherwise holds it (`Banners`). `id`, a problem's, makes it the one
/// notification for that problem: it replaces the last, and
/// `Notifications.withdraw` takes it back. Without one, each is its own.
func notifyUser(title: String, body: String, category: String? = nil, duringTake: Bool = false, id: String? = nil) {
    let banner = BannerHold.Banner(title: title, body: body, category: category, id: id)
    guard duringTake || !Banners.wait(banner) else {
        logStamped("notification held until the take's microphone closes: \(title)")
        return
    }
    postBanner(banner)
}

private func postBanner(_ banner: BannerHold.Banner) {
    let (title, body, category) = (banner.title, banner.body, banner.category)
    // The bare binary has no identity to ask permission for, so it borrows
    // osascript's. The app never does: an undecided or refused permission is
    // an answer to respect, not a reason to post as Script Editor — which is
    // what put blank-icon banners over the welcome window before anyone had
    // been asked anything. Health holds alerts until the answer is in, and
    // the menu carries them either way.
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
    if let id = banner.id { content.threadIdentifier = id }
    UNUserNotificationCenter.current().add(
        UNNotificationRequest(identifier: banner.id ?? UUID().uuidString, content: content, trigger: nil)
    ) { error in
        if let error {
            logStamped("notification failed (\(error.localizedDescription)): \(title)")
        }
    }
}

/// Banners wait while a take's microphone is open. VoiceOver reads a banner
/// aloud, into the take — and a long hands-free take is just where the
/// minute's checks, an earlier take's failure or Sparkle's update notice
/// land. Posted once the microphone closes, or after `longest` whatever:
/// nothing is held for good. The menu row is not held. Pure, so `selftest`
/// can drive it; `Banners` keeps the one in use.
struct BannerHold {
    struct Banner: Equatable, Sendable {
        let title: String
        let body: String
        let category: String?
        var id: String?
    }

    /// Longer than nearly any take, short enough that a problem raised in
    /// one is still news.
    static let longest: TimeInterval = 5 * 60

    private(set) var held: [Banner] = []
    private var since: TimeInterval?

    /// True when `banner` is to wait: the mic is open — or others are
    /// waiting still, and it goes after them.
    mutating func hold(_ banner: Banner, micOpen: Bool, now: TimeInterval) -> Bool {
        guard micOpen || !held.isEmpty else { return false }
        if held.isEmpty { since = now }
        held.append(banner)
        return true
    }

    /// What may go now, oldest first: all of it, once the mic has closed or
    /// the first has waited `longest`.
    mutating func release(micOpen: Bool, now: TimeInterval) -> [Banner] {
        guard let since, !micOpen || now - since >= Self.longest else { return [] }
        defer {
            held = []
            self.since = nil
        }
        return held
    }

    /// Its problem cleared before the take did: it is not news any more.
    mutating func drop(_ id: String) {
        held.removeAll { $0.id == id }
        if held.isEmpty { since = nil }
    }
}

/// The banners held for the take's microphone (`BannerHold`), looked at
/// twice a second while any are.
enum Banners {
    /// A take's microphone is open. Set by the daemon.
    nonisolated(unsafe) static var micOpen: @Sendable () -> Bool = { false }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var hold = BannerHold()

    /// True when `banner` waits.
    static func wait(_ banner: BannerHold.Banner) -> Bool {
        let open = micOpen()
        lock.lock()
        let waits = hold.hold(banner, micOpen: open, now: ProcessInfo.processInfo.systemUptime)
        let first = waits && hold.held.count == 1
        lock.unlock()
        if first { look() }
        return waits
    }

    static func drop(_ id: String) {
        lock.lock()
        hold.drop(id)
        lock.unlock()
    }

    private static func look() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let open = micOpen()
            lock.lock()
            let due = hold.release(micOpen: open, now: ProcessInfo.processInfo.systemUptime)
            let more = !hold.held.isEmpty
            lock.unlock()
            due.forEach(postBanner)
            if more { look() }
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
