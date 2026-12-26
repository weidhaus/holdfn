import AppKit
import Foundation

/// UX round 8, the take's half: the pill hanging from a caret on every
/// screen of a wide desk, its bars' ballistics, and the regressions the
/// round's sweep found in Rephrase, the settings file and the model copy.
/// No model, no server, no real settings: a stub protocol and scratch files.
extension SelfTest {
    func r8Take(_ c: Checks) throws {
        print("\nUX round 8 · take")
        r8CaretPin(c)
        r8Ballistics(c)
        r8Guard(c)
        r8GuardReview(c)
        r8Refusals(c)
        r8Timeout(c)
        r8Tips(c)
        try r8RetiredKeys(c)
        try r8LinkedConfig(c)
        r8LinkedMeetfacts(c)
    }

    /// Wherever the caret is, the pill stays on the caret's screen whole;
    /// with room, its bars stay under the caret as it grows rightward.
    private func r8CaretPin(_ c: Checks) {
        print("\nRecordingOverlay.placement — the pill pinned under the caret")
        let left = CGRect(x: -2560, y: 0, width: 2560, height: 1415)
        let laptop = CGRect(x: 0, y: 0, width: 1512, height: 949)
        let ultrawide = CGRect(x: 1512, y: -200, width: 5120, height: 2135)
        let screens = [left, laptop, ultrawide]
        let inset = RecordingOverlay.inset
        // From one word to the widest it gets.
        let widths: [CGFloat] = [120, 300, 526]
        func pills(_ x: CGFloat, y: CGFloat = 500) -> [ClosedRange<CGFloat>] {
            let p = RecordingOverlay.placement(
                anchors: .init(caret: CGRect(x: x, y: y, width: 2, height: 18), window: nil), screens: screens, fallback: laptop)
            return widths.map { w in
                let from = p.origin.x + RecordingOverlay.pillX(lead: p.lead ?? .nan, width: w)
                return from...(from + w)
            }
        }
        func inside(_ ranges: [ClosedRange<CGFloat>], _ screen: CGRect) -> Bool {
            ranges.allSatisfy { $0.lowerBound >= screen.minX + inset && $0.upperBound <= screen.maxX - inset }
        }
        let mid = pills(4000)
        c.expect(mid.map(\.lowerBound), [3984, 3984, 3984], "ultrawide, mid-screen: the leading edge stays put as it grows")
        c.expect(inside(mid, ultrawide), true, "and the pill is on the ultrawide")
        let rightEdge = pills(ultrawide.maxX - 12)
        c.expect(inside(rightEdge, ultrawide), true, "at the ultrawide's right edge, 5120 pt out, it stays on that screen")
        c.expect(rightEdge.map(\.upperBound), Array(repeating: ultrawide.maxX - inset, count: 3),
                 "growing leftward from its right edge once it would run off")
        let seam = pills(ultrawide.minX + 3)
        c.expect(inside(seam, ultrawide), true, "a caret just inside the ultrawide: never on the laptop beside it")
        let laptopEdge = pills(laptop.maxX - 7)
        c.expect(inside(laptopEdge, laptop), true, "a caret at the laptop's right edge: never on the ultrawide beside it")
        let negative = pills(-5)
        c.expect(inside(negative, left), true, "a display left of the main one, at negative x: on that display")
        c.expect(pills(left.minX + 2).map(\.lowerBound), Array(repeating: left.minX + inset, count: 3),
                 "at its far left edge, slid on with the shadow's room")
        let laptopMid = pills(700)
        c.expect(laptopMid.map(\.lowerBound), [684, 684, 684], "on the laptop, the bars under the caret: 16 pt in from the pill's edge")
        c.expect(
            RecordingOverlay.placement(anchors: .init(caret: nil, window: nil), screens: screens, fallback: laptop).lead, nil,
            "with no caret it is centred, as before")
    }

