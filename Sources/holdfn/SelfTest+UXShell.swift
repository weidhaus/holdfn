import AppKit
import Foundation

/// Checks for the UX round's shell work. Kept in its own file so the two
/// halves of the round never edit the same lines of SelfTest.swift.
extension SelfTest {
    func uxShell(_ c: Checks) throws {
        print("\nUX · shell")
        alertPolicy(c)
        secureInputVerdict(c)
        modelRetryBackoff(c)
        messageSlot(c)
        problemOrder(c)
        buyLinks(c)
        appWording(c)
        try stopPhraseSetting(c)
        hotkeyFit(c)
        trialReminder(c)
        privacyLine(c)
        lastTakeRow(c)
        vocabularyAddition(c)
        licenceLink(c)
        onboardingCopy(c)
        reviewFixes(c)
    }

    /// Health's alert policy, on a clock the steps move by hand.
    private func alertPolicy(_ c: Checks) {
        print("\nHealth policy")
        typealias Step = (actual: String, expected: String, label: String)
        let steps: [Step] = MainActor.assumeIsolated {
            nonisolated(unsafe) var sent: [Health.Alert] = []
            nonisolated(unsafe) var clock = Date(timeIntervalSince1970: 1_793_900_000)
            nonisolated(unsafe) var holding = false
            var out: [Step] = []
            func note(_ actual: Any?, _ expected: Any?, _ label: String) {
                out.append(("\(actual.map { "\($0)" } ?? "nil")", "\(expected.map { "\($0)" } ?? "nil")", label))
            }
            let health = Health(now: { clock }) { sent.append($0) }
            health.onboardingVisible = { holding }
            let ok = "dictation is working again"

            // One bad take is not an outage, and its end is not news.
            let t0 = clock
            health.report("take.failed", "HoldFn heard nothing")
            note(sent.first?.category, Health.takeFailedCategory, "a failed take carries Open Mic Check")
            clock += 30
            health.clear("take.failed", resolved: ok)
            note(sent.map(\.urgent), [true], "a take cleared within 60 s sends no resolved notice")

            // A microphone flapping every 30 s: quiet until ten minutes after
            // the announced clear, however many quiet returns come between.
            var quietReturns = 0
            while clock < t0 + 30 + Health.cooldown - 30 {
                clock += 30
                health.report("take.failed", "HoldFn heard nothing")
                health.releaseDeferred()
                clock += 30
                health.clear("take.failed", resolved: ok)
                quietReturns += 1
            }
            note(sent.count, 1, "\(quietReturns) returns inside ten minutes of the first clear stay quiet")
            note(sent.map(\.title).contains("HoldFn — \(ok)"), false, "and none of them is said to be over")
            clock = t0 + 30 + Health.cooldown
            health.report("take.failed", "HoldFn heard nothing")
            note(sent.count, 2, "ten minutes after the first clear, the next return alerts")

            // That one lasts, ends with "resolved", and so its next return is news.
            clock += 90
            health.clear("take.failed", resolved: ok)
            note(sent.last?.title, "HoldFn — \(ok)", "announced and over a minute long: resolved goes out")
            note(sent.last?.urgent, false, "as a quiet notice")
            clock += 30
            health.report("take.failed", "HoldFn heard nothing")
            note(sent.count, 4, "after a resolved notice, a return alerts at once")

            // A quiet return that lasts is news after all, once.
            clock += 10
            health.clear("take.failed")
            clock += 30
            health.report("take.failed", "HoldFn heard nothing")
            health.releaseDeferred()
            note(sent.count, 4, "a quiet return is not announced before it has lasted a minute")
            clock += 61
            health.releaseDeferred()
            health.releaseDeferred()
            note(sent.count, 5, "the minute timer announces one that lasted, once")
            clock += 600
            health.clear("take.failed")
            sent.removeAll()

            // A quiet return that never lasted is never "working again".
            clock += 30
            health.report("take.failed", "HoldFn heard nothing")
            clock += 70
            health.clear("take.failed", resolved: ok)
            note(sent.count, 0, "a quiet return that was never announced gets no resolved notice")

            // Held while the welcome window is up, then said once, if still true.
            holding = true
            health.report("doctor.accessibility", "Accessibility is off", detail: "Turn it on.")
            health.report("doctor.microphone", "Microphone access is off")
            note(sent.count, 0, "nothing alerts while onboarding is on screen")
            note(health.problems.count, 2, "though the menu has both")
            health.clear("doctor.microphone", resolved: "microphone access is on again")
            health.releaseDeferred()
            note(sent.count, 0, "releasing while the hold lasts sends nothing")
            holding = false
            health.releaseDeferred()
            note(sent.map(\.title), ["HoldFn — Accessibility is off"],
                 "when the hold ends, what is still wrong alerts once; what cleared does not")
            note(sent.first?.body, "Turn it on.", "with the detail as the body")
            note(sent.first?.category, nil, "and no Mic Check on a permission")
            health.releaseDeferred()
            note(sent.count, 1, "and only once")
            clock += 30
            health.report("doctor.microphone", "Microphone access is off")
            note(sent.count, 2, "a held problem that cleared unannounced alerts when it returns")

            // A notice — the crash report — waits for the hold too.
            sent.removeAll()
            holding = true
            health.notify(title: "HoldFn stopped unexpectedly", body: "…")
            note(sent.count, 0, "a notice is held like a problem")
            holding = false
            health.releaseDeferred()
            note(sent.map(\.title), ["HoldFn stopped unexpectedly"], "and goes out when the hold ends")

            // An unanswered notification prompt holds alerts for two minutes
            // after launch, and no longer: the push must still reach the phone.
            sent.removeAll()
            let launch = clock
            let fresh = Health(now: { clock }) { sent.append($0) }
            fresh.notificationsUndecided = { true }
            fresh.report("take.failed", "HoldFn heard nothing")
            clock = launch + Health.undecidedCap - 1
            fresh.releaseDeferred()
            note(sent.count, 0, "an undecided prompt holds alerts inside two minutes of launch")
            clock = launch + Health.undecidedCap
            fresh.releaseDeferred()
            note(sent.map(\.title), ["HoldFn — HoldFn heard nothing"], "at two minutes what is held goes out")
            fresh.report("doctor.accessibility", "Accessibility is off")
            note(sent.count, 2, "and later problems alert at once, prompt answered or not")
            fresh.onboardingVisible = { true }
            fresh.report("doctor.microphone", "Microphone access is off")
            note(sent.count, 2, "the welcome window still holds them, with no cap")

            // A first run asks after the welcome window: the cap runs from then.
            sent.removeAll()
            clock += 5 * 60
            let late = Health(now: { clock }) { sent.append($0) }
            late.notificationsUndecided = { true }
            clock += 5 * 60
            late.notificationPromptShown()
            late.report("take.failed", "HoldFn heard nothing")
            note(sent.count, 0, "asked five minutes after launch, the prompt still holds alerts")
            clock += Health.undecidedCap - 1
            late.releaseDeferred()
            note(sent.count, 0, "for two minutes from the asking")
            clock += 1
            late.releaseDeferred()
            note(sent.count, 1, "and no longer")
            return out
        }
        for step in steps { c.expect(step.actual, step.expected, step.label) }
        c.expect(
            ["take.failed", "take.standIn", "take.secureInput", "take.transcription", "doctor.microphone"]
                .map { Health.category(for: $0) ?? "none" },
            [Health.takeFailedCategory, Health.takeFailedCategory, "none", "none", "none"],
            "Open Mic Check on the take problems a microphone explains, and nothing else")
    }

