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

    /// Install `menuBar`'s handler as launch begins: AppKit puts its own in
    /// place in `finishLaunching`, just before it posts this notification,
    /// and delivers the event that launched the app just after.
    @MainActor
    static func listen(_ menuBar: MenuBarController) {
        _ = NotificationCenter.default.addObserver(
            forName: NSApplication.willFinishLaunchingNotification, object: nil, queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                NSAppleEventManager.shared().setEventHandler(
                    menuBar, andSelector: #selector(MenuBarController.handleURLEvent(_:withReplyEvent:)),
                    forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
            }
        }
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
