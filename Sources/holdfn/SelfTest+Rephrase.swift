import AppKit
import CoreGraphics
import Foundation
import Synchronization

#if canImport(FoundationModels)
    import FoundationModels
#endif

/// Rephrase: trigger words, the order a transcript is worked on, the
/// modifier against every hotkey mode, the Pro gate, every way a rewrite
/// falls back to the take as spoken, the reply cleaned, the oMLX request,
/// and the settings. No model and no server: oMLX answers through a stub
/// protocol, and Apple's model only with `--model`.
extension SelfTest {
    func rephrase(_ c: Checks) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-selftest-rephrase-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // No check reads the person's settings, and none warms Apple's model:
        // the scratch file names an oMLX model.
        setenv("HOLDFN_CONFIG", folder.appendingPathComponent("config.json").path, 1)
        defer {
            unsetenv("HOLDFN_CONFIG")
            try? FileManager.default.removeItem(at: folder)
        }
        try Config.set(RephraseSettings.modelKey, to: RephraseModel.omlx("selftest").stored)

        rephraseTriggers(c)
        try rephrasePipeline(c, folder: folder)
        rephraseModifier(c)
        rephraseProGate(c)
        rephraseFallbacks(c)
        rephraseInterrupted(c)
        rephraseCleaning(c)
        rephraseOMLX(c)
        try rephraseSettings(c)
        rephraseOverlay(c)
        rephraseGuard(c)
        rephraseLive(c)
    }

    private func rephraseTriggers(_ c: Checks) {
        print("\nRephraseTrigger.match")
        let words = RephraseSettings().words
        func match(_ text: String, _ triggers: [RephraseStyle: [String]]? = nil) -> String {
            RephraseTrigger.match(text, words: triggers ?? words).map { "\($0.style.rawValue): \($0.text)" } ?? "none"
        }
        c.expect(match("Thanks for the slides, rephrase."), "rephrase: Thanks for the slides", "rephrase, after a comma")
        c.expect(match("Hi Tom, thanks for the slides. As email."), "email: Hi Tom, thanks for the slides.",
                 "as email: the full stop before it is the sentence's, and stays")
        c.expect(match("Hi Tom, thanks for the slides, shorter"), "shorter: Hi Tom, thanks for the slides", "shorter")
        c.expect(match("thanks for the slides, AS EMAIL!"), "email: thanks for the slides", "any case, trailing punctuation")
        c.expect(match("thanks for the slides, “as email.”"), "email: thanks for the slides", "in quotes")
        c.expect(match("thanks for the slides, as, email,"), "email: thanks for the slides", "Parakeet's commas between the words")
        c.expect(match("thanks for the slides. As an email."), "email: thanks for the slides.", "as an email")
        c.expect(match("thanks for the slides, as e-mail"), "email: thanks for the slides", "as e-mail")
        c.expect(match("thanks for the slides. As E Mail."), "email: thanks for the slides.", "as E Mail")
        c.expect(match("thanks for the slides; as mail"), "email: thanks for the slides", "as mail, after a semicolon")

        print("\nRephraseTrigger.match — the pause, as Parakeet and Whisper write it")
        c.expect(match("Can you send me the invoice. As email."), "email: Can you send me the invoice.", "a full stop")
        c.expect(match("Can you send me the invoice? As email."), "email: Can you send me the invoice?", "a question mark")
        c.expect(match("We ship on Friday! Shorter."), "shorter: We ship on Friday!", "an exclamation mark")
        c.expect(match("We ship on Friday: shorter"), "shorter: We ship on Friday", "a colon")
        c.expect(match("We ship on Friday... shorter."), "shorter: We ship on Friday...", "Whisper's three dots")
        c.expect(match("We ship on Friday… shorter"), "shorter: We ship on Friday…", "an ellipsis")
        c.expect(match("Wir verschieben das Meeting mit Herrn Becker – umformulieren"),
                 "rephrase: Wir verschieben das Meeting mit Herrn Becker", "an en dash")
        c.expect(match("We ship on Friday - shorter."), "shorter: We ship on Friday", "Whisper's spaced hyphen")
        c.expect(match("We ship on Friday — shorter"), "shorter: We ship on Friday", "an em dash")

        print("\nRephraseTrigger.match — German")
        c.expect(match("Ich komme morgen um zehn, umformulieren."), "rephrase: Ich komme morgen um zehn", "umformulieren")
        c.expect(match("Hallo Anna, ich komme morgen. Als E-Mail."), "email: Hallo Anna, ich komme morgen.", "als E-Mail")
        c.expect(match("Hallo Anna, ich komme morgen, als Mail"), "email: Hallo Anna, ich komme morgen", "als Mail")
        c.expect(match("Hallo Anna, ich komme morgen, als eine E-Mail"), "email: Hallo Anna, ich komme morgen", "als eine E-Mail")
        c.expect(match("Das Meeting war zu lang, Kürzer!"), "shorter: Das Meeting war zu lang", "kürzer")
        c.expect(match("Das Angebot ist zu teuer, as email."), "email: Das Angebot ist zu teuer", "an English trigger in German dictation")
        c.expect(match("We need it by Friday, umformulieren"), "rephrase: We need it by Friday", "and a German one in English")

        print("\nRephraseTrigger.match — not a trigger")
        c.expect(match("Please rephrase the second paragraph."), "none", "rephrase mid-sentence is a word")
        c.expect(match("Send it as email tomorrow."), "none", "as email mid-sentence is words")
        c.expect(match("Kannst du das kürzer machen?"), "none", "kürzer mid-sentence")
        c.expect(match("Can you send me the invoice as an email?"), "none", "as an email at the end, with no pause: words")
        c.expect(match("The days are getting shorter."), "none", "shorter at the end, with no pause")
        c.expect(match("Der Weg ist kürzer."), "none", "kürzer at the end, with no pause")
        c.expect(match("Ich schicke es als E-Mail"), "none", "als E-Mail, with no pause")
        c.expect(match("Bitte noch einmal umformulieren"), "none", "umformulieren, with no pause")
        c.expect(match("the follow-up shorter"), "none", "a hyphen inside a word before it is no pause")
        c.expect(match("the follow-shorter"), "none", "nor one joining the trigger on")
        c.expect(match("He said “shorter”"), "none", "nor a quote alone")
        c.expect(match("Rephrase."), "none", "a take that is only the trigger is typed")
        c.expect(match("as email"), "none", "and so is one that is only the phrase")
        c.expect(match("thanks, as email a"), "none", "an article after the phrase is no phrase")
        c.expect(match("thanks, email"), "none", "half the phrase is not the phrase")
        c.expect(match("I sent the mail"), "none", "mail alone is not as email")
        c.expect(match("thanks, tl dr", [.shorter: ["TL;DR"]]), "shorter: thanks", "words of one's own, punctuated as typed")
        c.expect(match("thanks, shorter", [.shorter: []]), "none", "a style with no words is never asked for")
    }

    /// The stop phrase first, then the trigger, then fillers and the
    /// vocabulary — which would otherwise spell the trigger away first.
    private func rephrasePipeline(_ c: Checks, folder: URL) throws {
        print("\nTakeSession.prepare — the order")
        let url = folder.appendingPathComponent("vocabulary.txt")
        try Data("Emil\nShorten\n".utf8).write(to: url)
        guard let vocabulary = VocabularyCorrector(url: url) else { return c.expect(false, true, "the vocabulary loads") }
        let polish: (String) -> String = { vocabulary.correct(TextCleaner.removeFillers($0)) }
        c.expect(polish("thanks, as email"), "Thanks, as Emil", "the vocabulary alone turns email into Emil")
        c.expect(polish("make it shorter"), "Make it Shorten", "and shorter into Shorten")

        let request = RephraseRequest(settings: RephraseSettings(), modifierHeld: false)
        func prepared(_ raw: String, stop: String? = "over and out", _ rephrase: RephraseRequest? = request) -> String {
            let out = TakeSession.prepare(raw, stopPhrase: stop, rephrase: rephrase, polish: polish)
            return "\(out.style?.rawValue ?? "none"): \(out.text)"
        }
        c.expect(prepared("Um, hi Tom, thanks for the slides, as email"), "email: Hi Tom, thanks for the slides",
                 "the trigger comes off before the vocabulary sees it; the filler after")
        c.expect(prepared("Um, the build failed again, shorter."), "shorter: The build failed again", "shorter, the same")
        c.expect(prepared("Hi Tom, thanks for the slides, as email, over and out."), "email: Hi Tom, thanks for the slides",
                 "the stop phrase comes off first, then the trigger")
        c.expect(prepared("Hi Tom, thanks, over and out, as email"), "email: Hi Tom, thanks, over and out",
                 "said the other way round, the stop phrase is not at the end, and stays")
        c.expect(prepared("Hi Tom, thanks for the slides, as email, over and out.", stop: nil),
                 "none: Hi Tom, thanks for the slides, as Emil, over and out.", "with no stop phrase, nothing ends in a trigger")
        c.expect(prepared("Ich wollte nur sagen, äh, dass das Angebot zu teuer ist, als E-Mail."),
                 "email: Ich wollte nur sagen, dass das Angebot zu teuer ist", "German, a filler removed after the trigger came off")
        c.expect(prepared("Please rephrase the second paragraph."), "none: Please rephrase the second paragraph.",
                 "a word in mid-sentence passes through untouched")
        let held = RephraseRequest(settings: RephraseSettings(), modifierHeld: true)
        c.expect(prepared("so um the build failed", held), "rephrase: So the build failed", "the modifier asks for rephrase")
        c.expect(prepared("thanks, as email", held), "email: Thanks", "and a trigger said as well names the style")
        c.expect(prepared("Can you send me the invoice as an email?", held), "rephrase: Can you send me the invoice as an Emil?",
                 "with no pause before it, the modifier rewrites every word said")
        c.expect(prepared("Can you send me the invoice as an email?"), "none: Can you send me the invoice as an Emil?",
                 "and without it, every word is typed")
        c.expect(prepared("Um, rephrase."), "none: Rephrase.", "a trigger with only a filler before it is the whole take, typed")

        print("\nTakeSession.prepare — what Copy Last Transcript keeps")
        func spoken(_ raw: String, _ rephrase: RephraseRequest? = request) -> String {
            TakeSession.prepare(raw, stopPhrase: "over and out", rephrase: rephrase, polish: { TextCleaner.removeFillers($0) }).spoken
        }
        c.expect(spoken("Um, hi Tom, thanks for the slides, as email, over and out."), "Hi Tom, thanks for the slides, as email",
                 "the take with its trigger, the stop phrase and fillers gone as for any take")
        c.expect(spoken("Um, the build failed again. Shorter."), "The build failed again. Shorter.", "shorter, the same")
        c.expect(spoken("so um the build failed", held), "So the build failed", "the modifier: the take as said")
        c.expect(spoken("The days are getting shorter."), "The days are getting shorter.", "no trigger: the same as typed")
        c.expect(spoken("thanks, as email", nil), "Thanks, as email", "and without Pro")
    }

    /// A take driven through the real state machine, each event's flags
    /// handed on as `HotkeyMonitor.handle` hands them to `onFlags`, which
    /// `HoldFn` wires to `TakeSession.flagsChanged` while the take is open.
    /// `fromMenu`: started from the menu, locked from the first. Whether the
    /// modifier was held, as the take ended; nil when no take ended.
    private func heldThrough(
        _ hotkey: Hotkey, latch: LatchKey?, sticky: Bool = false, fromMenu: Bool = false,
        _ events: [(code: Int64, flags: CGEventFlags, at: Double)]
    ) -> Bool? {
        MainActor.assumeIsolated {
            let rephraser = Rephraser()
            var state = HotkeyMonitor.State()
            var open = fromMenu
            if fromMenu {
                state.mode = .locked
                rephraser.begin(hotkey: hotkey, latch: latch)
            }
            var held: Bool?
            let start = Date()
            for event in events {
                let was = state.mode
                let edge = HotkeyMonitor.step(
                    state: &state, hotkey: hotkey, latch: latch, keyCode: event.code, flags: event.flags, sticky: sticky,
                    now: start.addingTimeInterval(event.at))
                let counts = HotkeyMonitor.modifierCounts(event.flags, hotkey: hotkey, was: was, now: state.mode)
                if counts, was == .locked, open { rephraser.flagsChanged(event.flags) }
                if edge == .pressed {
                    open = true
                    rephraser.begin(hotkey: hotkey, latch: latch)
                }
                if edge == .released {
                    open = false
                    held = rephraser.request()?.modifierHeld
                }
                if counts, was != .locked, open { rephraser.flagsChanged(event.flags) }
            }
            return held
        }
    }

    private func rephraseModifier(_ c: Checks) {
        print("\nRephraseModifier.resolve")
        typealias M = RephraseModifier
        let fn = Hotkey.default, shift = LatchKey.named("shift")!, control = LatchKey.named("control")!
        let rightOption = Hotkey.named("right-option")!, rightShift = Hotkey.named("right-shift")!
        let leftControl = Hotkey.named("left-control")!, rightCommand = Hotkey.named("right-command")!
        c.expect(M.resolve(nil, hotkey: fn, latch: nil), .shift, "Fn with no hands-free key: ⇧")
        c.expect(M.resolve(nil, hotkey: fn, latch: shift), .option, "Fn with ⇧ as the hands-free key: ⌥, not ⇧")
        c.expect(M.resolve(nil, hotkey: rightShift, latch: control), .option, "a ⇧ hotkey with ⌃ to go hands-free: ⌥")
        c.expect(M.resolve(nil, hotkey: rightOption, latch: shift), .control, "an ⌥ hotkey: ⌃")
        c.expect(M.resolve(nil, hotkey: leftControl, latch: shift), .option, "a ⌃ hotkey: ⌥")
        c.expect(M.resolve(nil, hotkey: rightCommand, latch: shift), .option, "a ⌘ hotkey: ⌥")
        c.expect(M.resolve("control", hotkey: fn, latch: shift), .control, "a stored choice that fits is kept")
        c.expect(M.resolve("shift", hotkey: fn, latch: shift), .option, "one that now clashes gives way")
        c.expect(M.resolve("off", hotkey: fn, latch: nil), nil, "off is off")
        c.expect(M.options(hotkey: rightOption, latch: shift), [.control], "Settings offers only what fits")

        print("\nThe modifier, from flagsChanged, in each hotkey mode")
        let fnDown: CGEventFlags = [.maskSecondaryFn], up: CGEventFlags = []
        // Held: Fn down, ⌥ down and up during the take, Fn up.
        c.expect(heldThrough(fn, latch: shift, [(63, fnDown, 0), (58, [.maskSecondaryFn, .maskAlternate], 1), (58, fnDown, 1.2), (63, up, 2)]),
                 true, "held: ⌥ during the take")
        c.expect(heldThrough(fn, latch: shift, [(58, [.maskAlternate], 0), (63, [.maskSecondaryFn, .maskAlternate], 0.1), (63, [.maskAlternate], 2)]),
                 true, "held: ⌥ already down as the take starts")
        c.expect(heldThrough(fn, latch: shift, [(63, fnDown, 0), (63, up, 2), (58, [.maskAlternate], 2.1)]),
                 false, "⌥ after the take ended does not count")
        c.expect(heldThrough(fn, latch: shift, [(63, fnDown, 0), (56, [.maskSecondaryFn, .maskShift], 1), (56, fnDown, 1.1), (63, up, 2)]),
                 nil, "⇧ is the hands-free key: it locks the take, and the release ends nothing")
        c.expect(heldThrough(fn, latch: shift, [(63, fnDown, 0), (58, [.maskAlternate], 0.5), (63, [.maskAlternate], 2)]),
                 false, "held: ⌥ on an event without Fn's flag does not count")
        // Hands-free: the latch, then the take runs with no key held, then a
        // tap to finish. ⌥ counts only on that tap.
        c.expect(heldThrough(fn, latch: shift, [
            (63, fnDown, 0), (56, [.maskSecondaryFn, .maskShift], 1), (56, fnDown, 1.1), (63, up, 1.2),
            (58, [.maskAlternate], 5), (58, up, 5.2), (63, fnDown, 8), (63, up, 8.1),
        ]), false, "hands-free: ⌥ typed while talking (⌥L for @, ⌥E for €) asks for nothing")
        c.expect(heldThrough(fn, latch: shift, [
            (63, fnDown, 0), (56, [.maskSecondaryFn, .maskShift], 1), (56, fnDown, 1.1), (63, up, 1.2),
            (58, [.maskAlternate], 7.8), (63, [.maskSecondaryFn, .maskAlternate], 8), (63, [.maskAlternate], 8.1),
        ]), true, "hands-free: ⌥ held as the tap that finishes it")
        c.expect(heldThrough(fn, latch: shift, [
            (63, fnDown, 0), (56, [.maskSecondaryFn, .maskShift], 1), (56, fnDown, 1.1), (63, up, 1.2), (63, fnDown, 8),
        ]), false, "hands-free without ⌥: the latch's ⇧ is no rephrase")
        // Sticky Keys: a tap starts the take, the next ends it.
        c.expect(heldThrough(fn, latch: shift, sticky: true, [(63, fnDown, 0), (58, [.maskSecondaryFn, .maskAlternate], 2), (63, up, 4)]),
                 false, "Sticky Keys: ⌥ tapped during a tapped take asks for nothing")
        c.expect(heldThrough(fn, latch: nil, sticky: true, [
            (63, fnDown, 0), (56, [.maskSecondaryFn, .maskShift], 2), (56, fnDown, 2.1), (63, up, 4),
        ]), false, "Sticky Keys: nor does ⇧ for a capital letter, with ⇧ as the modifier")
        c.expect(heldThrough(fn, latch: shift, sticky: true, [(63, fnDown, 0), (58, [.maskSecondaryFn, .maskAlternate], 3.9), (63, [.maskAlternate], 4)]),
                 true, "Sticky Keys: ⌥ latched as the tap that ends it")
        c.expect(heldThrough(fn, latch: shift, sticky: true, [(63, fnDown, 0), (63, up, 4)]), false, "Sticky Keys without it")
        // Started from the menu: locked from the first.
        c.expect(heldThrough(fn, latch: shift, fromMenu: true, [(58, [.maskAlternate], 1), (58, up, 1.2), (63, fnDown, 3)]),
                 false, "from the menu: ⌥ while talking asks for nothing")
        c.expect(heldThrough(fn, latch: shift, fromMenu: true, [(63, [.maskSecondaryFn, .maskAlternate], 3)]),
                 true, "from the menu: ⌥ held as the key ends it")
        // A modifier-only hotkey that is itself ⌥: ⌃ is the modifier, and the
        // left ⌥ (the hotkey's twin) means nothing.
        c.expect(heldThrough(rightOption, latch: shift, [(61, [.maskAlternate], 0), (58, [.maskAlternate], 1), (61, up, 2)]),
                 false, "right-⌥ hotkey: the left ⌥ is not the modifier")
        c.expect(heldThrough(rightOption, latch: shift, [(61, [.maskAlternate], 0), (59, [.maskAlternate, .maskControl], 1), (61, [.maskControl], 2)]),
                 true, "right-⌥ hotkey: ⌃ is")
        // The 🌐 key is Fn: its own flag is never the modifier.
        c.expect(heldThrough(fn, latch: nil, [(63, fnDown, 0), (63, up, 2)]), false, "Fn alone is no rephrase")

        print("\nHotkeyMonitor.onFlags")
        let monitor = HotkeyMonitor(hotkey: fn, latch: shift)
        monitor.stickyKeysOn = { false }
        var seen: [CGEventFlags] = []
        monitor.onFlags = { seen.append($0) }
        func press(_ code: Int64, _ flags: CGEventFlags) {
            let event = CGEvent(source: nil)
            event?.type = .flagsChanged
            event?.setIntegerValueField(.keyboardEventKeycode, value: code)
            event?.flags = flags
            if let event { monitor.handle(type: .flagsChanged, event: event) }
        }
        press(63, fnDown)
        press(58, [.maskSecondaryFn, .maskAlternate])
        c.expect(seen.map { $0.contains(.maskAlternate) }, [false, true], "a held take's events reach it, its own press included")
        c.expect(monitor.isLocked, false, "and ⌥ during a held take neither locks nor ends it")
        press(58, fnDown)
        press(63, up)
        c.expect(seen.count, 3, "the release, without Fn's flag, does not")

        // Sticky Keys, a stand-in: no latch dwell to wait out.
        monitor.stickyKeysOn = { true }
        monitor.readSticky(now: ProcessInfo.processInfo.systemUptime + 10)
        var order: [String] = []
        monitor.onFlags = { order.append($0.contains(.maskAlternate) ? "⌥" : "flags") }
        monitor.onEvent = { order.append($0 == .pressed ? "pressed" : "released") }
        press(63, fnDown)
        press(58, [.maskSecondaryFn, .maskAlternate])
        press(63, [.maskAlternate])
        c.expect(order, ["pressed", "⌥", "released"],
                 "a locked take hears only the event that ends it, and before it ends")
        monitor.onEvent = nil
        monitor.reset()
        monitor.stickyKeysOn = { false }
        monitor.readSticky(now: ProcessInfo.processInfo.systemUptime + 20)

        print("\nHotkeyMonitor: a key of its own for Rephrase and Command")
        let rightCommand = Hotkey.named("right-command")!, rightControl = Hotkey.named("right-control")!
        monitor.rephraseKey = rightOption
        monitor.commandKey = rightControl
        var took: [String] = []
        monitor.onEvent = { took.append($0 == .pressed ? "pressed" : "released") }
        monitor.onIntent = { took.append("\($0)") }
        monitor.onFlags = nil
        press(61, [.maskAlternate])
        c.expect(monitor.active, rightOption, "right ⌥ alone begins a take on itself")
        press(61, up)
        c.expect(took, ["pressed", "rephrase", "released"], "a rephrase take, ended by letting go of it")
        took = []
        press(62, [.maskControl])
        press(62, up)
        c.expect(took, ["pressed", "command", "released"], "right ⌃ alone: a command take")
        took = []
        press(63, fnDown)
        c.expect(monitor.active, fn, "the push-to-talk key: back to it")
        press(61, [.maskSecondaryFn, .maskAlternate])
        press(61, fnDown)
        press(63, up)
        c.expect(took, ["pressed", "released"], "the rephrase key held during an Fn take begins nothing of its own")
        monitor.onEvent = nil
        monitor.onIntent = nil
        monitor.rephraseKey = nil
        monitor.commandKey = nil
        c.expect(HotkeyMonitor.starter(keyCode: 61, flags: [.maskAlternate], hotkey: fn, rephrase: nil, command: nil).1,
                 .dictate, "with none set, nothing else begins a take")

        print("\nFunctionKeys")
        c.expect(FunctionKeys.conflict(rightCommand, hotkey: Hotkey.named("left-command")!, latch: nil, other: nil) != nil, true,
                 "a key sharing the push-to-talk key's flag is refused")
        c.expect(FunctionKeys.conflict(Hotkey.named("right-shift")!, hotkey: fn, latch: shift, other: nil) != nil, true,
                 "so is one sharing the hands-free key's")
        c.expect(FunctionKeys.conflict(rightControl, hotkey: fn, latch: shift, other: Hotkey.named("left-control")!) != nil, true,
                 "and one sharing the other function key's")
        c.expect(FunctionKeys.conflict(rightOption, hotkey: fn, latch: shift, other: rightControl), nil, "right ⌥ beside Fn is fine")
        c.expect(FunctionKeys.resolve(rephrase: rightOption, command: Hotkey.named("left-option")!, hotkey: fn, latch: shift),
                 FunctionKeys.Keys(rephrase: rightOption, command: nil), "a clash in the file: the second is dropped")
    }

    private func rephraseProGate(_ c: Checks) {
        print("\nRephrase, free since 1.2.32: only its switch gates it")
        let fn = Hotkey.default
        let (on, off): (Bool, Bool) = MainActor.assumeIsolated {
            let rephraser = Rephraser()
            rephraser.begin(hotkey: fn, latch: nil)
            let on = rephraser.request() != nil
            try? Config.set(RephraseSettings.onKey, to: false)
            defer { try? Config.remove(RephraseSettings.onKey) }
            rephraser.begin(hotkey: fn, latch: nil)
            rephraser.flagsChanged([.maskSecondaryFn, .maskShift])
            return (on, rephraser.request() == nil)
        }
        c.expect(on, true, "with no licence at all a take may be rephrased")
        c.expect(off, true, "with the switch off it may not, modifier or not")
        let typed = TakeSession.prepare("Thanks for the slides, as email.", stopPhrase: nil, rephrase: nil) { $0 }
        c.expect(typed.text, "Thanks for the slides, as email.", "switched off, the trigger word is typed as it was said")
        c.expect(typed.style == nil, true, "and nothing is rewritten")
        c.expect(ProFeature.allCases.map(\.rawValue).contains("rephrase"), false, "the licence pane no longer sells it")
        c.expect(ProFeature.allCases.map(\.rawValue).contains("vocabulary"), false, "nor Vocabulary")
    }

    private func rephraseFallbacks(_ c: Checks) {
        print("\nRephrase.outcome — every fallback types the take as spoken")
        let spoken = "so um the build failed again"
        func outcome(timeout: Double = 5, cancelAfter: Double? = nil, _ attempt: @escaping @Sendable () async throws -> String)
            -> (text: String, fallback: RephraseFallback?, took: Double)
        {
            let race = RephraseRace()
            let started = Date()
            let result = try? runBlocking {
                if let cancelAfter {
                    Task {
                        try? await Task.sleep(for: .seconds(cancelAfter))
                        race.finish(.failure(.cancelled))
                    }
                }
                let out = await Rephrase.outcome(of: spoken, timeout: timeout, race: race, attempt)
                return (out.text, out.fallback)
            }
            return (result?.0 ?? "lost", result?.1, Date().timeIntervalSince(started))
        }
        let slow: @Sendable () async throws -> String = {
            try? await Task.sleep(for: .seconds(3))
            return "too late"
        }
        let timedOut = outcome(timeout: 0.2, slow)
        c.expect(timedOut.text, spoken, "timed out: the original")
        c.expect(timedOut.fallback, .timedOut, "and why")
        c.expect(timedOut.took < 1.5, true, "without waiting for the model to finish")
        let cancelled = outcome(cancelAfter: 0.1, slow)
        c.expect(cancelled.text, spoken, "Esc: the original")
        c.expect(cancelled.fallback, .cancelled, "at once")
        c.expect(cancelled.took < 1.5, true, "without waiting for the model either")
        for (fallback, label) in [
            (RephraseFallback.unavailable(AppleRephrase.Problem.off.short), "unavailable"), (.refused, "refused"),
            (.truncated, "cut off at max_tokens"),
        ] {
            let out = outcome { throw fallback }
            c.expect(out.text, spoken, "\(label): the original")
            c.expect(out.fallback, fallback, "\(label): and why")
        }
        let empty = outcome { "  \n" }
        c.expect(empty.text, spoken, "an empty reply: the original")
        c.expect(empty.fallback, .empty, "an empty reply: and why")
        c.expect(outcome { "```\n```" }.fallback, .empty, "a reply that cleans to nothing is empty")
        let failed = outcome { throw URLError(.cannotConnectToHost) }
        c.expect(failed.text, spoken, "any other error: the original")
        c.expect(failed.fallback.map { if case .failed = $0 { return true } else { return false } }, true, "as failed")
        let declined = outcome { "I’m sorry, but I can’t help with that request." }
        c.expect(declined.text, spoken, "a refusal in prose, not an error: the original")
        c.expect(declined.fallback, .refused, "as refused")
        c.expect(Rephrase.declines("I'm sorry I missed your call.", original: "Um, so, I’m sorry I missed your call"), false,
                 "the speaker's own apology is theirs, wherever they said it")
        c.expect(Rephrase.declines("I cannot attend on Friday.", original: "I, um, I cannot attend on Friday"), false,
                 "and so is their own I cannot")
        c.expect(Rephrase.declines("Es tut mir leid, dabei kann ich nicht helfen.", original: "Also das Angebot ist zu teuer"), true,
                 "and a German refusal")
        let take = "Also das Angebot ist zu teuer"
        for refusal in [
            "Sorry, I can’t rewrite that.", "I apologize, but I can't help with this.", "I apologise, but that is not something I can do.",
            "Unfortunately, I can't assist with that request.", "Leider kann ich diesen Text nicht umformulieren.",
        ] {
            c.expect(Rephrase.declines(refusal, original: take), true, "a refusal: \(refusal)")
        }
        c.expect(Rephrase.declines("Sorry, I missed your call.", original: "so sorry I missed your call"), false,
                 "the speaker's own sorry, without Parakeet's comma, is still theirs")
        c.expect(Rephrase.declines("Unfortunately, I can't make it on Friday.", original: "unfortunately I can't make it on Friday"),
                 false, "and their own unfortunately")
        c.expect(Rephrase.declines("Sorry, it's late, but here is the update.", original: take), false,
                 "sorry, it is no refusal")
        let worked = outcome { "Here is the rewritten text:\n\n\"The build failed again.\"" }
        c.expect(worked.text, "The build failed again.", "a rewrite: cleaned, and typed")
        c.expect(worked.fallback, nil, "with no note")
        for fallback in [RephraseFallback.timedOut, .unavailable("Apple Intelligence is off"), .refused, .empty, .truncated, .cancelled,
                         .failed("x"), .kept("the rewrite dropped 3")] {
            c.expect(fallback.line().hasPrefix("Typed as spoken · "), true, "the note for \(fallback) says first that the take was typed as spoken")
            c.expect(fallback.line(copied: true).hasPrefix("Copied as spoken · "), true, "or copied, when it was (focus moved, the Mac locked)")
        }
        #if canImport(FoundationModels)
            typealias G = LanguageModelSession.GenerationError
            let context = G.Context(debugDescription: "selftest")
            c.expect(AppleRephrase.fallback(for: .guardrailViolation(context)), .refused, "Apple: a guardrail violation is refused")
            c.expect(AppleRephrase.fallback(for: .refusal(.init(transcriptEntries: []), context)), .refused, "Apple: a refusal too")
            c.expect(AppleRephrase.fallback(for: .assetsUnavailable(context)), .unavailable(AppleRephrase.Problem.downloading.short),
                     "Apple: missing assets are unavailable")
        #endif
        print("\nAppleRephrase.Problem")
        c.expect(AppleRephrase.Problem.off.detail.contains("System Settings › Apple Intelligence & Siri"), true,
                 "off: says where to turn it on")
        c.expect(AppleRephrase.Problem.unsupported.detail.contains("doesn’t support"), true, "unsupported: says so")
        c.expect(AppleRephrase.Problem.downloading.detail.contains("downloading"), true, "downloading: says so")
    }

    /// A model that never answers, under a timeout of two minutes: the take
    /// interrupted (`TakeSession.interrupt` cancels the rewrite) lands as
    /// spoken at once, and HoldFn quitting meanwhile copies it first. On a
    /// named pasteboard, never the person's.
    private func rephraseInterrupted(_ c: Checks) {
        print("\nRephraser — interrupted while the model never answers")
        final class Box: @unchecked Sendable { var out: (text: String, fallback: RephraseFallback?)? }
        let spoken = "Hi Tom, thanks for the slides"
        let (out, took, copied): ((text: String, fallback: RephraseFallback?)?, Double, String?) = MainActor.assumeIsolated {
            let general = TranscriptRecall.board, ledger = TranscriptRecall.ledger
            let board = NSPasteboard(name: .init("holdfn-selftest-\(UUID().uuidString)"))
            TranscriptRecall.board = board
            defer {
                TranscriptRecall.board = general
                TranscriptRecall.ledger = ledger
                board.releaseGlobally()
            }
            let rephraser = Rephraser()
            rephraser.engine = { _, _, _, _ in
                try await Task.sleep(for: .seconds(600))
                return "never"
            }
            var settings = RephraseSettings()
            settings.timeout = 120
            let request = RephraseRequest(settings: settings, modifierHeld: false)
            let box = Box()
            Task { @MainActor in box.out = await rephraser.rewrite(spoken, style: .email, request: request) }
            func spin(_ seconds: Double, until done: () -> Bool = { false }) {
                let end = Date().addingTimeInterval(seconds)
                while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            }
            spin(0.3)
            rephraser.quitting()
            let copied = board.string(forType: .string)
            let cut = Date()
            rephraser.cancel()
            spin(2) { box.out != nil }
            return (box.out, Date().timeIntervalSince(cut), copied)
        }
        c.expect(out?.text, spoken, "interrupted: the take as spoken")
        c.expect(out?.fallback, .cancelled, "as cancelled")
        c.expect(took < 0.5, true, "at once, not after the timeout")
        c.expect(copied, spoken, "and quitting while it ran copied it to the clipboard")
    }

    private func rephraseCleaning(_ c: Checks) {
        print("\nRephrase.clean")
        let cases: [(String, String, String)] = [
            ("Here is the rewritten text:\n\nI think we should move the call.", "I think we should move the call.", "a preamble line"),
            ("Sure! Here's the email:\n\nHi Anna,\n\nThanks.", "Hi Anna,\n\nThanks.", "a cheerful one"),
            ("Hier ist die überarbeitete Fassung:\n\nIch komme morgen.", "Ich komme morgen.", "a German one"),
            ("Rewrite: I think we should move the call.", "I think we should move the call.", "the examples' own label"),
            ("Transcript: The app crashed.", "The app crashed.", "or the other one, echoed"),
            ("Subject: Q3 figures\n\nHi Tom,\n\nCould you send them?", "Hi Tom,\n\nCould you send them?", "a subject line"),
            ("\"I think we should move the call.\"", "I think we should move the call.", "quotes around all of it"),
            ("„Ich komme morgen.“", "Ich komme morgen.", "German quotes"),
            ("**Hi Tom,**\n\nThanks for the __slides__.", "Hi Tom,\n\nThanks for the slides.", "bold"),
            ("## Update\nThe build is green.", "Update\nThe build is green.", "a heading"),
            ("```\nThe build is green.\n```", "The build is green.", "a code fence"),
            ("<think>short</think>\nThe build is green.", "The build is green.", "a reasoning block"),
            ("Here are the three points:\n- budget\n- launch", "Here are the three points:\n- budget\n- launch", "the speaker's own colon stays"),
            ("\"Hi,\" he said, \"thanks.\"", "\"Hi,\" he said, \"thanks.\"", "quotes inside stay"),
            ("snake_case_name and #1 priority", "snake_case_name and #1 priority", "underscores and a # that is no heading"),
            ("Transcript: so um the build failed\nRewrite: The build failed.", "The build failed.", "the examples' format, echoed"),
            ("Example 1\nTranscript: Hi Tom, um, thanks.\nRewrite: Hi Tom, thanks.\n\nExample 2\nTranscript: hallo anna\nRewrite: Hallo Anna,\n\ndanke.",
             "Hallo Anna,\n\ndanke.", "every example echoed: only what follows the last Rewrite:, its lines kept"),
            ("Transcript: x\nrewrite :  Done.", "Done.", "the label in any case and spacing"),
        ]
        for (reply, expected, label) in cases { c.expect(Rephrase.clean(reply), expected, label) }
    }

    private func rephraseOMLX(_ c: Checks) {
        print("\nOMLX.rephraseRequest")
        let host = URL(string: "http://127.0.0.1:8000")!
        let request = try? OMLX.rephraseRequest("hello there", style: .email, model: "qwen3-8b", host: host, key: "k")
        let body = request?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        c.expect(request?.url?.absoluteString, "http://127.0.0.1:8000/v1/chat/completions", "to /v1/chat/completions")
        c.expect(request?.httpMethod, "POST", "posted")
        c.expect(body?["max_tokens"] as? Int, OMLX.rephraseTokens, "max_tokens")
        c.expect(OMLX.rephraseTokens, 2_048, "is 2048")
        c.expect((body?["chat_template_kwargs"] as? [String: Any])?["enable_thinking"] as? Bool, false, "enable_thinking false")
        c.expect(body?["temperature"] as? Double, 0.2, "temperature 0.2")
        c.expect(body?["stream"] as? Bool, false, "not streamed")
        c.expect(body?["model"] as? String, "qwen3-8b", "the chosen model")
        let messages = body?["messages"] as? [[String: String]]
        c.expect(messages?.map { $0["role"] ?? "" }, ["system", "user"], "the instructions, then the take")
        c.expect(messages?.last?["content"], "Transcript: hello there", "the take as a transcript, not a request")
        c.expect(messages?.first?["content"]?.contains("email") ?? false, true, "the style's instructions")
        c.expect(request?.value(forHTTPHeaderField: "Authorization"), "Bearer k", "the key, when there is one")
        let keyless = try? OMLX.rephraseRequest("x", style: .rephrase, model: "m", host: host, key: nil)
        c.expect(keyless?.value(forHTTPHeaderField: "Authorization"), nil, "and none when there is not")

        print("\nLocalModelServer")
        c.expect(["apple", "omlx:qwen3-8b", "ollama:llama3.2:latest", "lmstudio:qwen/qwen3-4b", "ollama:", "gpt"]
            .map { RephraseModel(stored: $0).stored },
                 ["apple", "omlx:qwen3-8b", "ollama:llama3.2:latest", "lmstudio:qwen/qwen3-4b", "apple", "apple"],
                 "Ollama and LM Studio models kept by their server's prefix; an empty or unknown one is Apple's")
        c.expect(RephraseModel(stored: "ollama:llama3.2:latest"), .local(.ollama, "llama3.2:latest"),
                 "the model name keeps its own colons")
        let listed = Data(#"{"object":"list","data":[{"id":"llama3.2:latest"},{"id":"nomic-embed-text"},{"id":"qwen3:8b"}]}"#.utf8)
        c.expect(LocalModelServer.chatModels(in: listed), ["llama3.2:latest", "qwen3:8b"], "/v1/models without embedding models")
        c.expect(LocalModelServer.chatModels(in: Data("nope".utf8)), [], "nothing from a reply that is not a list")
        c.expect(LocalModelServer.allCases.map { $0.host.host() ?? "" }.allSatisfy(OMLX.isLoopback), true,
                 "both only ever on this Mac")
        c.expect(CommandPrompt.limit(.local(.ollama, "m")), 4_000, "a local server's short default context: Apple's limit")

        print("\nOMLX.rephrase — through a stub, never a server")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ChatStub.self]
        let session = URLSession.refusingRedirects(configuration)
        defer { session.invalidateAndCancel() }
        func reply(_ status: Int, _ json: String) -> (text: String?, fallback: RephraseFallback?) {
            ChatStub.answer(status, json)
            do {
                return (try runBlocking { try await OMLX.rephrase("so um hi", style: .rephrase, model: "m", timeout: 15, session: session, key: nil) }, nil)
            } catch {
                return (nil, error as? RephraseFallback)
            }
        }
        let ok = reply(200, #"{"choices":[{"message":{"content":"Hi."},"finish_reason":"stop"}]}"#)
        c.expect(ok.text, "Hi.", "a finished reply is the rewrite")
        c.expect((ChatStub.bodies().last.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })?["max_tokens"] as? Int,
                 2_048, "and the body on the wire carries max_tokens")
        c.expect(reply(200, #"{"choices":[{"message":{"content":"Hi Tom, thanks for"},"finish_reason":"length"}]}"#).fallback,
                 .truncated, "finish_reason length is a failure, never a result")
        c.expect(reply(200, #"{"choices":[{"message":{"content":""},"finish_reason":"stop"}]}"#).text, "", "an empty reply comes back empty")
        c.expect(reply(200, #"{"choices":[]}"#).fallback, .empty, "no choice at all is empty")
        c.expect(reply(401, "{}").fallback, .unavailable("oMLX wants an API key"), "401: wants a key")
        c.expect(reply(500, #"{"error":{"message":"model not loaded"}}"#).fallback, .failed("model not loaded"), "500: oMLX's own words")
        let untrusted = reply(ChatStub.untrusted, "").fallback
        c.expect(untrusted, .unavailable("oMLX’s HTTPS couldn’t be verified"), "a certificate it cannot verify: a few words")
        c.expect((untrusted?.line().count ?? 999) < 60, true, "a line the pill can hold, not a paragraph")
        ChatStub.reset()
        let redirected = reply(307, "{}")
        c.expect(redirected.fallback.map { if case .failed = $0 { return true } else { return false } }, true,
                 "a 307 is a failure")
        c.expect(ChatStub.hosts(), ["127.0.0.1"], "and the text never went on to elsewhere.test")
    }

    private func rephraseSettings(_ c: Checks) throws {
        print("\nRephraseSettings, through Config.set")
        try Config.set("hotkey", to: "right-option")
        try Config.remove(RephraseSettings.modelKey)
        var read = RephraseSettings.fromFile()
        c.expect(read, RephraseSettings(), "nothing set: the defaults")
        c.expect(read.on, true, "on")
        c.expect(read.model, .apple, "Apple's model")
        c.expect(read.timeout, 15.0, "15 seconds")
        c.expect(read.words[.email], ["as email", "als E-Mail"], "English and German words")

        try Config.set(RephraseSettings.onKey, to: false)
        try RephraseSettings.save(words: " tl;dr ,  kurz,, ", for: .shorter)
        try Config.set(RephraseSettings.modifierKey, to: RephraseModifier.control.rawValue)
        try Config.set(RephraseSettings.modelKey, to: RephraseModel.omlx("qwen3-8b").stored)
        try Config.set(RephraseSettings.timeoutKey, to: 20.0)
        read = RephraseSettings.fromFile()
        c.expect(read.on, false, "the switch")
        c.expect(read.words[.shorter], ["tl;dr", "kurz"], "a style's words, split at commas and trimmed")
        c.expect(read.words[.rephrase], RephraseStyle.rephrase.defaultWords, "the others untouched")
        c.expect(read.modifier, "control", "the modifier")
        c.expect(read.model, .omlx("qwen3-8b"), "an oMLX model")
        c.expect(read.model.stored, "omlx:qwen3-8b", "stored with oMLX's prefix")
        c.expect(read.timeout, 20.0, "the timeout")
        c.expect(Config.hotkey()?.name, "right-option", "and every other setting kept")
        let file = Config.load() ?? [:]
        c.expect(file[RephraseStyle.shorter.key] as? [String], ["tl;dr", "kurz"], "kept as a list in the file")

        try RephraseSettings.save(words: " , ", for: .shorter)
        c.expect(RephraseSettings.fromFile().words[.shorter], RephraseStyle.shorter.defaultWords, "an emptied field is the defaults again")
        c.expect(Config.load()?[RephraseStyle.shorter.key] == nil, true, "with its key gone from the file")
        try Config.set(RephraseSettings.timeoutKey, to: 1)
        c.expect(RephraseSettings.fromFile().timeout, 3.0, "a timeout under 3 seconds is 3")
        c.expect(RephraseSection.timeouts(with: 15), [10, 15, 20, 30, 60], "the timeout picker: its presets")
        c.expect(RephraseSection.timeouts(with: 25), [10, 15, 20, 25, 30, 60], "and a value set by hand among them, not a blank")
        c.expect(RephraseSection.timeouts(with: 120), [10, 15, 20, 30, 60, 120], "the longest too")
        try Config.set(RephraseSettings.modifierKey, to: RephraseModifier.off)
        c.expect(RephraseModifier.resolve(RephraseSettings.fromFile().modifier, hotkey: .default, latch: nil), nil, "off, stored")
        for key in [RephraseSettings.onKey, RephraseSettings.modifierKey, RephraseSettings.timeoutKey, "hotkey"] { try Config.remove(key) }
        try Config.set(RephraseSettings.modelKey, to: RephraseModel.omlx("selftest").stored)
    }

    private func rephraseOverlay(_ c: Checks) {
        print("\nRecordingOverlay.State.rephrasing")
        let state = RecordingOverlay.State.rephrasing(RephraseStyle.email.working, escape: true)
        c.expect(state.lines(preview: "the live words").main, "As email…", "the style, not the live words")
        c.expect(state.lines(preview: "").helper, "Esc types it as spoken", "and how to skip it")
        c.expect(RecordingOverlay.State.rephrasing(RephraseStyle.email.working, escape: false).lines(preview: "").helper, nil,
                 "but not when Esc could not be had: another app holds it")
        c.expect(RecordingOverlay.State.rephrasing(RephraseStyle.rephrase.working, escape: true).lines(preview: "").main,
                 "Rephrasing…", "Rephrasing…")
        c.expect(state.isTake, true, "a take still going: a notice waits for it")
        c.expect(state.isListening, false, "with the mic closed")
        c.expect(state.stage, .transcribing, "Try It still sees transcribing")
        c.expect(state.lingers, nil, "it stays until the text is typed")
        c.expect(TakeSession.showsInPill(state, pillOn: false), false, "the overlay switched off shows none of it")
        let note = RecordingOverlay.State.tip(RephraseFallback.timedOut.line())
        c.expect(TakeSession.showsInPill(note, pillOn: false), true, "but the note after a fallback, briefly, all the same")
    }

    /// With `--model`: Apple's on-device model, for real, on rambles in
    /// both languages — how long each takes, and what comes back.
    private func rephraseLive(_ c: Checks) {
        guard model else {
            print("\nApple's model, live — skipped: needs --model")
            return
        }
        print("\nApple's model, live")
        if let problem = AppleRephrase.problem {
            print("  \(problem.detail) — nothing to measure")
            return
        }
        // As Parakeet writes them: punctuated, fillers and repeats left in.
        let rambles: [(RephraseStyle, String)] = [
            (.rephrase, "Okay, so um, I was thinking that we should probably, uh, we should probably push the release to next week, because the the signing certificate expired and Marco needs at least two days to get a new one from Apple. And then we also have to re-notarize everything, so yeah. Next Wednesday maybe."),
            (.email, "Hi Sarah, so I just wanted to follow up on our call from Tuesday. Um, we agreed that you'd send over the revised contract by Friday and that the price stays at 12,400 euros for the first year. And uh, if anything changes, just let me know. And yeah, thanks again, talk soon."),
            (.shorter, "So the thing is, the app crashed three times this morning, and I looked at the logs and it's always the same thing. It's the audio device switching when the AirPods connect. And um, I think the fix is to wait for the device to settle before we start recording, which is what we do for Bluetooth already, but not for AirPods for some reason."),
            (.rephrase, "Also, ich wollte nur kurz sagen, dass, äh, dass wir das Meeting am Donnerstag, also das mit dem Herrn Becker, dass wir das auf halb drei verschieben müssen, weil ich vorher noch einen Arzttermin habe. Und äh ja, das wäre es eigentlich."),
            (.email, "Hallo Herr Schneider, vielen Dank für das Angebot. Ähm, wir haben uns das intern angeschaut und würden gerne mit dem Paket für 3.200 Euro starten. Können Sie mir bitte noch sagen, ob die Installation im Preis enthalten ist und wann der früheste Termin wäre?"),
            (.shorter, "Ja, also die Sache ist die, dass der Server heute Nacht wieder ausgefallen ist, und zwar wieder wegen dem vollen Speicher. Die Logdateien werden einfach nicht rotiert, und das müssen wir jetzt endlich mal fixen, sonst passiert das jede Woche wieder."),
        ]
        func timed(_ text: String, _ style: RephraseStyle, warm: AppleRephrase.Warm?) -> (String, Double) {
            let started = Date()
            let out: String
            do {
                out = Rephrase.clean(try runBlocking { try await AppleRephrase.rewrite(text, style: style, warm: warm) })
            } catch {
                out = "(failed: \(error))"
            }
            return (out, Date().timeIntervalSince(started))
        }
        for (index, (style, ramble)) in rambles.enumerated() {
            let (out, took) = timed(ramble, style, warm: nil)
            print(String(format: "\n  [%d · %@] %.2fs%@\n  in:  %@\n  out: %@", index + 1, style.rawValue, took,
                         index == 0 ? " (the first call: the model loads)" : "", ramble,
                         out.replacingOccurrences(of: "\n", with: "\n       ")))
            c.expect(out.isEmpty || out.hasPrefix("(failed"), false, "a rewrite came back for ramble \(index + 1)")
        }
        let warm = AppleRephrase.prewarm(.rephrase)
        Thread.sleep(forTimeInterval: 1.5)
        let (_, warmTime) = timed(rambles[0].1, .rephrase, warm: warm)
        print(String(format: "\n  ramble 1 again, its session prewarmed 1.5 s before: %.2fs", warmTime))
        rephraseGuardLive(c, rambles)
    }
}

/// Answers a chat completion with whatever `answer` set, and a 307 with a
/// redirect to elsewhere.test — which only a followed redirect would reach.
final class ChatStub: URLProtocol, @unchecked Sendable {
    private static let state = Mutex<(status: Int, json: String, seen: [(host: String, body: Data, timeout: Double)])>((200, "{}", []))
    static func answer(_ status: Int, _ json: String) { state.withLock { $0.status = status; $0.json = json } }
    /// A status that fails the request as an unverifiable certificate does.
    static let untrusted = -1
    /// A status that fails it as URLSession's own timeout does.
    static let timedOut = -2
    static func reset() { state.withLock { $0.seen = [] } }
    static func hosts() -> [String] { state.withLock { $0.seen.map(\.host) } }
    static func bodies() -> [Data] { state.withLock { $0.seen.map(\.body) } }
    static func timeouts() -> [Double] { state.withLock { $0.seen.map(\.timeout) } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4_096)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(buffer, count: count) }
            stream.close()
        }
        let host = url.host() ?? ""
        let (status, json) = Self.state.withLock { state -> (Int, String) in
            state.seen.append((host, body, request.timeoutInterval))
            return (state.status, state.json)
        }
        if status == Self.untrusted || status == Self.timedOut {
            client.urlProtocol(self, didFailWithError: URLError(status == Self.untrusted ? .serverCertificateUntrusted : .timedOut))
            return
        }
        if status == 307, host != "elsewhere.test" {
            let target = URL(string: "https://elsewhere.test/v1/chat/completions")!
            let moved = HTTPURLResponse(url: url, statusCode: 307, httpVersion: "HTTP/1.1", headerFields: ["Location": target.absoluteString])!
            var next = request
            next.url = target
            client.urlProtocol(self, wasRedirectedTo: next, redirectResponse: moved)
            client.urlProtocol(self, didReceive: moved, cacheStoragePolicy: .notAllowed)
            client.urlProtocolDidFinishLoading(self)
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(json.utf8))
        client.urlProtocolDidFinishLoading(self)
    }
}