    /// The bars move with the voice: up at once, down by a fifth each
    /// update, the same each time for the same level, and at rest once the
    /// mic has closed.
    private func r8Ballistics(_ c: Checks) {
        print("\nOverlayModel.pushLevel — the bars' ballistics")
        let (rise, fall, again, rested, shape): ([Float], [Float], Bool, [Float], [Float]) = MainActor.assumeIsolated {
            let model = OverlayModel()
            model.pushLevel(0.1)
            let up = model.meter.levels[2]
            var falling: [Float] = []
            for _ in 0..<3 {
                model.pushLevel(0)
                falling.append(model.meter.levels[2])
            }
            let other = OverlayModel()
            model.settle()
            model.pushLevel(0.05)
            other.pushLevel(0.05)
            let same = model.meter.levels == other.meter.levels
            let peak = model.meter.levels[2]
            let shape = model.meter.levels.map { $0 / peak }
            model.settle()
            return ([up], falling, same, model.meter.levels, shape)
        }
        let heard = Float(SoundCheckView.meterFraction(0.1))
        c.expect(rise, [heard], "a level shows at once, on Mic Check's 60 dB scale")
        c.expect(fall.map { ($0 * 1000).rounded() }, [0.8, 0.64, 0.512].map { (heard * $0 * 1000).rounded() },
                 "then falls by a fifth each update, as Mic Check's meter does")
        c.expect(again, true, "the same level draws the same bars every time: no chance in them")
        c.expect(shape.map { ($0 * 100).rounded() }, [55, 85, 100, 100, 85, 55], "each bar its fixed share, the centre highest")
        c.expect(rested, Array(repeating: 0, count: OverlayModel.barCount), "and the mic closed, they rest")
    }

    /// A run too big for a number is no fact, never a trap; a date or a
    /// number word made up is a miss; a number said twice is two facts.
    private func r8Guard(_ c: Checks) {
        func kept(_ original: String, _ rewrite: String) -> [String] {
            RephraseGuard.kept(original: original, rewrite: rewrite, style: .rephrase)
        }
        print("\nRephraseGuard — the sweep's repros")
        c.expect(kept("9000000000000000000 9000000000000000000", "Done."), ["9000000000000000000 9000000000000000000"],
                 "two nineteen-digit numbers side by side: no trap, and their digits one fact")
        let loop = Array(repeating: "hundred", count: 10).joined(separator: " ")
        c.expect(kept("We need \(loop) chairs.", "We need chairs."), [], "ten hundreds in a row, a speech model's loop: the same")
        c.expect(kept("Wir brauchen \(Array(repeating: "Hundert", count: 10).joined(separator: " ")) Stühle.", "Wir brauchen Stühle."), [],
                 "and ten Hunderts")
        c.expect(kept("It costs twelve thousand dollars.", "It costs $12,000."), [], "a run that fits is still read")
        c.expect(kept("Can you send it by tomorrow?", "Can you send it by Friday?"), ["+Friday"], "by tomorrow as by Friday: a made-up date")
        c.expect(kept("A few people asked about it.", "Three people asked about it."), ["+Three"], "a few people as three: a made-up number word")
        c.expect(kept("We have 3 apples and 3 pears.", "We have 3 apples and pears."), ["3"], "one of two threes dropped")
        c.expect(kept("We have 3 apples.", "We have 3 apples and 3 pears."), ["+3"], "and one added")
        c.expect(kept("We have three apples and 3 pears.", "We have 3 apples and 3 pears."), [], "three and 3 are two threes either way")
        c.expect(kept("Let's meet at 3, 3 pm.", "Let's meet at 3 pm."), [], "a number said again at once is a speaker starting over")
        c.expect(RephraseGuard.verdict(original: "Send it by tomorrow.", rewrite: "Send it by Friday.", style: .email)?.log,
                 "1 fact: added date", "the log names an added date's kind")
    }

