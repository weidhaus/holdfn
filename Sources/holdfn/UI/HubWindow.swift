import AppKit
import SwiftUI

/// holdfn's one window: what you set once, in a place you can read.
///
/// meetfacts's hub is a library with settings attached. holdfn has no library to
/// show — it keeps the last transcript and nothing else, deliberately, because
/// a log of everything ever dictated is not something it should create behind
/// your back. So the window here is the settings, and it is called HoldFn
/// rather than Settings because it is the whole of the app that is not a
/// hotkey.
///
/// The menu bar keeps what you reach for mid-sentence: the microphone, the
/// last transcript, and a way out.
@MainActor
final class HubWindowController: NSObject, NSWindowDelegate {
    static let shared = HubWindowController()
    private var window: NSWindow?
    /// The pane on show, kept by the one hosting view the window has.
    let navigation = HubNavigation()

    /// The live settings. Set by the daemon at startup; nil when holdfn is
    /// running as a bare command, in which case the window shows what it can
    /// and leaves the rest out rather than pretending.
    weak var menuBar: MenuBarController?

    /// How to stop holdfn altogether.
    var onQuit: (() -> Void)?

    /// Titled when the menu opens, because what it does is a setting.
    private let commandQItem = NSMenuItem(
        title: "Quit HoldFn", action: #selector(commandQ), keyEquivalent: "q")

    func windowWillClose(_ notification: Notification) {
        // A key being recorded is abandoned with the window that asked.
        menuBar?.cancelRecordHotkey()
        navigation.recordingKey = false
        // Back to a menu-bar agent: a Dock tile for a dictation key that has
        // no window open is clutter, and it is not what holdfn is.
        NSApp.setActivationPolicy(.accessory)
    }

    /// Open on `pane`, or on the first one.
    func show(pane: HubView.Pane? = nil) {
        navigation.open(pane)
        if let window { return present(window) }

        // The sidebar runs up under the traffic lights, as Onboarding's
        // window does; an opaque bar said "HoldFn" a second time above the
        // lockup. The content now takes the title bar's 32 pt too, so the
        // window keeps the outer size it had. No minimise: a settings window
        // has nothing to keep in the Dock (settings.md).
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 592),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.contentView = NSHostingView(rootView: HubView(menuBar: menuBar, navigation: navigation))
        window.setFrameAutosaveName("holdfn.hub")
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.window = window
        followPane()
        present(window)
    }

    /// The title, hidden, is the pane on show: the Window menu, Mission
    /// Control and VoiceOver name the window by it.
    private func followPane() {
        withObservationTracking {
            window?.title = navigation.pane.rawValue
        } onChange: {
            Task { @MainActor in self.followPane() }
        }
    }

    private func present(_ window: NSWindow) {
        if window.frameAutosaveName.isEmpty || !window.setFrameUsingName("holdfn.hub") {
            window.center()
        }
        // .accessory means no ⌘-Tab entry and no menu bar — and no menu bar
        // means no Edit menu, which is where ⌘C lives. holdfn becomes a
        // regular app for as long as a window is open, and goes back to being
        // an agent when it closes.
        NSApp.setActivationPolicy(.regular)
        installMainMenu()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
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
