import Foundation

/// parrot was renamed HoldFn, under a new bundle identifier and a new feed.
/// This feed cannot deliver it — Sparkle only installs a bundle carrying
/// parrot's own name or identifier — so the last parrot release says where to
/// go instead. It moves, installs and deletes nothing: HoldFn's first launch
/// moves the settings itself.
enum HoldFnNotice {
    /// HoldFn's own site rather than a release or a disk image, so the link
    /// never names a version that later stops being the current one. It was
    /// the releases page of `weidhaus/downloads`, which is private and so a
    /// 404 to everyone this notice is for (WEI-303).
    static let downloadPage = URL(string: "https://holdfn.com/")!

    /// Where HoldFn installs itself, and where its disk image puts it.
    static let installedApp = URL(fileURLWithPath: "/Applications/holdfn.app")

    /// HoldFn takes parrot's settings on its first launch and listens on the
    /// same Fn key, so once it is installed parrot should not start beside it.
    static var isInstalled: Bool {
        Bundle(url: installedApp)?.bundleIdentifier == "com.holdfn.HoldFn"
    }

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
                + "Microphone, Accessibility and Input Monitoring again. Once HoldFn is in "
                + "Applications, quit parrot; it no longer starts.")
    }
}