    /// The lock screen holds secure input by design; that is no one's problem.
    private func secureInputVerdict(_ c: Checks) {
        print("\nDoctorReport.secureInputVerdict")
        let unlocked: [String: Any] = [kCGSessionOnConsoleKey as String: true]
        c.expect(DoctorReport.secureInputVerdict(holder: "1Password", session: unlocked), .held(by: "1Password"),
                 "an app holding it on an unlocked screen is the problem, by name")
        c.expect(DoctorReport.secureInputVerdict(holder: nil, session: unlocked), .clear, "nobody holding it clears")
        c.expect(DoctorReport.secureInputVerdict(holder: "loginwindow", session: unlocked), .clear,
                 "loginwindow is never the app to click away from")
        c.expect(DoctorReport.secureInputVerdict(
                    holder: "loginwindow", session: [kCGSessionOnConsoleKey as String: true, "CGSSessionScreenIsLocked": true]),
                 .skip, "a locked screen is skipped, neither raised nor cleared")
        c.expect(DoctorReport.secureInputVerdict(holder: "Terminal", session: [kCGSessionOnConsoleKey as String: false]),
                 .skip, "and so is a session that is not on the console")
        c.expect(DoctorReport.secureInputVerdict(holder: "Terminal", session: nil), .held(by: "Terminal"),
                 "no session dictionary is judged on the holder alone")
    }

