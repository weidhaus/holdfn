import AppKit
import Foundation

/// Round 9's shell checks: weeks of use, upgrades and alert noise.
extension SelfTest {
    func r9Shell(_ c: Checks) throws {
        print("\nRound 9 · shell")
        try alertMonths(c)
        try alertLedgerFile(c)
        crashOrPowerLoss(c)
        try quietRows(c)
        updateMonth(c)
        keychainErrors(c)
    }

    /// A keychain read error is not "no licence".
    private func keychainErrors(_ c: Checks) {
        print("\nSteadyVault, with a keychain that answers what the test says")
        /// Answers from a script, then nothing stored; counts what it was asked.
        final class Keychain: LicenceVault, @unchecked Sendable {
            var answers: [LicenceLookup] = []
            var asked = 0
            func lookup() -> LicenceLookup {
                asked += 1
                return answers.isEmpty ? .absent : answers.removeFirst()
            }
            func read() -> LicenceRecord? { lookup().record }
            func write(_ record: LicenceRecord) -> Bool { true }
            func clear() {}
        }
        let now = AlertSim.workday(0)
        let paid = LicenceRecord(
            key: "HOLDFN-R9", activationID: "ACT-R9", benefitID: "b", customerName: "R", customerEmail: "r@example.com",
            licenceCreated: now - 90 * 86_400, lastValidated: now - 86_400, lastCheck: now - 86_400,
            clockAnchor: now - 86_400, refusedSince: nil, expiresAt: nil, lastOutcome: .granted, label: nil)
        let locked = LicenceLookup.unreadable(errSecInteractionNotAllowed)

        c.expect(KeychainVault.lookup(status: errSecItemNotFound, data: nil), .absent, "not found is no licence")
        c.expect(KeychainVault.lookup(status: errSecInteractionNotAllowed, data: nil), locked,
                 "a locked keychain is a keychain that would not answer")
        c.expect(KeychainVault.lookup(status: errSecSuccess, data: Data("{".utf8)), .absent, "a broken seal is none, as before")

        let keychain = Keychain()
        let vault = SteadyVault(keychain, pause: 0)
        keychain.answers = [locked, locked, .found(paid)]
        c.expect(vault.lookup(), .found(paid), "two failed reads, then the licence: tried again, found")
        keychain.answers = [locked, locked, locked]
        c.expect(vault.lookup(), .found(paid), "a keychain that stops answering: the licence read before stands")
        keychain.asked = 0
        keychain.answers = [locked, locked, locked]
        _ = vault.lookup()
        c.expect(keychain.asked, 1, "and for a minute it is asked once a read, without the pauses")
        keychain.answers = [.absent]
        let gone = SteadyVault(keychain, pause: 0)
        c.expect(gone.lookup(), .absent, "removed is removed")
        keychain.answers = [locked, locked, locked]
        c.expect(gone.lookup(), locked, "and nothing read before stays unreadable, not “no licence”")

        let trial = now - 60 * 86_400
        let before = ProEnded.atLaunch(hadPro: true, runsPro: false, record: nil, trialStarted: trial, now: now)
        c.expect(before?.title, "Your HoldFn Pro trial has ended", "before: a read error at launch told a buyer their trial ended")
        c.expect(LicenceStore.proEndedNotice(locked, hadPro: true, runsPro: false, trialStarted: trial, now: now), nil,
                 "now nothing is said while the keychain will not answer")
        c.expect(LicenceStore.proEndedNotice(.absent, hadPro: true, runsPro: false, trialStarted: trial, now: now)?.title,
                 "Your HoldFn Pro trial has ended", "a trial that really ended still says so")
        keychain.answers = [locked, locked, locked]
        let menu = LicenceStore.stored(in: SteadyVault(keychain, pause: 0), trialStarted: { trial })
        c.expect(menu.record == nil && menu.trialStarted == nil, true, "and the menu has no trial row to say it with")
    }