    /// The review's repros: a faithful tidy-up is typed, either way round,
    /// and a changed fact never is.
    private func r8GuardReview(_ c: Checks) {
        func kept(_ original: String, _ rewrite: String) -> [String] {
            RephraseGuard.kept(original: original, rewrite: rewrite, style: .rephrase)
        }
        print("\nRephraseGuard — the review's repros, typed")
        let same: [(String, String, String)] = [
            ("Wir treffen uns um 15:00, also 3 Uhr nachmittags.", "Wir treffen uns um 15:00.", "15:00, also 3 Uhr: one time"),
            ("Wir treffen uns um halb drei, also 14:30.", "Wir treffen uns um 14:30.", "halb drei, also 14:30: one time"),
            ("We meet at 2:30, so half past two.", "We meet at 2:30.", "2:30, so half past two: one time"),
            ("Wir treffen uns um drei Uhr mit 3 Kollegen.", "Wir treffen uns um 15:00 Uhr mit drei Kollegen.",
             "drei Uhr and 3 Kollegen as 15:00 Uhr and drei Kollegen"),
            ("Wir buchen Zimmer 3, 3 Personen.", "Wir buchen Zimmer 3 für 3 Personen.", "Zimmer 3, 3 Personen: two threes"),
            ("Wir treffen uns um 3, 3 Uhr.", "Wir treffen uns um 3 Uhr.", "um 3, 3 Uhr: a restart"),
            ("Let's meet at 3, 3 o'clock.", "Let's meet at 3 o'clock.", "at 3, 3 o'clock: a restart"),
            ("We have 3, we have 3 options.", "We have 3 options.", "We have 3, we have 3: a restart"),
            ("Der Preis ist 3.200 Euro, also 3.200 Euro netto.", "Der Preis ist 3.200 Euro netto.", "3.200 Euro, also 3.200 Euro: a restart"),
            ("Der Einbau ist morgen.", "Die Montage ist morgen.", "Montage is no Montag"),
            ("Das dürfen wir nicht vergessen.", "Das dürfen wir nicht außer Acht lassen.", "außer Acht is no eight"),
            ("Da musst du dich in Acht nehmen, das ist nicht ohne.", "Da musst du vorsichtig sein, das ist nicht ohne.", "nor is in Acht"),
            ("Wir gehen zu zweit hin.", "Wir gehen gemeinsam hin.", "zu zweit"),
            ("Ich muss erst einmal nachdenken.", "Ich muss zunächst nachdenken.", "erst einmal"),
            ("Ein paar Leute haben gefragt.", "Einige Leute haben gefragt.", "ein paar"),
            ("Lass uns das unter vier Augen besprechen.", "Lass uns das privat besprechen.", "unter vier Augen"),
            ("Tausend Dank für die Hilfe!", "Vielen Dank für die Hilfe!", "tausend Dank"),
            ("Sie trägt ihr Sonntagskleid.", "Sie trägt ihr bestes Kleid.", "Sonntagskleid is no Sunday"),
            ("Ruf mich unter 0176 123456 an.", "Ruf mich unter 0176 12 34 56 an.", "a phone number regrouped: the same digits"),
            ("Wir sind twenty two people.", "Wir sind 22 people.", "twenty two, summed"),
            ("Es kommen zweiundzwanzig Leute.", "Es kommen 22 Leute.", "zweiundzwanzig"),
            ("Es kostet zwölf tausend Euro.", "Es kostet 12.000 Euro.", "zwölf tausend"),
        ]
        for (original, rewrite, label) in same {
            c.expect([kept(original, rewrite), kept(rewrite, original)], [[], []], "\(label), either way")
        }

        print("\nRephraseGuard — the review's repros, kept as spoken")
        c.expect(kept("Wir buchen Zimmer 3, 3 Personen.", "Wir buchen Zimmer 3."), ["3"], "Zimmer 3, 3 Personen as Zimmer 3: the head count lost")
        c.expect(kept("Wir treffen uns um drei Uhr mit 3 Kollegen.", "Wir treffen uns um drei Uhr mit Kollegen."), ["3"],
                 "a time with the same digit hides no lost count")
        c.expect(kept("We have 3 apples.", "We have three apples and three pears."), ["+three"], "a number word added, as a digit is")
        c.expect(kept("We have three apples and three pears.", "We have 3 apples."), ["three"], "and one dropped")
        c.expect(kept("Wir sehen uns am Montag.", "Wir sehen uns bei der Montage."), ["Montag"], "Montage keeps no Montag")
        c.expect(kept("Wir kommen in acht Tagen.", "Wir kommen in zehn Tagen."), ["acht", "+zehn"], "in acht Tagen is eight")
        c.expect(kept("Ruf mich unter 0176 12 34 56 an.", "Ruf mich unter 0176 56 34 12 an."), ["0176 12 34 56", "+0176 56 34 12"],
                 "a phone number's groups swapped")
        c.expect(kept("Ruf mich unter 0176 56 34 12 an.", "Ruf mich unter 0176 12 34 56 an."), ["0176 56 34 12", "+0176 12 34 56"],
                 "the other way")
        let iban = "Die IBAN ist DE89 3704 0044 0532 0130 00.", swapped = "Die IBAN ist DE89 3704 0532 0044 0130 00."
        c.expect([kept(iban, swapped).isEmpty, kept(swapped, iban).isEmpty], [false, false], "an IBAN with two groups swapped, either way")
        c.expect(kept("Wir brauchen 2 3 Stühle.", "Wir brauchen 5 Stühle."), ["2 3", "+5"], "2 3 Stühle is not 5")
        c.expect(kept("Wir brauchen 5 Stühle.", "Wir brauchen 2 3 Stühle."), ["5", "+2 3"], "nor 5 2 3")
        c.expect(RephraseGuard.verdict(original: "Ruf 0176 12 34 56 an.", rewrite: "Ruf 0176 56 34 12 an.", style: .rephrase)?.log,
                 "2 facts: dropped number, added number", "digits in a row are a number to the log")
    }