    /// A model that keeps failing is tried less and less often.
    private func modelRetryBackoff(_ c: Checks) {
        print("\nRetryBackoff")
        let t0 = Date(timeIntervalSince1970: 1_793_900_000)
        var backoff = RetryBackoff()
        c.expect(backoff.isDue(t0), true, "the first retry is due at once")
        var waits: [TimeInterval] = []
        var at = t0
        for _ in 0..<8 {
            backoff.failed(at: at)
            waits.append(backoff.next.timeIntervalSince(at))
            at = backoff.next
        }
        c.expect(waits, [60, 120, 240, 480, 960, 1800, 1800, 1800], "1, 2, 4, 8, 16 minutes, then every half hour")
        c.expect(backoff.isDue(at.addingTimeInterval(-1)), false, "not before its time")
        c.expect(backoff.isDue(at), true, "and due at it")
    }

    private func messageSlot(_ c: Checks) {
        print("\nMessageSlot")
        let t0 = Date(timeIntervalSince1970: 1_793_900_000)
        var slot = MessageSlot()
        c.expect(slot.current(now: t0), nil, "empty until something is shown")
        slot.show("No audio from AirPods", for: 6, now: t0)
        c.expect(slot.current(now: t0.addingTimeInterval(5.9)), "No audio from AirPods", "a message lasts its time")
        c.expect(slot.current(now: t0.addingTimeInterval(6)), nil, "and is gone at it")
        slot.show("Copied 12 characters", for: 4, now: t0.addingTimeInterval(1))
        c.expect(slot.current(now: t0.addingTimeInterval(4.5)), "Copied 12 characters", "a newer message replaces the older")
        c.expect(slot.current(now: t0.addingTimeInterval(5.5)), nil, "on its own clock")
    }

    private func problemOrder(_ c: Checks) {
        print("\nMenuProblem.ordered")
        let problems = [
            MenuProblem(id: "licence.offline", title: "Pro needs to reach Polar soon", detail: nil, action: .hub(.licence)),
            MenuProblem(id: "mic.missing", title: "Yeti is not connected", detail: nil, action: .micCheck),
            MenuProblem(id: "take.failed", title: "holdFn heard nothing", detail: nil, action: .micCheck),
            MenuProblem(id: "doctor.secure input", title: "Secure input is on in 1Password", detail: nil, action: .secureInput),
            MenuProblem(id: "doctor.accessibility", title: "Accessibility is off", detail: nil, action: .permission(.accessibility)),
            MenuProblem(id: "doctor.accessibility", title: "Accessibility is off", detail: "again", action: .permission(.accessibility)),
        ]
        let ordered = MenuProblem.ordered(problems)
        c.expect(ordered.map(\.id),
                 ["doctor.accessibility", "take.failed", "doctor.secure input", "mic.missing", "licence.offline"],
                 "permission, failed take, secure input, missing mic, licence; one row per id")
        c.expect(ordered.first?.detail, nil, "the first report of an id is the one kept")
        c.expect(ordered[1].title, "HoldFn heard nothing", "rows are in sentence case")
        let health = MenuProblem(health: Health.Problem(
            id: "take.standIn", text: "x", detail: nil, title: "x", since: Date()))
        c.expect(health.action, .micCheck, "a stand-in microphone from Health offers Mic Check")
        let permission = MenuProblem(health: Health.Problem(
            id: "doctor.input monitoring", text: "x", detail: nil, title: "x", since: Date()))
        c.expect(permission.action, .permission(.inputMonitoring), "a permission opens its settings pane")
        let blockedTake = MenuProblem(health: Health.Problem(
            id: "take.secureInput", text: "x", detail: nil, title: "x", since: Date()))
        c.expect(blockedTake.action, .secureInput, "a take blocked by secure input offers the app, not Mic Check")
        let minuteCheck = MenuProblem(health: Health.Problem(
            id: "doctor.secure input", text: "x", detail: nil, title: "x", since: Date()))
        c.expect(MenuProblem.ordered([blockedTake, minuteCheck]).count, 1,
                 "and shares one row with the minute check's secure input")
    }