    /// A month of launches with an update out, on a Mac whose endpoint
    /// security refuses Sparkle's installer.
    private func updateMonth(_ c: Checks) {
        print("\nUpdater over 30 launches (before round 9: 30 banners, 29 failed-install notices, no idle install)")
        func idle(busy: Bool = false, window: Bool = false, locked: Bool = false, take: TimeInterval, input: TimeInterval) -> Bool {
            Updater.isIdle(busy: busy, windowOpen: window, locked: locked, sinceTake: take, sinceInput: input)
        }
        c.expect(idle(locked: true, take: 0, input: 0), true, "idle: the screen locked")
        c.expect(idle(take: 9 * 60, input: 3_600), false, "not nine minutes after a take")
        c.expect(idle(take: 10 * 60, input: 5 * 60), true, "but ten, with nothing typed or clicked for five")
        c.expect(idle(take: 3_600, input: 4 * 60), false, "not while the keyboard or mouse was used four minutes ago")
        c.expect(idle(busy: true, locked: true, take: 3_600, input: 3_600), false, "never with a take under way")
        c.expect(idle(window: true, locked: true, take: 3_600, input: 3_600), false,
                 "nor with a window of HoldFn's open, locked or not: Settings' unsaved words, an Uninstall sheet")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-r9-update-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let ledgerFile = folder.appendingPathComponent("alerts.json")
        let file = folder.appendingPathComponent("update-attempt.json")
        let download = URL(string: "https://holdfn.com/download/HoldFn-9.9.9.dmg")
        let (rows, banners, newer, notices, tries, staged, waited) = MainActor.assumeIsolated {
            var rows = 0, banners = 0, notices = 0, tries = 0, staged = 0
            var waited = false
            @MainActor func launch(at: Date) -> Updater {
                let updater = Updater()
                updater.ledger = AlertLedger(url: ledgerFile)
                updater.onUpdateFound = { _ in rows += 1 }
                updater.onUpdateNews = { _ in banners += 1 }
                updater.lastTake = at
                // `Run.noteLastInstall`, as the daemon has it.
                if var attempt = UpdateAttempt.read(at: file) {
                    switch UpdateAttempt.verdict(attempt, runningBuild: "100", now: at) {
                    case .announce:
                        notices += 1
                        attempt.announced = true
                        attempt.write(to: file)
                    case .clear: UpdateAttempt.clear(at: file)
                    case .none, .show: break
                    }
                }
                updater.noteFailedInstall(runningBuild: "100", now: at, at: file)
                return updater
            }
            for day in 0..<30 {
                var at = AlertSim.workday(0) + Double(day) * 86_400
                var updater = launch(at: at)
                updater.found("9.9.9")
                updater.found("9.9.9")
                // Sparkle stages it; HoldFn waits for the Mac to be idle.
                let install = {
                    tries += 1
                    // Sparkle's willInstallUpdate, then the refused installer
                    // and the comeback: this build starts again.
                    updater.attempt(version: "9.9.9", build: "999", download: download, at: at).write(to: file)
                    at += 120
                    updater = launch(at: at)
                }
                if updater.stage(updater.attempt(version: "9.9.9", build: "999", download: download, at: at), install: install) {
                    staged += 1
                    updater.installIfIdle(now: at + 5 * 60, locked: false, windowOpen: false, sinceInput: 3_600)
                    updater.installIfIdle(now: at + 11 * 60, locked: true, windowOpen: true, sinceInput: 3_600)
                    updater.installIfIdle(now: at + 11 * 60, locked: false, windowOpen: false, sinceInput: 60)
                    if day == 0 { waited = tries == 0 }
                    updater.installIfIdle(now: at + 11 * 60, locked: false, windowOpen: false, sinceInput: 3_600)
                }
                // Sparkle stages it again after the comeback; a quit at six.
                _ = updater.stage(updater.attempt(version: "9.9.9", build: "999", download: download, at: at), install: install)
                updater.installIfIdle(now: at + 3_600, locked: true, windowOpen: false, sinceInput: 3_600)
                updater.quitting(now: at + 9 * 3_600, to: file)
            }
            let next = launch(at: AlertSim.workday(0) + 30 * 86_400)
            next.found("9.9.10")
            return (rows, banners, banners - 1, notices, tries, staged, waited)
        }
        c.expect(rows, 31, "the menu row at every launch with an update out: 30 for 9.9.9, one for the next")
        c.expect(banners - newer, 1, "the banner once for 9.9.9 over 30 launches")
        c.expect(newer, 1, "and once for the next version")
        c.expect(waited, true, "the staged update waits while a take was five minutes ago, a window is open, or the mouse moved")
        c.expect(staged, 1, "it is taken for an idle install once")
        c.expect(tries, 1, "installed once, ten minutes after the last take; refused, never tried again")
        c.expect(notices, 1, "and the refusal said once, with the download, over a month of quits")
    }

