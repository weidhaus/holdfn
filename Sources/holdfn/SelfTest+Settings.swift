import AppKit
import SwiftUI

/// HoldFn's window: a sidebar of pages beside the page, resizable, titled
/// after the page open, and on the last page again. Built on stand-in
/// panes, a dictionary for the defaults and no saved frame, and never put
/// on screen: nothing here reads the keychain, Polar or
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
        /// Stand-ins, or with `words` the real Vocabulary pane on that file.
        func controller(words: URL? = nil, snippets: URL? = nil) -> HubWindowController {
            HubWindowController(defaults: scratch, frameName: nil, navigation: HubNavigation(inputs: { fixed })) { pane in
                if pane == .vocabulary, let words { return NSHostingController(rootView: VocabularyPane(url: words)) }
                if pane == .snippets, let snippets {
                    return NSHostingController(rootView: HubView(
                        pane: .snippets, menuBar: nil, navigation: HubNavigation(inputs: { fixed }),
                        page: AnyView(SnippetsPane(url: snippets, pro: true))))
                }
                let stand = NSViewController()
                stand.view = NSView(frame: NSRect(x: 0, y: 0, width: HubView.width, height: 400))
                return stand
            }
        }
        /// The page shown, the window's title and the sidebar's selection.
        func open(_ controller: HubWindowController, _ window: NSWindow) -> String {
            guard let shown = controller.content?.pane else { return "none" }
            return "\(shown.rawValue) · \(window.title) · \(controller.navigation.pane.rawValue)"
        }
        func seen(_ pane: HubView.Pane) -> String { "\(pane.rawValue) · \(pane.rawValue) · \(pane.rawValue)" }

        let first = controller()
        let window = first.prepare(nil)
        window.alphaValue = 0
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        guard let split = window.contentViewController as? NSSplitViewController,
            split.splitViewItems.count == 2, let tabs = first.content
        else {
            return [("not a split", "sidebar and page", "the window's content is a sidebar beside the page")]
        }

        expect(tabs.tabViewItems.map(\.label), [
            "Home", "Dictation", "Rephrase & Commands", "Tones", "Translate", "Vocabulary", "Snippets", "Model", "iPhone", "General",
            "Licence", "About",
        ], "twelve pages, in the sidebar's order")
        expect(HubView.Pane.allCases.map { $0.group?.rawValue ?? "-" }, [
            "-", "Speaking", "Speaking", "Speaking", "Speaking", "Your Words", "Your Words", "HoldFn", "HoldFn", "HoldFn", "HoldFn",
            "HoldFn",
        ], "Home above three groups")
        expect(tabs.tabViewItems.map { $0.image != nil }, Array(repeating: true, count: panes.count),
               "each with its SF Symbol")
        expect([tabs.tabStyle == .unspecified, split.splitViewItems[0].minimumThickness == Sidebar.width], [true, true],
               "no tabs: a sidebar picks the page")
        expect(window.styleMask.isSuperset(of: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]), true,
               "an app window: resizable, minimisable, the sidebar under the title bar")
        expect(window.frame.width >= HubWindowController.defaultSize.width, true, "wide, for a laptop's screen")
        expect(open(first, window), seen(.home), "nothing kept yet: Home, the window titled after it")

        // Every link names one of the pages; reversed, so each one moves.
        for pane in panes.reversed() {
            first.prepare(pane)
            expect(open(first, window), seen(pane), "a link to \(pane.rawValue) shows it, titles the window and selects it in the sidebar")
        }
        let unknown = Health.Problem(id: Health.modelUnknownID, text: "", detail: nil, title: "", since: Date())
        if case .hub(let pane) = MenuProblem(health: unknown).action { first.prepare(pane) }
        expect(open(first, window), seen(.model), "the unknown model's menu row lands on the Model page")

        first.navigation.choose(.licence)
        expect([open(first, window), scratch.string(forKey: key) ?? "nothing"], [seen(.licence), "Licence"],
               "a page chosen in the sidebar or on Home titles the window, is selected, and is kept")
        first.prepare(.general)
        first.navigation.choose(.vocabulary)
        expect([first.prepare(nil) === window, open(first, window) == seen(.vocabulary)], [true, true],
               "Settings… and ⌘, reopen the same window on the page open last")
        let next = controller()
        expect(open(next, next.prepare(nil)), seen(.vocabulary), "and so does the next launch")
        scratch.set("Sidebar", forKey: key)
        let gone = controller()
        expect(open(gone, gone.prepare(nil)), seen(.home), "a kept page that no longer exists: Home")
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
        old.set("100 100 600 700 0 0 1440 900 ", forKey: "NSWindow Frame holdfn.settings")
        old.set("Model", forKey: key)
        HubWindowController.forgetHubFrame(in: old)
        expect([old.string(forKey: "NSWindow Frame holdfn.hub") ?? "gone",
                old.string(forKey: "NSWindow Frame holdfn.settings") ?? "gone", old.string(forKey: key) ?? "gone"],
               ["gone", "gone", "Model"], "the older windows' saved frames are removed at launch, and nothing else")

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
        editing.navigation.choose(.model)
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

        // Tab from a snippet's phrase goes on to its text, not back into the
        // phrase: the window's key-view loop was worked out once, for Home.
        let saved = folder.appendingPathComponent("snippets.json")
        try? Snippets.write([Snippet(trigger: "my email", text: "you@example.com")], to: saved)
        let tabbing = controller(snippets: saved)
        let tabbed = tabbing.prepare(.home)
        tabbed.alphaValue = 0
        tabbed.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        pump()
        tabbing.prepare(.snippets)
        pump()
        func fields(_ view: NSView) -> [NSTextField] {
            ((view as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? []) + view.subviews.flatMap(fields)
        }
        func focused() -> NSTextField? {
            ((tabbed.firstResponder as? NSTextView)?.delegate as? NSTextField) ?? tabbed.firstResponder as? NSTextField
        }
        let row = tabbed.contentView.map(fields)?.sorted { $0.convert(NSPoint.zero, to: nil).x < $1.convert(NSPoint.zero, to: nil).x } ?? []
        if row.count >= 2 {
            tabbed.makeFirstResponder(row[0])
            pump()
            let before = focused() === row[0]
            func press(_ flags: NSEvent.ModifierFlags) -> Bool {
                guard let tab = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                    windowNumber: tabbed.windowNumber, context: nil, characters: "\t",
                    charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48)
                else { return false }
                let moved = HubWindowController.tab(tab, in: tabbed)
                pump()
                return moved
            }
            let forward = press([])
            let there = focused() === row[1]
            let back = press(.shift)
            expect([before, forward, there, back, focused() === row[0]], [true, true, true, true, true],
                   "Tab in a snippet's phrase moves to its text, and ⇧Tab back")
        } else {
            expect(row.count, 2, "a snippet's two fields, to Tab between")
        }
        tabbed.delegate = nil
        tabbed.close()

        // Meetfacts' page and cards (its Studio.Tokens), which have no
        // Increase Contrast values of their own.
        let looks: [NSAppearance.Name] = [
            .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
        ]
        expect(looks.map { String(format: "%06X", Self.hex(Studio.surface, $0)) }, ["F1F3F4", "1D2326", "F1F3F4", "1D2326"],
               "the page is the surface, light, dark and both with Increase Contrast")
        expect(looks.map { String(format: "%06X", Self.hex(Studio.raised, $0)) }, ["FBFCFC", "293237", "FBFCFC", "293237"],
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