    private func buyLinks(_ c: Checks) {
        print("\nPurchase.url")
        c.expect(Purchase.url(Purchase.pro, languages: ["de-DE", "en-GB"]).absoluteString,
                 Purchase.pro + "?locale=de", "German first: Polar's German checkout")
        c.expect(Purchase.url(Purchase.pro, languages: ["de"]).absoluteString,
                 Purchase.pro + "?locale=de", "bare de, the same")
        c.expect(Purchase.url(Purchase.bundle, languages: ["en-GB", "de-DE"]).absoluteString,
                 Purchase.bundle, "German second is not German preferred")
        c.expect(Purchase.url(Purchase.pro, languages: []).absoluteString, Purchase.pro, "no preference, no locale")
    }

    /// The menu and notifications never send anyone to a terminal.
    private func appWording(_ c: Checks) {
        print("\nDoctorReport.appWording")
        let words = ["microphone", "accessibility", "input monitoring"].compactMap(DoctorReport.appWording)
            + [DoctorReport.secureInputWording(holder: "1Password")]
        let text = words.map { "\($0.title) \($0.detail) \($0.resolved)" }.joined(separator: " ")
        c.expect(words.count, 4, "every check the health timer runs has app wording")
        c.expect(text.contains("holdfn setup") || text.contains("terminal") || text.contains("holdfn "), false,
                 "no command line and no terminal in it")
        c.expect(DoctorReport.secureInputWording(holder: "1Password").title, "Secure input is on in 1Password",
                 "secure input names the app holding it")
    }

    /// "" in the file is the hub's switch turned off; absent is the default phrase.
    private func stopPhraseSetting(_ c: Checks) throws {
        print("\nConfig.stopPhrase")
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("holdfn-ux-\(UUID().uuidString)", isDirectory: true)
        setenv("HOLDFN_CONFIG", sandbox.appendingPathComponent("config.json").path, 1)
        defer {
            unsetenv("HOLDFN_CONFIG")
            try? FileManager.default.removeItem(at: sandbox)
        }
        c.expect(Config.stopPhrase(), "over and out", "no setting: the default phrase")
        try Config.set("stop_phrase", to: "")
        c.expect(Config.stopPhrase(), nil, "an empty phrase is off")
        try Config.set("stop_phrase", to: "  that is all ")
        c.expect(Config.stopPhrase(), "that is all", "a phrase is trimmed")
    }