    /// A chosen microphone that is off, and a model this build doesn't know:
    /// a row each, neither a badge. A take that fails still is.
    private func quietRows(_ c: Checks) throws {
        print("\nMenuProblem.quiet, the menu without a status item")
        let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-r9-menu-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        setenv("HOLDFN_CONFIG", sandbox.appendingPathComponent("config.json").path, 1)
        // 🌐 set to Do Nothing: the Mac's own setting adds a warning row of
        // its own, which is not what this check is about.
        setenv("HOLDFN_FN_USAGE", "0", 1)
        defer {
            unsetenv("HOLDFN_CONFIG")
            unsetenv("HOLDFN_FN_USAGE")
            try? FileManager.default.removeItem(at: sandbox)
        }
        let unknown = Health.Problem(
            id: Health.modelUnknownID, text: "HoldFn doesn't know the model parakeet-tdt-0.6b-v4",
            detail: "It is using Parakeet v2 instead.", title: "", since: Date())
        let failed = Health.Problem(id: "take.failed", text: "HoldFn heard nothing", detail: nil, title: "", since: Date())
        typealias Look = (glyph: String, rows: [String])
        let looks: [Look] = MainActor.assumeIsolated {
            let menu = MenuBarController(
                settings: .init(hotkey: .default, deviceUID: "r9-no-such-microphone", idleSeconds: 30, alwaysOn: false,
                                modelID: "parakeet-tdt-0.6b"),
                statusBar: nil, storedLicence: { (nil, nil) })
            @MainActor func look() -> Look {
                let rows = menu.menu.items.filter { $0.action == NSSelectorFromString("problemClicked:") }
                return (menu.glyphState.name, rows.map { "\($0.title) [\($0.image?.accessibilityDescription == "Problem" ? "warning" : "quiet")]" })
            }
            let off = look()
            menu.setHealthProblems([unknown])
            let both = look()
            menu.setHealthProblems([unknown, failed])
            let failing = look()
            return [off, both, failing]
        }
        let mic = "Your chosen microphone is not connected [quiet]"
        let model = "HoldFn doesn't know the model parakeet-tdt-0.6b-v4 [quiet]"
        c.expect(looks[0].rows, [mic], "a chosen microphone that is off: a quiet row, the choice kept")
        c.expect(looks[0].glyph, BrandMark.State.idle.name, "and no badge on the glyph (it had one before)")
        c.expect(looks[1].rows, [mic, model], "an unknown stored model: a quiet row too")
        c.expect(looks[1].glyph, BrandMark.State.idle.name, "still no badge")
        c.expect(looks[2].rows.first, "HoldFn heard nothing [warning]", "a take that fails comes first, a warning")
        c.expect(looks[2].glyph, BrandMark.State.attention.name, "and badges the glyph")
        c.expect(MenuProblem(health: unknown).action, .hub(.model), "the unknown model's row opens the Model pane")
    }

    /// "Stopped unexpectedly" is for HoldFn's own crash, not the Mac's.
    private func crashOrPowerLoss(_ c: Checks) {
        print("\nHeartbeat.uncleanExit, by boot time")
        let beat = Heartbeat.Beat(at: AlertSim.workday(0), clean: false)
        let crash = Heartbeat.uncleanExit(beat, bootedAt: beat.at - 3 * 3_600)
        let powerLoss = Heartbeat.uncleanExit(beat, bootedAt: beat.at + 5 * 60)
        c.expect(crash != nil, true, "killed or crashed, the Mac up since before its last beat: said at the next launch")
        c.expect(powerLoss, nil, "power lost or a kernel panic, the Mac started after its last beat: nothing (both said before)")
        c.expect(Heartbeat.uncleanExit(beat, bootedAt: nil) != nil, true, "a boot time it cannot read says it, as before")
        c.expect(Heartbeat.uncleanExit(.init(at: beat.at, clean: true), bootedAt: beat.at - 60), nil, "an orderly quit is never news")
        let booted = Heartbeat.bootTime()
        c.expect(booted.map { $0 < Date() && $0 > Date() - 400 * 86_400 }, true, "kern.boottime reads as a date this side of now")
    }

