import AppKit

/// The settings window as Meetfacts has it: six panes in a toolbar, the
/// window titled after the one open, closable only, and on the last pane
/// again. Built on stand-in panes, scratch defaults and no saved frame, and
/// never put on screen: nothing here reads the keychain, Polar or oMLX, or
/// writes the person's own defaults.
extension SelfTest {
    func settings(_ c: Checks) {
        print("\nHubWindowController")
        for (actual, expected, label) in MainActor.assumeIsolated({ settingsWindow() }) {
            c.expect(actual, expected, label)
        }
    }

    /// Each check as text, said by `settings`: `Checks` stays off the main actor.
    @MainActor
    private func settingsWindow() -> [(String, String, String)] {
        var checks: [(String, String, String)] = []
        func expect<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
            checks.append(("\(actual)", actual == expected ? "\(actual)" : "\(expected)", label))
        }
        _ = NSApplication.shared
        // One name, not one per run: macOS keeps an emptied suite's file.
        let suite = "holdfn.selftest.settings"
        guard let scratch = UserDefaults(suiteName: suite) else { return [("none", "a suite", "scratch defaults")] }
        scratch.removePersistentDomain(forName: suite)
        defer { scratch.removePersistentDomain(forName: suite) }
        let key = HubWindowController.lastPaneKey
        let theirs = UserDefaults.standard.string(forKey: key)
        let fixed = HubNavigation.Inputs(settings: nil, vocabulary: nil, loginItem: false, pro: false, voiceOver: false)
        let panes = HubView.Pane.allCases
        /// Each stand-in a different height, to see the window fit it.
        func height(_ pane: HubView.Pane) -> CGFloat { 300 + 40 * CGFloat(panes.firstIndex(of: pane) ?? 0) }
        func controller() -> HubWindowController {
            HubWindowController(defaults: scratch, frameName: nil, navigation: HubNavigation(inputs: { fixed })) { pane in
                let stand = NSViewController()
                stand.view = NSView(frame: NSRect(x: 0, y: 0, width: HubView.width, height: height(pane)))
                stand.preferredContentSize = stand.view.frame.size
                return stand
            }
        }
        /// The tab selected, the window's title and its content's height.
        func open(_ window: NSWindow) -> String {
            guard let tabs = window.contentViewController as? SettingsTabs,
                tabs.tabViewItems.indices.contains(tabs.selectedTabViewItemIndex)
            else { return "none" }
            let item = tabs.tabViewItems[tabs.selectedTabViewItemIndex]
            return "\(item.identifier as? String ?? "?") · \(window.title) · \(Int(tabs.view.frame.height))"
        }
        func seen(_ pane: HubView.Pane) -> String { "\(pane.rawValue) · \(pane.rawValue) · \(Int(height(pane)))" }

        let first = controller()
        let window = first.prepare(nil)
        window.alphaValue = 0
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        guard let tabs = window.contentViewController as? SettingsTabs else {
            return [("not tabs", "SettingsTabs", "the window's content is its toolbar of panes")]
        }

        expect(tabs.tabViewItems.map(\.label), ["General", "Dictation", "Vocabulary", "Model", "Licence", "About"],
               "six panes, in this order")
        expect(tabs.tabViewItems.map { $0.image != nil }, Array(repeating: true, count: panes.count),
               "each with its SF Symbol")
        expect([tabs.tabStyle == .toolbar, window.toolbarStyle == .preference], [true, true],
               "in a settings window's toolbar")
        expect(window.styleMask, [.titled, .closable], "titled and closable only: no minimise, zoom or resizing")
        expect(open(window), seen(.general), "nothing kept yet: General, the window titled after it and fitted to it")

        // Every link names one of the six; reversed, so each one moves.
        for pane in panes.reversed() {
            first.prepare(pane)
            expect(open(window), seen(pane), "a link to \(pane.rawValue) selects its tab, titles the window and fits it")
        }
        let unknown = Health.Problem(id: Health.modelUnknownID, text: "", detail: nil, title: "", since: Date())
        if case .hub(let pane) = MenuProblem(health: unknown).action { first.prepare(pane) }
        expect(open(window), seen(.model), "the unknown model's menu row lands on the Model tab")

        tabs.selectedTabViewItemIndex = panes.firstIndex(of: .licence) ?? 0
        expect([open(window), scratch.string(forKey: key) ?? "nothing"], [seen(.licence), "Licence"],
               "a pane chosen in the toolbar titles the window, fits it, and is kept")
        first.prepare(.general)
        tabs.selectedTabViewItemIndex = panes.firstIndex(of: .vocabulary) ?? 0
        expect([first.prepare(nil) === window, open(window) == seen(.vocabulary)], [true, true],
               "Settings… and ⌘, reopen the same window on the pane open last")
        expect(open(controller().prepare(nil)), seen(.vocabulary), "and so does the next launch")
        scratch.set("Sidebar", forKey: key)
        expect(open(controller().prepare(nil)), seen(.general), "a kept pane that no longer exists: General")
        expect(UserDefaults.standard.string(forKey: key), theirs, "the person's own defaults are not written")

        expect([0, 300.2, 2400].map { HubView.height(for: $0, screen: 1000) } + [HubView.height(for: 2400, screen: 480)],
               [560, 301, 860, 400],
               "a pane is as tall as it is, a long one scrolls under the screen's height, and none opens as a sliver")
        return checks
    }
}