    /// Recording a key: what is refused, what is warned about, what it is called.
    private func hotkeyFit(_ c: Checks) {
        print("\nHotkey.fit, names, cancelCapture")
        func kind(_ fit: Hotkey.Fit) -> String {
            switch fit {
            case .fine: return "fine"
            case .warning: return "warning"
            case .refused: return "refused"
            }
        }
        let caps = Hotkey.recorded(keyCode: 57, flags: .maskAlphaShift)
        c.expect(caps.map { kind($0.fit) }, "refused", "Caps Lock is refused: it toggles, it is not held")
        let leftCommand = Hotkey.recorded(keyCode: 55, flags: .maskCommand)
        c.expect(leftCommand.map { kind($0.fit) }, "warning", "left ⌘ is taken, with a warning")
        if case .warning(let why)? = leftCommand?.fit {
            c.expect(why.contains("every ⌘ shortcut would open the mic"), true, "which says what it costs")
        }
        c.expect(Hotkey.recorded(keyCode: 56, flags: .maskShift).map { kind($0.fit) }, "warning",
                 "left Shift is warned about too")
        c.expect(["fn", "right-command", "right-shift"].compactMap(Hotkey.named).map { kind($0.fit) },
                 ["fine", "fine", "fine"], "Fn, right ⌘ and right Shift are fine")
        for name in ["left-option", "right-option"] {
            guard case .warning(let why)? = Hotkey.named(name)?.fit else {
                c.expect(false, true, "\(name) is warned about")
                continue
            }
            c.expect(why.hasPrefix("Option types @, € and brackets on many layouts"), true,
                     "\(name) is warned about: Option types @, € and brackets")
        }

        let f13 = Hotkey.recorded(keyCode: 105, flags: .maskCommand)
        c.expect(f13?.name, "f13", "F13 remapped to a modifier is recorded by its name")
        c.expect(f13?.label, "F13", "and written as on the key")
        c.expect(Hotkey.recorded(keyCode: 80, flags: .maskControl)?.label, "F19", "F19 too")
        c.expect(Hotkey.recorded(keyCode: 179, flags: .maskSecondaryFn)?.label, "the key you chose",
                 "a key with no name is \u{201C}the key you chose\u{201D}, never \u{201C}Key 179\u{201D}")
        c.expect([Hotkey.default.label, Hotkey.named("right-option")?.label], ["Fn", "Right Option"],
                 "named keys keep their names")

        let monitor = HotkeyMonitor()
        monitor.onCapture = { _ in }
        c.expect(monitor.isCapturing, true, "Record a Key arms the capture")
        monitor.cancelCapture()
        c.expect(monitor.isCapturing, false, "and cancelling disarms it, so the next ⌘ is not taken as the key")
    }

    /// The trial's end is said in the menu, in its last three days and for a
    /// week after; the Licence pane says when it ended.
    private func trialReminder(_ c: Checks) {
        print("\nTrialReminder")
        let start = Date(timeIntervalSince1970: 1_793_900_000)
        let end = start.addingTimeInterval(30 * 86_400)
        func row(_ daysIn: Double, licence: Bool = false) -> String? {
            let now = start.addingTimeInterval(daysIn * 86_400)
            let entitlement = Entitlement.resolve(record: nil, trialStarted: start, now: now)
            return TrialReminder.menuRow(entitlement, trialStarted: start, hasLicence: licence, now: now)?.title
        }
        c.expect(row(1), nil, "nothing early in the trial")
        c.expect(row(26.5), nil, "nor with four days left")
        c.expect(row(27.5), "Pro trial: 3 days left", "three days left: the menu says so")
        c.expect(row(29.5), "Pro trial: 1 day left", "and counts down to the last")
        c.expect(row(30.5), "Pro trial ended on \(LicenceMessage.day(end))", "then names the day it ended")
        c.expect(row(36.9), "Pro trial ended on \(LicenceMessage.day(end))", "for a week")
        c.expect(row(37.5), nil, "and then lets it go")
        c.expect(row(30.5, licence: true), nil, "a licence that stopped working is not a trial that ended")
        c.expect(TrialReminder.ended(.free, trialStarted: start, hasLicence: false), end,
                 "the pane's headline date is the trial's thirtieth day")
        c.expect(TrialReminder.ended(.free, trialStarted: nil, hasLicence: false), nil,
                 "no trial record, no \u{201C}trial ended\u{201D}")
        c.expect(TrialReminder.ended(.trial(daysLeft: 3), trialStarted: start, hasLicence: false), nil,
                 "and not while it runs")
    }

    /// "Dictation and audio stay on this Mac" only when they do.
    private func privacyLine(_ c: Checks) {
        print("\nPrivacyLine")
        c.expect(PrivacyLine.text(omlxHost: nil), "Dictation and audio stay on this Mac", "no oMLX host: on this Mac")
        c.expect(PrivacyLine.text(omlxHost: OMLX.address("127.0.0.1:8000")), "Dictation and audio stay on this Mac",
                 "loopback: on this Mac")
        c.expect(PrivacyLine.text(omlxHost: OMLX.address("localhost:9000")), "Dictation and audio stay on this Mac",
                 "localhost too")
        let remote = PrivacyLine.text(omlxHost: OMLX.address("mac-studio.local:8000"))
        c.expect(remote.hasPrefix("Dictation and audio stay"), false, "another machine: the promise is not made")
        c.expect(remote.contains("mac-studio.local"), true, "and the footer names where the audio goes")
    }

