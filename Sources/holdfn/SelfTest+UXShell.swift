import Foundation

/// Checks for the UX round's shell work. Kept in its own file so the two
/// halves of the round never edit the same lines of SelfTest.swift.
extension SelfTest {
    func uxShell(_ c: Checks) throws {
        print("\nUX · shell")
        alertPolicy(c)
        messageSlot(c)
        problemOrder(c)
        buyLinks(c)
        appWording(c)
        try stopPhraseSetting(c)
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

            // One bad take is not an outage, and its end is not news.
            health.report("take.failed", "HoldFn heard nothing")
            clock += 5
            health.clear("take.failed", resolved: "dictation is working again")
            note(sent.map(\.urgent), [true], "a take cleared within 60 s sends no resolved notice")
            note(sent.first?.category, Health.takeFailedCategory, "and a take. problem carries Open Mic Check")

            // Back inside ten minutes: in the menu, not on the screen.
            clock += 9 * 60
            health.report("take.failed", "HoldFn heard nothing")
            note(sent.count, 1, "a take. id back within 10 min does not alert again")
            note(health.problems.map(\.id), ["take.failed"], "but the menu still shows it")
            clock += 90
            health.clear("take.failed", resolved: "dictation is working again")
            note(sent.last?.title, "HoldFn — dictation is working again",
                 "it lasted a minute and the person was told it began: resolved goes out")
            note(sent.last?.urgent, false, "as a quiet notice")

            // The cooldown runs from the last clear, so ten minutes later is news again.
            clock += 11 * 60
            health.report("take.failed", "HoldFn heard nothing")
            note(sent.count, 3, "after 10 min the same id alerts again")
            clock += 61
            health.clear("take.failed")
            sent.removeAll()

            // Held while the welcome window is up, then said once, if still true.
            holding = true
            health.report("doctor.accessibility", "Accessibility is off", detail: "Turn it on.")
            health.report("doctor.microphone", "Microphone access is off")
            note(sent.count, 0, "nothing alerts while onboarding is on screen")
            note(health.problems.count, 2, "though the menu has both")
            health.clear("doctor.microphone", resolved: "microphone access is on again")
            health.releaseHeld()
            note(sent.count, 0, "the hold ending while it still holds sends nothing")
            holding = false
            health.releaseHeld()
            note(sent.map(\.title), ["HoldFn — Accessibility is off"],
                 "when the hold ends, what is still wrong alerts once; what cleared does not")
            note(sent.first?.body, "Turn it on.", "with the detail as the body")
            note(sent.first?.category, nil, "and no take category on a permission")
            health.releaseHeld()
            note(sent.count, 1, "and only once")
            clock += 30
            health.report("doctor.microphone", "Microphone access is off")
            note(sent.count, 2, "a problem that cleared unannounced is not under cooldown")

            // A notice — the crash report — waits for the hold too.
            sent.removeAll()
            holding = true
            health.notify(title: "HoldFn stopped unexpectedly", body: "…")
            note(sent.count, 0, "a notice is held like a problem")
            holding = false
            health.releaseHeld()
            note(sent.map(\.title), ["HoldFn stopped unexpectedly"], "and goes out when the hold ends")

            // An unanswered notification prompt holds alerts for two minutes
            // after launch, and no longer: the push must still reach the phone.
            sent.removeAll()
            let launch = clock
            let fresh = Health(now: { clock }) { sent.append($0) }
            fresh.notificationsUndecided = { true }
            fresh.report("take.failed", "HoldFn heard nothing")
            clock = launch + Health.undecidedCap - 1
            fresh.releaseHeld()
            note(sent.count, 0, "an undecided prompt holds alerts inside two minutes of launch")
            clock = launch + Health.undecidedCap
            fresh.releaseHeld()
            note(sent.map(\.title), ["HoldFn — HoldFn heard nothing"], "at two minutes what is held goes out")
            fresh.report("doctor.accessibility", "Accessibility is off")
            note(sent.count, 2, "and later problems alert at once, prompt answered or not")
            fresh.onboardingVisible = { true }
            fresh.report("doctor.microphone", "Microphone access is off")
            note(sent.count, 2, "the welcome window still holds them, with no cap")
            return out
        }
        for step in steps { c.expect(step.actual, step.expected, step.label) }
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
            id: "take.no-audio", text: "x", detail: nil, title: "x", since: Date()))
        c.expect(health.action, .micCheck, "a take. problem from Health offers Mic Check")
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
        c.expect([Health.category(for: "take.failed"), Health.category(for: "take.standIn"),
                  Health.category(for: "take.secureInput")],
                 [Health.takeFailedCategory, Health.takeFailedCategory, nil],
                 "Open Mic Check on mic problems only")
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
}
