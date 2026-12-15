import AppKit
import ArgumentParser
import SwiftUI

/// Temporary: renders Settings › Tones and the Command Mode section to PNGs.
struct WritingSnapshot: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "writing-snapshot", shouldDisplay: false)
    @Option var out: String

    func run() throws {
        MainActor.assumeIsolated { runMain() }
    }

    @MainActor
    private func runMain() {
        let app = NSApplication.shared
        let dir = URL(fileURLWithPath: out)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-snap-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        setenv("HOLDFN_CONFIG", scratch.appendingPathComponent("config.json").path, 1)
        let tonesURL = scratch.appendingPathComponent("tones.json")
        var chat = Tone(target: .category(.personalChat), style: .casual)
        chat.lowercaseStart = true
        chat.dropFinalPeriod = true
        var mail = Tone(target: .category(.email), style: .formal, address: .formal)
        mail.everyTake = true
        var slack = Tone(target: .app(id: "com.tinyspeck.slackmacgap", name: "Slack"), style: .casual, address: .informal)
        slack.instructions = "Sign off with – C. No exclamation marks."
        slack.dropFinalPeriod = true
        let gmail = Tone(target: .title("Gmail"), style: .neutral, address: .formal)
        try? Tones.write([chat, mail, slack, gmail], to: tonesURL)
        let emptyURL = scratch.appendingPathComponent("none.json")
        let commandsURL = scratch.appendingPathComponent("commands.json")

        func shot(_ name: String, _ view: some View, dark: Bool) {
            let root = view
                .padding(Studio.Space.xl)
                .frame(width: HubView.width, alignment: .topLeading)
                .background(Studio.surface)
                .tint(Studio.accentInk)
                .environment(\.colorScheme, dark ? .dark : .light)
            let host = NSHostingView(rootView: root)
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let size = host.fittingSize
            host.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = host.appearance
            window.contentView = host
            window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
            window.orderFront(nil)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(1.0))
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            let path = dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
            try? rep.representation(using: .png, properties: [:])?.write(to: path)
            print(path.path)
        }
        for dark in [false, true] {
            shot("tones-filled", TonesPane(url: tonesURL, pro: true), dark: dark)
            shot("tones-empty", TonesPane(url: emptyURL, pro: true), dark: dark)
            shot("tones-locked", TonesPane(url: emptyURL, pro: false), dark: dark)
            shot("command", CommandSection(hotkey: .default, latch: nil, pro: true, url: commandsURL), dark: dark)
        }
        _ = app
    }
}