    /// The menu's last-take row: the opening words, and how the take ended.
    private func lastTakeRow(_ c: Checks) {
        print("\nLastTakeRow")
        c.expect(LastTakeRow.outcome(.typed), "Typed", "typed")
        c.expect(LastTakeRow.outcome(.copiedFocusMoved), "Copied because focus moved", "focus moved")
        c.expect(LastTakeRow.outcome(.copiedBlocked(app: "1Password")), "Copied, 1Password was blocking typing",
                 "secure input, by the app holding it")
        c.expect(LastTakeRow.outcome(.copiedFailed), "Copied, typing failed", "typing failed")
        c.expect(LastTakeRow.outcome(nil), "Last transcript", "a transcript from an earlier run claims no outcome")
        c.expect(LastTakeRow.subtitle(.typed), "Typed · Click to copy", "and says what a click does")
        c.expect(LastTakeRow.title("Let’s move the review."), "“Let’s move the review.”", "short: whole, quoted")
        c.expect(LastTakeRow.title("Let’s move the review to Thursday afternoon, after the deck is done."),
                 "“Let’s move the review to Thursday…”", "long: cut at a word, with an ellipsis")
        c.expect(LastTakeRow.title("one\ntwo  three"), "“one two three”", "on one line")
    }

    /// Add Selection to Vocabulary: one term, once.
    private func vocabularyAddition(_ c: Checks) {
        print("\nVocabularyAddition")
        c.expect(VocabularyAddition.adding(" Weidhaus. ", to: ""), .added("Weidhaus", text: "Weidhaus\n"),
                 "a word, trimmed of spaces and punctuation, into an empty file")
        c.expect(VocabularyAddition.adding("Meetfacts", to: "# names\nCanton: kanton"),
                 .added("Meetfacts", text: "# names\nCanton: kanton\nMeetfacts\n"), "appended on a line of its own")
        c.expect(VocabularyAddition.adding("canton", to: "Canton: kanton\n"), .alreadyThere("canton"),
                 "already there, whatever the case, aliases or not")
        c.expect(VocabularyAddition.adding("Canton", to: "# Canton\n"), .added("Canton", text: "# Canton\nCanton\n"),
                 "a comment does not count")
        c.expect(VocabularyAddition.adding("one two three four five", to: ""), .notATerm, "a passage is refused")
        c.expect(VocabularyAddition.adding("line\nbreak", to: ""), .notATerm, "and so is more than one line")
        c.expect(VocabularyAddition.adding("  ", to: ""), .notATerm, "and nothing")
    }

    /// holdfn://licence, and the key it looks for on the clipboard.
    private func licenceLink(_ c: Checks) {
        print("\nLicenceLink, LicenceKey")
        func link(_ text: String) -> Bool { URL(string: text).map(LicenceLink.matches) ?? false }
        c.expect(link("holdfn://licence"), true, "holdfn://licence opens the Licence pane")
        c.expect(link("HOLDFN://License"), true, "in either spelling, any case")
        c.expect(link("holdfn:licence"), true, "with or without the slashes")
        c.expect(link("holdfn://licence?key=HOLDFN-0"), true, "a query does not stop it, and is not read")
        c.expect([link("holdfn://settings"), link("https://licence"), link("meetfacts://licence")],
                 [false, false, false], "nothing else does")
        let uuid = "1A2B3C4D-5E6F-4A1B-8C2D-3E4F5A6B7C8D"
        c.expect(LicenceKey.find(in: "HOLDFN-\(uuid)"), "HOLDFN-\(uuid)", "a HoldFn key is found")
        c.expect(LicenceKey.find(in: "  AVIARY-\(uuid.lowercased())\n"), "AVIARY-\(uuid.lowercased())",
                 "a bundle key, trimmed, in any case")
        c.expect(LicenceKey.find(in: uuid), uuid, "and a bare key")
        c.expect(LicenceKey.find(in: "MEETFACTS-\(uuid)"), nil, "a Meetfacts key is not HoldFn's")
        c.expect(LicenceKey.find(in: "Your key: HOLDFN-\(uuid)"), nil, "a sentence is not a key")
        c.expect(LicenceKey.find(in: "HOLDFN-1A2B3C4D-5E6F"), nil, "nor half of one")
        c.expect(LicenceKey.find(in: ""), nil, "nor nothing")
        // A private pasteboard, always readable, so the real clipboard is
        // never read or written by a check.
        let peeked: [String?] = MainActor.assumeIsolated {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            board.clearContents()
            board.setString("  HOLDFN-\(uuid)\n", forType: .string)
            let key = ClipboardKey.peek(asked: false, from: board)
            board.clearContents()
            board.setString("an ordinary sentence", forType: .string)
            return [key, ClipboardKey.peek(asked: true, from: board)]
        }
        c.expect(peeked, ["HOLDFN-\(uuid)", nil],
                 "a key on a pasteboard that may be read is offered, and nothing else is")
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
        c.expect(types?.first?["CFBundleURLSchemes"] as? [String], ["holdfn"],
                 "the embedded Info.plist registers the holdfn scheme")
    }