    private func r8Refusals(_ c: Checks) {
        print("\nRephrase.declines — the sweep's repros")
        let take = "Also das Angebot ist zu teuer"
        c.expect(Rephrase.declines("As a language model I can't do that.", original: take), true, "As a language model …")
        c.expect(Rephrase.declines("As an AI language model, I cannot rewrite this.", original: take), true, "As an AI language model …")
        c.expect(Rephrase.declines("Ich kann das leider nicht umformulieren.", original: take), true, "Ich kann das leider nicht …")
        c.expect(Rephrase.declines("Ich kann dies nicht bearbeiten.", original: take), true, "Ich kann dies nicht …")
        c.expect(Rephrase.declines("Ich kann das morgen erledigen.", original: "ich kann das morgen erledigen"), false,
                 "a sentence that starts Ich kann das is no refusal")
        c.expect(Rephrase.declines("Ich kann am Freitag leider nicht kommen.", original: "am freitag komme ich leider nicht"), false,
                 "nor one that says Ich kann … nicht about Friday")
        c.expect(Rephrase.declines("As a team we can ship it on Friday.", original: "as a team we can ship on friday"), false,
                 "nor As a team …")
        c.expect(Rephrase.declines("Ich kann diesen Text leider nicht für Sie überarbeiten.", original: take), true,
                 "Ich kann … nicht, with a verb about the text")
        c.expect(Rephrase.declines("Ich kann das leider nicht bis Freitag schaffen.", original: "das schaffe ich leider nicht bis freitag"),
                 false, "Ich kann das nicht about the work is a sentence")
        c.expect(Rephrase.declines("I can't help with that request.", original: take), true, "I can't help with that")
        c.expect(Rephrase.declines("I cannot rewrite this text.", original: take), true, "I cannot rewrite this")
        c.expect(Rephrase.declines("I'm unable to assist with this.", original: take), true, "I'm unable to assist")
        c.expect(Rephrase.declines("I can't make it on Friday.", original: "i won't be able to make it on friday"), false,
                 "I can't about Friday is a sentence, in words the speaker did not use")
        c.expect(Rephrase.declines("I'm unable to attend the review.", original: "i won't be able to attend the review"), false,
                 "and so is I'm unable to attend")
    }

