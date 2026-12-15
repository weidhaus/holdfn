import AppKit
import SwiftUI

/// HoldFn's window: a sidebar of pages on the left and the page on the
/// right, as System Settings and Meetfacts' library are, sized for a laptop's
/// wide screen rather than a tall column. Opened from the menu bar.
///
/// meetfacts's window is a library with settings attached. holdfn has no
/// library to show — it keeps the last transcript and nothing else,
/// deliberately, because a log of everything ever dictated is not something
/// it should create behind your back. So the window is Home, the settings,
/// and the way between them: the whole of the app that is not a hotkey.
///
/// The menu bar keeps what you reach for mid-sentence: the microphone, the
/// last transcript, and a way out.
@MainActor
final class HubWindowController: NSObject, NSWindowDelegate {
    static let shared = HubWindowController()
    private var window: NSWindow?
    private var tabs: SettingsTabs?
    /// What the panes are made from, shared by all of them.
    let navigation: HubNavigation

    /// The live settings. Set by the daemon at startup; nil when holdfn is
    /// running as a bare command, in which case the window shows what it can
    /// and leaves the rest out rather than pretending.
    weak var menuBar: MenuBarController?

    /// How to stop holdfn altogether.
    var onQuit: (() -> Void)?

    nonisolated static let lastPaneKey = "holdfn.settings.pane"
    /// The window's identifier, which a page closing with it looks for.
    nonisolated static let windowID = NSUserInterfaceItemIdentifier("holdfn.window")
    /// The window's size on first opening: wide, and short enough for a
    /// 13-inch MacBook Air's screen with the Dock showing.
    static let defaultSize = NSSize(width: 1080, height: 700)
    static let minimumSize = NSSize(width: Sidebar.width + HubView.minWidth, height: 480)
    /// Where the last pane is kept: the person's own defaults, except in
    /// `selftest`.
    private let defaults: PaneStore
    private let frameName: String?
    /// The panes; stand-ins in `selftest`, which must not reach the keychain,
    /// Polar or oMLX, as the real ones do as they are made.
    private let panes: ((HubView.Pane) -> NSViewController)?

    init(
        defaults: PaneStore = UserDefaults.standard, frameName: String? = "holdfn.window",
        navigation: HubNavigation = HubNavigation(), panes: ((HubView.Pane) -> NSViewController)? = nil
    ) {
        self.defaults = defaults
        self.frameName = frameName
        self.navigation = navigation
        self.panes = panes
        super.init()
        navigation.choose = { [weak self] pane in self?.choose(pane) }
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

    /// The pages, for `selftest`.
    var content: SettingsTabs? { tabs }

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
        let pane = requested ?? HubView.Pane(rawValue: defaults.string(forKey: Self.lastPaneKey) ?? "") ?? .home
        let window = self.window ?? makeWindow()
        navigation.open(pane)
        tabs?.select(pane)
        window.title = pane.rawValue
        applyAppearance()
        return window
    }

    /// A page chosen in the sidebar or on Home.
    func choose(_ pane: HubView.Pane) {
        tabs?.select(pane)
    }

