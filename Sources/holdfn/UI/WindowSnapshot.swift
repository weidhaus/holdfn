import AppKit
import ArgumentParser
import SwiftUI

/// Temporary: renders HoldFn's window, page by page, light and dark, to PNGs.
struct WindowSnapshot: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "window-snapshot", shouldDisplay: false)
    @Option var out: String

    func run() throws {
        MainActor.assumeIsolated { runMain() }
    }

    @MainActor
    private func runMain() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let dir = URL(fileURLWithPath: out)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-snap-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        setenv("HOLDFN_CONFIG", scratch.appendingPathComponent("config.json").path, 1)
        let last = scratch.appendingPathComponent("last.txt")
        try? Data("Could we move Thursday's review to 3 pm? I'd like Priya to walk us through the new onboarding numbers first.".utf8).write(to: last)
        setenv("HOLDFN_LAST_TRANSCRIPT", last.path, 1)
        try? Config.set("hotkey", to: "right-command")
        let menu = MenuBarController(
            settings: .init(hotkey: Hotkey.named("right-command") ?? .default, deviceUID: nil, idleSeconds: 30, alwaysOn: false,
                            modelID: "parakeet-tdt-0.6b"),
            statusBar: nil, storedLicence: { (nil, nil) })

        let words = scratch.appendingPathComponent("vocabulary.txt")
        try? Data("Kowalczyk\nMeetfacts: meet facts, meat facts\nPriya Raman\nKubernetes: cuba netties\n".utf8).write(to: words)
        let tonesURL = scratch.appendingPathComponent("tones.json")
        var chat = Tone(target: .category(.personalChat), style: .casual)
        chat.lowercaseStart = true
        var mail = Tone(target: .category(.email), style: .formal, address: .formal)
        mail.everyTake = true
        try? Tones.write([chat, mail], to: tonesURL)
        let commands = scratch.appendingPathComponent("commands.json")

        for dark in [false, true] {
            app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let nav = HubNavigation()
            nav.appearance = dark ? .dark : .light
            let controller = HubWindowController(
                defaults: UserDefaults(suiteName: "holdfn-snap-\(UUID())")!, frameName: nil, navigation: nav
            ) { pane in
                let page: AnyView?
                switch pane {
                case .vocabulary: page = AnyView(VocabularyPane(url: words))
                case .tones: page = AnyView(TonesPane(url: tonesURL, pro: true))
                case .rephrase:
                    page = AnyView(VStack(alignment: .leading, spacing: Studio.Space.xl) {
                        RephraseSection(hotkey: .default, latch: nil)
                        CommandSection(hotkey: .default, latch: nil, pro: true, url: commands)
                    })
                default: page = nil
                }
                let host = NSHostingController(rootView: HubView(pane: pane, menuBar: menu, navigation: nav, page: page))
                host.sizingOptions = []
                return host
            }
            controller.menuBar = menu
            for pane in [HubView.Pane.home, .dictation, .rephrase, .vocabulary, .general, .tones] {
                let window = controller.prepare(pane)
                window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
                window.orderFront(nil)
                RunLoop.main.run(until: Date().addingTimeInterval(1.5))
                let name = pane.rawValue.lowercased().replacingOccurrences(of: " & ", with: "-")
                // The window as the window server composites it: its own
                // windows need no Screen Recording permission.
                typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
                if let symbol = dlsym(dlopen(nil, RTLD_NOW), "CGWindowListCreateImage"),
                    let image = unsafeBitCast(symbol, to: Capture.self)(.null, 8, UInt32(window.windowNumber), 1 | 8)?
                        .takeRetainedValue()
                {
                    let rep = NSBitmapImageRep(cgImage: image)
                    let path = dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light")-wm.png")
                    try? rep.representation(using: .png, properties: [:])?.write(to: path)
                    print(path.path)
                }
                guard let frame = window.contentView?.superview,
                    let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds)
                else { continue }
                frame.cacheDisplay(in: frame.bounds, to: rep)
                let path = dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
                try? rep.representation(using: .png, properties: [:])?.write(to: path)
                print(path.path)
            }
        }
        _ = app
    }
}