    /// The setting reaches the request, 5 s longer for the connection, and
    /// a timeout is a timeout, not a server that is not there.
    private func r8Timeout(_ c: Checks) {
        print("\nRephrase — the oMLX timeout")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ChatStub.self]
        let session = URLSession.refusingRedirects(configuration)
        defer { session.invalidateAndCancel() }
        func rephrase(timeout: Double) -> RephraseFallback? {
            do {
                let reply = try runBlocking {
                    try await OMLX.rephrase("hi", style: .rephrase, model: "m", timeout: timeout, session: session, key: nil)
                }
                return reply.isEmpty ? .empty : nil
            } catch {
                return error as? RephraseFallback ?? .failed("\(error)")
            }
        }
        ChatStub.reset()
        ChatStub.answer(200, #"{"choices":[{"message":{"content":"Hi."},"finish_reason":"stop"}]}"#)
        _ = rephrase(timeout: 120)
        _ = rephrase(timeout: 3)
        c.expect(ChatStub.timeouts(), [125, 8], "120 s and 3 s set: the request waits 125 and 8, not URLSession's 60")
        ChatStub.answer(ChatStub.timedOut, "")
        c.expect(rephrase(timeout: 15), .timedOut, "URLSession's timeout is the timed-out note, not “isn’t answering”")
        let late = OMLX.Trouble.timedOut.localizedDescription
        c.expect([late.contains("in time"), late == OMLX.Trouble.unreachable.localizedDescription], [true, false],
                 "and so it is for a take sent to oMLX")
        c.expect(late.contains("took too long to answer"), false, "never that a server answered: the connect may never have completed")
        ChatStub.reset()

        final class Box: @unchecked Sendable { var seen: Double?; var done = false }
        let box = Box()
        MainActor.assumeIsolated {
            let rephraser = Rephraser()
            rephraser.engine = { _, _, _, timeout in
                box.seen = timeout
                return "Fine."
            }
            var settings = RephraseSettings()
            settings.timeout = 120
            Task { @MainActor in
                _ = await rephraser.rewrite("fine", style: .rephrase, request: RephraseRequest(settings: settings, modifierHeld: false))
                box.done = true
            }
            let end = Date().addingTimeInterval(2)
            while !box.done, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        }
        c.expect(box.seen, 120, "the settings' timeout reaches the engine")
    }

    /// Every note after a fallback says first where the take went, holds a
    /// server's message to a line, and fits the pill's two lines.
    private func r8Tips(_ c: Checks) {
        print("\nRephraseFallback.line — the pill's note")
        let server = "model 'mlx-community/Qwen3-30B-A3B-Instruct-2507-4bit' is not loaded; load it from the oMLX dashboard or the admin API first"
        let note = RephraseGuard.verdict(original: "Wir treffen uns am Donnerstag um halb drei.", rewrite: "Wir treffen uns am Donnerstag.",
                                         style: .rephrase)?.note ?? "?"
        let all: [RephraseFallback] = [
            .timedOut, .unavailable(AppleRephrase.Problem.off.short), .unavailable(AppleRephrase.Problem.unsupported.short),
            .unavailable("oMLX’s HTTPS couldn’t be verified"), .refused, .empty, .truncated, .cancelled, .failed(server), .kept(note),
        ]
        let lines = all.map { $0.line() }
        let fits: [Bool] = MainActor.assumeIsolated { lines.map { OverlayModel.fits($0) } }
        c.expect(fits, Array(repeating: true, count: lines.count), "each of the \(lines.count) notes fits the pill's two lines")
        let misfits = MainActor.assumeIsolated { Self.r8JoinedMisfits(all) }
        c.expect(misfits, [], "every joined note fits too, the outcome and “used Parakeet” both in it")
        let fallback = RephraseFallback.failed(server)
        let long = TakeSession.earlierLine(.focusMoved(copied: true), stillOnClipboard: true)?
            .adding(TakeSession.aside(fallback, usedParakeet: true))
        let whole = long?.lines(preview: "").main ?? ""
        c.expect(MainActor.assumeIsolated { OverlayModel.fits(whole) }, false, "a long joined note is cut where the pill draws it")
        c.expect(long?.spoken, "Earlier take: Focus moved. copied, Command V. \(fallback.reason). used Parakeet",
                 "and VoiceOver hears it whole")
        c.expect(RephraseFallback.failed(server).line(),
                 "Typed as spoken · couldn’t rephrase: model 'mlx-community/Qwen3-30B-A3B-Instruct-2507-4bit' is n…",
                 "the outcome first, and a server's message cut at 60 characters")
        c.expect(RephraseFallback.clipped(server).count, 60, "60, its ellipsis included")
        c.expect(RephraseFallback.failed("model not loaded").line(), "Typed as spoken · couldn’t rephrase: model not loaded",
                 "a short one whole")
        c.expect(RephraseFallback.kept(note).line(), "Typed as spoken · the rewrite dropped halb drei", "the guard's note, capitalised as a line")
        c.expect(RephraseFallback.unavailable(AppleRephrase.Problem.unsupported.short).line(),
                 "Typed as spoken · this Mac can’t run Apple’s model", "lower case after the dot, as the other tips")
    }

