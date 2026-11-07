import AppKit
import Foundation

/// holdfn://licence, wherever HoldFn is when the link is followed.
///
/// Running: Launch Services hands the event to the running copy, whose
/// handler (`MenuBarController.handleURLEvent`) is installed as launch begins
/// — after AppKit's own handlers, before the first event is delivered.
///
/// Not running: Launch Services starts a copy for the link, and that copy
/// gives way to the LaunchAgent (`Updater.shouldHandOff`). It reads the event
/// it was started with first (`caughtAtLaunch`) and, if it was the link,
/// leaves it for the agent's copy (`Pending`), which opens the pane.
enum LaunchLink {
    /// A link this copy could not open itself, for the copy that follows.
    enum Pending {
        static var url: URL {
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Caches/holdfn/pending-licence-link")
        }

        /// Older than this, it is not the link just followed.
        static let freshFor: TimeInterval = 60

        static func leave(at url: URL = url) {
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data().write(to: url, options: .atomic)
        }

        /// Whether a link was left, recently. Removed either way, so it is
        /// opened once.
        static func take(at url: URL = url, now: Date = Date()) -> Bool {
            guard let made = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            else { return false }
            try? FileManager.default.removeItem(at: url)
            return now.timeIntervalSince(made) < freshFor
        }
    }

    /// Install `menuBar`'s handlers as launch begins: AppKit puts its own in
    /// place in `finishLaunching`, just before it posts this notification,
    /// and delivers the event that launched the app just after. The link,
    /// and the reopen event Launch Services sends when HoldFn is opened
    /// again while it runs — with no app delegate, AppKit's own handler for
    /// that did nothing at all.
    @MainActor
    static func listen(_ menuBar: MenuBarController) {
        _ = NotificationCenter.default.addObserver(
            forName: NSApplication.willFinishLaunchingNotification, object: nil, queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                let events = NSAppleEventManager.shared()
                events.setEventHandler(
                    menuBar, andSelector: #selector(MenuBarController.handleURLEvent(_:withReplyEvent:)),
                    forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
                events.setEventHandler(
                    menuBar, andSelector: #selector(MenuBarController.handleReopenEvent(_:withReplyEvent:)),
                    forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEReopenApplication))
            }
        }
        // A second copy, started from another path, says it was opened.
        // Posted to deliver at once: AppKit holds distributed notifications
        // for an app that is not active, and a menu-bar app never is.
        DistributedNotificationCenter.default().addObserver(
            forName: Reopen.notification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { menuBar.reopen() } }
    }

    /// Whether Launch Services started this copy for holdfn://licence. Runs
    /// the launch far enough to be handed its first event: the open-app event
    /// of an ordinary launch answers at once, and `wait` caps the rest.
    @MainActor
    static func caughtAtLaunch(wait: TimeInterval = 1) -> Bool {
        let app = NSApplication.shared
        let catcher = Catcher()
        let token = NotificationCenter.default.addObserver(
            forName: NSApplication.willFinishLaunchingNotification, object: nil, queue: nil
        ) { _ in MainActor.assumeIsolated { catcher.install() } }
        defer { NotificationCenter.default.removeObserver(token) }
        app.finishLaunching()
        let deadline = Date().addingTimeInterval(wait)
        while catcher.link == nil, Date() < deadline {
            guard let event = app.nextEvent(
                matching: .any, until: Date().addingTimeInterval(0.05), inMode: .default, dequeue: true)
            else { continue }
            app.sendEvent(event)
        }
        return catcher.link == true
    }

    /// The URL an Apple event carries.
    static func url(of event: NSAppleEventDescriptor) -> URL? {
        event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue.flatMap(URL.init(string:))
    }

    @MainActor
    private final class Catcher: NSObject {
        /// nil until the launch event arrives; then whether it was the link.
        var link: Bool?

        func install() {
            let events = NSAppleEventManager.shared()
            events.setEventHandler(
                self, andSelector: #selector(gotURL(_:withReplyEvent:)),
                forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
            events.setEventHandler(
                self, andSelector: #selector(opened(_:withReplyEvent:)),
                forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEOpenApplication))
        }

        @objc func gotURL(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
            link = LaunchLink.url(of: event).map(LicenceLink.matches) ?? false
        }

        @objc func opened(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
            link = false
        }
    }
}

/// HoldFn opened while a copy of it already runs.
///
/// Launch Services hands a second open of the same bundle to the running
/// copy as a reopen event (`LaunchLink.listen`). A copy from somewhere else —
/// the disk image beside the installed app, or `open -n` — starts, finds the
/// first in `otherRunningInstance`, and used to quit without a word: opening
/// HoldFn did nothing. It now tells the running copy, which opens its window.
enum Reopen {
    static let notification = Notification.Name("com.holdfn.HoldFn.reopen")

    /// Whether a second copy speaks up. A person opened it, unless it came
    /// with the LaunchAgent's own arguments (`LoginItem.plist`): launchd
    /// starting the agent beside a copy opened by hand is no request for a
    /// window. Pure.
    static func signals(arguments: [String]) -> Bool {
        !arguments.contains("--skip-doctor")
    }

    /// Ask the running copy, `pid`, for its window. Called on the way out.
    @MainActor
    static func ask(_ pid: pid_t) {
        // Launch Services made this copy the one to come forward; it gives
        // that to the copy that will show the window.
        if let running = NSRunningApplication(processIdentifier: pid) {
            NSApplication.shared.yieldActivation(to: running)
        }
        DistributedNotificationCenter.default().postNotificationName(
            notification, object: nil, userInfo: nil, deliverImmediately: true)
    }
}
