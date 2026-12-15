import AppKit
import SwiftUI

/// The settings window as Meetfacts has it: six panes in a toolbar, the
/// window titled after the one open, closable only, and on the last pane
/// again. Built on stand-in panes, a dictionary for the defaults and no saved
/// frame, and never put on screen: nothing here reads the keychain, Polar or
/// oMLX, or writes a preferences file.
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
        let scratch = MemoryStore()
        let key = HubWindowController.lastPaneKey
        let theirs = UserDefaults.standard.string(forKey: key)
        let fixed = HubNavigation.Inputs(settings: nil, vocabulary: nil, loginItem: false, pro: false, voiceOver: false)
        let panes = HubView.Pane.allCases
        /// Each stand-in a different height, to see the window fit it.
        func height(_ pane: HubView.Pane) -> CGFloat { 300 + 40 * CGFloat(panes.firstIndex(of: pane) ?? 0) }
        /// Stand-ins, or with `words` the real Vocabulary pane on that file.
        func controller(words: URL? = nil) -> HubWindowController {
            HubWindowController(defaults: scratch, frameName: nil, navigation: HubNavigation(inputs: { fixed })) { pane in
                if pane == .vocabulary, let words { return NSHostingController(rootView: VocabularyPane(url: words, pro: true)) }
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

        expect(tabs.tabViewItems.map(\.label), ["General", "Dictation", "Vocabulary", "Snippets", "Tones", "Model", "Licence", "About"],
               "eight panes, in this order")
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

        first.prepare(.general)
        first.navigation.recordingKey = true
        first.prepare(.dictation)
        let kept = first.navigation.recordingKey
        first.prepare(.model)
        expect([kept, first.navigation.recordingKey], [true, false],
               "a key being recorded is kept on Dictation and let go as another pane is chosen")

        let old = MemoryStore()
        old.set("100 100 680 592 0 0 1440 900 ", forKey: "NSWindow Frame holdfn.hub")
        old.set("Model", forKey: key)
        HubWindowController.forgetHubFrame(in: old)
        expect([old.string(forKey: "NSWindow Frame holdfn.hub") ?? "gone", old.string(forKey: key) ?? "gone"],
               ["gone", "Model"], "the sidebar window's saved frame is removed at launch, and nothing else")

        // A Dock 80 pt tall, the menu bar above 900.
        let visible = NSRect(x: 0, y: 80, width: 1440, height: 820)
        let content = NSSize(width: HubView.width, height: 412)
        let tall = NSSize(width: HubView.width, height: HubView.height(for: 2400, screen: visible.height))
        let low = SettingsTabs.fitted(NSRect(x: 100, y: 100, width: 600, height: 500), content: content, to: tall,
                                      within: visible)
        expect(visible.contains(low), true, "a tall pane opened low on a short screen stays above the Dock")
        let high = SettingsTabs.fitted(NSRect(x: 100, y: 300, width: 600, height: 500), content: content,
                                       to: NSSize(width: HubView.width, height: 312), within: visible)
        expect([high.maxY, high.height], [800, 400], "otherwise its top edge stays where it was")
        let huge = SettingsTabs.fitted(NSRect(x: 100, y: 100, width: 600, height: 500), content: content,
                                       to: NSSize(width: HubView.width, height: 2000), within: visible)
        expect(huge.maxY, visible.maxY, "and one taller than the screen keeps its title bar on it")

        // Words typed and not saved: kept as another pane is chosen, and as
        // the window closes. On a file in a scratch folder.
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("holdfn-selftest-settings-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let words = folder.appendingPathComponent("vocabulary.txt")
        try? Data("Weidhaus\n".utf8).write(to: words)
        let editing = controller(words: words)
        let editor = editing.prepare(.vocabulary)
        editor.alphaValue = 0
        editor.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        func pump() { RunLoop.main.run(until: Date().addingTimeInterval(0.3)) }
        func type(_ text: String) {
            pump()
            func find(_ view: NSView) -> NSTextView? { (view as? NSTextView) ?? view.subviews.lazy.compactMap(find).first }
            guard let field = editor.contentView.flatMap(find) else { return }
            field.setSelectedRange(NSRange(location: (field.string as NSString).length, length: 0))
            field.insertText(text, replacementRange: field.selectedRange())
            pump()
        }
        func file() -> String { (try? String(contentsOf: words, encoding: .utf8)) ?? "unreadable" }
        type("Meetfacts\n")
        let unsaved = file()
        (editor.contentViewController as? SettingsTabs)?.selectedTabViewItemIndex = panes.firstIndex(of: .model) ?? 0
        pump()
        expect([unsaved, file()], ["Weidhaus\n", "Weidhaus\nMeetfacts\n"],
               "words typed in Vocabulary and not saved are saved as Model is chosen")
        editing.prepare(.vocabulary)
        type("Polar\n")
        // Its own close only: the controller's would make this process an agent.
        editor.delegate = nil
        editor.close()
        pump()
        expect(file(), "Weidhaus\nMeetfacts\nPolar\n", "and as the window closes")

        expect([0, 300.2, 2400].map { HubView.height(for: $0, screen: 1000) } + [HubView.height(for: 2400, screen: 480)],
               [560, 301, 860, 400],
               "a pane is as tall as it is, a long one scrolls under the screen's height, and none opens as a sliver")

        // Meetfacts' page and cards (its Studio.Tokens), which have no
        // Increase Contrast values of their own.
        let looks: [NSAppearance.Name] = [
            .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
        ]
        expect(looks.map { String(format: "%06X", Self.hex(Studio.surface, $0)) }, ["F7F8F7", "1D2326", "F7F8F7", "1D2326"],
               "the page is Meetfacts' surface, light, dark and both with Increase Contrast")
        expect(looks.map { String(format: "%06X", Self.hex(Studio.raised, $0)) }, ["FFFFFF", "293237", "FFFFFF", "293237"],
               "and a card is its raised")
        var faint: [String] = []
        for look in looks {
            let dark = [.darkAqua, .accessibilityHighContrastDarkAqua].contains(look)
            let inks: [(String, UInt32, Double)] = [
                ("textPrimary", Self.hex(Studio.textPrimary, look), 4.5),
                ("textSecondary", Self.hex(Studio.textSecondary, look), 4.5),
                ("errorInk", Self.hex(Studio.errorInk, look), 4.5),
                ("controlBorder", Self.hex(Studio.controlBorder, look), 3),
            ] + Studio.Theme.all.map { ($0.id, dark ? $0.inkDark : $0.inkLight, 4.5) }
            for (ground, colour) in [("page", Studio.surface), ("card", Studio.raised)] {
                let back = Self.hex(colour, look)
                for (name, ink, needed) in inks where Self.contrast(ink, back) < needed {
                    faint.append("\(name) on the \(ground), \(look.rawValue)")
                }
            }
        }
        expect(faint, [], "every text ink 4.5:1 and the control border 3:1, on the page and on a card, in all four")
        return checks
    }

    /// `colour` as it resolves in `look`, as 0xRRGGBB.
    @MainActor
    private static func hex(_ colour: Color, _ look: NSAppearance.Name) -> UInt32 {
        var value: UInt32 = 0
        NSAppearance(named: look)?.performAsCurrentDrawingAppearance {
            guard let rgb = NSColor(colour).usingColorSpace(.sRGB) else { return }
            value = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent]
                .reduce(0) { $0 << 8 | UInt32(($1 * 255).rounded()) }
        }
        return value
    }

    /// WCAG's contrast ratio between two 0xRRGGBB colours.
    private static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func luminance(_ hex: UInt32) -> Double {
            func linear(_ shift: UInt32) -> Double {
                let channel = Double((hex >> shift) & 0xFF) / 255
                return channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}

/// The last pane kept in memory, for `settings`.
private final class MemoryStore: PaneStore {
    private var values: [String: String] = [:]
    func string(forKey defaultName: String) -> String? { values[defaultName] }
    func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value as? String }
    func removeObject(forKey defaultName: String) { values[defaultName] = nil }
}
