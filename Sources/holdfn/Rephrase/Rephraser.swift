import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// Rephrase's part of a take, held by `TakeSession`: the settings and
/// modifier as the key went down, whether the modifier was held, the Apple
/// session warmed when a rewrite became likely, and the rewrite itself.
@MainActor
final class Rephraser {
    /// This take's settings; nil when it may not be rephrased: switched off.
    private var settings: RephraseSettings?
    private var modifier: RephraseModifier?
    private var held = false
    private var warm: AppleRephrase.Warm?
    /// The rewrite running now, and the take it is rewriting (`cancel`,
    /// `quitting`).
    private var running: (race: RephraseRace, text: String)?
    /// What does the rewriting: the model the settings name. A stand-in in
    /// `selftest`.
    var engine: @Sendable (String, RephraseStyle, RephraseModel, AppleRephrase.Warm?, Double) async throws -> String = Rephrase.attempt

    /// The key went down. The switch decides whether this take can be
    /// rephrased at all; off, a trigger word is typed as said. Free since
    /// 1.2.32, so no licence is asked.
    func begin(hotkey: Hotkey, latch: LatchKey?) {
        let file = RephraseSettings.fromFile()
        settings = file.on ? file : nil
        modifier = settings.flatMap { RephraseModifier.resolve($0.modifier, hotkey: hotkey, latch: latch) }
        held = false
        warm = nil
    }

    /// A modifier event the take may hear it from (`HotkeyMonitor.onFlags`,
    /// which decides which). Held once is enough, and warms the model at
    /// once.
    func flagsChanged(_ flags: CGEventFlags) {
        guard let modifier, !held, flags.contains(modifier.flag) else { return }
        held = true
        logStamped("  \(modifier.rawValue) held: this take will be rephrased")
        prewarm(.rephrase)
    }

    /// A live preview pass: one that already ends in a trigger word makes
    /// the rewrite likely, so the model is warmed before the key comes up.
    func heard(_ preview: String) {
        guard let settings, let style = RephraseTrigger.match(preview, words: settings.words)?.style else { return }
        prewarm(style)
    }

    private func prewarm(_ style: RephraseStyle) {
        guard let settings, settings.model == .apple, warm?.style != style else { return }
        warm = AppleRephrase.prewarm(style)
    }

    /// What this take asks of the rewrite, fixed as its key comes up; nil
    /// when it may not ask for one. The warm session goes with the take.
    func request() -> RephraseRequest? {
        defer { warm = nil }
        return settings.map { RephraseRequest(settings: $0, modifierHeld: held, warm: warm) }
    }

    /// The text to land, and why when it is the take as spoken. `cancel`,
    /// while this runs, makes it the take as spoken at once.
    func rewrite(_ text: String, style: RephraseStyle, request: RephraseRequest) async -> (text: String, fallback: RephraseFallback?) {
        let race = RephraseRace()
        running = (race, text)
        defer { running = nil }
        let started = Date()
        let model = request.settings.model
        let warm = request.warm
        let timeout = request.settings.timeout
        let engine = self.engine
        let result = await Rephrase.outcome(of: text, timeout: timeout, race: race) {
            try await engine(text, style, model, warm, timeout)
        }
        let took = String(format: "%.2fs", Date().timeIntervalSince(started))
        if let fallback = result.fallback {
            logStamped("  rephrase (\(style.rawValue)) fell back after \(took): \(fallback) — typing the take as spoken")
            return (text, fallback)
        }
        if let miss = RephraseGuard.verdict(original: text, rewrite: result.text, style: style) {
            logStamped("  rephrase (\(style.rawValue)) kept as spoken after \(took): \(miss.log)")
            return (text, .kept(miss.note))
        }
        logStamped("  rephrased (\(style.rawValue)) in \(took) · \(text.count) → \(result.text.count) chars")
        return (result.text, nil)
    }

    /// End the rewrite running now, if any, as `.cancelled`: the take as
    /// spoken lands at once. Esc, while the pill says so, and
    /// `TakeSession.interrupt`.
    func cancel() {
        running?.race.finish(.failure(.cancelled))
    }

    /// HoldFn is quitting — the menu, a logout — with a rewrite running,
    /// and nothing after this runs: the take as spoken goes on the
    /// clipboard, as an interrupted take's does, not out with the process.
    func quitting() {
        guard let text = running?.text else { return }
        let copied = TranscriptRecall.copy(text, recovery: true)
        logStamped("  quitting mid-rewrite — " + (copied ? "the take is on the clipboard" : "copying it failed"))
    }
}

/// Esc, as a hot key held only while a rewrite's pill shows
/// (`TakeSession.rephrased`). Not through the hotkey tap, which reads a
/// keyDown only with the push-to-talk key's modifier down and stays that
/// way; and taken, not passed on, so the Esc meant for HoldFn does not also
/// close or cancel something in the app the text is going to.
@MainActor
enum EscapeKey {
    private static var hotKey: EventHotKeyRef?
    private static var handler: EventHandlerRef?
    private static var pressed: (() -> Void)?

    /// Listen for Esc until `stop`. False, holding nothing, when macOS would
    /// not register it — another app holds Esc as its own hot key — and the
    /// pill then does not offer it; the timeout still ends the rewrite.
    static func watch(_ action: @escaping () -> Void) -> Bool {
        stop()
        pressed = action
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            // Carbon delivers hot keys on the main thread's event loop.
            MainActor.assumeIsolated { EscapeKey.pressed?() }
            return noErr
        }, 1, &type, nil, &handler)
        let registered = RegisterEventHotKey(
            UInt32(kVK_Escape), 0, EventHotKeyID(signature: 0x484F_4C44, id: 1),  // "HOLD"
            GetApplicationEventTarget(), 0, &hotKey)
        guard installed == noErr, registered == noErr else {
            stop()
            return false
        }
        return true
    }

    static func stop() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
        pressed = nil
    }
}