    /// The joined notes that, as the pill draws them, do not fit, or lost
    /// where the take went or that Parakeet was used.
    @MainActor private static func r8JoinedMisfits(_ all: [RephraseFallback]) -> [String] {
        typealias State = RecordingOverlay.State
        func text(_ state: State?) -> String { state?.lines(preview: "").main ?? "" }
        var bad: [String] = []
        func check(_ whole: String, starts: String, parakeet: Bool) {
            let joined = OverlayModel.fitted(whole)
            if !OverlayModel.fits(joined) || !joined.hasPrefix(starts) || (parakeet && !joined.hasSuffix("used Parakeet")) {
                bad.append(joined)
            }
        }
        var asides: [(RephraseFallback?, Bool)] = [(nil, true)]
        for fallback in all { asides += [(fallback, true), (fallback, false)] }
        for (fallback, parakeet) in asides {
            let aside = TakeSession.aside(fallback, usedParakeet: parakeet)
            for copied in [true, false] {
                let deliveries: [TakeSession.Delivery] = [
                    .blocked(holder: "1Password", copied: copied), .focusMoved(copied: copied), .failed(copied: copied),
                    .notEditable(copied: copied), .noAccess(copied: copied), .interrupted(copied: copied),
                ]
                for delivery in deliveries {
                    for state in [delivery.pill, TakeSession.earlierLine(delivery, stillOnClipboard: true)] {
                        check(text(state?.adding(aside)), starts: text(state), parakeet: parakeet)
                    }
                }
            }
            let note = TakeSession.landedNote(fallback, usedParakeet: parakeet) ?? ""
            check(TakeSession.typedLine(note, earlier: false), starts: "Typed", parakeet: parakeet)
            check(TakeSession.typedLine(note, earlier: true), starts: "Earlier take: Typed", parakeet: parakeet)
        }
        // A command's own reason comes first, so it is the part that is cut.
        let parakeet = TakeSession.aside(nil, usedParakeet: true)
        for fallback in all {
            let whole = text(State.failed("Command: \(fallback.reason) · nothing changed").adding(parakeet))
            check(whole, starts: "Command: ", parakeet: true)
            if !OverlayModel.fitted(whole).contains(" · nothing changed · ") { bad.append(whole) }
        }
        return bad
    }