    /// The welcome window's last screens: the take as it happens, and hands-free.
    private func onboardingCopy(_ c: Checks) {
        print("\nTryItStage, HandsFreeTip")
        c.expect(TryItStage.line(.listening, key: "Fn")?.text, "Listening — let go of Fn when you are done",
                 "listening names the key to let go of")
        c.expect(TryItStage.line(.copied, key: "Fn")?.text.contains("⌘V"), true, "a copied take says how to paste it")
        c.expect(HandsFreeTip.text(key: .default, latch: .default, phrase: "over and out"),
                 "Hold Fn, tap Shift, then let go: HoldFn keeps listening. Tap Fn again, or say “over and out”, to finish.",
                 "hands-free, with the stop phrase")
        c.expect(HandsFreeTip.text(key: .default, latch: .default, phrase: nil)?.hasSuffix("Tap Fn again to finish."),
                 true, "without a stop phrase, the tap alone")
        c.expect(HandsFreeTip.text(key: .default, latch: nil, phrase: "over and out"), nil,
                 "and nothing when this run cannot go hands-free")
    }

    /// Round-2 review: the selection an app keeps to itself, the link a
    /// handed-over copy passes on, and one clipboard look per link.
    private func reviewFixes(_ c: Checks) {
        print("\nAdd Selection wording, LaunchLink.Pending, ClipboardKey.takeRequest")
        c.expect(VocabularyAddition.noSelection(.unavailable, app: "Slack"),
                 "Slack doesn’t share its selection with HoldFn. Copy the word and add it in Settings › Vocabulary.",
                 "an app that keeps its selection to itself is named, with the way round it")
        c.expect(VocabularyAddition.noSelection(.nothingSelected, app: "TextEdit"), "Select a word in TextEdit first",
                 "an app that shares it, with nothing selected, is asked for a selection")
        c.expect(VocabularyAddition.noSelection(.text("Weidhaus"), app: "TextEdit"), nil, "a selection needs no excuse")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-link-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let marker = dir.appendingPathComponent("pending-licence-link")
        c.expect(LaunchLink.Pending.take(at: marker), false, "no link left, nothing to open")
        LaunchLink.Pending.leave(at: marker)
        c.expect(LaunchLink.Pending.take(at: marker), true, "a link left by the copy that handed over is opened")
        c.expect(LaunchLink.Pending.take(at: marker), false, "once")
        LaunchLink.Pending.leave(at: marker)
        c.expect(LaunchLink.Pending.take(at: marker, now: Date().addingTimeInterval(LaunchLink.Pending.freshFor + 1)),
                 false, "a stale one is not the link just followed")
        c.expect(FileManager.default.fileExists(atPath: marker.path), false, "and is removed all the same")

        let asks: [Bool] = MainActor.assumeIsolated {
            ClipboardKey.requested = true
            return [ClipboardKey.takeRequest(), ClipboardKey.takeRequest()]
        }
        c.expect(asks, [true, false], "a link asks the Licence pane to look at the clipboard once, not every time it opens")
    }
}
