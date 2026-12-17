import AppKit
import SwiftUI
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
        try roundThree(c)
        roundFour(c)
        try roundFive(c)
        try roundSixLife(c)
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
            nonisolated(unsafe) var withdrawn: [String] = []
            // In memory: no check writes the person's own ledger.
            let ledger = AlertLedger(url: nil)
            @MainActor func launch() -> Health {
                let health = Health(now: { clock }, alert: { sent.append($0) }, withdraw: { withdrawn.append($0) }, ledger: ledger)
                health.onboardingVisible = { holding }
                return health
            }
            var health = launch()
            let ok = "dictation is working again"

            // A failed take alerts under its own id, and its end is not news.
            let t0 = clock
            health.report("take.failed", "HoldFn heard nothing")
            note(sent.first?.category, Health.takeFailedCategory, "a failed take carries Open Mic Check")
            note(sent.first?.id, "take.failed", "under the problem's id, so the next replaces it")
            clock += 90
            health.clear("take.failed", resolved: ok)
            note(sent.count, 1, "a take that works again sends no resolved notice, however long the failure lasted")
            note(withdrawn, ["take.failed"], "and takes the failed take's banner back")

            // Returns inside six hours stay in the menu, across a relaunch too.
            var returns = 0
            while clock + 630 < t0 + Health.repeatAfter {
                clock += 600
                health.report("take.failed", "HoldFn heard nothing")
                health.releaseDeferred()
                clock += 30
                health.clear("take.failed", resolved: ok)
                returns += 1
                if returns == 10 { health = launch() }
            }
            note(sent.count, 1, "\(returns) returns inside six hours, a relaunch among them, stay in the menu")
            note(withdrawn.count, returns + 1, "every clear takes its id's banner back, which costs nothing when there is none")
            clock = t0 + Health.repeatAfter
            health.report("take.failed", "HoldFn heard nothing")
            note(sent.count, 2, "six hours after the last alert, the next return alerts")
            health = launch()
            withdrawn.removeAll()
            health.clear("take.failed")
            note(withdrawn, ["take.failed"], "a relaunch, then a take that works: the banner the last launch posted is taken back")
            health.report("take.standIn", "Next take uses MacBook Pro Microphone")
            note(sent.count, 3, "another problem has its own six hours")
            health.clear("take.standIn")
            sent.removeAll()

            // Secure input: the minute check is the menu's; a blocked take is
            // news once a day per app.
            health.report("doctor.secure input", "Secure input is on in Terminal")
            health.report(Health.modelUnknownID, "HoldFn doesn't know the model parakeet-tdt-0.6b-v4")
            note(sent.count, 0, "secure input as the minute check finds it, and an unknown model, are menu rows only")
            note(health.problems.count, 2, "both in the menu")
            health.clear("doctor.secure input", resolved: "secure input is off again")
            note(sent.count, 0, "and its end is no banner")
            // As a take reports it: the row stays until the minute check
            // finds secure input off.
            let blocked = { (app: String) in
                health.report("take.secureInput", "\(app) is blocking typing", title: "\(app) is blocking HoldFn’s typing")
            }
            blocked("Terminal")
            note(sent.map(\.title), ["Terminal is blocking HoldFn’s typing"], "a take blocked by secure input alerts")
            clock += 600
            blocked("Terminal")
            clock += 7 * 3_600
            health = launch()
            blocked("Terminal")
            note(sent.count, 1, "the same app blocking takes again that day, after a relaunch too, stays in the menu")
            blocked("1Password")
            note([sent.count == 2 ? "news" : "\(sent.count) sent", sent.last?.title ?? ""], ["news", "1Password is blocking HoldFn’s typing"],
                 "another app blocking a take while the row is up is news, in its own name")
            blocked("Terminal")
            note(sent.count, 2, "and Terminal again that day is not")
            health.clear("take.secureInput")
            clock += 86_400
            blocked("Terminal")
            note(sent.count, 3, "the next day is")
            health.clear("take.secureInput")
            health.clear(Health.modelUnknownID)
            sent.removeAll()
            withdrawn.removeAll()

            // Held while the welcome window is up, then decided once, if still true.
            clock += Health.repeatAfter
            holding = true
            health.report("doctor.accessibility", "Accessibility is off", detail: "Turn it on.")
            health.report("doctor.microphone", "Microphone access is off")
            note(sent.count, 0, "nothing alerts while onboarding is on screen")
            note(health.problems.count, 2, "though the menu has both")
            health.clear("doctor.microphone", resolved: "microphone access is on again")
            health.releaseDeferred()
            note(sent.count, 0, "releasing while the hold lasts sends nothing")
            note(withdrawn, ["doctor.microphone"], "and a held problem that cleared is only taken back, never sent")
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
            note(sent.first?.id, nil, "under an id of its own")

            // An unanswered notification prompt holds alerts for two minutes
            // after launch, and no longer.
            sent.removeAll()
            let launch = clock
            let fresh = Health(now: { clock }, alert: { sent.append($0) }, withdraw: { _ in }, ledger: AlertLedger(url: nil))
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
            let late = Health(now: { clock }, alert: { sent.append($0) }, withdraw: { _ in }, ledger: AlertLedger(url: nil))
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
        let local = "Dictation and audio stay on this Mac unless you use an oMLX server on another machine."
        c.expect(PrivacyLine.text(omlxHost: nil), local, "no oMLX host: on this Mac")
        c.expect(PrivacyLine.text(omlxHost: OMLX.address("127.0.0.1:8000")), local, "loopback: on this Mac")
        c.expect(PrivacyLine.text(omlxHost: OMLX.address("localhost:9000")), local, "localhost too")
        let remote = PrivacyLine.text(omlxHost: OMLX.address("mac-studio.local:8000"))
        c.expect(remote.hasPrefix("Dictation and audio stay"), false, "another machine: the promise is not made")
        c.expect(remote.contains("mac-studio.local"), true, "and About names where the audio goes")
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
        c.expect(LastTakeRow.subtitle(.typed), "Typed · click to copy", "and says what a click does")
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
        c.expect(TryItStage.line(.listening, key: "Fn")?.text, "Listening · let go of Fn when you are done",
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

// MARK: - Round 3

extension SelfTest {
    func roundThree(_ c: Checks) throws {
        print("\nUX · shell, round 3")
        absence(c)
        chords(c)
        tapRebuild(c)
        fnUsageRow(c)
        licenceGate(c)
        try multiWordVocabulary(c)
        headerLine(c)
        headerWrap(c)
        menuToggles(c)
        pasteAccess(c)
        try downloadProgress(c)
        relaunchWait(c)
    }

    /// Sleep, a lock or another user end the take; coming back resyncs.
    private func absence(_ c: Checks) {
        print("\nAbsence, HotkeyMonitor.reset/resync")
        c.expect([NSWorkspace.willSleepNotification, Absence.screenLocked, NSWorkspace.sessionDidResignActiveNotification]
                    .map(Absence.init),
                 [.sleep, .lock, .userSwitch], "sleep, a locked screen and a user switch are absences")
        c.expect([NSWorkspace.didWakeNotification, Absence.screenUnlocked, NSWorkspace.sessionDidBecomeActiveNotification]
                    .map(Absence.init),
                 [.back, .back, .back], "waking, unlocking and this user's session again are coming back")
        c.expect(Absence(NSWorkspace.didLaunchApplicationNotification), nil, "nothing else is")
        c.expect([Absence.sleep, .lock, .userSwitch].map { $0.interrupts(busy: false, released: false) },
                 [true, true, true], "going away always interrupts and forgets the key")
        c.expect(Absence.back.interrupts(busy: false, released: false), false, "coming back to nothing in flight does nothing")
        c.expect(Absence.back.interrupts(busy: true, released: false), true, "a take that ran through the absence is interrupted")
        c.expect(Absence.back.interrupts(busy: false, released: true), true,
                 "and so is a hold whose release went unseen, rather than being finished and typed")

        var away: TimeInterval?
        c.expect(Absence.sleep.cutoff(takeBegan: 90, away: &away, now: 100), 100, "going to sleep ends every take begun so far")
        c.expect(away, 100, "and remembers when")
        c.expect(Absence.back.cutoff(takeBegan: 103, away: &away, now: 105), nil,
                 "a take begun after waking is not interrupted by the unlock that follows")
        c.expect(Absence.back.cutoff(takeBegan: 95, away: &away, now: 105), 100,
                 "one begun before the Mac went away still is, and only those")
        c.expect(away, 100, "coming back leaves the time it went away")
        var none: TimeInterval?
        c.expect(Absence.back.cutoff(takeBegan: 95, away: &none, now: 105), 105, "with no going away seen, as before")

        let fn = Hotkey.default
        let noncoalesced = CGEventFlags(rawValue: 0x100)
        let down: CGEventFlags = [fn.flag, noncoalesced]
        // The bug: a press, the lid closed, the release never heard.
        var st = HotkeyMonitor.State()
        _ = HotkeyMonitor.step(state: &st, hotkey: fn, keyCode: 63, flags: down)
        c.expect(HotkeyMonitor.step(state: &st, hotkey: fn, keyCode: 63, flags: down), nil,
                 "without a reset, the next press after a missed release is swallowed")
        st = HotkeyMonitor.State()  // what `reset` leaves
        c.expect(HotkeyMonitor.step(state: &st, hotkey: fn, keyCode: 63, flags: down), .pressed,
                 "after the reset an absence makes, the next press starts a take")

        st = HotkeyMonitor.State()
        _ = HotkeyMonitor.step(state: &st, hotkey: fn, keyCode: 63, flags: down)
        c.expect(HotkeyMonitor.resync(state: &st, hotkey: fn, flags: down), nil, "the key still down: nothing to resync")
        c.expect(HotkeyMonitor.resync(state: &st, hotkey: fn, flags: noncoalesced), .released,
                 "the keyboard says it is up: the held take is released")
        c.expect([st.isPressed, st.mode == .idle], [false, true], "and the key is idle again")
        c.expect(HotkeyMonitor.step(state: &st, hotkey: fn, keyCode: 63, flags: down), .pressed, "so the next press is a take")

        st = HotkeyMonitor.State()
        _ = HotkeyMonitor.step(state: &st, hotkey: fn, latch: .default, keyCode: 63, flags: down)
        st.mode = .locked
        c.expect(HotkeyMonitor.resync(state: &st, hotkey: fn, flags: noncoalesced), nil,
                 "a hands-free take is not ended by letting go")
        c.expect(st.mode, .locked, "and stays latched")
    }

    /// A permission taken away and given back: the tap is made again, and a
    /// failed attempt is tried again at the next check.
    private func tapRebuild(_ c: Checks) {
        print("\nTapLife")
        var tap = TapLife()
        var starts = 0
        var stops = 0
        func bringUp(permitted: Bool, works: Bool) -> Bool {
            tap.bringUp(permitted: permitted, stop: { stops += 1 }) {
                starts += 1
                return works
            }
        }
        c.expect(bringUp(permitted: true, works: true), true, "made at launch")
        c.expect(bringUp(permitted: true, works: true), true, "and not made twice")
        c.expect(starts, 1, "one tap for one key")
        tap.checked(permitted: false)
        c.expect(tap.deaf, true, "a permission taken away leaves it deaf")
        c.expect(bringUp(permitted: false, works: true), false, "and not listening until it is back")
        c.expect(bringUp(permitted: true, works: false), false, "back, but the tap will not make: not listening")
        c.expect(tap.deaf, true, "still deaf, so the menu stays blocked and the next check tries again")
        c.expect(bringUp(permitted: true, works: true), true, "the next check makes it")
        c.expect([starts, stops, tap.deaf ? 1 : 0], [3, 2, 0], "taken down before each attempt, and deaf no more")
    }

    /// Fn+Delete, Option+L: a chord while held drops the take; hands-free, it does not.
    private func chords(_ c: Checks) {
        print("\nHotkeyMonitor.chord")
        let fn = Hotkey.default
        let down: CGEventFlags = [fn.flag]
        var st = HotkeyMonitor.State()
        _ = HotkeyMonitor.step(state: &st, hotkey: fn, keyCode: 63, flags: down)
        c.expect(HotkeyMonitor.chord(state: &st), true, "a key pressed while Fn is held makes it a chord: abandoned")
        c.expect(HotkeyMonitor.step(state: &st, hotkey: fn, keyCode: 63, flags: []), nil,
                 "and letting go of Fn then ends nothing")
        c.expect(HotkeyMonitor.step(state: &st, hotkey: fn, keyCode: 63, flags: down), .pressed,
                 "the next press is a take of its own")
        c.expect(HotkeyMonitor.chord(state: &st), true, "a second key while held is a chord too")
        c.expect(HotkeyMonitor.chord(state: &st), false, "once: the take is already dropped")

        let begun = Date()
        st = HotkeyMonitor.State()
        _ = HotkeyMonitor.step(state: &st, hotkey: fn, keyCode: 63, flags: down, now: begun)
        c.expect(HotkeyMonitor.chord(state: &st, now: begun + 2), false,
                 "a key pressed seconds into a held take (Return, ⌘Tab) is no chord: what was said is kept")
        c.expect(st.mode, .holding, "and the take goes on")
        c.expect(HotkeyMonitor.chord(state: &st, now: begun + 0.2), true, "a key right after the press is a chord")

        st = HotkeyMonitor.State()
        st.mode = .locked
        c.expect(HotkeyMonitor.chord(state: &st), false, "typing during a hands-free take is not a chord")
        c.expect(st.mode, .locked, "and it goes on")
        var idle = HotkeyMonitor.State()
        c.expect(HotkeyMonitor.chord(state: &idle), false, "nor is a key pressed with nothing held")

        print("\nHotkeyMonitor.isChordKey")
        c.expect(HotkeyMonitor.isChordKey(179, hotkey: fn), false, "the keyDown 🌐 posts while held is no chord: the Fn take goes on")
        c.expect(HotkeyMonitor.isChordKey(63, hotkey: fn), false, "nor Fn's own keycode")
        c.expect(HotkeyMonitor.isChordKey(51, hotkey: fn), true, "Fn+Delete is")
        let option = Hotkey.named("right-option")!
        c.expect(HotkeyMonitor.isChordKey(61, hotkey: option), false, "a keyDown the hotkey itself posts is no chord")
        c.expect(HotkeyMonitor.isChordKey(37, hotkey: option), true, "Option+L is")
        c.expect(HotkeyMonitor.isChordKey(179, hotkey: option), false, "and 🌐 is never one")
    }

    /// Skipping "Give Fn to HoldFn" is said in the menu while it matters.
    private func fnUsageRow(_ c: Checks) {
        print("\nMenuProblem.fnUsage, DoctorReport.fnConflict")
        let fn = Hotkey.default
        c.expect(MenuProblem.fnUsage(hotkey: fn, usage: 0), nil, "Do Nothing: no row")
        c.expect(MenuProblem.fnUsage(hotkey: fn, usage: 2)?.title, "Fn also opens Emoji & Symbols",
                 "Show Emoji & Symbols, said as what holding Fn also does")
        c.expect(MenuProblem.fnUsage(hotkey: fn, usage: 1)?.title, "Fn also switches the input source", "Change Input Source")
        c.expect(MenuProblem.fnUsage(hotkey: fn, usage: 3)?.title, "Fn also starts macOS dictation", "Start Dictation")
        c.expect(MenuProblem.fnUsage(hotkey: fn, usage: nil)?.title, "Fn may also open emoji or switch keyboards",
                 "never set is the system default, which does something")
        c.expect(MenuProblem.fnUsage(hotkey: fn, usage: 2)?.action, .keyboardSettings, "the row opens Keyboard settings")
        c.expect(MenuProblem.fnUsage(hotkey: fn, usage: 2)?.detail?.contains("Do Nothing"), true, "and says what to set")
        c.expect(MenuProblem.fnUsage(hotkey: Hotkey.named("right-command")!, usage: 2), nil,
                 "on any other key Fn's setting is none of HoldFn's business")
        c.expect(MenuProblem.fnUsage(hotkey: Hotkey(captured: 63, flag: .maskSecondaryFn), usage: 2) != nil, true,
                 "a recorded Fn is Fn")
        let ordered = MenuProblem.ordered([
            MenuProblem.fnUsage(hotkey: fn, usage: 2)!,
            MenuProblem(id: "doctor.microphone", title: "Microphone access is off", detail: nil, action: .permission(.microphone)),
        ])
        c.expect(ordered.map(\.id), ["doctor.microphone", "fn.usage"], "after anything that stops dictation")
        c.expect(MenuProblem.fnUsage(hotkey: fn, usage: 2)?.blocksDictation, false, "which it does not")
        let usage = DoctorReport.fnUsage()
        c.expect(usage == nil || (0...3).contains(usage!), true, "AppleFnUsageType reads through CFPreferences")
    }

    /// Pro as the run started, everywhere a take is concerned.
    private func licenceGate(_ c: Checks) {
        print("\nRelaunch.runsPro gates the latch, the hint and the menu switches")
        let was: Bool? = MainActor.assumeIsolated { Relaunch.launchedWithPro }
        defer { MainActor.assumeIsolated { Relaunch.launchedWithPro = was } }
        let gates: [Bool] = MainActor.assumeIsolated {
            [true, false, nil].map { (launched: Bool?) in
                Relaunch.launchedWithPro = launched
                return Relaunch.runsPro
            }
        }
        c.expect(gates, [true, false, false], "launched with Pro, without, and not the daemon")
        c.expect(MenuToggle.fillers(pro: false, proAfterRestart: true, on: true),
                 MenuToggle(on: false, enabled: false, note: MenuToggle.restartNote),
                 "a licence that arrived mid-run waits for the restart, and says so")
    }

    /// "Claude Weidhaus" and "New York Times" correct at last.
    private func multiWordVocabulary(_ c: Checks) throws {
        print("\nVocabularyCorrector, several words")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-vocab-\(UUID().uuidString).txt")
        try """
            Claude Weidhaus
            New York
            New York Times: the times
            Wi-Fi
            Node.js
            Weidhaus: Wide House, Vidhaus
            Canton
            """.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        guard let vocab = VocabularyCorrector(url: url) else { return c.expect(false, true, "the file loads") }
        c.expect(vocab.correct("ask claude weidhaus about it"), "ask Claude Weidhaus about it", "a two-word name, cased")
        c.expect(vocab.correct("I read the new york times today"), "I read the New York Times today",
                 "the longest term wins")
        c.expect(vocab.correct("flying to new york city"), "flying to New York city", "a shorter one where it fits")
        c.expect(vocab.correct("subscribe to the times"), "subscribe to New York Times", "an alias of two words")
        c.expect(vocab.correct("the wi-fi is down"), "the Wi-Fi is down", "a hyphenated term")
        c.expect(vocab.correct("written in node.js"), "written in Node.js", "a term with a dot is two words, as the text is")
        c.expect(vocab.correct("weithaus and wide house"), "Weidhaus and Weidhaus", "the pane's own example holds")
        c.expect(vocab.correct("kanton"), "kanton", "and the old one was false: a different first letter is left alone")
        c.expect(vocab.correct("claude said"), "claude said", "half a name is not the name")
        c.expect(VocabularyAddition.adding("New York Times", to: ""), .added("New York Times", text: "New York Times\n"),
                 "Add Selection takes a few words")
        c.expect(VocabularyAddition.adding("Node.js and Deno", to: ""), .added("Node.js and Deno", text: "Node.js and Deno\n"),
                 "counted as the corrector reads them: four")
        c.expect(VocabularyAddition.adding("Node.js and Deno too", to: ""), .notATerm, "five is a passage")
    }

    /// The state line never says Ready over a row that says it cannot be.
    private func headerLine(_ c: Checks) {
        print("\nHeaderLine")
        func line(blocker: String? = nil, message: String? = nil, model: HeaderLine.Model = .ready,
                  recording: Bool = false) -> String {
            HeaderLine.line(key: "Fn", recording: recording, transcribing: false, handsFree: false, message: message,
                            waitingForPermission: false, blocker: blocker, model: model).text
        }
        c.expect(line(), "Ready · hold Fn to dictate", "ready")
        c.expect(line(blocker: "Microphone access is off"), "Not ready · Microphone access is off",
                 "a permission problem is not Ready")
        c.expect(HeaderLine.line(key: "Fn", recording: false, transcribing: false, handsFree: false, message: nil,
                                 waitingForPermission: false, blocker: "Accessibility is off", model: .ready).attention,
                 true, "and is in the error ink")
        c.expect(line(blocker: "Accessibility is off", recording: true), "Listening · release Fn to finish", "a take outranks it")
        c.expect(line(model: .downloading(0.42)), "Downloading the speech model · 42%", "the first download, measured")
        c.expect(line(model: .downloading(nil)), "Downloading the speech model · hold Fn to dictate", "and before it can be")
        c.expect(line(model: .failed), "Not ready · the model did not load", "no model at all")
        let problems = [
            MenuProblem(id: "mic.missing", title: "Yeti is not connected", detail: nil, action: .micCheck),
            MenuProblem(id: "doctor.secure input", title: "Secure input is on in 1Password", detail: nil, action: .secureInput),
            MenuProblem(id: "doctor.microphone", title: "Microphone access is off", detail: nil, action: .permission(.microphone)),
        ]
        c.expect(MenuProblem.ordered(problems).first(where: \.blocksDictation)?.title, "Microphone access is off",
                 "the blocker named is the first that stops dictation")
        c.expect(problems[0].blocksDictation, false, "a missing mic does not: the default records")

        let failedSwap = HeaderLine.modelRow(active: "parakeet-tdt-0.6b", loading: nil, failed: "whisper-large-v3-turbo",
                                             chosen: "parakeet-tdt-0.6b", downloading: false, fraction: nil)
        c.expect(failedSwap.id, "parakeet-tdt-0.6b", "after a failed swap the row names the model that transcribes")
        c.expect(failedSwap.note, nil, "without a Did not load beside it")
        let firstFailed = HeaderLine.modelRow(active: nil, loading: nil, failed: "parakeet-tdt-0.6b",
                                              chosen: "parakeet-tdt-0.6b", downloading: false, fraction: nil)
        c.expect([firstFailed.id, firstFailed.note], ["parakeet-tdt-0.6b", ModelNote.failed], "a failed first load says so")
        let downloading = HeaderLine.modelRow(active: nil, loading: "parakeet-tdt-0.6b", failed: nil,
                                              chosen: "parakeet-tdt-0.6b", downloading: true, fraction: 0.425)
        c.expect(downloading.note, "42%", "a download, by how much has arrived")
        let viaOMLX = HeaderLine.modelRow(active: "omlx:parakeet-tdt-0.6b-v3", loading: nil, failed: nil,
                                          chosen: "omlx:parakeet-tdt-0.6b-v3", downloading: false, fraction: nil)
        c.expect([viaOMLX.id, viaOMLX.note], ["omlx:parakeet-tdt-0.6b-v3", ModelNote.viaOMLX],
                 "a served model says so beside its name — the same weights under a similar name are HoldFn's own")
        let omlxLoading = HeaderLine.modelRow(active: "parakeet-tdt-0.6b", loading: "omlx:whisper-large", failed: nil,
                                              chosen: "omlx:whisper-large", downloading: false, fraction: nil)
        c.expect(omlxLoading.note, "Loading…", "and loading outranks the via-oMLX note")
        c.expect(HeaderLine.silence(device: "MacBook Pro Microphone"),
                 "No audio from MacBook Pro Microphone · check the mic and mute", "silence names the device")
        c.expect(HeaderLine.silence(device: "Jabra Evolve2 65 Flex USB-C Headset Microphone").hasSuffix("… · check the mic and mute"),
                 true, "a long name is shortened, never the fix")
        c.expect([LastTakeRow.copyNotice(copied: true), LastTakeRow.copyNotice(copied: false)],
                 ["Last transcript copied · ⌘V to paste", "Couldn’t copy the last transcript"],
                 "copied only when the pasteboard took it")
    }

    /// Every state line fits the header's two lines.
    private func headerWrap(_ c: Checks) {
        print("\nMenuHeaderView state line")
        let font = NSFont.systemFont(ofSize: 13)
        let lineHeight = NSLayoutManager().defaultLineHeight(for: font)
        func lines(_ text: String) -> Int {
            let box = NSAttributedString(string: text, attributes: [.font: font]).boundingRect(
                with: NSSize(width: MenuHeaderView.stateWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading])
            return Int((box.height / lineHeight).rounded())
        }
        c.expect(lines("Ready · hold Fn to dictate"), 1, "the ordinary line is one line")
        let longest = [
            "Getting ready · hold Right Command to dictate",
            "Downloading the speech model · hold Right Command to dictate",
            HeaderLine.silence(device: "Jabra Evolve2 65 Flex USB-C Headset Microphone"),
            "Hands-free · tap Right Command to finish",
            "Not ready · Secure input is on in Microsoft Remote Desktop",
            "Last transcript copied · ⌘V to paste",
        ]
        c.expect(longest.filter { lines($0) > MenuHeaderView.stateLines }, [],
                 "the longest lines fit two lines, so the fix after the · is never cut")
    }

    private func menuToggles(_ c: Checks) {
        print("\nMenuToggle")
        c.expect(MenuToggle.preview(pro: true, proAfterRestart: false, overlay: true, on: true),
                 MenuToggle(on: true, enabled: true, note: nil), "Pro: Live Preview as the file says")
        c.expect(MenuToggle.preview(pro: false, proAfterRestart: false, overlay: true, on: true),
                 MenuToggle(on: false, enabled: false, note: MenuToggle.proNote), "free: off, locked, with the Pro hint")
        c.expect(MenuToggle.preview(pro: true, proAfterRestart: false, overlay: false, on: true).enabled, false,
                 "with the overlay off, the preview has nowhere to show")
        c.expect(MenuToggle.fillers(pro: true, proAfterRestart: false, on: false),
                 MenuToggle(on: false, enabled: true, note: nil), "Clean Up Fillers as the file says")
        c.expect(MenuToggle.fillers(pro: false, proAfterRestart: false, on: true).note, MenuToggle.proNote,
                 "and locked on free")
    }

    /// Settings › Dictation says how paste access is set, and how to change it.
    private func pasteAccess(_ c: Checks) {
        print("\nPasteAccess")
        func named(_ behavior: NSPasteboard.AccessBehavior) -> String {
            switch behavior {
            case .alwaysAllow: return "Allow"
            case .alwaysDeny: return "Deny"
            case .ask: return "Ask"
            default: return "never asked"
            }
        }
        let allowed = PasteAccess.row(.alwaysAllow, clipboard: false)
        c.expect([allowed.pastes, allowed.notListed], [true, false], "Always Allow: it pastes")
        c.expect(allowed.title, "Pastes instead of typing in Chrome, Slack, VS Code and Notion", "and says where")
        c.expect(allowed.steps, nil, "with nothing to do about it")
        for behavior in [NSPasteboard.AccessBehavior.ask, .alwaysDeny, .default] {
            let row = PasteAccess.row(behavior, clipboard: false)
            c.expect(row.pastes, false, "\(named(behavior)): it types")
            c.expect(row.title.hasPrefix("Paste instead"), true,
                     "\(named(behavior)): findable from the pill's \u{201C}to paste instead, see Settings › Dictation\u{201D}")
            c.expect(row.steps?.contains("Privacy & Security › Paste from Other Apps, turn on HoldFn"), true,
                     "\(named(behavior)): the way to allow it, by the System Settings path")
            c.expect(row.steps?.contains("Also copy to the clipboard"), true,
                     "\(named(behavior)): and the clipboard alternative")
        }
        c.expect(PasteAccess.row(.default, clipboard: false).notListed, true,
                 "never asked: HoldFn is not in the list yet, and the row says so")
        c.expect(PasteAccess.row(.ask, clipboard: false).notListed, false, "asked once: it is")
        c.expect(PasteAccess.row(.ask, clipboard: true).pastes, true, "with the clipboard on it pastes whatever the access")
        c.expect(PasteAccess.settingsURL.absoluteString.hasSuffix("Privacy_Pasteboard"), true, "the deep link is the pane's")
        for behavior in [NSPasteboard.AccessBehavior.default, .ask, .alwaysAllow, .alwaysDeny] {
            for clipboard in [false, true] {
                let pastes = TextInjector.insertion(bundleID: "com.google.Chrome", electron: false, keepCopy: clipboard,
                                                    readsSilently: behavior == .alwaysAllow) == .paste
                c.expect(PasteAccess.row(behavior, clipboard: clipboard).pastes, pastes,
                         "row and paste path agree: \(named(behavior)), clipboard \(clipboard ? "on" : "off")")
            }
        }
    }

    /// How much of the first model has arrived, from the bytes on disk.
    private func downloadProgress(_ c: Checks) throws {
        print("\nTranscriptionModel.downloadedFraction")
        typealias M = TranscriptionModel
        c.expect(M.downloadedFraction(bytes: 205_000_000, expectedMB: 483, inFlight: true).map { Int($0 * 100) }, 42,
                 "bytes against the registry's size")
        c.expect(M.downloadedFraction(bytes: 205_000_000, expectedMB: 483, inFlight: false).map { Int($0 * 100) }, 42,
                 "between two files, still a download")
        c.expect(M.downloadedFraction(bytes: 483_307_520, expectedMB: 483, inFlight: false), nil,
                 "a model on disk is not downloading")
        c.expect(M.downloadedFraction(bytes: 600_000_000, expectedMB: 483, inFlight: true), 0.99,
                 "never 100 % while a file is in transit")
        c.expect(M.downloadedFraction(bytes: 0, expectedMB: 483, inFlight: true), nil, "nothing yet, nothing to say")
        c.expect(M.downloadedFraction(bytes: 10, expectedMB: 0, inFlight: true), nil, "and nothing for an unknown size")
        c.expect(ModelStatus.percent(0.999), "99%", "said as a percentage, below 100")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-weights-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let nested = dir.appendingPathComponent("Encoder.mlmodelc/weights")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data(count: 3000).write(to: dir.appendingPathComponent("config.json"))
        let landed = M.arriving(in: [dir])
        c.expect([landed.bytes, landed.inFlight ? 1 : 0], [3000, 0], "files that landed count, none in transit")
        try Data(count: 7000).write(to: nested.appendingPathComponent("weight.bin.partial"))
        let arriving = M.arriving(in: [dir, dir.appendingPathComponent("absent")])
        c.expect([arriving.bytes, arriving.inFlight ? 1 : 0], [10_000, 1], "a .partial counts, and is in transit")
        c.expect(ModelRegistry.find("omlx:whatever")?.downloadedFraction, nil, "a served model downloads nothing")
    }

    /// An update's relaunch waits for the take, not for ever.
    private func relaunchWait(_ c: Checks) {
        print("\nUpdater.relaunchMayGo")
        c.expect(Updater.relaunchMayGo(busy: false, waited: 0), true, "no take: relaunch now")
        c.expect(Updater.relaunchMayGo(busy: true, waited: 5), false, "a take in flight: wait")
        c.expect(Updater.relaunchMayGo(busy: true, waited: Updater.longestWait), true, "for 30 seconds at most")
        c.expect(Updater.instancesRespond(
                    to: NSSelectorFromString("updater:shouldPostponeRelaunchForUpdate:untilInvokingBlock:")), true,
                 "Sparkle asks Updater before it relaunches")
    }
}

// MARK: - Round 4: accessibility and keyboard

extension SelfTest {
    func roundFour(_ c: Checks) {
        print("\nUX · shell, round 4")
        onboardingArrival(c)
        keyRecording(c)
        voiceOverKeys(c)
        spokenWords(c)
        glyphBadge(c)
        tapRemake(c)
        tapTeardown(c)
        stickyKeys(c)
        menuDictation(c)
        bannerHold(c)
    }

    /// Recording takes a key from the event that put it down, once it is let
    /// go alone, and only after everything held as recording began is up.
    private func keyRecording(_ c: Checks) {
        print("\nHotkeyMonitor.capture")
        typealias M = HotkeyMonitor
        let ctrl = CGEventFlags.maskControl, opt = CGEventFlags.maskAlternate, cmd = CGEventFlags.maskCommand
        func run(ready: Bool, _ events: [(Int64, CGEventFlags)], keysDown: [Int64] = []) -> [M.Captured?] {
            var capture = M.Capture(ready: ready)
            return events.enumerated().map { i, event in
                if i == 1 { keysDown.forEach { M.captureKeyDown(&capture, keyCode: $0) } }
                return M.capture(&capture, keyCode: event.0, flags: event.1)
            }
        }
        let rightCommand = Hotkey.named("right-command")!
        // VoiceOver presses Record a Key with Control-Option-Space: both still down.
        c.expect(M.held([ctrl, opt]).count, 2, "Control-Option held as recording begins: not ready")
        c.expect(run(ready: false, [(58, ctrl), (59, []), (54, cmd), (54, [])]),
                 [nil, nil, nil, .key(rightCommand)],
                 "Option let go before Control records nothing (it was \u{201C}key 58\u{201D}); the next key alone is taken")
        c.expect(run(ready: false, [(59, opt), (58, [])]), [nil, nil],
                 "Control let go first, then Option: still nothing")
        c.expect(run(ready: true, [(58, ctrl)]), [nil],
                 "a release is never a key, even when recording thinks all was up")
        c.expect(run(ready: true, [(61, opt), (61, [])]), [nil, .key(Hotkey.named("right-option")!)],
                 "Right Option pressed and let go alone is recorded")
        c.expect(run(ready: true, [(54, cmd)]), [nil], "and nothing is taken while it is still down")
        let ctrlOpt = Hotkey(combo: [ctrl, opt])
        c.expect(run(ready: true, [(59, ctrl), (58, [ctrl, opt]), (58, ctrl), (59, [])]), [nil, nil, nil, .key(ctrlOpt)],
                 "Control then Option, let go in press order: the combination ⌃⌥")
        c.expect(run(ready: true, [(59, ctrl), (58, [ctrl, opt]), (59, opt), (58, [])]), [nil, nil, nil, .key(ctrlOpt)],
                 "let go in the other order: ⌃⌥ too")
        c.expect(run(ready: true, [(59, ctrl), (58, [ctrl, opt]), (58, ctrl), (59, [])], keysDown: [17]),
                 [nil, nil, nil, .chord], "⌃⌥ with a letter (⌃⌥T) is a shortcut, refused")
        c.expect(run(ready: true, [(58, opt), (61, opt), (58, opt), (61, [])]), [nil, nil, nil, .chord],
                 "both Options at once is a chord, though the flags never change")
        c.expect(run(ready: true, [(55, cmd), (55, [])], keysDown: [13]), [nil, .chord],
                 "a key pressed while one is held (⌘W, Control-Option-→) makes it a chord")
        c.expect(run(ready: true, [(63, .maskSecondaryFn), (63, [])], keysDown: [179]), [nil, .key(.default)],
                 "🌐's own keyDown while Fn is held is no chord")
        c.expect(run(ready: true, [(57, .maskAlphaShift)]).first??.refusal?.hasPrefix("Caps Lock"), true,
                 "Caps Lock is answered at once, and refused")
        c.expect(run(ready: true, [(57, []), (54, cmd), (54, [])]), [nil, nil, .key(rightCommand)],
                 "Caps Lock let go (VoiceOver's key after VO-Space) answers nothing; the next key is taken")
        c.expect(M.held([.maskAlphaShift, cmd]), [cmd], "Caps Lock on is not a key held")
        c.expect(M.Captured.chord.refusal, Hotkey.chordRefusal, "a chord says why it was not taken")
        c.expect(M.Captured.key(rightCommand).refusal, nil, "a key that can work is taken")
    }

    /// Control and Option are VoiceOver's keys.
    private func voiceOverKeys(_ c: Checks) {
        print("\nHotkey.fit(voiceOver:)")
        func warns(_ name: String, _ voiceOver: Bool) -> Bool {
            if case .warning(let why) = Hotkey.named(name)!.fit(voiceOver: voiceOver) { return why == Hotkey.voiceOverWarning }
            return false
        }
        c.expect(["right-control", "left-control", "right-option", "left-option"].map { warns($0, true) },
                 [true, true, true, true], "with VoiceOver on, every Control and Option key is warned about")
        c.expect(warns("right-control", false), false, "with it off, Right Control is fine as ever")
        c.expect(["fn", "right-command", "right-shift"].map { warns($0, true) }, [false, false, false],
                 "Fn, Right ⌘ and Right Shift are not VoiceOver's")
        c.expect(Hotkey.voiceOverWarning.contains("VoiceOver uses Control and Option"), true, "and it says so")
        c.expect(Hotkey.recordedLine(.key(Hotkey.named("right-control")!), voiceOver: true),
                 "Push-to-talk key: Right Control. \(Hotkey.voiceOverWarning)",
                 "the new key is announced with its warning")
        c.expect(Hotkey.recordedLine(.key(.default), voiceOver: true), "Push-to-talk key: Fn.", "and without one")
        c.expect(Hotkey.recordedLine(.chord, voiceOver: false), "Not recorded. \(Hotkey.chordRefusal)",
                 "a chord is announced as not recorded")
    }

    /// A screen the welcome window moves to on its own is said out loud.
    private func onboardingArrival(_ c: Checks) {
        print("\nOnboardingView.arrival")
        c.expect(OnboardingView.arrival("Accessibility is on.", step: 4, of: 7, title: "Let HoldFn notice Fn"),
                 "Accessibility is on. Step 4 of 7: Let HoldFn notice Fn",
                 "a permission granted elsewhere moves the welcome window on, out loud")
    }

    /// What VoiceOver says where the menu shows a "·" or a glyph.
    private func spokenWords(_ c: Checks) {
        print("\nHeaderLine.spoken, menu glyph description")
        c.expect(HeaderLine.spoken("Ready · hold Fn to dictate"), "Ready, hold Fn to dictate",
                 "the state line's · is a pause, not \u{201C}middle dot\u{201D}")
        c.expect(HeaderLine.spoken("Not ready · Input Monitoring is off"), "Not ready, Input Monitoring is off",
                 "a problem too")
        c.expect(MenuBarController.glyphDescription(.listening, problems: ["Input Monitoring is off"]),
                 "HoldFn, listening", "during a take the icon says the take, not the problem")
        c.expect(MenuBarController.glyphDescription(.attention, problems: ["Input Monitoring is off", "Mic"]),
                 "HoldFn, needs attention: Input Monitoring is off (+1 more)", "and the problem when it shows one")
        c.expect(MenuBarController.glyphDescription(.idle, problems: []), "HoldFn", "idle is just HoldFn")
    }

    /// The attention glyph changed 9 pixels of idle's at 1x: it has a badge now.
    private func glyphBadge(_ c: Checks) {
        print("\nBrandMark attention badge")
        func alpha(_ state: BrandMark.State, scale: Int) -> [UInt8] {
            let width = Int(BrandMark.widestGlyph), w = width * scale, h = 18 * scale
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: w * 4, bitsPerPixel: 32)
            else { return [] }
            // Points before the context, so it draws at `scale` pixels a point.
            rep.size = NSSize(width: width, height: 18)
            guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return [] }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            // Centred, as the status item draws it.
            let image = BrandMark.glyphImage(state)
            image.draw(in: NSRect(origin: NSPoint(x: (CGFloat(width) - image.size.width) / 2, y: 0), size: image.size))
            NSGraphicsContext.restoreGraphicsState()
            guard let data = rep.bitmapData else { return [] }
            return (0..<(w * h)).map { data[$0 * 4 + 3] }
        }
        for scale in [1, 2] {
            let differing = zip(alpha(.idle, scale: scale), alpha(.attention, scale: scale))
                .filter { abs(Int($0) - Int($1)) > 64 }.count
            c.expect(differing >= 25 * scale * scale, true,
                     "@\(scale)x needs attention differs from idle by \(differing) px (was 9 at 1x, 26 at 2x)")
        }
        c.expect(BrandMark.State.attention.badge, "exclamationmark.triangle.fill", "a warning sign, as the lock and the arrow")
        let width = Int(BrandMark.widestGlyph)
        let inked = BrandMark.State.allCases.map { state in
            alpha(state, scale: 1).enumerated().filter { $0.element > 64 }.map { $0.offset % width }
        }
        let starts = zip(BrandMark.State.allCases, inked).filter { $0.0 != .transcribing }.map { $0.1.min() ?? -1 }
        c.expect(Set(starts).count, 1,
                 "the mark starts at the same x in every state, transcribing's bolder lines aside: it no longer jumps as a take starts over a problem")
        // Columns from the mark's box, which starts at markX in the image.
        let mark = Int(BrandMark.markX)
        c.expect(inked.map { ($0.max() ?? 0) >= mark + 19 }, BrandMark.State.allCases.map { $0.badge != nil },
                 "hands-free, loading and needs attention carry their badge, the others none")
        // The mark's ink ends at 16 pt (the upper line); at 20 the warning
        // sign stood apart from it, "weird spacing" in the menu bar.
        let badgeStarts = zip(BrandMark.State.allCases, inked).filter { $0.0.badge != nil }
            .map { $0.1.filter { $0 >= mark + 16 }.min().map { $0 - mark } ?? 99 }
        c.expect(badgeStarts.allSatisfy { $0 <= 18 }, true,
                 "each badge's ink starts 2 pt after the mark's: columns \(badgeStarts)")
        let header = MainActor.assumeIsolated { () -> CGFloat in
            let model = MenuHeaderModel()
            model.state = String(repeating: "Downloading the speech model · ", count: 6)
            model.microphone = String(repeating: "Jabra Evolve2 65 Flex ", count: 4)
            model.microphoneNote = MicrophoneNote.missing
            return NSHostingView(rootView: MenuHeaderView(header: model)).fittingSize.width
        }
        c.expect(header, MenuHeaderView.width,
                 "the header asks for its 344 pt however long its lines: the menu sets the width, and the header takes it")
        c.expect(BrandMark.State.allCases.map { BrandMark.glyphImage($0).size.width.truncatingRemainder(dividingBy: 2) },
                 BrandMark.State.allCases.map { _ in 0 }, "every glyph an even width: centred, it stays on whole pixels")
    }

    /// Input Monitoring off and on between two checks left the tap deaf, and
    /// no check saw it go: a live tap is made again at each idle check.
    private func tapRemake(_ c: Checks) {
        print("\nTapLife.checked(idle:)")
        var tap = TapLife()
        var starts = 0, stops = 0
        func bringUp(permitted: Bool = true) -> Bool {
            tap.bringUp(permitted: permitted, stop: { stops += 1 }) {
                starts += 1
                return true
            }
        }
        c.expect(tap.checked(permitted: true, idle: true), true, "never made, permitted and idle: made at the check")
        _ = bringUp()
        c.expect(tap.checked(permitted: true, idle: false), false, "a take in flight: left alone")
        c.expect([starts, stops], [1, 0], "so the take keeps its key")
        c.expect(tap.checked(permitted: true, idle: true), true,
                 "idle, all permitted: made again, as a toggle between checks leaves no trace")
        c.expect(bringUp(), true, "and it listens")
        c.expect([starts, stops], [2, 1], "taken down and made once")
        c.expect(tap.checked(permitted: false, idle: true), false, "a permission gone: nothing to make")
        c.expect(tap.deaf, true, "deaf")
        c.expect(tap.checked(permitted: true, idle: false), false, "back mid-take: still waits for the take")
        c.expect(tap.checked(permitted: true, idle: true), true, "back and idle: made again")
        c.expect(tap.checked(permitted: false), false, "the old one-argument check never remakes")
    }

    /// Taken down, a tap is gone: disabled and off the run loop, each one the
    /// minute check made again stayed registered. Made for mouse moves,
    /// which needs no permission and asks for none.
    private func tapTeardown(_ c: Checks) {
        print("\nEventTap.remove")
        let callback: CGEventTapCallBack = { _, _, event, _ in Unmanaged.passUnretained(event) }
        let mask = CGEventMask(1 << CGEventType.mouseMoved.rawValue)
        let before = EventTap.registered()
        var whileUp: [Int] = []
        for _ in 0..<5 {
            guard let tap = EventTap(mask: mask, callback: callback, userInfo: nil) else { break }
            whileUp.append(EventTap.registered())
            tap.remove()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        c.expect(whileUp, Array(repeating: before + 1, count: 5),
                 "five taps made and taken down in turn: each one counted while up, none left from the last")
        c.expect(EventTap.registered(), before, "and none behind once the last is down")
    }

    /// Sticky Keys: a tapped modifier stays latched and no release comes.
    private func stickyKeys(_ c: Checks) {
        print("\nHotkeyMonitor.step(sticky:)")
        let opt = Hotkey.named("right-option")!
        func steps(_ events: [CGEventFlags], sticky: Bool = true) -> [String] {
            var st = HotkeyMonitor.State()
            return events.map { flags in
                let event = HotkeyMonitor.step(state: &st, hotkey: opt, keyCode: opt.keyCode, flags: flags, sticky: sticky)
                return "\(event.map { "\($0)" } ?? "-")/\(st.mode)"
            }
        }
        c.expect(steps([[.maskAlternate]]), ["pressed/locked"], "a tap starts a take, locked, since no release is coming")
        c.expect(steps([[.maskAlternate], [.maskAlternate]]), ["pressed/locked", "released/idle"],
                 "the next tap ends it, though the latched flag never cleared")
        c.expect(steps([[.maskAlternate], [], [.maskAlternate]]), ["pressed/locked", "released/idle", "pressed/locked"],
                 "a latch let go ends it too, and the next tap starts one")
        c.expect(steps([[.maskAlternate], [.maskAlternate], []]), ["pressed/locked", "released/idle", "-/idle"],
                 "the flag clearing after a take ended starts nothing")
        c.expect(steps([[.maskAlternate], []], sticky: false), ["pressed/holding", "released/idle"],
                 "Sticky Keys off: held, as ever")
        var st = HotkeyMonitor.State()
        c.expect(HotkeyMonitor.step(state: &st, hotkey: opt, keyCode: 58, flags: [.maskAlternate], sticky: true), nil,
                 "the other Option, latched, is not this key")
        c.expect(StickyKeys.note(key: .default).hasPrefix("Sticky Keys is on, so HoldFn listens from one tap of Fn to the next"),
                 true, "Settings › Dictation says what HoldFn does")
        c.expect(StickyKeys.note(key: .default).hasSuffix("Start Dictation in the HoldFn menu needs no key at all, and is the dependable way."),
                 true, "and names the way that needs no key")
        stickyKeySequences(c, opt)
        stickyKeysRead(c, opt)
        stickyKeysWords(c, opt)
    }

    /// The two ways Sticky Keys may treat a second tap, neither seen on
    /// hardware here: it locks the key (its flag stays set; a third tap
    /// clears it), or it sends nothing at all.
    private func stickyKeySequences(_ c: Checks, _ opt: Hotkey) {
        print("\nSticky Keys, either way it takes a second tap")
        func steps(_ events: [CGEventFlags], from mode: HotkeyMonitor.Mode = .idle) -> [String] {
            var st = HotkeyMonitor.State(mode: mode)
            return events.map { flags in
                let event = HotkeyMonitor.step(state: &st, hotkey: opt, keyCode: opt.keyCode, flags: flags, sticky: true)
                return "\(event.map { "\($0)" } ?? "-")/\(st.mode)"
            }
        }
        let set: CGEventFlags = [.maskAlternate]
        c.expect(steps([set, set, [], set, set, []]),
                 ["pressed/locked", "released/idle", "-/idle", "pressed/locked", "released/idle", "-/idle"],
                 "locked on the second tap: that tap ends the take, and the third, unlocking, starts none")
        c.expect(steps([set, [], set, []]), ["pressed/locked", "released/idle", "pressed/locked", "released/idle"],
                 "no event for the second tap: the third, clearing the flag, ends the take, and the next tap starts one")
        c.expect(steps([[]]), ["-/idle"],
                 "a take ended by the stop phrase or Stop Dictation, the key still locked: unlocking it starts nothing")
        c.expect(steps([set]), ["pressed/locked"], "and the key latched again starts the next")
        var wait = TakeSession.KeyWait(now: 0)
        c.expect(wait.holdsBack(keyDown: true, sticky: true, recording: false, now: 0), false,
                 "the key latched or locked by Sticky Keys holds no take back: its typing carries no modifier")
        c.expect(wait.holdsBack(keyDown: true, sticky: true, recording: true, now: 1), false,
                 "nor while the next take listens")
        c.expect(wait.holdsBack(keyDown: true, recording: false, now: 1), true, "with Sticky Keys off, a key held still does")
    }

    /// Sticky Keys turned on in System Settings, or with Shift five times,
    /// says so to no one: the key's own press reads it.
    private func stickyKeysRead(_ c: Checks, _ opt: Hotkey) {
        print("\nHotkeyMonitor.readSticky")
        let monitor = HotkeyMonitor(hotkey: opt)
        var reads = 0
        var on = true
        monitor.stickyKeysOn = {
            reads += 1
            return on
        }
        func event(_ flags: CGEventFlags, keyCode: Int64 = 61) -> CGEvent? {
            let event = CGEvent(source: nil)
            event?.type = .flagsChanged
            event?.setIntegerValueField(.keyboardEventKeycode, value: keyCode)
            event?.flags = flags
            return event
        }
        let t = ProcessInfo.processInfo.systemUptime
        event([.maskShift], keyCode: 60).map { monitor.handle(type: .flagsChanged, event: $0) }
        c.expect(reads, 0, "another key's event reads nothing")
        event([.maskAlternate]).map { monitor.handle(type: .flagsChanged, event: $0) }
        c.expect([reads == 1, monitor.sticky, monitor.isLocked], [true, true, true],
                 "the key's own press, no take open, reads it: on since the last check, and the tap opens a take, locked")
        event([.maskAlternate]).map { monitor.handle(type: .flagsChanged, event: $0) }
        c.expect([reads, monitor.isLocked ? 1 : 0], [1, 0], "the next tap ends it, and nothing is read with the take open")
        on = false
        c.expect([monitor.readSticky(now: t + 1) ? 1 : 0, reads], [1, 1], "a reading stands for 2 s")
        c.expect([monitor.readSticky(now: t + HotkeyMonitor.stickyFresh + 1) ? 1 : 0, reads], [0, 2], "and is read again after")
        monitor.lockFromMenu()
        on = true
        c.expect([monitor.readSticky(now: t + 10) ? 1 : 0, reads], [0, 2],
                 "never with a take open, whose end depends on what the key meant as it began")

        print("\nHotkeyMonitor.capture(sticky:)")
        typealias M = HotkeyMonitor
        var cap = M.Capture(ready: true)
        c.expect(M.capture(&cap, keyCode: 61, flags: [.maskAlternate], sticky: true), .key(opt),
                 "Record a Key with Sticky Keys on: the key is taken as it goes down, as no release is coming")
        cap = M.Capture(ready: true)
        c.expect(M.capture(&cap, keyCode: 58, flags: [.maskControl, .maskAlternate], sticky: true),
                 .refused(Hotkey.stickyComboRefusal),
                 "with another key latched alongside it, no combination: Sticky Keys cannot hold one")
        cap = M.Capture(ready: false)
        c.expect([M.capture(&cap, keyCode: 59, flags: [.maskControl], sticky: true),
                  M.capture(&cap, keyCode: 59, flags: [], sticky: true),
                  M.capture(&cap, keyCode: 61, flags: [.maskAlternate], sticky: true)], [nil, nil, .key(opt)],
                 "a key still latched as recording began is waited out first")
    }

    /// "Hold" said where the key is tapped.
    private func stickyKeysWords(_ c: Checks, _ opt: Hotkey) {
        print("\nHeaderLine, TryItStage with Sticky Keys")
        func ready(_ model: HeaderLine.Model, sticky: Bool) -> String {
            HeaderLine.line(
                key: "Fn", recording: false, transcribing: false, handsFree: false, message: nil,
                waitingForPermission: false, blocker: nil, model: model, sticky: sticky
            ).text
        }
        c.expect([ready(.ready, sticky: true), ready(.loading, sticky: true), ready(.downloading(nil), sticky: true)],
                 ["Ready · tap Fn to dictate", "Getting ready · tap Fn to dictate", "Downloading the speech model · tap Fn to dictate"],
                 "the menu says tap with Sticky Keys on")
        c.expect(ready(.ready, sticky: false), "Ready · hold Fn to dictate", "and hold with it off")
        c.expect(TryItStage.line(.listening, key: "Fn", sticky: true)?.text, "Listening · tap Fn again when you are done",
                 "Try It says to tap again, not to let go")
    }

    /// VoiceOver reads banners aloud: none while a take's microphone is open.
    private func bannerHold(_ c: Checks) {
        print("\nBannerHold, Health.saysDuringTake")
        typealias Banner = BannerHold.Banner
        let update = Banner(title: "HoldFn 1.3 is available", body: "Choose Update", category: nil)
        let access = Banner(title: "Accessibility is off", body: "Turn it on", category: nil)
        var hold = BannerHold()
        c.expect(hold.hold(update, micOpen: false, now: 0), false, "no take listening: a banner goes at once")
        c.expect(hold.hold(update, micOpen: true, now: 10), true, "a take listening: it waits")
        c.expect(hold.release(micOpen: true, now: 100), [], "while the take goes on")
        c.expect(hold.hold(access, micOpen: false, now: 101), true, "one arriving as the take ends goes after it, in order")
        c.expect(hold.release(micOpen: false, now: 102), [update, access], "the microphone closed: both go, oldest first")
        c.expect(hold.held, [], "and none is left")
        _ = hold.hold(update, micOpen: true, now: 200)
        c.expect(hold.release(micOpen: true, now: 200 + BannerHold.longest - 1), [], "a take of almost five minutes holds it")
        c.expect(hold.release(micOpen: true, now: 200 + BannerHold.longest), [update], "but nothing is held for good")

        let sent: [Health.Alert] = MainActor.assumeIsolated {
            var sent: [Health.Alert] = []
            let health = Health(alert: { sent.append($0) }, withdraw: { _ in }, ledger: AlertLedger(url: nil))
            health.report("doctor.microphone", "Microphone access is off")
            health.report("doctor.accessibility", "Accessibility is off")
            health.report("take.failed", "HoldFn heard nothing")
            return sent
        }
        c.expect(sent.map(\.duringTake), [true, false, false],
                 "microphone access gone is said during a take — the take hears nothing, banner included — the rest wait")

        print("\nRecordingOverlay.joined")
        c.expect(RecordingOverlay.joined(["Typed", "Copied to the clipboard"]), "Typed. Copied to the clipboard.",
                 "“Typed” and the notice that waited for the pill are said as one, neither cutting the other off")
        c.expect(RecordingOverlay.joined(["Typed"]), "Typed", "one alone as it was")
        c.expect(RecordingOverlay.joined(["Earlier take: No text field · copied, ⌘V", "Tip?"]),
                 "Earlier take: No text field · copied, ⌘V. Tip?", "a sentence that ends gets no second stop")
        c.expect(RecordingOverlay.gathered > 0.14, true, "gathered for longer than the pill takes to go")
    }

    /// Start Dictation from the menu: the key ends the take, never starts a second.
    private func menuDictation(_ c: Checks) {
        print("\nStart Dictation, HotkeyMonitor.lockFromMenu")
        let monitor = HotkeyMonitor()
        monitor.lockFromMenu()
        c.expect(monitor.isLocked, true, "a menu-started take is locked open, like a hands-free one")
        var st = HotkeyMonitor.State(mode: .locked)
        let fn = Hotkey.default
        c.expect(HotkeyMonitor.step(state: &st, hotkey: fn, keyCode: 63, flags: [fn.flag]), .released,
                 "a tap of the key ends it")
        c.expect(HotkeyMonitor.step(state: &st, hotkey: fn, keyCode: 63, flags: []), nil, "and its release starts nothing")
        st = HotkeyMonitor.State(mode: .locked)
        c.expect(HotkeyMonitor.step(state: &st, hotkey: fn, keyCode: 63, flags: [fn.flag], sticky: true), .released,
                 "with Sticky Keys on as well")
        monitor.endLock()
        c.expect(monitor.isLocked, false, "Stop Dictation unlocks it")
        monitor.lockFromMenu()
        monitor.reset()
        c.expect(monitor.isLocked, false, "and an update's relaunch cutting the take short forgets the lock (`reset`)")
        c.expect(DictationItem.state(recording: false, blocker: nil).title, "Start Dictation", "the item starts")
        c.expect(DictationItem.state(recording: true, blocker: "Microphone access is off").title, "Stop Dictation",
                 "and stops, blocked or not")
        let blocked = DictationItem.state(recording: false, blocker: "Microphone access is off")
        c.expect([blocked.enabled ? "enabled" : "disabled", blocked.note ?? ""], ["disabled", "Microphone access is off"],
                 "blocked, it cannot start, and says why")
        let transcribing = DictationItem.state(recording: true, transcribing: true, blocker: nil)
        c.expect([transcribing.title, transcribing.enabled ? "enabled" : "disabled"], ["Start Dictation", "enabled"],
                 "a take transcribing, or waiting for the model, is past stopping: the next can start, as with the key")
        c.expect(DictationItem.stops(recording: true, transcribing: true), false, "so a click starts one rather than doing nothing")
        c.expect(DictationItem.stops(recording: true, transcribing: false), true, "a take listening is stopped")
        func problem(_ blocked: MenuBarController.Blocked) -> MenuProblem {
            MenuProblem(id: "doctor.\(blocked.checkName)", title: blocked.label, detail: nil, action: .permission(blocked))
        }
        c.expect([MenuBarController.Blocked.inputMonitoring, .microphone, .accessibility].map { problem($0).blocksMenuDictation },
                 [false, true, true], "Input Monitoring off leaves Start Dictation working; Microphone or Accessibility off does not")
        c.expect(problem(.inputMonitoring).blocksDictation, true, "while the key itself still cannot work")
        c.expect(MenuProblem(id: "secure input", title: "Safari is blocking typing", detail: nil, action: .secureInput)
                    .blocksMenuDictation, true, "and secure input stops it too")
    }
}

