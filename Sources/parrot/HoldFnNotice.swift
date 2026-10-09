import Foundation

/// parrot was renamed HoldFn, under a new bundle identifier and a new feed.
/// This feed cannot deliver it — Sparkle only installs a bundle carrying
/// parrot's own name or identifier — so the last parrot release says where to
/// go instead. It moves, installs and deletes nothing: HoldFn's first launch
/// moves the settings itself.
enum HoldFnNotice {
    /// Every HoldFn release, newest first, so the link never names a version
    /// that later stops being the current one.
    static let downloadPage = URL(string: "https://github.com/weidhaus/downloads/releases?q=holdfn")!

    /// Once, ever. A notification is a moment; the menu item stays. Kept in
    /// parrot's own defaults rather than the settings file HoldFn moves.
    static func postOnce() {
        let key = "holdfnNoticeShown"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        notifyUser(
            title: "parrot is now HoldFn",
            body: "This is the last parrot update. Choose “HoldFn replaces parrot — Download…” "
                + "in the parrot menu. HoldFn brings your settings along; macOS asks for "
                + "Microphone, Accessibility and Input Monitoring again. Then turn off "
                + "“Open Parrot at login” in parrot's Settings and quit parrot.")
    }
}