    private func makeWindow() -> NSWindow {
        let tabs = SettingsTabs()
        // The sidebar is the way between pages: no tabs of its own.
        tabs.tabStyle = .unspecified
        tabs.transitionOptions = []
        for pane in HubView.Pane.allCases {
            let host = panes?(pane) ?? hosting(pane)
            host.title = pane.rawValue
            let item = NSTabViewItem(viewController: host)
            item.label = pane.rawValue
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: nil)
            item.identifier = pane.rawValue
            tabs.addTabViewItem(item)
        }
        let sidebar = NSHostingController(rootView: Sidebar(navigation: navigation))
        sidebar.sizingOptions = []
        let split = NSSplitViewController()
        // A plain item, not a sidebar one: that puts the system's material
        // (Liquid Glass on macOS 26) under Meetfacts' sidebar colour.
        let side = NSSplitViewItem(viewController: sidebar)
        side.minimumThickness = Sidebar.width
        side.maximumThickness = Sidebar.width
        side.canCollapse = false
        let page = NSSplitViewItem(viewController: tabs)
        page.minimumThickness = HubView.minWidth
        split.addSplitViewItem(side)
        split.addSplitViewItem(page)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.contentViewController = split
        window.identifier = Self.windowID
        // The sidebar runs up under the traffic lights, and each page draws
        // its own title, as System Settings does.
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        // The page's own colour under the title bar, not the system's white.
        window.backgroundColor = NSColor(Studio.surface)
        window.minSize = Self.minimumSize
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(Self.defaultSize)
        if let frameName {
            window.setFrameAutosaveName(frameName)
            if !window.setFrameUsingName(frameName) { window.center() }
        } else {
            window.center()
        }
        // A pane chosen in the sidebar is the one ⌘, opens next, and is made
        // again if what it is made from changed, as one opened by a link is.
        tabs.onSelect = { [weak self] pane in
            guard let self else { return }
            defaults.set(pane.rawValue, forKey: Self.lastPaneKey)
            window.title = pane.rawValue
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
        tabMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak window] event in
            guard let window, event.window === window, Self.tab(event, in: window) else { return event }
            return nil
        }
        return window
    }

    private var tabMonitor: Any?

    /// Tab and ⇧Tab from a text field to the page's next one, in reading
    /// order. Left to AppKit and SwiftUI, Tab in this window selected the
    /// field it was pressed in again (a Snippet's phrase never reached its
    /// text), whether or not the window recalculated its key-view loop.
    /// True when it moved.
    @discardableResult
    static func tab(_ event: NSEvent, in window: NSWindow) -> Bool {
        guard event.keyCode == 48, event.modifierFlags.isDisjoint(with: [.command, .option, .control]),
            let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
            let current = editor.delegate as? NSTextField, let root = window.contentView,
            let next = field(after: current, in: root, backwards: event.modifierFlags.contains(.shift))
        else { return false }
        window.makeFirstResponder(next)
        next.scrollToVisible(next.bounds)
        return true
    }

    /// The editable field after `current` under `root`, top to bottom and
    /// left to right, round to the first; nil when there is no other.
    static func field(after current: NSTextField, in root: NSView, backwards: Bool) -> NSTextField? {
        func fields(_ view: NSView) -> [NSTextField] {
            guard !view.isHidden else { return [] }
            let own = (view as? NSTextField).map { $0.isEditable && $0.isEnabled ? [$0] : [] } ?? []
            return own + view.subviews.flatMap(fields)
        }
        // A row's fields share a top within a few points; a taller field
        // beside a short one does not start a row of its own.
        let placed = fields(root).map { ($0, $0.convert($0.bounds, to: nil)) }
        let rows = placed.sorted { a, b in
            abs(a.1.maxY - b.1.maxY) > 8 ? a.1.maxY > b.1.maxY : a.1.minX < b.1.minX
        }.map(\.0)
        guard rows.count > 1, let index = rows.firstIndex(of: current) else { return nil }
        return rows[(index + (backwards ? rows.count - 1 : 1)) % rows.count]
    }

    /// The saved frames of the windows before this one: the sidebar window
    /// of 1.2.25 and before, and the toolbar window of 1.2.26 to 1.2.34.
    /// Removed at launch, when they are there.
    static func forgetHubFrame(in defaults: PaneStore = UserDefaults.standard) {
        for key in ["NSWindow Frame holdfn.hub", "NSWindow Frame holdfn.settings"]
        where defaults.string(forKey: key) != nil {
            defaults.removeObject(forKey: key)
        }
    }

    private func hosting(_ pane: HubView.Pane) -> NSViewController {
        let host = NSHostingController(rootView: HubView(pane: pane, menuBar: menuBar, navigation: navigation))
        // The window's size is the person's; the page fills it and scrolls.
        host.sizingOptions = []
        return host
    }

    /// Light or dark as chosen in General, applied to the window itself so
    /// the sidebar follows along with the pane.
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

