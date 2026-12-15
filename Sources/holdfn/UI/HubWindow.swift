import AppKit
import SwiftUI

/// holdfn's one window, its settings, built as Meetfacts' Settings window is
/// (HIG, Settings): a toolbar of panes that always shows which one is open,
/// the window titled after it, no minimise or zoom, and the last pane again
/// when it reopens.
///
/// meetfacts's hub is a library with settings attached. holdfn has no library to
/// show — it keeps the last transcript and nothing else, deliberately, because
/// a log of everything ever dictated is not something it should create behind
/// your back. So the window here is the settings: the whole of the app that is
/// not a hotkey.
///
/// The menu bar keeps what you reach for mid-sentence: the microphone, the
/// last transcript, and a way out.
@MainActor
final class HubWindowController: NSObject, NSWindowDelegate {
    static let shared = HubWindowController()
    private var window: NSWindow?
    private var tabs: SettingsTabs?
    /// What the panes are made from, shared by the six of them.
    let navigation: HubNavigation

    /// The live settings. Set by the daemon at startup; nil when holdfn is
    /// running as a bare command, in which case the window shows what it can
    /// and leaves the rest out rather than pretending.
    weak var menuBar: MenuBarController?

    /// How to stop holdfn altogether.
    var onQuit: (() -> Void)?

    nonisolated static let lastPaneKey = "holdfn.settings.pane"
    /// Where the last pane is kept, and the name the frame is saved under:
    /// the person's own defaults, except in `selftest`.
    private let defaults: PaneStore
    private let frameName: String?
    /// The panes; stand-ins in `selftest`, which must not reach the keychain,
    /// Polar or oMLX, as the real ones do as they are made.
    private let panes: ((HubView.Pane) -> NSViewController)?

    init(
        defaults: PaneStore = UserDefaults.standard, frameName: String? = "holdfn.settings",
        navigation: HubNavigation = HubNavigation(), panes: ((HubView.Pane) -> NSViewController)? = nil
    ) {
        self.defaults = defaults
        self.frameName = frameName
        self.navigation = navigation
        self.panes = panes
    }

