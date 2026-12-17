import AppKit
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
    /// The app's tone for this take (`Tones`), Pro only.
    private var tone: Tone?
    /// Command Mode's settings for this take; nil when it may not run.
    private var command: CommandSettings?
    /// Rephrase on a selection edits it as a command would (Pro): the
    /// settings it runs with; nil when it may not.
    private var editing: CommandSettings?
    /// The selection was read because Rephrase was asked for, not Command:
    /// with nothing selected, the take is rephrased as before.
    private var readForRephrase = false
    private var commandModifier: RephraseModifier?
    /// What the command works on, read once its modifier is first held.
    private var source = CommandSource.none
    /// The app in front as the key went down, whose selection is read.
    private var app: NSRunningApplication?
    /// The modifiers this take listens for, which Translate's avoids.
    var modifiers: [RephraseModifier] { [modifier, commandModifier].compactMap { $0 } }
    /// The last command said, run again by a command take with nothing said.
    private(set) var lastInstruction: String?
    /// How an app's selection is read: Accessibility, or a stand-in in
    /// `selftest`.
    var selected: (NSRunningApplication) -> SelectedText.Reading = { SelectedText.read(from: $0) }
    /// Where saved commands come from: the file, or none in `selftest`.
    var savedCommands: () -> [SavedCommand] = { SavedCommands.read() }
    /// The rewrite running now, and the take it is rewriting (`cancel`,
    /// `quitting`).
    private var running: (race: RephraseRace, text: String)?
    /// What does the rewriting: the model the settings name. A stand-in in
    /// `selftest`.
    var engine: @Sendable (RewriteTask, RephraseModel, AppleRephrase.Warm?, Double) async throws -> String = Rephrase.attempt

    /// The key went down. The switch decides whether this take can be
    /// rephrased at all; off, a trigger word is typed as said. Free since
    /// 1.2.32, so no licence is asked — but tones and Command Mode are Pro
    /// (`pro`). `tone`: the app's, as `Tones.current` found it. Command Mode
    /// uses Rephrase's model and wait, so it runs only with Rephrase on.
    func begin(pro: Bool = false, hotkey: Hotkey, latch: LatchKey?, tone: Tone? = nil, app: NSRunningApplication? = nil) {
        let file = RephraseSettings.fromFile()
        settings = file.on ? file : nil
        modifier = settings.flatMap { RephraseModifier.resolve($0.modifier, hotkey: hotkey, latch: latch) }
        held = false
        warm = nil
        self.tone = pro && settings != nil ? tone : nil
        let commands = CommandSettings.fromFile()
        editing = pro && settings != nil ? commands : nil
        command = commands.on ? editing : nil
        commandModifier = command.flatMap {
            CommandSettings.resolve($0.modifier, hotkey: hotkey, latch: latch, rephrase: modifier)
        }
        source = .none
        readForRephrase = false
        self.app = app
    }

    /// A modifier event the take may hear it from (`HotkeyMonitor.onFlags`,
    /// which decides which). Held once is enough, and warms the model at
    /// once.
    func flagsChanged(_ flags: CGEventFlags) {
        if let commandModifier, source == .none, flags.contains(commandModifier.flag) {
            source = .reading
            readForRephrase = false
            logStamped("  \(commandModifier.rawValue) held: this take is a command")
            // Off the event tap's callback: Accessibility may take 0.3 s.
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.readSelection() }
            }
            return
        }
        guard let modifier, !held, flags.contains(modifier.flag) else { return }
        held = true
        logStamped("  \(modifier.rawValue) held: this take will be rephrased")
        prewarm(.rephrase)
        readForEditing()
    }

    /// Rephrase asked for with text selected: what is said is what to do to
    /// the selection — "make it a Slack message, friendlier" — not text to
    /// type over it. Read now, as a command take reads it.
    private func readForEditing() {
        guard editing != nil, source == .none else { return }
        source = .reading
        readForRephrase = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.readSelection() }
        }
    }

    /// A key of its own began this take (`HotkeyMonitor.Intent`): as if its
    /// modifier had been held from the first moment.
    func ask(_ intent: HotkeyMonitor.Intent) {
        switch intent {
        case .dictate, .translate:
            return
        case .rephrase:
            guard settings != nil, !held else { return }
            held = true
            logStamped("  rephrase key: this take will be rephrased")
            prewarm(.rephrase)
            readForEditing()
        case .command:
            guard command != nil, source == .none else { return }
            source = .reading
            readForRephrase = false
            logStamped("  command key: this take is a command")
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.readSelection() }
            }
        }
    }

    /// A live preview pass: one that already ends in a trigger word makes
    /// the rewrite likely, so the model is warmed before the key comes up.
    func heard(_ preview: String) {
        guard let settings, let style = RephraseTrigger.match(preview, words: settings.words)?.style else { return }
        prewarm(style)
    }

    private func prewarm(_ style: RephraseStyle) {
        guard let settings, settings.model == .apple, source == .none else { return }
        let instructions = RephrasePrompt.instructions(style, tone: tone)
        guard warm?.instructions != instructions else { return }
        warm = AppleRephrase.prewarm(instructions: instructions)
    }

    /// The selection, as the command modifier is first held. A selection
    /// read warms Apple's model for an edit; none, for writing.
    private func readSelection() {
        guard source == .reading else { return }
        source = app.map { CommandSource(selected($0)) } ?? .unreadable
        if readForRephrase {
            guard source.text != nil else {
                // Nothing to edit: an ordinary Rephrase take.
                source = .none
                return
            }
            logStamped("  rephrase on a selection: this take is a command")
        }
        switch source {
        case .selection(let text): logStamped("  command: \(text.count) characters selected")
        case .nothing: logStamped("  command: nothing selected — it writes new text")
        default: logStamped("  command: the selection can’t be read in this app")
        }
        if let settings, settings.model == .apple {
            warm = AppleRephrase.prewarm(instructions: CommandPrompt.instructions(editing: source.text != nil))
        }
    }

    /// What this take asks of the rewrite, fixed as its key comes up; nil
    /// when it may not ask for one. The warm session goes with the take.
    func request() -> RephraseRequest? {
        defer { warm = nil }
        // Held so late that the read has not run: read now, the selection is
        // still there — nothing has been typed.
        if source == .reading { readSelection() }
        let asked = source == .none ? nil : (readForRephrase ? editing : command).map {
            CommandRequest(settings: $0, source: source, app: app?.localizedName ?? "this app")
        }
        return settings.map { RephraseRequest(settings: $0, modifierHeld: held, warm: warm, tone: tone, command: asked) }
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
        let task = RewriteTask.rephrase(text, style: style, tone: request.tone)
        let result = await Rephrase.outcome(of: text, timeout: timeout, race: race) {
            try await engine(task, model, warm, timeout)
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
        // "never merge this" typed as "merge this": the failure dictation
        // users fear most, and one no fact check sees.
        if CommandCheck.negationCount(text) > 0, CommandCheck.negationCount(result.text) == 0 {
            logStamped("  rephrase (\(style.rawValue)) kept as spoken after \(took): lost every negation")
            return (text, .kept("the rewrite lost a “not”"))
        }
        logStamped("  rephrased (\(style.rawValue)) in \(took) · \(text.count) → \(result.text.count) chars")
        return (result.text, nil)
    }

    /// A command, run: the result, or why there is none (`fallback`), or why
    /// it must not replace the selection (`held`, with the result, which
    /// then goes to the clipboard). `instruction` is what was said, saved
    /// commands not yet expanded; said empty, the last command runs again.
    func run(
        _ instruction: String, request: RephraseRequest, command: CommandRequest
    ) async -> CommandOutcome {
        let saved = savedCommands()
        let spoken = instruction.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard let said = spoken.isEmpty ? lastInstruction : Optional(instruction) else { return .nothingSaid }
        lastInstruction = said
        let expanded = SavedCommands.expand(said, with: saved)
        let selection = command.source.text
        if let selection, selection.count > CommandPrompt.limit(request.settings.model) {
            return .failed("the selection is too long for this model")
        }
        let race = RephraseRace()
        running = (race, selection ?? "")
        defer { running = nil }
        let started = Date()
        let model = request.settings.model
        let warm = request.warm
        // A long selection takes a while to write out again.
        let timeout = max(request.settings.timeout, 30)
        let engine = self.engine
        let task = RewriteTask.command(expanded, selection: selection)
        let result = await Rephrase.outcome(
            of: selection ?? "", timeout: timeout, race: race, clean: { CommandPrompt.finish($0, instruction: expanded) }
        ) {
            try await engine(task, model, warm, timeout)
        }
        let took = String(format: "%.2fs", Date().timeIntervalSince(started))
        if let fallback = result.fallback {
            logStamped("  command fell back after \(took): \(fallback)")
            return .fellBack(fallback)
        }
        // Apple's small model hands a long selection back as it was more
        // often than it follows a long instruction: say so, rather than
        // "Replaced" with nothing changed.
        if let selection, CommandCheck.unchanged(selection, result.text) {
            logStamped("  command changed nothing after \(took)")
            return .failed("the model gave the text back as it was")
        }
        if let selection, command.settings.check,
            let problem = CommandCheck.problem(selection: selection, result: result.text, instruction: expanded)
        {
            logStamped("  command held after \(took): \(problem)")
            return .held(result.text, why: problem)
        }
        logStamped("  command ran in \(took) · \(selection?.count ?? 0) → \(result.text.count) chars")
        return .done(result.text, said: said)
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