// MARK: - Round 5: speed, and regressions

extension SelfTest {
    func roundFive(_ c: Checks) throws {
        print("\nUX · shell, round 5")
        try storedHotkeys(c)
        try menuSections(c)
        try vocabularyCache(c)
        hubNavigation(c)
    }

    /// The settings file is edited by hand: a value no recording makes is the
    /// default key, never a trap the LaunchAgent relaunches into.
    private func storedHotkeys(_ c: Checks) throws {
        print("\nHotkey.fromStored, a hand-edited settings file")
        func key(_ json: String) -> Hotkey? {
            let file = try? JSONSerialization.jsonObject(with: Data(#"{"hotkey": \#(json)}"#.utf8)) as? [String: Any]
            return Hotkey.fromStored(file?["hotkey"])
        }
        c.expect(key(#"{"name": "right-option", "keyCode": 61, "flag": 524288}"#), Hotkey.named("right-option"),
                 "a recorded key reads back")
        let flags = [
            ("-1", "negative"), ("-524288", "a modifier, negated"), ("18446744073709551616", "past UInt64"),
            ("9223372036854775807", "Int.max"), ("1e300", "huge"), ("524288.5", "not a whole number"),
            (#""524288""#, "a string"), ("0", "no modifier"), ("1572864", "two modifiers"),
        ]
        c.expect(flags.map { key(#"{"keyCode": 61, "flag": \#($0.0)}"#) }, flags.map { _ in nil },
                 "a flag that is \(flags.map(\.1).joined(separator: ", ")) is no key")
        let codes = ["-1", "65536", "61.5", "1e300"]
        c.expect(codes.map { key(#"{"keyCode": \#($0), "flag": 524288}"#) }, codes.map { _ in nil },
                 "and so is a keycode no key sends: \(codes.joined(separator: ", "))")
        let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-r5-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        setenv("HOLDFN_CONFIG", sandbox.appendingPathComponent("config.json").path, 1)
        defer {
            unsetenv("HOLDFN_CONFIG")
            try? FileManager.default.removeItem(at: sandbox)
        }
        try Data(#"{"hotkey": {"name": "right-option", "keyCode": 61, "flag": -1}}"#.utf8).write(to: Config.path)
        c.expect(Config.hotkey() ?? .default, .default, "read from the file at launch, a negative flag is Fn, the default")
    }

    /// Sections of `menu`, and of its submenus, whose items are neither all
    /// with an image nor all without: the menu sets a section's titles past
    /// an image column if any item has one, so one without sits indented
    /// over nothing. Visible items only, or every one with `hidden`.
    @MainActor
    private static func unevenSections(_ menu: NSMenu, hidden: Bool = false, path: String = "") -> [String] {
        var found: [String] = []
        var section: [NSMenuItem] = []
        func close() {
            let shown = section.filter { (hidden || !$0.isHidden) && $0.view == nil }
            if shown.contains(where: { $0.image != nil }), shown.contains(where: { $0.image == nil }) {
                found.append(path + shown.map { ($0.image == nil ? "no icon: " : "") + $0.title }.joined(separator: " | "))
            }
            section = []
        }
        for item in menu.items {
            if item.isSeparatorItem { close() } else { section.append(item) }
            if let sub = item.submenu { found += unevenSections(sub, hidden: hidden, path: path + item.title + " › ") }
        }
        close()
        return found
    }

    /// The status menu, built as the daemon builds it but with no status
    /// item, a sandboxed settings file and a licence of the test's own,
    /// walked section by section in each state an item comes and goes in.
    private func menuSections(_ c: Checks) throws {
        print("\nMenuBarController, icons by section and the header's width")
        let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-r5-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        setenv("HOLDFN_CONFIG", sandbox.appendingPathComponent("config.json").path, 1)
        defer {
            unsetenv("HOLDFN_CONFIG")
            try? FileManager.default.removeItem(at: sandbox)
        }
        typealias Step = (actual: [String], label: String)
        let (steps, widths): ([Step], [CGFloat]) = MainActor.assumeIsolated {
            nonisolated(unsafe) var trialStarted: Date?
            @MainActor func make(_ device: String?) -> MenuBarController {
                MenuBarController(
                    settings: .init(hotkey: .default, deviceUID: device, idleSeconds: 30, alwaysOn: false,
                                    modelID: "parakeet-tdt-0.6b"),
                    statusBar: nil, storedLicence: { (nil, trialStarted) })
            }
            let menu = make(nil)
            var steps: [Step] = []
            @MainActor func look(_ label: String) { steps.append((Self.unevenSections(menu.menu), label)) }
            look("as launched")
            let status = menu.model
            status.loading = "parakeet-tdt-0.6b"
            status.downloading = true
            status.downloadFraction = 0.42
            menu.setHealthProblems([])
            look("first run, the model downloading: Model: downloading has its icon beside Start Dictation's")
            status.downloading = false
            status.downloadFraction = nil
            menu.setHealthProblems([])
            look("loading")
            status.loading = nil
            status.failed = "parakeet-tdt-0.6b"
            status.failure = "no weights"
            menu.setHealthProblems([])
            look("its first load failed")
            status.active = "parakeet-tdt-0.6b-v2"
            menu.setHealthProblems([])
            look("a swap failed, the old model serving")
            status.failed = nil
            status.failure = nil
            menu.refreshLastTake("Meet me at the station at six")
            trialStarted = Date().addingTimeInterval(-Double(Trial.days - 2) * 86_400)
            menu.setUpdateAvailable("9.9.9")
            menu.setHealthProblems([Health.Problem(
                id: "take.failed", text: "HoldFn heard nothing", detail: "Check the mic", title: "HoldFn heard nothing",
                since: Date())])
            look("the last take, the trial's last days, an update and a problem shown")
            menu.setBlocked(.microphone)
            menu.setRecording(true)
            look("microphone access off, a take listening")
            steps.append((Self.unevenSections(menu.menu, hidden: true), "every item, shown or not: none can come in without its icon"))
            steps.append((Self.unevenSections(make("r5-no-such-microphone").menu),
                          "a chosen microphone gone: Forget It has an icon beside the warning's"))

            // The menu stretches the header to its width; a refresh while it
            // is open must not take that back.
            guard let header = menu.menu.items.first?.view else { return (steps, []) }
            header.frame.size.width = 460
            menu.setRecording(false)
            let kept = header.frame.width
            let opening = MenuBarController.headerSize(header, keepingWidth: false).width
            header.frame.size.width = 200
            let floor = MenuBarController.headerSize(header, keepingWidth: true).width
            return (steps, [kept, opening, floor, header.frame.height, header.fittingSize.height])
        }
        for step in steps { c.expect(step.actual, [], step.label) }
        c.expect(widths.first, 460, "a refresh while the menu is open keeps the width the menu gave the header")
        c.expect(widths.dropFirst().first, MenuHeaderView.width, "as the menu opens, it asks for 344 again, so the menu can narrow")
        c.expect(widths.dropFirst(2).first, MenuHeaderView.width, "and never less than 344")
        c.expect(widths.count == 5 && widths[3] == widths[4], true, "its height is what its lines need")
    }

    /// The take's key-down takes the dictionary parsed, and corrects as before.
    private func vocabularyCache(_ c: Checks) throws {
        print("\nVocabularyCache")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-r5-vocab-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("vocabulary.txt")
        func write(_ text: String, ageing seconds: Double) throws {
            try text.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(seconds)], ofItemAtPath: url.path)
        }
        // Invented terms; the outputs are what the corrector gave before its
        // pattern was compiled once.
        let terms = "Quorvex\nBrindlemoor: brindlemoor one, Brin two\nTaskwell Labs 2\nVelloria Group: the velloria group, velloriagrp\nOkanuma\nDraxfield: draxfield one, Drax two\nMarlowe\nHoxley\nAmbrel"
        try write(terms, ageing: 0)
        let golden = [
            ("quorvex is here", "Quorvex is here"),
            ("brindlemor and taskwel", "Brindlemoor and taskwel"),
            ("the velloria group met taskwell labs 2", "Velloria Group met Taskwell Labs 2"),
            ("okanuma one called draxfeld", "Okanuma one called Draxfield"),
            ("hoxley tarvn ambrell", "Hoxley tarvn Ambrel"),
            ("nothing to see", "nothing to see"),
        ]
        VocabularyCache.warm(url)
        let parsed = VocabularyCache.parses
        var file = VocabularyFile()
        c.expect(file.refresh(url: url), true, "a key going down after the file was prepared picks it up")
        c.expect(VocabularyCache.parses - parsed, 0, "without parsing it: the save, Add Selection or the minute check did")
        c.expect(golden.map { file.corrector?.correct($0.0) ?? "" }, golden.map(\.1), "and corrects word for word as before")
        c.expect(golden.map { file.corrector?.correct($0.0) ?? "" },
                 golden.map { VocabularyCorrector(url: url)?.correct($0.0) ?? "" }, "as the file parsed directly does")

        try write(terms + "\nPenhallow", ageing: 5)
        c.expect(file.refresh(url: url), true, "an edit nothing prepared is still picked up at the next take")
        c.expect([VocabularyCache.parses - parsed, file.corrector?.count ?? 0], [1, 10], "parsed then, once, as before")

        try write(terms + "\nPenhallow\nZirconet", ageing: 10)
        VocabularyCache.prepare(url)
        let deadline = Date().addingTimeInterval(5)
        while VocabularyCache.parses - parsed < 2, Date() < deadline { usleep(2_000) }
        c.expect(file.refresh(url: url), true, "prepared off the main thread")
        c.expect([VocabularyCache.parses - parsed, file.corrector?.count ?? 0], [2, 11], "the key-down after it parses nothing")
        try FileManager.default.removeItem(at: url)
        c.expect([file.refresh(url: url) ? "dropped" : "kept", file.corrector == nil ? "none" : "some"], ["dropped", "none"],
                 "a deleted file still drops the dictionary")
    }

    /// The window keeps its panes; an open builds them again only when what
    /// they are made from changed.
    private func hubNavigation(_ c: Checks) {
        print("\nHubNavigation")
        let seen: [String] = MainActor.assumeIsolated {
            var inputs = HubNavigation.Inputs(
                settings: Date(timeIntervalSince1970: 1), vocabulary: nil, loginItem: true, pro: true, voiceOver: false)
            let nav = HubNavigation(inputs: { inputs })
            var seen: [String] = []
            @MainActor func open(_ pane: HubView.Pane) {
                nav.open(pane)
                seen.append("\(pane.rawValue) \(nav.opened)")
            }
            open(.general)
            open(.general)
            inputs.settings = Date(timeIntervalSince1970: 2)
            open(.general)
            inputs.loginItem = false
            open(.dictation)
            open(.dictation)
            inputs.pro = false
            open(.about)
            open(.model)
            open(.licence)
            open(.licence)
            return seen
        }
        c.expect(seen, ["General 1", "General 1", "General 2", "Dictation 3", "Dictation 3", "About 4", "Model 5",
                        "Licence 6", "Licence 7"],
                 "built again after the settings file, the login item or Pro changed, not otherwise; Model and Licence every time")
    }
}

// MARK: - Round 6: the first hour and updates (lifecycle)

extension SelfTest {
    func roundSixLife(_ c: Checks) throws {
        print("\nUX · shell, round 6: lifecycle")
        try failedUpdate(c)
        try comeback(c)
        reopenSignal(c)
        diskImage(c)
        licenceWait(c)
        modelFailures(c)
        try onboardingResume(c)
        try uninstallPlan(c)
    }

    /// The copy that starts after an install compares itself with what was
    /// being installed.
    private func failedUpdate(_ c: Checks) throws {
        print("\nUpdateAttempt.verdict, the failed-update row")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let hour: TimeInterval = 3_600
        let attempt = UpdateAttempt(
            version: "1.2.18", build: "120", download: URL(string: "https://updates.holdfn.com/HoldFn-1.2.18.dmg"),
            at: now - hour)
        var said = attempt
        said.announced = true
        func verdict(_ a: UpdateAttempt?, _ build: String, at: Date = now) -> UpdateAttempt.Verdict {
            UpdateAttempt.verdict(a, runningBuild: build, now: at)
        }
        c.expect(verdict(nil, "119"), .none, "nothing attempted: nothing to say")
        c.expect(verdict(attempt, "119"), .announce, "still the old build an hour later: the install failed, say so")
        c.expect(verdict(said, "119"), .show, "said already: the menu row only, no second notification")
        c.expect([verdict(attempt, "120"), verdict(attempt, "121")], [.clear, .clear],
                 "the new build, or a later one, running: it worked, forget it")
        c.expect(verdict(attempt, "119.9"), .announce, "builds compare as versions, not as text")
        c.expect([verdict(attempt, "119", at: now + 22 * hour), verdict(attempt, "119", at: now + 23 * hour)],
                 [.announce, .clear], "within the day it is news; after it, forgotten")
        c.expect(verdict(attempt, "119", at: now - 2 * hour), .clear, "an attempt dated ahead of the clock is not believed")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-r6-update-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("update-attempt.json")
        said.write(to: file)
        c.expect(UpdateAttempt.read(at: file), said, "written as Sparkle starts installing, read back by the next copy")
        UpdateAttempt.clear(at: file)
        c.expect(UpdateAttempt.read(at: file), nil, "and cleared")

        // Installed automatically, the update goes in after HoldFn quits,
        // and Sparkle calls nothing then: it is written down as HoldFn quits.
        let quits = dir.appendingPathComponent("quit.json")
        let onQuit: [UpdateAttempt?] = MainActor.assumeIsolated {
            let updater = Updater()
            updater.quitting(now: now, to: quits)
            let nothing = UpdateAttempt.read(at: quits)
            updater.installsOnQuit = attempt
            Uninstall.done = true
            updater.quitting(now: now, to: quits)
            Uninstall.done = false
            let uninstalled = UpdateAttempt.read(at: quits)
            updater.quitting(now: now + hour, to: quits)
            return [nothing, uninstalled, UpdateAttempt.read(at: quits)]
        }
        c.expect([onQuit[0], onQuit[1]], [nil, nil], "nothing waiting to install on quit, or HoldFn uninstalled: nothing written")
        c.expect(onQuit[2]?.at, now + hour, "an update waiting to install on quit: written as HoldFn quits, dated then")
        c.expect([verdict(onQuit[2], "119", at: now + 2 * hour), verdict(onQuit[2], "120", at: now + 2 * hour)],
                 [.announce, .clear], "so the next copy, still the old build, says the install did not happen")
        c.expect(["updater:willInstallUpdateOnQuit:immediateInstallationBlock:", "updater:userDidMakeChoice:forUpdate:state:",
                  "updater:willInstallUpdate:"].map { Updater.instancesRespond(to: NSSelectorFromString($0)) },
                 [true, true, true], "Sparkle tells Updater of an install on quit, a skip, and an install now")

        let row = MenuProblem.failedUpdate(attempt)
        c.expect([row.title, row.detail?.contains("download") == true ? "download" : "?"],
                 ["HoldFn couldn't install 1.2.18", "download"], "the row names the version and offers the download")
        c.expect([row.blocksDictation, row.action == .failedUpdate], [false, true], "and stops nothing")
        var bare = attempt
        bare.download = nil
        c.expect(MenuProblem.failedUpdate(bare).detail?.contains("try again"), true, "with no download to offer, it checks again")

        let titles: [String] = MainActor.assumeIsolated {
            let menu = MenuBarController(
                settings: .init(hotkey: .default, deviceUID: nil, idleSeconds: 30, alwaysOn: false, modelID: "parakeet-tdt-0.6b"),
                statusBar: nil, storedLicence: { (nil, nil) })
            var seen = [menu.menu.items.contains { $0.title == "Check for Updates…" && !$0.isHidden } ? "check" : "-"]
            menu.setUpdateFailed(attempt)
            seen.append(menu.menu.items.contains { $0.title == attempt.title && !$0.isHidden } ? "row" : "-")
            menu.setUpdateAvailable("1.2.18")
            seen.append(menu.menu.items.contains { $0.title == "Update to 1.2.18…" } ? "update" : "-")
            seen.append(menu.menu.items.contains { $0.title == "Check for Updates…" } ? "both" : "one")
            return seen
        }
        c.expect(titles, ["check", "row", "update", "one"],
                 "Check for Updates… is always in the menu, the failed install has its row, and a found update takes the item's place")
    }

    /// The job that brings HoldFn back after a quit it did not choose.
    private func comeback(_ c: Checks) throws {
        print("\nUpdater.comeback")
        let agent = Updater.comeback(
            agent: true, after: 2, waitForInstall: true, uid: 501, pid: 4242, bundle: "/Applications/HoldFn.app", build: "299")
        c.expect(agent[2].hasPrefix("/bin/sleep 2; ") && agent[2].contains("/bin/launchctl kickstart -k gui/501/com.holdfn.HoldFn; }")
                 && agent[2].hasSuffix("; /bin/launchctl remove com.holdfn.HoldFn.relaunch") && !agent[2].contains("open -g"), true,
                 "with the LaunchAgent: kickstart it once the install is done, then remove the job")
        c.expect(agent[2].contains(#"/usr/bin/pgrep -f '[A]utoupdate com\.holdfn\.HoldFn ' >/dev/null"#)
                 && agent[2].contains(#"[ "$gone" -ge 2 ] && break"#),
                 true, "done means HoldFn's own Sparkle installer gone, seen twice: a refused install is back in seconds, not a minute")
        try installerMatch(c)
        let odd = "/Users/x/My \"Apps\"; rm -rf ~/HoldFn.app"
        let open = Updater.comeback(agent: false, after: 2, waitForInstall: true, uid: 501, pid: 4242, bundle: odd, build: "299; reboot")
        c.expect(Array(open.suffix(4)), ["sh", "4242", odd, "299; reboot"],
                 "without: the pid, the bundle and the build travel as arguments")
        c.expect([open[2].contains(#"/usr/bin/open -g "$2""#), open[2].contains("kickstart"), open[2].contains(odd),
                  open[2].contains("reboot")], [true, false, false, false],
                 "and the script opens the bundle in the background, parsing neither as shell")
        c.expect([open[2].contains("-lt \(Updater.comebackWait) ]"), open[2].contains("-lt \(Updater.comebackInstallLimit) ]")],
                 [true, true],
                 "\(Updater.comebackWait) s at most for this copy to go, \(Updater.comebackInstallLimit) s in all for the install")
        let handOff = Updater.comeback(
            agent: true, after: 2, waitForInstall: false, uid: 501, pid: 4242, bundle: "/Applications/HoldFn.app", build: "299")
        c.expect([handOff[2].contains("Autoupdate"), handOff[2].contains("plutil"), handOff[2].contains("/bin/sleep 3")],
                 [false, false, false], "a restart or a hand-off waits for no installer")

        // Run for real, all at once: launchctl and open swapped for echoes,
        // Sparkle's installer for a process of our own.
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("holdfn-comeback-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        func app(_ name: String, build: String) throws -> String {
            let contents = dir.appendingPathComponent("\(name).app/Contents")
            try fm.createDirectory(at: contents, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleVersion": build], format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
            return contents.deletingLastPathComponent().path
        }
        func sleeping(_ seconds: String) throws -> Process {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/sleep")
            task.arguments = [seconds]
            try task.run()
            return task
        }
        let (same, newer) = (try app("Same", build: "299"), try app("New", build: "300"))
        let gone = try sleeping("0")
        gone.waitUntilExit()
        let installing = try sleeping("6")
        let stays = try sleeping("30")
        defer { stays.terminate() }
        let began = Date()
        func run(
            agent: Bool = false, install: Bool = true, quitter: Process? = nil, installer: Process, bundle: String, wait: Int? = nil
        ) throws -> (shell: Process, out: Pipe) {
            let pid = try quitter ?? sleeping("0.5")
            var arguments = Updater.comeback(
                agent: agent, after: 0, waitForInstall: install, uid: 501, pid: pid.processIdentifier, bundle: bundle, build: "299")
            arguments[2] = arguments[2].replacingOccurrences(of: "/usr/bin/open -g", with: "echo opened")
                .replacingOccurrences(of: "/bin/launchctl kickstart -k", with: "echo kickstarted")
                .replacingOccurrences(of: "/bin/launchctl remove", with: "echo removed")
                .replacingOccurrences(of: Updater.installerRunning, with: "/bin/kill -0 \(installer.processIdentifier) 2>/dev/null")
            if let wait { arguments[2] = arguments[2].replacingOccurrences(of: "-lt \(Updater.comebackWait) ]", with: "-lt \(wait) ]") }
            let shell = Process()
            shell.executableURL = URL(fileURLWithPath: arguments[0])
            shell.arguments = Array(arguments.dropFirst())
            let out = Pipe()
            shell.standardOutput = out
            try shell.run()
            return (shell, out)
        }
        let runs = [
            try run(installer: gone, bundle: same), try run(installer: installing, bundle: same),
            try run(installer: installing, bundle: newer), try run(quitter: stays, installer: gone, bundle: same, wait: 1),
            try run(agent: true, installer: gone, bundle: same), try run(install: false, installer: installing, bundle: newer),
        ]
        // Waited for in the order they should end, so each is timed by its
        // own end, not a slower one's before it.
        var results = Array(repeating: (said: "", after: TimeInterval(0)), count: runs.count)
        for i in [5, 3, 2, 0, 4, 1] {
            let said = String(decoding: runs[i].out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            runs[i].shell.waitUntilExit()
            results[i] = (said, Date().timeIntervalSince(began))
        }
        let removed = "removed com.holdfn.HoldFn.relaunch\n"
        let back = results.map { String(format: "%.1f", $0.after) }.joined(separator: ", ")
        c.expect(results.map(\.said), ["opened \(same)\n" + removed, "opened \(same)\n" + removed, removed,
                                       removed, "kickstarted gui/501/com.holdfn.HoldFn\n" + removed, "opened \(newer)\n" + removed],
                 "run: opened, or the agent kickstarted, path and all, then the job removes itself; never over a copy that stayed, "
                    + "nor beside Sparkle's relaunch of a new build; a restart opens whatever is there")
        c.expect([(4.5..<6.5).contains(results[0].after), (6.5..<9.8).contains(results[1].after),
                  (3.5..<4.9).contains(results[2].after), results[3].after < 3, (4.5..<6.5).contains(results[4].after),
                  results[5].after < 2],
                 [true, true, true, true, true, true],
                 "the installer already gone: back in about 5 s; installing for 6 s: about 8 s; a new build in the bundle: "
                    + "done, straight away; the old copy never gone: nothing started; a restart: once this copy has gone (\(back) s)")
    }

    /// The installer check, run for real: a process laid out as Sparkle 2
    /// starts `Autoupdate` (`<path>/Autoupdate <host bundle id> <home> <user>`),
    /// once for Meetfacts and once for HoldFn. Only HoldFn's counts.
    private func installerMatch(_ c: Checks) throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("holdfn-autoupdate-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        // A script named Autoupdate, run with Sparkle's arguments, so argv
        // reads "/bin/sh <dir>/Autoupdate <bundle id> <home> <user>".
        let fake = dir.appendingPathComponent("Autoupdate")
        try "#!/bin/sh\n/bin/sleep 20\nexit 0\n".write(to: fake, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        func installer(for id: String) throws -> Process {
            let task = Process()
            task.executableURL = fake
            task.arguments = [id, "/Users/x", "x"]
            try task.run()
            return task
        }
        // Made-up ids: a real installer waiting for its app to quit, as
        // Sparkle's does with an update pending, must not count here.
        let mine = "com.example.Mine"
        func found() -> Bool {
            let check = Process()
            check.executableURL = URL(fileURLWithPath: "/bin/sh")
            check.arguments = ["-c", "\(Updater.installerRunning(for: mine)) >/dev/null"]
            guard (try? check.run()) != nil else { return false }
            check.waitUntilExit()
            return check.terminationStatus == 0
        }
        var seen = [found()]
        let meetfacts = try installer(for: "com.example.Other")
        defer { meetfacts.terminate() }
        Thread.sleep(forTimeInterval: 0.3)
        seen.append(found())
        let holdfn = try installer(for: mine)
        defer { holdfn.terminate() }
        Thread.sleep(forTimeInterval: 0.3)
        seen.append(found())
        c.expect(seen, [false, false, true],
                 "no installer: none; Meetfacts' installer is not HoldFn's (holdfn#84); HoldFn's own is found")
    }

    /// A second copy speaks up when a person opened it.
    private func reopenSignal(_ c: Checks) {
        print("\nReopen.signals")
        let exe = "/Applications/HoldFn.app/Contents/MacOS/holdfn"
        let agent = LoginItem.plist(executable: exe, outLog: "/tmp/o", errLog: "/tmp/e")["ProgramArguments"] as? [String] ?? []
        c.expect(Reopen.signals(arguments: [exe]), true, "opened from Finder or the Dock: ask the running copy for its window")
        c.expect(Reopen.signals(arguments: [exe, "-psn_0_12345"]), true, "with Launch Services' argument too")
        c.expect(Reopen.signals(arguments: agent), false, "launchd starting the LaunchAgent beside a copy opened by hand: no window")
    }

    /// Running from the disk image, or translocated.
    private func diskImage(_ c: Checks) {
        print("\nAppLocation.isTemporary")
        c.expect(AppLocation.isTemporary(path: "/Volumes/HoldFn/HoldFn.app", readOnlyVolume: true), true,
                 "the mounted disk image: read-only")
        c.expect(AppLocation.isTemporary(
            path: "/private/var/folders/x1/abc/T/AppTranslocation/6F1E/d/HoldFn.app", readOnlyVolume: false), true,
                 "App Translocation's copy, by its path")
        c.expect(AppLocation.isTemporary(path: "/Applications/HoldFn.app", readOnlyVolume: false), false,
                 "Applications: where it belongs")
        let alert: [String] = MainActor.assumeIsolated {
            let alert = AppLocation.alert()
            return [alert.messageText, alert.buttons.first?.title ?? ""]
        }
        c.expect(alert, ["Move HoldFn to Applications first", "Quit HoldFn"], "one alert, saying what to do")
    }

    /// Launch waits for the licence check only past the offline limit.
    private func licenceWait(_ c: Checks) {
        print("\nRun.waitsForLicence")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func record(validatedDaysAgo days: Double) -> LicenceRecord {
            LicenceRecord.make(
                key: "TEST-KEY", activationID: "ACT-6",
                validation: PolarValidation(
                    benefitID: PolarConfig.holdfnBenefitID, customerName: "T", customerEmail: "t@example.com",
                    licenceCreated: now - 400 * 86_400, expiresAt: nil),
                label: "Test Mac", now: now - days * 86_400)
        }
        c.expect(Run.waitsForLicence(nil, now: now), false, "no licence: nothing to wait for")
        c.expect(Run.waitsForLicence(record(validatedDaysAgo: 3), now: now), false, "a licence checked this week: decided at once")
        c.expect(Run.waitsForLicence(record(validatedDaysAgo: Double(PolarConfig.graceDays) - 1), now: now), false,
                 "a day inside the offline limit: still decided at once")
        c.expect(Run.waitsForLicence(record(validatedDaysAgo: Double(PolarConfig.graceDays) + 1), now: now), true,
                 "past it: Polar is asked before Pro is decided off")
    }

    /// Model failures in words, and the download that waits for the network
    /// and for room.
    private func modelFailures(_ c: Checks) {
        print("\nModelFailure, ModelSpace, NetworkReturn")
        enum Carried: Error { case network(URLError) }
        let full = NSError(domain: "WhisperKit", code: 3, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC)),
        ])
        let kinds = [
            ModelFailure.kind(URLError(.notConnectedToInternet)), ModelFailure.kind(Carried.network(URLError(.timedOut))),
            ModelFailure.kind(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)), ModelFailure.kind(full),
            ModelFailure.kind(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)),
            ModelFailure.kind(NSError(domain: "x", code: 7)),
        ]
        c.expect(kinds, [.offline, .unreachable, .diskFull, .diskFull, .notAllowed, .other],
                 "offline (no network), unreachable (a timeout, carried in a library's own error), disk full (as is, or underneath), not allowed, other")
        let odd = NSError(domain: "x", code: 7, userInfo: [NSLocalizedDescriptionKey: "The weights are damaged."])
        c.expect(ModelFailure.text(odd), "The weights are damaged.", "anything else still says what the loader said")
        let notAllowed = ModelFailure.text(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError))
        c.expect([notAllowed.contains("~/Library/Application Support"), notAllowed.contains("Documents")], [true, false],
                 "not allowed names the folder the models now go to, not Documents")
        let shown: String? = MainActor.assumeIsolated {
            let menu = MenuBarController(
                settings: .init(hotkey: .default, deviceUID: nil, idleSeconds: 30, alwaysOn: false, modelID: "parakeet-tdt-0.6b"),
                statusBar: nil, storedLicence: { (nil, nil) })
            menu.setModel("parakeet-tdt-0.6b", failure: ModelFailure.text(URLError(.notConnectedToInternet)))
            return menu.model.failure
        }
        c.expect(shown?.hasSuffix("could not load: this Mac is offline. HoldFn downloads it as soon as the Mac is back online."),
                 true, "and it reads as one sentence after the model's name")
        c.expect([ModelSpace.fits(sizeMB: 1_600, available: 1_900_000_000), ModelSpace.fits(sizeMB: 1_600, available: 1_920_000_000)],
                 [false, true], "a 1.6 GB model needs 1.92 GB free before it starts")
        c.expect(ModelFailure.diskFull(size: "1.6 GB"),
                 "there is not enough free space on this Mac for its 1.6 GB. Free some up, then try again.", "and says so")

        var network = NetworkReturn()
        c.expect([true, false, true, true, false, false, true].map { network.update(online: $0) },
                 [false, false, true, false, false, false, true], "only a return to online from offline is news")
        var cold = NetworkReturn()
        c.expect([false, true].map { cold.update(online: $0) }, [false, true], "started offline, the first route counts")

        c.expect(TryItStage.line(nil, key: "Fn", downloaded: 0.42, size: "1.6 GB")?.text,
                 "Downloading the speech model · 42% of 1.6 GB", "Try It says how big the download is")
    }

    /// Where an unfinished welcome window opens again.
    private func onboardingResume(_ c: Checks) throws {
        print("\nOnboardingView.resumeIndex, isNeeded, denied")
        typealias S = OnboardingView.Step
        func at(_ steps: [S], _ reached: S?) -> S { steps[OnboardingView.resumeIndex(steps, reached: reached)] }
        let all = S.allCases
        let granted: [S] = [.welcome, .globeKey, .micCheck, .tryIt, .done]
        c.expect(at(all, nil), .welcome, "never begun: from the start")
        c.expect(at(granted, .inputMonitoring), .globeKey,
                 "Input Monitoring granted, then System Settings' Quit & Reopen: on to the next screen, not the welcome")
        c.expect(at([.welcome, .microphone, .micCheck, .tryIt, .done], .tryIt), .microphone,
                 "a permission taken away since: back to it first")
        c.expect(at(granted, .micCheck), .micCheck, "a screen put off with Not Now stays put off")
        c.expect(at(granted, .done), .done, "closed on the last screen: the last screen")

        let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-r6-onb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        setenv("HOLDFN_CONFIG", sandbox.appendingPathComponent("config.json").path, 1)
        defer {
            unsetenv("HOLDFN_CONFIG")
            try? FileManager.default.removeItem(at: sandbox)
        }
        try Config.set("onboarding_step", to: "tryIt")
        let begun = MainActor.assumeIsolated { [OnboardingWindowController.isNeeded, OnboardingWindowController.reached == .tryIt] }
        try Config.set("onboarded", to: true)
        let finished = MainActor.assumeIsolated { OnboardingWindowController.isNeeded }
        c.expect(begun + [finished], [true, true, false],
                 "begun and closed: shown again, at the screen it was on, every permission granted or not; Done ends it")

        c.expect(OnboardingView.deniedText(.microphone)?.hasSuffix("System Settings › Privacy & Security › Microphone."), true,
                 "the microphone refused: its screen names where to turn it on")
        c.expect(OnboardingView.deniedText(.inputMonitoring)?.hasSuffix("System Settings › Privacy & Security › Input Monitoring."),
                 true, "Input Monitoring the same")
        c.expect(OnboardingView.deniedText(.accessibility), nil, "Accessibility is never refused, only not yet on")

        print("\nOnboarding lessons")
        let lessonsAt = all.filter(\.isLesson).compactMap { all.firstIndex(of: $0) }
        c.expect(lessonsAt.first.map { all[$0 - 1] }, .tryIt, "the lessons come after the first sentence")
        c.expect(lessonsAt.last.map { all[$0 + 1] }, .done, "and before the last screen")
        c.expect(at(all.filter { !$0.isPermission }, .command), .command, "closed during a lesson: back to that lesson")
        c.expect(LessonKeys.symbol(.shift) + LessonKeys.symbol(.control) + LessonKeys.symbol(.option), "⇧⌃⌥",
                 "a modifier drawn on a key is its symbol")
        c.expect(LessonKeys.styleWords([.email: ["als E-Mail"]]), ["als E-Mail", "shorter"],
                 "the style words taught are the user's own, the defaults otherwise")
        let mine = [Snippet(trigger: "My Email", text: "old@example.com")]
        c.expect(LessonSnippet.saving(trigger: " my email ", text: "new@example.com", into: mine)?.map(\.text), ["new@example.com"],
                 "a snippet saved in the lesson replaces the one with its trigger")
        c.expect(LessonSnippet.saving(trigger: "my phone", text: "+49 30 1234567", into: mine)?.count, 2, "or is added")
        c.expect(LessonSnippet.saving(trigger: "my email", text: "old@example.com", into: mine) == nil, true,
                 "the same text again writes nothing")
        c.expect(LessonSnippet.saving(trigger: "my email", text: "  ", into: mine) == nil, true, "nor does an empty one")
    }

    /// Uninstall's plan, made for a scratch home and carried out there.
    private func uninstallPlan(_ c: Checks) throws {
        print("\nUninstall.plan")
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("holdfn-r6-uninstall-\(UUID().uuidString)").standardized
        defer { try? fm.removeItem(at: home) }

        let record = home.appendingPathComponent("Library/Application Support/HoldFn/downloaded-models.json")
        let unrecorded = DownloadedModels.read(at: record)
        DownloadedModels.add("parakeet-tdt-0.6b", at: record)
        DownloadedModels.add("whisper-small.en", at: record)
        DownloadedModels.add("parakeet-tdt-0.6b", at: record)
        c.expect([unrecorded, DownloadedModels.read(at: record)], [[], ["parakeet-tdt-0.6b", "whisper-small.en"]],
                 "the models HoldFn downloaded, recorded once each in its own folder")
        let whisper = "Documents/huggingface/models/argmaxinc/whisperkit-coreml"
        let models = [whisper + "/openai_whisper-large-v3-v20240930_turbo",
                      "Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v3"]
        // The registry's models with no record: another app's, or downloaded
        // before HoldFn kept one.
        let others = [whisper + "/openai_whisper-small.en", "Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v2"]
        let plan = Uninstall.plan(home: home, uid: 501, modelFolders: models, otherModels: others)
        func make(_ relative: String, bytes: Int = 4_096) throws {
            let url = home.appendingPathComponent(relative)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: bytes).write(to: url)
        }
        let ours = [
            "Library/LaunchAgents/com.holdfn.HoldFn.plist", models[0] + "/AudioEncoder.mlmodelc/weights.bin",
            models[1] + "/Decoder.mlmodelc/weights.bin", "Library/Caches/holdfn/last-transcript.txt",
            "Library/Caches/com.holdfn.HoldFn/sparkle.dmg", ".config/holdfn/config.json",
            "Library/Application Support/HoldFn/vocabulary.txt", "Library/Application Support/holdfn/heartbeat.json",
            "Library/Application Support/HoldFn/downloaded-models.json",
            "Library/Preferences/com.holdfn.HoldFn.plist", "Library/Logs/holdfn.err.log",
        ]
        let theirs = [
            "Library/Application Support/HoldFn/trial", whisper + "/openai_whisper-base/weights.bin",
            "Library/Application Support/FluidAudio/Models/other-model/weights.bin", "Library/Caches/com.other.App/x",
            "Library/LaunchAgents/com.other.App.plist", "Documents/notes.txt",
        ]
        for path in ours + theirs { try make(path, bytes: path.contains("weights") ? 1_000_000 : 4_096) }

        let rows = Uninstall.present(plan, fileManager: fm)
        c.expect(rows.map(\.title), ["Open at login (HoldFn's LaunchAgent)", "Speech models HoldFn downloaded",
                                     "Caches, including the last transcript", "Settings and vocabulary", "Preferences", "Logs"],
                 "only the models HoldFn recorded on disk: the confirmation lists everything there is of HoldFn's")
        c.expect(rows.allSatisfy { $0.bytes > 0 && !$0.optIn } && (rows.first { $0.title.hasPrefix("Speech") }?.bytes ?? 0) >= 2_000_000,
                 true, "each with its size, the models' the largest")

        // A model folder that is a link to one elsewhere: removing the link
        // frees nothing of what it points to.
        let elsewhereModel = "Elsewhere/parakeet-tdt-0.6b-v3"
        try make(elsewhereModel + "/Decoder.mlmodelc/weights.bin", bytes: 5_000_000)
        let linked = Uninstall.plan(home: home, uid: 501, modelFolders: ["Library/Application Support/FluidAudio/Models/linked"])
        try fm.createSymbolicLink(
            atPath: linked.items[1].paths[0], withDestinationPath: home.appendingPathComponent(elsewhereModel).path)
        let linkedSize = Uninstall.present(linked, fileManager: fm).first { $0.title.hasPrefix("Speech") }?.bytes
        c.expect(linkedSize.map { $0 < 100_000 }, true,
                 "a model folder linked from elsewhere shows what removing it frees, not the 5 MB it points to")

        let otherFiles = others.map { $0 + "/MelSpectrogram.mlmodelc/weights.bin" }
        for path in otherFiles { try make(path, bytes: 1_000_000) }
        let shared = Uninstall.present(plan, fileManager: fm).last
        c.expect([shared?.title, shared.map { "\($0.optIn)" }, shared.map { "\($0.bytes >= 2_000_000)" }],
                 [Uninstall.otherModelsTitle, "true", "true"],
                 "the registry's other models in the shared folders: a row of their own, to tick, with their size")

        let left = Uninstall.removeFiles(plan, fileManager: fm)
        c.expect(left, [], "carried out in the scratch home, nothing refused")
        c.expect(ours.filter { fm.fileExists(atPath: home.appendingPathComponent($0).path) }, [], "HoldFn's files are gone")
        c.expect(theirs.filter { !fm.fileExists(atPath: home.appendingPathComponent($0).path) }, [],
                 "the trial, other apps' models in the shared trees, and everything else stay")
        c.expect(otherFiles.filter { !fm.fileExists(atPath: home.appendingPathComponent($0).path) }, [],
                 "the other speech models too, left unticked")
        var ticked = plan
        ticked.optedIn = true
        c.expect(Uninstall.removeFiles(ticked, fileManager: fm), [], "ticked, carried out again")
        c.expect(otherFiles.filter { fm.fileExists(atPath: home.appendingPathComponent($0).path) }
                 + theirs.filter { !fm.fileExists(atPath: home.appendingPathComponent($0).path) }, [],
                 "they go as well, and nothing else does")
        // launchctl stood in for by sleeps: the remove takes 0.3 s, the
        // bootout waits for a quit that has not come.
        var ran: [(arguments: [String], at: TimeInterval)] = []
        var running: [Process] = []
        let began = Date()
        Uninstall.stopAgent(plan, wait: 0.8) { arguments in
            ran.append((arguments, Date().timeIntervalSince(began)))
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/sleep")
            task.arguments = [arguments[0] == "remove" ? "0.3" : "10"]
            try? task.run()
            running.append(task)
            return task
        }
        let stopped = Date().timeIntervalSince(began)
        running.forEach { $0.terminate() }
        c.expect(ran.map(\.arguments), [["remove", "com.holdfn.HoldFn.relaunch"], ["bootout", "gui/501/com.holdfn.HoldFn"]],
                 "then launchctl: the comeback job, and the LaunchAgent last")
        c.expect([ran.last.map { $0.at >= 0.3 } ?? false, (1.0..<3.0).contains(stopped)], [true, true],
                 "the remove waited for, the bootout only for its bound, before HoldFn quits (\(String(format: "%.1f", stopped)) s)")

        // A plan that names what it must not: refused, and left standing.
        let bad = Uninstall.plan(home: home, uid: 501, modelFolders: [
            "", whisper, "Library/Application Support/HoldFn", "Library/Application Support/HoldFn/trial",
            "Library/Caches/holdfn/../..", "Documents", "library/application support/holdfn/trial",
            "Library/Application Support/holdfn", "documents/HuggingFace",
        ])
        try make("Library/Caches/holdfn/again.txt")
        let refused = Uninstall.removeFiles(bad, fileManager: fm).map { String($0.dropFirst(home.path.count)) }
        c.expect(refused, ["/", "/" + whisper, "/Library/Application Support/HoldFn",
                           "/Library/Application Support/HoldFn/trial", "/Library/Caches/holdfn/../..", "/Documents",
                           "/library/application support/holdfn/trial", "/Library/Application Support/holdfn",
                           "/documents/HuggingFace"],
                 "the home, a shared model tree, the trial's folder, the trial, a path climbing out, a shared folder, "
                    + "and the same written in other case, as APFS reads it: refused")
        c.expect(theirs.filter { !fm.fileExists(atPath: home.appendingPathComponent($0).path) }, [], "and all still there")
        c.expect(bad.allows("/Applications/HoldFn.app"), false, "nothing outside the home, nothing it does not name")
        let root = Uninstall.plan(home: URL(fileURLWithPath: "/"), uid: 501, modelFolders: ["Library/Caches/holdfn"])
        c.expect(root.paths.filter(root.allows), [], "a plan made for / allows nothing")

        // In the scratch home, and nothing recorded: nothing in a real models folder is looked at.
        let real = Uninstall.modelFolders(home: home, downloaded: []).others
        let split = Uninstall.modelFolders(home: home, downloaded: ["parakeet-tdt-0.6b"])
        c.expect([split.ours, split.others.sorted()],
                 [["Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v3"],
                  real.filter { !$0.hasSuffix("v3") }.sorted()],
                 "the recorded model's folder is HoldFn's; the registry's others are asked about, their tokenizers not")
        var elsewhere = Uninstall.plan(home: home, uid: 501, modelFolders: split.ours, otherModels: split.others)
        elsewhere.optedIn = true
        c.expect(!real.isEmpty && real.allSatisfy { $0.split(separator: "/").count >= 5 }, true,
                 "the registry's model folders are each model's own (\(real.count) of them)")
        c.expect(elsewhere.paths.filter { !elsewhere.allows($0) }, [], "and every path of the real plan passes its own checks")
    }
}