    /// Titled when the menu opens, because what it does is a setting.
    private let commandQItem = NSMenuItem(
        title: "Quit HoldFn", action: #selector(commandQ), keyEquivalent: "q")

    func windowWillClose(_ notification: Notification) {
        // A key being recorded is abandoned with the window that asked.
        menuBar?.cancelRecordHotkey()
        navigation.recordingKey = false
        // Back to a menu-bar agent: a Dock tile for a dictation key that has
        // no window open is clutter, and it is not what holdfn is. Not while
        // the welcome window is still up: it would lose its menu and its place
        // in ⌘-Tab.
        if !OnboardingWindowController.shared.isShowing { NSApp.setActivationPolicy(.accessory) }
    }

    /// On screen now: the welcome window keeps HoldFn a regular app while it is.
    var isShowing: Bool { window?.isVisible == true }

    /// Moved to another display: the panes' height cap is that screen's.
    func windowDidChangeScreen(_ notification: Notification) {
        measureScreen()
    }

    /// The height cap from the window's own screen: on opening, on another
    /// display, and when the display's resolution or the Dock changes.
    private func measureScreen() {
        navigation.screen = (window?.screen ?? NSScreen.main)?.visibleFrame.height
    }

    /// Open on `pane`; with none — Settings…, ⌘, or HoldFn opened again —
    /// on the one open last.
    func show(pane: HubView.Pane? = nil) {
        let window = prepare(pane)
        // .accessory means no ⌘-Tab entry and no menu bar — and no menu bar
        // means no Edit menu, which is where ⌘C lives. holdfn becomes a
        // regular app for as long as a window is open, and goes back to being
        // an agent when it closes.
        NSApp.setActivationPolicy(.regular)
        installMainMenu()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// The window, built if need be, on `pane` or the one open last —
    /// everything `show` does short of putting it on screen.
    @discardableResult
    func prepare(_ requested: HubView.Pane?) -> NSWindow {
        let pane = requested ?? HubView.Pane(rawValue: defaults.string(forKey: Self.lastPaneKey) ?? "") ?? .general
        let window = self.window ?? makeWindow()
        measureScreen()
        navigation.open(pane)
        tabs?.select(pane)
        // A new window opens on the first pane without a change of tab.
        tabs?.fit()
        window.title = pane.rawValue
        applyAppearance()
        return window
    }

    private func makeWindow() -> NSWindow {
        let tabs = SettingsTabs()
        tabs.tabStyle = .toolbar
        for pane in HubView.Pane.allCases {
            let host = panes?(pane) ?? hosting(pane)
            host.title = pane.rawValue
            let item = NSTabViewItem(viewController: host)
            item.label = pane.rawValue
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: nil)
            item.identifier = pane.rawValue
            tabs.addTabViewItem(item)
        }
        let window = NSWindow(contentViewController: tabs)
        // Closable only: a settings window is quick to reopen with ⌘, and
        // sizes itself to its pane, so minimise and zoom are dimmed.
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.delegate = self
        if let frameName {
            window.setFrameAutosaveName(frameName)
            if !window.setFrameUsingName(frameName) { window.center() }
        } else {
            window.center()
        }
        // A pane chosen in the toolbar is the one ⌘, opens next, and is made
        // again if what it is made from changed, as one opened by a link is.
        tabs.onSelect = { [weak self] pane in
            guard let self else { return }
            defaults.set(pane.rawValue, forKey: Self.lastPaneKey)
            // A key being recorded is let go as its pane is left, without
            // waiting on the Dictation pane's own `onDisappear`.
            if pane != .dictation {
                menuBar?.cancelRecordHotkey()
                navigation.recordingKey = false
            }
            navigation.open(pane)
        }
        self.window = window
        self.tabs = tabs
        followAppearance()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.measureScreen() }
        }
        return window
    }

    /// The sidebar window's saved frame, which 1.2.25 and before kept under
    /// this name: removed at launch, when it is there.
    static func forgetHubFrame(in defaults: PaneStore = UserDefaults.standard) {
        let key = "NSWindow Frame holdfn.hub"
        if defaults.string(forKey: key) != nil { defaults.removeObject(forKey: key) }
    }

    private func hosting(_ pane: HubView.Pane) -> NSViewController {
        let host = NSHostingController(rootView: HubView(pane: pane, menuBar: menuBar, navigation: navigation))
        // The pane's own size, so the window fits it rather than clipping it
        // to whatever size the window last had.
        host.sizingOptions = .preferredContentSize
        return host
    }

    /// Light or dark as chosen in General, applied to the window itself so
    /// the toolbar follows along with the pane.
    private func applyAppearance() {
        window?.appearance = navigation.appearance.colorScheme.flatMap {
            NSAppearance(named: $0 == .dark ? .darkAqua : .aqua)
        }
    }

    private func followAppearance() {
        withObservationTracking {
            _ = navigation.appearance
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.applyAppearance()
                self?.followAppearance()
            }
        }
    }

    /// The standard Edit menu, and the two ways out. Shared with the welcome
    /// window, whose first-sentence editor needs ⌘V and ⌘Z as much as any.
    func installMainMenu() {
        guard NSApp.mainMenu == nil else { return }
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.delegate = self
        appMenu.addItem(
            withTitle: "Hide HoldFn", action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w")
        commandQItem.target = self
        appMenu.addItem(commandQItem)
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        // Selector(("undo:")) rather than a typed selector: the responders are
        // AppKit's, and the text views SwiftUI builds answer these by name.
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(
            withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        NSApp.mainMenu = main
    }

    /// ⌘Q. Quits, or closes the window in front — this one or the welcome
    /// window — and leaves holdfn in the menu bar.
    @objc private func commandQ() {
        if Config.commandQQuits() {
            if let onQuit { onQuit() } else { NSApp.terminate(nil) }
        } else {
            NSApp.keyWindow?.performClose(nil)
        }
    }
}

extension HubWindowController: NSMenuDelegate {
    /// Retitle ⌘Q as the menu opens. The setting can be changed in this very
    /// window, and an item that says "Quit" while closing a window is worse
    /// than no item at all.
    func menuNeedsUpdate(_ menu: NSMenu) {
        commandQItem.title = Config.commandQQuits()
            ? "Quit HoldFn" : "Close Window, Keep Listening"
    }
}

/// Where the last pane is kept: the defaults, or in `selftest` a dictionary,
/// since even a scratch suite of the defaults leaves a file in Preferences.
protocol PaneStore {
    func string(forKey defaultName: String) -> String?
    func set(_ value: Any?, forKey defaultName: String)
    func removeObject(forKey defaultName: String)
}

extension UserDefaults: PaneStore {}

/// The panes, as a toolbar, as Meetfacts' are. Titles the window after the
/// pane chosen, and fits the window to it.
final class SettingsTabs: NSTabViewController {
    var onSelect: (HubView.Pane) -> Void = { _ in }

    func select(_ pane: HubView.Pane) {
        guard let index = tabViewItems.firstIndex(where: { $0.identifier as? String == pane.rawValue })
        else { return }
        selectedTabViewItemIndex = index
    }

    override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
        super.tabView(tabView, didSelect: item)
        guard let raw = item?.identifier as? String, let pane = HubView.Pane(rawValue: raw) else { return }
        view.window?.title = pane.rawValue
        onSelect(pane)
        fit()
    }

    /// A pane that grew or shrank — a section appeared, Pro came on.
    override func preferredContentSizeDidChange(for viewController: NSViewController) {
        super.preferredContentSizeDidChange(for: viewController)
        if tabViewItems.indices.contains(selectedTabViewItemIndex),
            tabViewItems[selectedTabViewItemIndex].viewController === viewController
        {
            fit()
        }
    }

    /// The window to the pane in front, its top edge kept where it is, as a
    /// Mac settings window changes size between panes. Animated only on
    /// screen and without Reduce Motion; otherwise it is simply that size.
    func fit() {
        guard let window = view.window, tabViewItems.indices.contains(selectedTabViewItemIndex),
            let pane = tabViewItems[selectedTabViewItemIndex].viewController
        else { return }
        let wanted = pane.preferredContentSize
        let current = view.frame.size
        guard wanted.width > 0, wanted.height > 0, wanted != current else { return }
        let frame = Self.fitted(window.frame, content: current, to: wanted, within: window.screen?.visibleFrame)
        let animate = window.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        window.setFrame(frame, display: true, animate: animate)
    }

    /// `frame` grown or shrunk by its content going from `content` to
    /// `wanted`, its top edge kept, then moved up as far as it must to stay
    /// above the Dock: a tall pane low on a short screen ran under it. Pure.
    static func fitted(_ frame: NSRect, content: NSSize, to wanted: NSSize, within visible: NSRect?) -> NSRect {
        var frame = frame
        frame.size.width += wanted.width - content.width
        frame.size.height += wanted.height - content.height
        frame.origin.y -= wanted.height - content.height
        if let visible, frame.minY < visible.minY { frame.origin.y = min(visible.minY, visible.maxY - frame.height) }
        return frame
    }
}