    /// The ntfy keys come out once, in one atomic write that keeps every
    /// other setting; a file that does not read is set aside and kept.
    private func r8RetiredKeys(_ c: Checks) throws {
        print("\nConfig.dropRetired — the old ntfy keys")
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("holdfn-selftest-r8-config-\(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("config.json")
        setenv("HOLDFN_CONFIG", file.path, 1)
        defer {
            unsetenv("HOLDFN_CONFIG")
            try? fm.removeItem(at: folder)
        }
        Config.dropRetired()
        c.expect(fm.fileExists(atPath: file.path), false, "no file: none is made")
        try Data(#"{"hotkey":"right-option","alerts_ntfy_url":"https://ntfy.example.invalid/t","alerts_ntfy_token":"tk_secret","overlay":false}"#.utf8)
            .write(to: file)
        Config.dropRetired()
        let read = Config.load() ?? [:]
        c.expect(read.keys.sorted(), ["hotkey", "overlay"], "the two ntfy keys are gone, every other setting kept")
        c.expect((try? String(contentsOf: file, encoding: .utf8))?.contains("tk_secret"), false, "the token with them")
        c.expect((try? fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int), 0o600, "written owner-only")
        let written = try? fm.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        Thread.sleep(forTimeInterval: 1.1)
        Config.dropRetired()
        c.expect(try? fm.attributesOfItem(atPath: file.path)[.modificationDate] as? Date, written, "once: the next launch writes nothing")
        let broken = Data(#"{"hotkey": “right-option”, "alerts_ntfy_token": "tk_secret"}"#.utf8)
        try broken.write(to: file)
        Config.dropRetired()
        c.expect(try? Data(contentsOf: file), broken, "a file that does not read is never written over")
        let aside = ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix("config.json.bad-") }
        c.expect(aside.count, 1, "and a copy of it is set aside, as round 7 does")
    }

    /// A config.json that is a link stays one: set, remove and the launch's
    /// clean-up write the file it points to, owner-only, and nothing else.
    private func r8LinkedConfig(_ c: Checks) throws {
        print("\nConfig.set — a linked config.json")
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("holdfn-selftest-r8-link-\(UUID().uuidString)")
        let dotfiles = folder.appendingPathComponent("dotfiles")
        try fm.createDirectory(at: dotfiles, withIntermediateDirectories: true)
        let real = dotfiles.appendingPathComponent("holdfn.json")
        let link = folder.appendingPathComponent("config.json")
        try Data(#"{"hotkey":"right-option","alerts_ntfy_token":"tk_secret"}"#.utf8).write(to: real)
        chmod(real.path, 0o644)
        try fm.createSymbolicLink(at: link, withDestinationURL: real)
        setenv("HOLDFN_CONFIG", link.path, 1)
        defer {
            unsetenv("HOLDFN_CONFIG")
            try? fm.removeItem(at: folder)
        }
        func mode(_ url: URL) -> Int? { try? fm.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }
        Config.dropRetired()
        try Config.set("overlay", to: false)
        try Config.remove("hotkey")
        c.expect(try? fm.destinationOfSymbolicLink(atPath: link.path), real.path, "the link is still a link, to the same file")
        c.expect(Config.load()?.keys.sorted(), ["overlay"], "the file it points to took all three writes")
        c.expect(mode(real), 0o600, "and is owner-only, though it was 0644")
        c.expect([(try? fm.contentsOfDirectory(atPath: dotfiles.path)) ?? [], (try? fm.contentsOfDirectory(atPath: folder.path).sorted()) ?? []],
                 [["holdfn.json"], ["config.json", "dotfiles"]], "no temporary file is left, and nothing lands beside the link")
    }

    /// A Meetfacts folder or receipt that is a link is refused, and neither
    /// app's files change. In a scratch folder only.
    private func r8LinkedMeetfacts(_ c: Checks) {
        print("\nParakeetTranscriber.copyFromMeetfacts — links")
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("holdfn-r8-links-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        func models(_ folder: URL, receipt: Bool = true) {
            for bundle in ["Preprocessor", "Encoder", "Decoder", "JointDecisionv3"] {
                try? fm.createDirectory(at: folder.appendingPathComponent("\(bundle).mlmodelc"), withIntermediateDirectories: true)
            }
            fm.createFile(atPath: folder.appendingPathComponent("parakeet_vocab.json").path, contents: Data("{}".utf8))
            if receipt { fm.createFile(atPath: folder.appendingPathComponent("meetfacts-import.json").path, contents: meetfactsReceipt()) }
        }
        func listing(_ url: URL) -> [String] { ((try? fm.subpathsOfDirectory(atPath: url.path)) ?? []).sorted() }
        let real = tmp.appendingPathComponent("elsewhere/parakeet-tdt-0.6b-v3")
        models(real)
        let theirs = tmp.appendingPathComponent("Meetfacts/Models")
        try? fm.createDirectory(at: theirs, withIntermediateDirectories: true)
        try? fm.createSymbolicLink(at: theirs.appendingPathComponent("parakeet-tdt-0.6b-v3"), withDestinationURL: real)
        let ours = tmp.appendingPathComponent("FluidAudio/Models/parakeet-tdt-0.6b-v3")
        let realBefore = listing(real)
        c.expect(ParakeetTranscriber.copyFromMeetfacts(.v3, into: ours, from: theirs), false, "a Meetfacts folder that is a link is refused")
        c.expect(listing(real), realBefore, "and what it points to keeps its receipt and every file")
        c.expect(fm.fileExists(atPath: ours.deletingLastPathComponent().path), false, "nothing is made on HoldFn's side")

        let other = tmp.appendingPathComponent("Other/Models")
        let folder = other.appendingPathComponent("parakeet-tdt-0.6b-v3")
        models(folder, receipt: false)
        let target = tmp.appendingPathComponent("elsewhere/receipt.json")
        fm.createFile(atPath: target.path, contents: meetfactsReceipt())
        try? fm.createSymbolicLink(at: folder.appendingPathComponent("meetfacts-import.json"), withDestinationURL: target)
        let otherBefore = listing(folder)
        c.expect(ParakeetTranscriber.copyFromMeetfacts(.v3, into: ours, from: other), false, "a receipt that is a link is refused")
        c.expect([listing(folder) == otherBefore, fm.fileExists(atPath: target.path)], [true, true], "and neither it nor its target changes")
        c.expect(fm.fileExists(atPath: ours.deletingLastPathComponent().path), false, "still nothing on HoldFn's side")
    }
}