    /// The audit's month-long runs, through the policy as it is now. Each
    /// launch reads the ledger back from a scratch file, as a relaunch would.
    private func alertMonths(_ c: Checks) throws {
        print("\nHealth over weeks (before round 9: 659 + 110 blocked, 170 and 448 banners)")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-r9-alerts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let (secure, mic4, mic10) = MainActor.assumeIsolated {
            @MainActor func make(_ name: String) -> AlertSim.Make {
                let file = folder.appendingPathComponent("\(name).json")
                return { now, alert, withdraw in
                    Health(now: now, alert: alert, withdraw: withdraw, ledger: AlertLedger(url: file))
                }
            }
            return (
                AlertSim.secureInputMonth(make("secure")), AlertSim.micMonth(failing: 0.04, make("mic4")),
                AlertSim.micMonth(failing: 0.10, make("mic10"))
            )
        }
        print("  secure input, 22 workdays: \(secure.minute) from the minute check, \(secure.blocked) for blocked takes")
        print("  a 4 % dongle, 30 days: \(mic4.failures) failed takes, \(mic4.banners) banners")
        print("  a 10 % dongle, 30 days: \(mic10.failures) failed takes, \(mic10.banners) banners")
        c.expect(secure.minute, 0, "Terminal holding secure input all month: no banner from the minute check")
        c.expect(secure.offAgain, 0, "and no “off again”")
        c.expect(secure.blocked, 22, "a take it blocked: one banner a workday, the 13:00 relaunch none")
        c.expect(secure.left, 0, "each taken back once Terminal let go")
        c.expect(mic4.failures, 89, "the 4 % dongle fails 89 takes of 2,400")
        c.expect(mic4.banners, 34, "34 banners where there were 170: at most one per six hours")
        c.expect(mic10.failures, 244, "the 10 % dongle fails 244")
        c.expect(mic10.banners, 49, "49 where there were 448: at most twice in a working day")
        c.expect(mic4.workingAgain + mic10.workingAgain, 0, "no “working again” in either")
        c.expect(mic4.left + mic10.left, 0, "and nothing left in Notification Center once takes work")
    }

    /// The ledger's file: owner-only, written whole, and a bad one is empty.
    private func alertLedgerFile(_ c: Checks) throws {
        print("\nAlertLedger")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-r9-ledger-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("alerts.json")
        let at = AlertSim.workday(0)
        let (read, kept, garbled, newest): (Date?, Int, Date?, Date?) = MainActor.assumeIsolated {
            AlertLedger(url: file).record("take.failed", at: at)
            let read = AlertLedger(url: file).last("take.failed")
            let many = AlertLedger(url: file)
            for i in 0..<100 { many.record("update.available 1.\(i)", at: at + Double(i)) }
            let kept = AlertLedger(url: file).last("take.failed") == nil ? AlertLedger.limit : -1
            try? Data("{not json".utf8).write(to: file)
            let garbled = AlertLedger(url: file).last("update.available 1.99")
            AlertLedger(url: file).record("take.failed", at: at)
            return (read, kept, garbled, AlertLedger(url: file).last("take.failed"))
        }
        c.expect(read, at, "what one launch records, the next reads back")
        c.expect(kept, AlertLedger.limit, "past \(AlertLedger.limit) entries the oldest fall off")
        c.expect(garbled, nil, "a garbled file reads as an empty ledger")
        c.expect(newest, at, "and the next record replaces it")
        let mode = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.posixPermissions] as? Int
        c.expect(mode, 0o600, "owner-only")
        let litter = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.filter { $0 != "alerts.json" }
        c.expect(litter, [], "and written whole: nothing left beside it")
        // Spelled as Uninstall spells it, so a case-sensitive volume does not keep it. A plan for the scratch folder.
        let plan = Uninstall.plan(home: folder, uid: 501, modelFolders: [])
        let ledger = AlertLedger.url.path.dropFirst(FileManager.default.homeDirectoryForCurrentUser.standardized.path.count)
        c.expect(plan.paths.contains(plan.home + ledger), true, "Uninstall names the ledger HoldFn writes, case and all")
        // As a release has it: `HOLDFN_TRIAL` moves the trial in a debug build.
        let moved = ProcessInfo.processInfo.environment["HOLDFN_TRIAL"]
        unsetenv("HOLDFN_TRIAL")
        let seen = Trial.seenURL
        if let moved { setenv("HOLDFN_TRIAL", moved, 1) }
        c.expect(seen.deletingLastPathComponent(), AlertLedger.url.deletingLastPathComponent(),
                 "trial-seen in the same Application Support folder")
    }
}