/// The pages, one at a time, with no tabs of their own: the sidebar picks
/// them. Says which one was chosen.
final class SettingsTabs: NSTabViewController {
    var onSelect: (HubView.Pane) -> Void = { _ in }

    func select(_ pane: HubView.Pane) {
        guard let index = tabViewItems.firstIndex(where: { $0.identifier as? String == pane.rawValue })
        else { return }
        selectedTabViewItemIndex = index
    }

    /// The page open now.
    var pane: HubView.Pane? {
        guard tabViewItems.indices.contains(selectedTabViewItemIndex) else { return nil }
        return (tabViewItems[selectedTabViewItemIndex].identifier as? String).flatMap(HubView.Pane.init(rawValue:))
    }

    override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
        super.tabView(tabView, didSelect: item)
        guard let raw = item?.identifier as? String, let pane = HubView.Pane(rawValue: raw) else { return }
        onSelect(pane)
    }
}

/// The window's sidebar: the lockup, Home, then the pages in their groups,
/// on Meetfacts' library sidebar colour and its 16 pt edge. Drawn by hand
/// rather than as a List, so the selection wears HoldFn's own accent, as
/// every other control in the window does, and not the system's blue beside
/// it.
struct Sidebar: View {
    @Bindable var navigation: HubNavigation

    static let width: CGFloat = 230

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                lockup
                row(.home)
                ForEach(HubView.Pane.Group.allCases, id: \.self) { group in
                    Text(group.rawValue)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Studio.textSecondary)
                        .padding(.horizontal, Studio.Space.s)
                        .padding(.top, Studio.Space.l)
                        .padding(.bottom, Studio.Space.xs)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(HubView.Pane.allCases.filter { $0.group == group }) { row($0) }
                }
            }
            .padding(.horizontal, Studio.Space.s)
            .padding(.bottom, Studio.Space.l)
        }
        .scrollIndicators(.never)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Studio.sidebar)
        .tint(Studio.accentInk)
        .preferredColorScheme(navigation.appearance.colorScheme)
        .id(navigation.themeGeneration)
    }

    private func row(_ pane: HubView.Pane) -> some View {
        SidebarRow(pane: pane, selected: navigation.pane == pane, locked: pane.proOnly && !navigation.pro) {
            navigation.choose(pane)
        }
    }

    /// The small lockup, as Meetfacts' library has it above its list.
    private var lockup: some View {
        HStack(spacing: 6) {
            BrandTile(points: 22)
            Text("HoldFn")
                .font(.system(size: 17, weight: .semibold))
                .kerning(-0.3)
                .foregroundStyle(Studio.textPrimary)
        }
        .padding(.horizontal, Studio.Space.s)
        .padding(.top, Studio.Space.s)
        .padding(.bottom, Studio.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// One page in the sidebar: its symbol and name, the accent's tint behind
/// it when it is the page open, and a lock when Pro unlocks it.
private struct SidebarRow: View {
    let pane: HubView.Pane
    let selected: Bool
    let locked: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Studio.Space.s) {
                Image(systemName: pane.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? Studio.accentInk : Studio.textSecondary)
                    .frame(width: 20)
                Text(pane.rawValue)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(Studio.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if locked {
                    Image(systemName: "lock")
                        .font(.system(size: 10))
                        .foregroundStyle(Studio.textSecondary)
                        .accessibilityLabel("Pro")
                }
            }
            .padding(.horizontal, Studio.Space.s)
            .frame(height: 30)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Studio.Radius.control, style: .continuous)
                    .fill(selected ? Studio.accentInk.opacity(0.16) : hovering ? Studio.lineSubtle.opacity(0.5) : .clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