/// Weeks of use on a clock the loop moves, through Health as the daemon drives it.
@MainActor
enum AlertSim {
    /// A Health for one launch: the clock, where its alerts go, where its withdrawals go.
    typealias Make = @MainActor (@escaping () -> Date, @escaping (Health.Alert) -> Void, @escaping (String) -> Void) -> Health

    /// Notification Center, as far as the sim cares: what was posted, and what is still there.
    final class Centre {
        var posted: [Health.Alert] = []
        var shown: [String: Health.Alert] = [:]
        private var unnamed = 0
        func post(_ alert: Health.Alert) {
            posted.append(alert)
            unnamed += 1
            shown[alert.id ?? "\(unnamed)"] = alert
        }
        func withdraw(_ id: String) { shown[id] = nil }
    }

    /// Monday 2 November 2026, 09:00 UTC, plus `day` workdays.
    nonisolated static func workday(_ day: Int) -> Date {
        Date(timeIntervalSince1970: 1_793_610_000 + Double((day / 5) * 7 + day % 5) * 86_400)
    }

    /// 22 workdays, 09:00 to 17:00, with Terminal's Secure Keyboard Entry on:
    /// Terminal is in front 15 times a day, for 4 to 17 minutes, and every
    /// third time a take is dictated into it. HoldFn starts at 09:00 and again
    /// at 13:00 (an update, a restart).
    static func secureInputMonth(_ make: Make) -> (minute: Int, offAgain: Int, blocked: Int, left: Int) {
        let centre = Centre()
        var clock = workday(0)
        for day in 0..<22 {
            let start = workday(day)
            var health = make({ clock }, centre.post, centre.withdraw)
            var holder: String?
            for minute in 0...480 {
                clock = start + Double(minute) * 60
                if minute == 240 {
                    health = make({ clock }, centre.post, centre.withdraw)
                    holder = nil
                }
                let stretch = (0..<15).first { k in
                    let from = 32 * k + 1
                    return minute >= from && minute < from + 4 + (7 * k + 3 * day) % 14
                }
                // The minute check, as `startHealthChecks` makes it.
                let front = stretch == nil ? nil : "Terminal"
                if let front {
                    if front == holder {
                        let wording = DoctorReport.secureInputWording(holder: front)
                        health.report("doctor.secure input", wording.title, detail: wording.detail)
                    }
                } else {
                    health.clear("doctor.secure input", resolved: "secure input is off again")
                    health.clear("take.secureInput")
                }
                holder = front
                health.releaseDeferred()
                // A take into Terminal, 30 s after the check two minutes in.
                if let k = stretch, k % 3 == 1, minute == 32 * k + 3 {
                    clock += 30
                    health.report(
                        "take.secureInput", "Terminal is blocking typing", title: "Terminal is blocking HoldFn’s typing",
                        detail: "Nothing was typed. The transcript is on the clipboard: press ⌘V.")
                }
            }
        }
        let titles = centre.posted.map(\.title)
        return (
            titles.filter { !$0.contains("blocking") }.count, titles.filter { $0.contains("off again") }.count,
            titles.filter { $0.contains("blocking") }.count, centre.shown.count
        )
    }

    /// 30 days, 80 takes a day from 09:00, one every six minutes, through a
    /// dongle that drops `failing` of them. HoldFn starts each morning.
    static func micMonth(failing: Double, _ make: Make) -> (failures: Int, banners: Int, workingAgain: Int, left: Int) {
        let centre = Centre()
        var clock = workday(0)
        var seed: UInt64 = 2026
        var failures = 0
        for day in 0..<30 {
            let start = workday(0) + Double(day) * 86_400
            let health = make({ clock }, centre.post, centre.withdraw)
            for minute in 0..<480 {
                clock = start + Double(minute) * 60
                health.releaseDeferred()
                guard minute % 6 == 0 else { continue }
                clock += 30
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                if Double(seed >> 11) / Double(1 << 53) < failing {
                    failures += 1
                    health.report(
                        "take.failed", "HoldFn heard nothing from USB Audio", title: "HoldFn heard nothing from USB Audio",
                        detail: "The microphone delivered no sound. Check it is connected, or choose another.")
                } else {
                    health.clear("take.failed", resolved: "dictation is working again")
                    health.clear("take.standIn")
                }
            }
        }
        return (
            failures, centre.posted.count, centre.posted.filter { $0.title.contains("working again") }.count,
            centre.shown.count
        )
    }
}
