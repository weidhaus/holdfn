import AVFoundation
import IOKit.hid
import AppKit
import ArgumentParser
import Foundation
import UserNotifications

@main
struct HoldFn: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "holdfn",
        abstract: "Minimal macOS dictation daemon. Hold Fn, speak, release. Fn+Shift locks the mic open; tap Fn to finish.",
        subcommands: [Run.self, Setup.self, Doctor.self, Models.self, Devices.self, Last.self, ConfigCommand.self, Install.self, BundleCommand.self, Transcribe.self, OverlayTest.self, OnboardingTest.self, SelfTest.self, TranslateText.self],
        defaultSubcommand: Run.self
    )

    /// Before any subcommand, because every one of them reads settings, the
    /// licence or the vocabulary out of a directory the rebrand renamed.
    static func main() {
        // Before anything can touch the keychain (holdfn#82).
        Keychain.quietUnlessReleased()
        Rebrand.migrateStateDirectories()
        main(nil)
    }
}

struct Run: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "run",
        abstract: "Run the daemon (default)."
    )

    @Flag(name: .long, help: "Skip permission checks at startup.")
    var skipDoctor: Bool = false

    @Flag(name: .long, help: "Print every keyboard event the tap sees (debug).")
    var debugHotkey: Bool = false

    @Flag(name: .long, help: "Write each capture to ~/Library/Caches/holdfn/last-capture.wav for inspection (owner-only; deleted at the next launch).")
    var dumpWav: Bool = false

    @Flag(name: .long, help: "Disable the on-screen recording overlay.")
    var noOverlay: Bool = false

    @Flag(name: .long, help: "Disable the live transcript preview in the overlay.")
    var noPreview: Bool = false

    @Option(name: .long, help: "Spoken phrase that finishes a hands-free take.")
    var stopPhrase: String?

    @Flag(name: .long, help: "Disable the spoken stop phrase.")
    var noStopPhrase: Bool = false

    @Flag(name: .long, help: "Keep filler words (um, uh) instead of stripping them.")
    var keepFillers: Bool = false

    @Flag(name: .long, help: "Log each transcript to ~/Library/Caches/holdfn/transcripts.log (owner-only, capped). Off by default, and never to stderr: under the LaunchAgent that is a world-readable file, and transcripts are the most sensitive thing holdfn touches. \"log_transcripts\": true in the settings file does the same.")
    var logTranscripts: Bool = false

    @Option(name: .long, help: "Model id to use. Defaults to the recommended model.")
    var model: String?

    @Option(name: .long, help: "Push-to-talk key. One of: \(Hotkey.names).")
    var hotkey: String?

    @Option(name: .long, help: "Microphone to record from, by name or uid. Defaults to the system input. See `holdfn devices`.")
    var inputDevice: String?

    @Option(name: .long, help: "Seconds to keep the mic open after a take, so the next one starts instantly. 0 closes it immediately.")
    var micIdle: Double?

    @Flag(name: .long, help: "Keep the mic open the whole session — snappiest, but the macOS recording indicator stays lit while holdfn runs.")
    var micAlwaysOn: Bool = false

    @Flag(name: .long, help: "Don't leave transcripts on the clipboard, even when the settings file asks for it. A take that could not be typed is still copied.")
    var noClipboard: Bool = false

    @Flag(name: .long, help: "Don't keep the last transcript on disk for `holdfn last`.")
    var noRecall: Bool = false

    func run() throws {
        // Synchronous entry on purpose — see RunBlocking.swift. assumeIsolated
        // promotes the fact that ArgumentParser called us on the main thread
        // into the type system, so the AppKit setup below is cleanly isolated
        // without ever entering a Task.
        // First, before this run writes anything.
        let ranBefore = Self.ranBefore()
        // A build signed with the profile keeps its items in the
        // data-protection keychain (holdfn#82): copied over before anything
        // reads them. Nothing without the profile.
        Keychain.migrate(services: [Trial.keychainService, KeychainVault().service, OMLXKey.service])
        // A trial on record before this run starts one: HoldFn was on this
        // Mac before, and Uninstall keeps the trial (holdfn#83).
        let installedBefore = Trial.started() != nil
        // The trial begins because the app opened — no account, no email, no
        // sign-up. Idempotent, so this is also what puts the keychain record
        // back after a delete-and-reinstall.
        Trial.startIfNeeded()
        Config.dropRetired()
        try MainActor.assumeIsolated {
            OnboardingWindowController.installedBefore = installedBefore
            try runMain(ranBefore: ranBefore)
        }
    }

    /// HoldFn has run on this Mac before this launch: its heartbeat, its
    /// settings or Sparkle's last check are there. Read at the very start,
    /// before this run writes any of them (`recordModelOnce`).
    static func ranBefore(
        files: [URL] = [Heartbeat.url, Config.path],
        lastCheck: Any? = UserDefaults.standard.object(forKey: "SULastCheckTime")
    ) -> Bool {
        lastCheck != nil || files.contains { FileManager.default.fileExists(atPath: $0.path) }
    }


    /// Another copy of this same app, already running.
    ///
    /// Launch Services only lists processes started from the bundle, so a
    /// terminal-run binary neither counts nor is counted — which is what makes
    /// this safe to check on every start.
    static func otherRunningInstance() -> pid_t? {
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .map(\.processIdentifier)
            .first { $0 != getpid() }
    }

    /// Exits when another copy should run instead of this one.
    @MainActor
    private static func giveWay() throws {
        // One menu bar, one hotkey tap. Launching a second copy beside the
        // LaunchAgent one puts two icons up and registers two event taps for
        // the same key. First, so a second copy goes before it waits on
        // anything; opened by a person, it asks the running one for its
        // window on the way (`Reopen`).
        if let running = otherRunningInstance() {
            FileHandle.standardError.write(Data(
                "holdfn is already running (pid \(running)) — leaving it alone\n".utf8))
            if Reopen.signals(arguments: CommandLine.arguments) { Reopen.ask(running) }
            throw ExitCode(0)
        }

        // Sparkle relaunches the app through Launch Services after an update,
        // and Finder opens it the same way; neither copy is the one launchd
        // supervises. Give way to the LaunchAgent when there is one.
        let agent = Updater.agentDescription()
        if Updater.shouldHandOff(agent: agent, pid: getpid(), executable: Bundle.main.executablePath) {
            // Started for holdfn://licence: the agent's copy opens it.
            if LaunchLink.caughtAtLaunch() { LaunchLink.Pending.leave() }
            FileHandle.standardError.write(Data("handing over to the LaunchAgent \(LoginItem.label)\n".utf8))
            // Exit only if launchd will start the agent; otherwise this copy
            // carries on rather than leaving nothing running.
            if Updater.handOffToAgent() { throw ExitCode(0) }
        }
        // No LaunchAgent: an update's relaunch, or the comeback itself, got
        // here, and the job booked to open HoldFn again is not needed.
        if agent == nil { Updater.cancelComeback() }
    }

    /// Everything `run` resolves before it can bring the daemon up.
    struct Settings {
        let key: Hotkey
        let deviceUID: String?
        let modelID: String?
        let idleSeconds: Double
        let alwaysOn: Bool
        let take: TakeSession.Options
    }

    @MainActor
    private func runMain(ranBefore: Bool) throws {
        try Self.giveWay()
        Self.tidyUp()
        let settings = try resolveSettings()

        reportStartupChecks(hotkey: settings.key, deviceUID: settings.deviceUID)

        let (chosenModel, unknownModel) = try Self.resolveModel(settings.modelID, typed: model != nil)
        // Before the move below, which takes only recorded models.
        Self.recordModelOnce(chosenModel, ranBefore: ranBefore, standIn: unknownModel != nil)
        // Whisper's models out of ~/Documents, off the main thread; a
        // Whisper load, and the look below at whether the model is here,
        // wait for it.
        _ = ModelMove.atLaunch
        let transcriber = TranscriberFactory.make(for: chosenModel)
        let transcribers = TranscriberHolder(transcriber, modelID: chosenModel.id)
        // The iPhone's server, if the owner turned it on (HoldFn Link).
        LinkHost.shared.attach(transcribers)

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        // Problems are held while the welcome window is up or macOS has not
        // answered whether HoldFn may post, and go out once both are over.
        let health = Health()
        health.onboardingVisible = { OnboardingWindowController.shared.isShowing }
        health.notificationsUndecided = { Notifications.isUndecided }
        // Needed before anything can post: without a delegate in place a banner
        // is accepted and silently never shown. A first run asks once the
        // welcome window has closed, rather than over it; an ordinary start
        // asks now. The unanswered prompt holds alerts for two minutes at most
        // from the asking; then what is held goes out, to the menu if not
        // the banner.
        let askNotifications = {
            health.notificationPromptShown()
            DispatchQueue.main.asyncAfter(deadline: .now() + Health.undecidedCap + 1) { health.releaseDeferred() }
            Notifications.prepare(onDecided: { health.releaseDeferred() })
        }
        Self.noteOnboarded(allGranted: OnboardingView.allGranted)
        let firstRun = OnboardingWindowController.isNeeded
        if !firstRun { askNotifications() }
        // Checks the feed on its own schedule; Sparkle asks permission before
        // the first one, so nothing reaches the network unannounced.
        Updater.shared.start()

        // Sticky hold is a Pro feature, and this is where the gate lands: a
        // nil latch makes `.locked` unreachable in the state machine, rather
        // than being checked at each of the places that could reach it.
        let monitor = HotkeyMonitor(
            hotkey: settings.key,
            latch: settings.take.pro ? Config.latch(for: settings.key) : nil,
            debug: debugHotkey)
        let capture = AudioCapture()
        // Banners wait while a take listens (`BannerHold`).
        Banners.micOpen = { capture.isRecording }
        capture.debug = debugHotkey
        capture.preferredDeviceUID = settings.deviceUID
        capture.idleSeconds = settings.idleSeconds
        capture.alwaysOn = settings.alwaysOn
        do {
            try capture.warmUp()
        } catch {
            // Not fatal: every take reopens the device anyway, and a denied
            // microphone is reported in the menu bar further down. Exiting
            // would take the whole menu bar with it.
            FileHandle.standardError.write(Data("could not open the microphone: \(error)\n".utf8))
        }
        // Made whenever the flag allows it, so the hub's "Show recording
        // overlay" switch works live: each take reads the `overlay` setting.
        let overlay: RecordingOverlay? = noOverlay ? nil : RecordingOverlay()
        if let overlay {
            capture.onLevel = { level in overlay.pushLevel(level) }
        }
        let menuBar = MenuBarController(
            settings: .init(
                hotkey: settings.key, deviceUID: settings.deviceUID,
                idleSeconds: settings.idleSeconds, alwaysOn: settings.alwaysOn,
                modelID: chosenModel.id))

        // First run downloads ~460 MB. Warm on a background task so the menu
        // bar is already up while it happens — blocking here meant a fresh Mac
        // showed no icon at all for several minutes and looked like a failed
        // install. The transcriber is an actor that warms on demand, so a take
        // started during the download waits for it rather than failing.
        // A found update is announced in two places on purpose: the menu item
        // persists until it is installed, the notification is the one moment
        // the user is likely to notice it. Clicked, it opens Sparkle's window.
        Updater.shared.onUpdateFound = { [weak menuBar] version in menuBar?.setUpdateAvailable(version) }
        // Once per version, remembered across launches (`Updater.onUpdateNews`).
        Updater.shared.onUpdateNews = { version in
            notifyUser(
                title: "HoldFn \(version) is available",
                body: "Click to install it, or choose “Update to \(version)” from the HoldFn menu.",
                category: Notifications.updateCategory, id: Notifications.updateCategory)
        }
        Self.noteLastInstall(menuBar)

        Self.warmAtLaunch(chosenModel, transcriber, menuBar: menuBar)

        // Loading a model can take minutes on first use, so warm the new one on
        // a background task and only swap once it is ready — the current model
        // keeps serving takes until then.
        // Recording a key needs the tap that is already running, and it is
        // this one. The window asks; the monitor answers with whatever is
        // pressed next.
        menuBar.onRecordHotkey = { [weak monitor] done in
            monitor?.onCapture = { captured in
                MainActor.assumeIsolated { done(captured) }
            }
        }
        menuBar.onCancelRecordHotkey = { [weak monitor] in monitor?.cancelCapture() }
        // Copy Last Transcript and Add Selection confirm in the pill: the menu
        // that was clicked has closed by the time either is done.
        if let overlay {
            menuBar.onNotice = { [weak overlay] text in overlay?.showNotice(text) }
        }
        menuBar.onModelChange = { [weak menuBar] model in
            Self.swapModel(to: model, transcribers: transcribers, menuBar: menuBar, health: health)
        }
        menuBar.onModelKept = { Self.clearUnknownModel(from: health) }
        DownloadRetry().start { [weak menuBar] in Self.downloadAgain(menuBar) }

        // holdfn://licence: the handler goes in as launch begins, so the
        // event a link launched HoldFn with is not lost (`LaunchLink`). A link
        // left by a copy that handed over to this one opens once it runs.
        LaunchLink.listen(menuBar)
        if LaunchLink.Pending.take() {
            DispatchQueue.main.async { menuBar.openLicenceFromLink() }
        }

        menuBar.onApply = { [weak monitor, weak capture] updated in
            Self.apply(updated, to: monitor, capture: capture)
        }

        // Mic Check reads the same capture a take records through, so the
        // meter shows the device and the graph the next take will actually use.
        menuBar.onSoundCheckStart = { [weak capture] in
            guard let capture else { return "microphone" }
            try capture.startMonitoring()
            return capture.activeDevice?.name ?? AudioDevices.defaultInput()?.name ?? "system default"
        }
        menuBar.onSoundCheckStop = { [weak capture] in capture?.stopMonitoring() }
        menuBar.soundCheckLevel = { [weak capture] in capture?.monitorLevel ?? 0 }

        health.onChange = { [weak menuBar] in menuBar?.setHealthProblems(health.problems) }
        Self.reportUnknownModel(unknownModel, using: chosenModel, to: health)
        Notifications.onAction = { [weak menuBar] in Self.notificationAction($0, category: $1, menuBar: menuBar) }

        let session = TakeSession(
            capture: capture, transcribers: transcribers, menuBar: menuBar, overlay: overlay,
            options: settings.take, health: health)
        let readStickyKeys = Self.wireLockedTakes(monitor, session, capture, menuBar)
        // An update's relaunch waits for the take in flight.
        Updater.shared.isBusy = { [weak session] in session?.isBusy ?? false }
        // A take locked open is ended as the Mac going away ends one: the
        // key forgotten too, so its next press starts a take, not ends one.
        Updater.shared.interruptTake = { [weak session, weak monitor] in
            session?.interrupt(startedBefore: .infinity)
            monitor?.reset()
        }
        // Fn+Delete, Option+L for @: a chord, not a take.
        monitor.onChord = { [weak session] in
            MainActor.assumeIsolated { session?.abandon() }
        }
        // A modifier held during a take asks for it to be rephrased.
        monitor.onFlags = { [weak session] flags in
            MainActor.assumeIsolated { session?.flagsChanged(flags) }
        }
        // A Rephrase, Command or Translate key of its own began the take.
        monitor.onIntent = { [weak session] intent in
            MainActor.assumeIsolated { session?.intent(intent) }
        }
        // Their keys, from the file, now and whenever Settings changes them.
        let loadFunctionKeys: @MainActor () -> Void = { [weak monitor] in
            let keys = FunctionKeys.read(pro: Relaunch.runsPro)
            monitor?.rephraseKey = keys.rephrase
            monitor?.commandKey = keys.command
            monitor?.translateKey = keys.translate
        }
        loadFunctionKeys()
        NotificationCenter.default.addObserver(forName: .functionKeysChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { loadFunctionKeys() }
        }
        Self.watchAbsence(monitor, session)

        // Stay up rather than exiting. As a LaunchAgent the only evidence of an
        // exit is a log file nobody reads — the icon simply never appears and
        // holdfn looks broken. Keeping the menu bar alive puts the reason
        // where it can be seen, and lets the retry below actually fix it.
        //
        // Guarded, because the welcome window, the menu's recheck and this
        // startup path can each ask, and a second success would register a
        // second tap for the same key.
        //
        // A permission taken away leaves the tap registered and deaf, and
        // giving it back does not wake it: it has to be made again.
        var tap = TapLife()
        let bringUpHotkey = { [self] () -> Bool in
            tap.bringUp(permitted: Self.tapPermitted, stop: monitor.stop) { startHotkey(monitor, session) }
        }
        // Making the tap, and opening the mic, each raise their system
        // prompt when the answer is not in. While the welcome window is
        // unfinished that is where the prompts are explained, one at a time,
        // so nothing is asked from here: the menu says what is missing, and
        // Finish Setting Up HoldFn… goes back to the window.
        let checkPermissions = { [self] in
            let ask = !OnboardingWindowController.isNeeded
            if (ask || Self.tapPermitted) && bringUpHotkey() {
                menuBar.clearBlocked()
            } else {
                FileHandle.standardError.write(Data(
                    "run `holdfn setup` to configure permissions.\n".utf8))
                menuBar.setBlocked(Self.tapBlocked)
            }
            requestMicrophoneAccess(menuBar: menuBar, ask: ask)
        }

        menuBar.onRecheck = {
            guard bringUpHotkey() else { return false }
            FileHandle.standardError.write(Data(
                "permission granted — hotkey is live\n".utf8))
            return true
        }

        // A first launch asks from the welcome window, one permission at a
        // time with the reason beside it, instead of raising every system
        // prompt at once before anything has said what HoldFn is. Closing it,
        // finished or not, runs the same checks an ordinary start does.
        // Closed before its end it comes back, where it was left, at the next
        // launch and from Finish Setting Up HoldFn… in the menu.
        let showWelcome = {
            OnboardingWindowController.shared.show(
                menuBar: menuBar, startHotkey: bringUpHotkey,
                onClose: {
                    checkPermissions()
                    askNotifications()
                    health.releaseDeferred()
                })
        }
        menuBar.onFinishSetup = showWelcome
        menuBar.onLearn = {
            OnboardingWindowController.shared.show(
                menuBar: menuBar, startHotkey: bringUpHotkey, lessons: true, onClose: {})
        }
        let start = { firstRun ? showWelcome() : checkPermissions() }
        // Opened from the disk image, it says so before anything else —
        // before any permission, which would be granted to a copy about to
        // be thrown away — and sets nothing up to open at login.
        if AppLocation.isTemporary {
            DispatchQueue.main.async { if AppLocation.warn() { start() } }
        } else {
            start()
        }
        // After the welcome window is up, so its first round is held rather
        // than posted over it.
        let modelRetry = ModelRetry()
        // The licence is asked about again within the day of falling due
        // (weekly, `LicenceRecord.isDueForCheck`), not only at a launch an
        // agent may not see for a month. Hourly here, because a call that is
        // not due still reads the keychain, and writes the record back once
        // its clock anchor has moved a day.
        var licenceAsked = Date()
        startHealthChecks(health, hotkey: settings.key) { [weak menuBar] in
            modelRetry.tick(transcribers, menuBar: menuBar)
            if Date().timeIntervalSince(licenceAsked) >= 3_600 {
                licenceAsked = Date()
                LicenceStore.refreshInBackground()
            }
            menuBar?.refreshFnUsage()
            readStickyKeys()
            // At launch too: a last transcript a day old goes.
            TranscriptRecall.expire()
            // A Mac up for weeks moves the trial's clock mark too.
            Trial.observe()
            // At launch and after a hand edit, the vocabulary is parsed here,
            // off the main thread, rather than as the next key goes down.
            VocabularyCache.prepare()
            // A live tap is made again at every check with no take in flight
            // (`TapLife.checked`); that one says nothing.
            let healthy = tap.live && !tap.deaf
            guard tap.checked(permitted: Self.tapPermitted, idle: !session.isBusy && !monitor.isLocked) else { return }
            if bringUpHotkey() {
                guard !healthy else { return }
                logStamped("permission back — the hotkey tap is made again")
                menuBar?.clearBlocked()
            } else {
                // The menu says so, and the next check tries again.
                logStamped("permission back, but the hotkey tap could not be made — trying again at the next check")
                menuBar?.setBlocked(Self.tapBlocked)
            }
        }

        // Every way out, not just ^C.
        //
        // Opening the mic can point the system default input at holdfn's
        // device, and only `capture.shutdown()` puts it back. ^C was the one
        // exit that ran it: the menu's Quit and the hub's both go through
        // `NSApp.terminate`, and `launchctl kickstart -k` — which is what
        // every restart uses — sends SIGTERM to a process that was not
        // listening for it. So quitting while the mic was open left the
        // machine's microphone selection on holdfn's pick, for good. That is a
        // system-wide setting other apps read; leaking it is not ours to do.
        let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        sigint.setEventHandler {
            FileHandle.standardError.write(Data("\nshutting down\n".utf8))
            monitor.stop()
            capture.shutdown()
            NSApp.terminate(nil)
        }
        sigint.resume()
        signal(SIGINT, SIG_IGN)

        let sigterm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        sigterm.setEventHandler {
            FileHandle.standardError.write(Data("\nshutting down\n".utf8))
            monitor.stop()
            capture.shutdown()
            NSApp.terminate(nil)
        }
        sigterm.resume()
        signal(SIGTERM, SIG_IGN)

        // And the path neither signal covers: Quit from the menu or the hub.
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { _ in
            // Only the capture: the event tap dies with the process, and the
            // monitor is not Sendable. The mic is the one that leaves
            // something behind.
            capture.shutdown()
        }

        FileHandle.standardError.write(Data(startupSummary(settings, model: chosenModel).utf8))
        app.run()
    }

    /// What a run puts right before it starts, in the copy that stays: a
    /// second one never empties a log the running agent writes, nor gives
    /// back an input it has borrowed.
    @MainActor
    private static func tidyUp() {
        LoginItem.trimLogs()
        LoginItem.atLaunch = LoginItem.repair(
            executable: Bundle.main.executablePath,
            installed: !AppLocation.isTemporary && Bundle.main.bundlePath.hasSuffix(".app"))
        if case .repaired = LoginItem.atLaunch {
            LoginItem.reload(agent: Updater.agentDescription()) { arguments in
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
                task.arguments = arguments
                task.standardOutput = FileHandle.nullDevice
                task.standardError = FileHandle.nullDevice
                guard (try? task.run()) != nil else { return -1 }
                task.waitUntilExit()
                return task.terminationStatus
            }
        }
        if Config.bool(parrotMergedKey) != true, Rebrand.mergeVocabulary() != nil {
            try? Config.set(parrotMergedKey, to: true)
        }
        HubWindowController.forgetHubFrame()
        // A crash while a Bluetooth headset was borrowed left it the
        // default input; put back before this run's mic opens.
        if let restored = BorrowedInput.restoreAfterCrash() { logStamped("[audio] \(restored)") }
    }

    /// Resolution order for every setting: flag > config file > default.
    ///
    /// Stops only on a value typed just now — a mistyped hotkey or input device
    /// is a mistake worth reporting. A remembered device that has since gone
    /// away is not, and is kept as a preference instead.
    @MainActor
    private func resolveSettings() throws -> Settings {
        // A recorded key has no name, so the flag names one and the settings
        // file carries the keycode itself.
        let flagKey = hotkey.flatMap { name -> Hotkey? in
            guard let found = Hotkey.named(name) else { return nil }
            return found
        }
        let unknownFlagName = hotkey != nil && flagKey == nil
        let modelID = model ?? Config.string("model")
        let idleSeconds = micIdle ?? Config.double("mic_idle") ?? 30
        let alwaysOn = micAlwaysOn || (Config.bool("mic_always_on") ?? false)
        // Ask Polar whether the stored licence is still good, if it has been
        // a week. Detached and unawaited: the answer lands in the keychain
        // and is read on the next launch or the next time the licence pane
        // opens, so nothing on the way to a working microphone waits on a
        // network that may not be there — unless the licence is past its
        // offline limit, when Pro is decided after it (`settleLicence`).
        Self.settleLicence()
        // Pro, resolved once here rather than at each use, so there is one
        // place to read to know what this run is allowed to do. The settings
        // themselves are left alone — a licence arriving later must find the
        // choices the user already made, not defaults. A revocation that
        // arrives mid-run therefore applies from the next launch: taking
        // dictation apart underneath somebody would be worse than a day's
        // grace we already give thirty of.
        let pro = LicenceStore.allowsPro
        Relaunch.launchedWithPro = pro
        // After the notification delegate is in place (`Notifications.prepare`),
        // or a banner is accepted and never shown.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { LicenceStore.noteProEndedIfNeeded() }
        let wantPreview = pro && !noPreview && (Config.bool("preview") ?? true)
        // Free keeps the fillers, because removing them is the Pro half.
        // Inverted deliberately: `keepFillers` is the opt-out, so unlicensed
        // has to force it true rather than leave it at its default.
        let keepFillers = !pro || self.keepFillers || (Config.bool("keep_fillers") ?? false)
        let logTranscripts = self.logTranscripts || (Config.bool("log_transcripts") ?? false)
        // Off unless asked for: a take that could not be typed is copied
        // whatever this says, so ⌘V still works.
        let useClipboard = !noClipboard && (Config.bool("clipboard") ?? false)
        let useRecall = !noRecall && (Config.bool("transcript_recall") ?? true)
        // "" in the file is the hub's switch turned off (`Config.stopPhrase`).
        let phraseText = stopPhrase ?? Config.stopPhrase() ?? ""
        let wantStopPhrase = pro && !noStopPhrase && !phraseText.isEmpty

        if unknownFlagName, let name = hotkey {
            FileHandle.standardError.write(Data("unknown hotkey: \(name)\n".utf8))
            FileHandle.standardError.write(Data(
                "choose one of: \(Hotkey.names) — or record any key in HoldFn ▸ Dictation\n".utf8))
            throw ExitCode(1)
        }
        let key = flagKey ?? Config.hotkey() ?? Hotkey.default

        var deviceUID: String?
        if let query = inputDevice {
            // Typed just now, so an unknown name is a mistake worth stopping for.
            guard let found = AudioDevices.find(query) else {
                FileHandle.standardError.write(Data("unknown input device: \(query)\n".utf8))
                FileHandle.standardError.write(Data("run `holdfn devices` to see options.\n".utf8))
                throw ExitCode(1)
            }
            deviceUID = found.uid
        } else if let query = Config.string("input_device") {
            // Remembered from a previous session. A Bluetooth headset that is
            // off, or a USB mic unplugged, must not stop holdfn starting —
            // keep the preference so it is used again when it reappears.
            deviceUID = AudioDevices.find(query)?.uid ?? query
        }

        return Settings(
            key: key, deviceUID: deviceUID, modelID: modelID, idleSeconds: idleSeconds,
            alwaysOn: alwaysOn,
            take: .init(
                pro: pro, wantPreview: wantPreview, phraseText: phraseText,
                wantStopPhrase: wantStopPhrase, keepFillers: keepFillers, dumpWav: dumpWav,
                logTranscripts: logTranscripts, useClipboard: useClipboard, useRecall: useRecall))
    }

    /// The licence is past its offline limit: Pro, decided next, would be
    /// decided off before the check that may well renew it had a word in —
    /// a paying customer losing Pro because the Mac was away. So that check
    /// goes first, for ten seconds at most, the main run loop turning
    /// meanwhile. Polar's timeout bounds a silence, not the whole request,
    /// so the answer can come later: it then turns Pro on as it lands, and
    /// the Pro-ended notice waits for it (`LicenceStore.refreshInBackground`).
    /// Otherwise the check is kicked off and left, as before.
    @MainActor
    static func settleLicence(wait: TimeInterval = 10) {
        guard waitsForLicence(LicenceStore.record(), now: Date()) else {
            LicenceStore.refreshInBackground()
            return
        }
        logStamped("licence: past its offline limit — asking Polar before deciding Pro")
        let stored = LicenceStore.refreshInBackground(priority: .userInitiated)
        let deadline = Date().addingTimeInterval(wait)
        while stored.wait(timeout: .now() + 0.05) == .timedOut, Date() < deadline {
            RunLoop.main.run(until: Date())
        }
    }

    /// Whether launch waits for the licence check (`settleLicence`). Pure.
    static func waitsForLicence(_ record: LicenceRecord?, now: Date) -> Bool {
        guard let record else { return false }
        return record.offlineDays(now: now) >= PolarConfig.graceDays
    }

    /// A failed take's notification offers Mic Check. An update's, clicked,
    /// opens Sparkle's window; a failed install's, the download.
    @MainActor
    private static func notificationAction(_ action: String, category: String, menuBar: MenuBarController?) {
        if action == Notifications.openMicCheckAction { menuBar?.openMicCheck() }
        guard action == UNNotificationDefaultActionIdentifier else { return }
        if category == Notifications.updateCategory { Updater.shared.checkForUpdates() }
        if category == Notifications.updateFailedCategory { menuBar?.takeFailedUpdate() }
    }

    /// The first download, failed for want of a network, goes again by
    /// itself once the Mac is back online (`DownloadRetry`). Only the first:
    /// a model being swapped to is the person's to try again, and they are
    /// looking. Saved as chosen, as a choice made offline was, except the
    /// stand-in for a model the settings name and this build lacks.
    @MainActor
    static func downloadAgain(
        _ menuBar: MenuBarController?, isDownloaded: (TranscriptionModel) -> Bool = { $0.isWhole }
    ) {
        guard let menuBar, menuBar.model.active == nil, menuBar.model.loading == nil,
            let failed = menuBar.model.failed, let model = ModelRegistry.find(failed), !isDownloaded(model)
        else { return }
        logStamped("back online — downloading \(failed) again")
        menuBar.choose(modelID: failed, persist: !MenuBarController.storedModelUnknown)
    }

    /// An update the last copy began installing (`UpdateAttempt`): said once
    /// if it did not happen, and kept in the menu with its download until
    /// clicked, within the day; forgotten once it did.
    @MainActor
    private static func noteLastInstall(_ menuBar: MenuBarController) {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        guard var attempt = UpdateAttempt.read() else { return }
        switch UpdateAttempt.verdict(attempt, runningBuild: build, now: Date()) {
        case .none:
            return
        case .clear:
            UpdateAttempt.clear()
        case .announce:
            attempt.announced = true
            attempt.write()
            menuBar.setUpdateFailed(attempt)
            logStamped("update: \(attempt.version) did not install — this is still \(build)")
            // After the notification delegate is in place, as at a crash.
            let said = attempt
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                notifyUser(
                    title: said.title,
                    body: "Something on this Mac stopped the update. Click to download it, then drag HoldFn into Applications.",
                    category: Notifications.updateFailedCategory, id: Notifications.updateFailedCategory)
            }
        case .show:
            menuBar.setUpdateFailed(attempt)
        }
    }

    /// The model this run will use: the one named, or the recommended default.
    ///
    /// Stops only on a `--model` typed just now. A stored id this build does
    /// not know — a hand edit, a model taken out of the registry, a
    /// downgrade — runs the recommended model instead and says so in the
    /// menu (`unknown`), the id left in the file: exiting, launchd started
    /// it again every ten seconds, before any menu bar could say why.
    static func resolveModel(_ modelID: String?, typed: Bool) throws -> (model: TranscriptionModel, unknown: String?) {
        guard let recommended = ModelRegistry.recommended() else {
            FileHandle.standardError.write(Data("no models registered\n".utf8))
            throw ExitCode(1)
        }
        guard let id = modelID else { return (recommended, nil) }
        if let found = ModelRegistry.find(id) { return (found, nil) }
        FileHandle.standardError.write(Data("unknown model: \(id)\n".utf8))
        guard !typed else {
            FileHandle.standardError.write(Data("run `holdfn models list` to see options.\n".utf8))
            throw ExitCode(1)
        }
        logStamped("the settings name model \(id), which this HoldFn does not have — using \(recommended.id)")
        return (recommended, id)
    }

    /// Every permission granted, and the welcome window not left part way:
    /// onboarded, whether or not this install ever saw the window — one
    /// from before 1.2.5, or `holdfn install`'s. Otherwise a permission an
    /// OS update takes away brings the whole window back, at every launch.
    @MainActor
    static func noteOnboarded(allGranted: Bool) {
        guard allGranted, Config.bool("onboarded") != true, OnboardingWindowController.reached == nil else { return }
        try? Config.set("onboarded", to: true)
    }

    /// The settings' note that parrot's vocabulary was merged
    /// (`Rebrand.mergeVocabulary`): once, so a term taken out of HoldFn's
    /// is not put back from parrot's at the next launch.
    static let parrotMergedKey = "parrot_vocabulary_merged"

    /// The settings' note that `DownloadedModels.backfill` has run: once.
    static let modelRecordedKey = "model_recorded"

    /// The model in use recorded as HoldFn's download, if its weights are
    /// whole here and were never recorded (`DownloadedModels.backfill`).
    /// Only when HoldFn `ranBefore` this launch: on a first launch, a model
    /// already here is another app's, and Uninstall would remove it. Once
    /// either way: after that, a copy another app puts in a shared folder
    /// is never taken for HoldFn's. Noted in the settings.
    ///
    /// Not for a `standIn`, the recommended model run for a stored id this
    /// build lacks, nor while the settings do not read and it runs for
    /// whatever they name: it is not the model the person chose, and may be
    /// another app's. Nor noted as done, so the launch that reads the
    /// person's model records that one.
    static func recordModelOnce(
        _ model: TranscriptionModel, home: URL = ModelStore.home, ranBefore: Bool, standIn: Bool = false
    ) {
        guard !standIn, !Config.isUnreadable, Config.bool(modelRecordedKey) != true else { return }
        if ranBefore { DownloadedModels.backfill(model, home: home) }
        try? Config.set(modelRecordedKey, to: true)
    }

    /// The menu's row for a stored model this build does not know, if any.
    @MainActor
    static func reportUnknownModel(_ id: String?, using model: TranscriptionModel, to health: Health) {
        guard let id else { return }
        health.report(
            Health.modelUnknownID, "HoldFn doesn't know the model in its settings",
            detail: "“\(id)” isn't a model this version of HoldFn has, so it's using \(model.displayName). Choose a model in Settings › Model, or update HoldFn.")
    }

    /// The model chosen at launch, loaded off the main thread. Its result
    /// stands only while no other load has begun (`modelLoad`).
    @MainActor
    static func warmAtLaunch(
        _ chosenModel: TranscriptionModel, _ transcriber: any Transcriber, menuBar: MenuBarController
    ) {
        let warmingID = chosenModel.id
        Task.detached { [weak menuBar] in
            // Whether the model is here is asked once it has left
            // ~/Documents: one on its way is neither a download nor short
            // of room.
            await ModelMove.atLaunch.value
            // A download that cannot fit is not started: it would fail, minutes
            // in, with the disk full for everything else as well.
            let short = ModelSpace.shortfall(for: chosenModel)
            let load = await MainActor.run { () -> Int? in
                menuBar?.setModelLoading(chosenModel)
                if let short { menuBar?.setModel(warmingID, failure: short) }
                return menuBar?.modelLoad
            }
            guard short == nil else { return }
            do {
                try await transcriber.warmUp()
                await MainActor.run {
                    // A model picked during the warm-up owns the model line:
                    // clearing `loading` here would make its own finish look
                    // replaced (`onModelChange`).
                    guard menuBar?.modelLoad == load else { return }
                    menuBar?.setModel(warmingID)
                }
            } catch {
                FileHandle.standardError.write(Data(
                    "model \(warmingID) failed to load: \(error.localizedDescription)\n".utf8))
                let why = ModelFailure.text(error)
                await MainActor.run {
                    guard menuBar?.modelLoad == load else { return }
                    menuBar?.setModel(warmingID, failure: why)
                }
            }
        }
    }

    /// A model picked in the menu, warmed on a background task and swapped
    /// in only once ready: the current model keeps serving takes until then.
    /// A load another pick has replaced since reports nothing (`modelLoad`).
    @MainActor
    static func swapModel(
        to model: TranscriptionModel, transcribers: TranscriberHolder, menuBar: MenuBarController?, health: Health
    ) {
        // A failed swap sets the settings back to the model in use, so
        // a stand-in's row goes then too (`clearUnknownModel`).
        if let short = ModelSpace.shortfall(for: model) {
            menuBar?.setModel(transcribers.modelID, failure: short, attempted: model.id)
            Self.clearUnknownModel(from: health)
            return
        }
        // Which load this is (`setModelLoading` ran just before): a pick
        // made while it runs starts another and replaces it.
        let load = menuBar?.modelLoad
        Task.detached { [weak menuBar] in
            let replacement = TranscriberFactory.make(for: model)
            do {
                try await replacement.warmUp()
                await MainActor.run {
                    // Another model was picked while this one loaded:
                    // the latest pick is the one the settings name, so a
                    // slower, earlier load finishing now is not used.
                    guard menuBar?.modelLoad == load else {
                        FileHandle.standardError.write(Data(
                            "model \(model.id) loaded after another was chosen — not used\n".utf8))
                        return
                    }
                    transcribers.swap(to: replacement, modelID: model.id)
                    menuBar?.setModel(model.id)
                    Self.clearUnknownModel(from: health)
                }
            } catch {
                FileHandle.standardError.write(Data(
                    "model \(model.id) failed to load: \(error.localizedDescription)\n".utf8))
                let why = ModelFailure.text(error)
                await MainActor.run {
                    // A load another pick already replaced fails quietly:
                    // its error is not the one now loading's.
                    guard menuBar?.modelLoad == load else { return }
                    menuBar?.setModel(transcribers.modelID, failure: why, attempted: model.id)
                    Self.clearUnknownModel(from: health)
                }
            }
        }
    }

    /// A model chosen: the row goes once the settings name one this build
    /// has. Not after `downloadAgain`, which loaded the stand-in and left
    /// them naming the model it lacks.
    @MainActor
    static func clearUnknownModel(from health: Health) {
        guard !MenuBarController.storedModelUnknown else { return }
        health.clear(Health.modelUnknownID)
    }

    /// Report permission problems and carry on.
    ///
    /// Exiting here is what made a Finder launch look like a failed install:
    /// holdfn is LSUIElement, so a fresh Mac with no grants produced no icon, no
    /// window and no error — while the menu bar built later can state the
    /// reason, deep-link to the right pane and retry once granted. Permissions
    /// are handled there; this is only an early notice.
    @MainActor
    private func reportStartupChecks(hotkey key: Hotkey, deviceUID: String?) {
        guard !skipDoctor else { return }
        let checks = DoctorReport.run(hotkey: key, deviceUID: deviceUID)
        guard !DoctorReport.allOK(checks) else { return }
        FileHandle.standardError.write(Data("startup checks reported problems:\n".utf8))
        DoctorReport.print(checks)
        // print() goes to stdout, which is block-buffered into the agent's
        // out.log — the report would sit unflushed and never be seen.
        fflush(stdout)
        FileHandle.standardError.write(Data(
            "\nstarting anyway — the menu bar shows what is missing\n".utf8))
    }

    /// Menu changes apply live. The hotkey swap is just a property; the mic
    /// ones close the current device so the next take reopens the new one.
    @MainActor
    private static func apply(
        _ updated: MenuBarController.Settings, to monitor: HotkeyMonitor?, capture: AudioCapture?
    ) {
        monitor?.hotkey = updated.hotkey
        // After the hotkey, because the latch depends on which key it is.
        // Pro as this run has it: from launch, or since a licence turned it
        // on (`LicenceStore.turnOnProForThisRun`). Pro that ends mid-run
        // stays until the restart.
        monitor?.latch = Relaunch.runsPro
            ? Config.latch(for: updated.hotkey) : nil
        // The function keys are checked against the push-to-talk key: one
        // dropped while it clashed with the old key is back with the new.
        let keys = FunctionKeys.read(pro: Relaunch.runsPro)
        monitor?.rephraseKey = keys.rephrase
        monitor?.commandKey = keys.command
        monitor?.translateKey = keys.translate
        guard let capture else { return }
        let deviceChanged = capture.preferredDeviceUID != updated.deviceUID
        let wasAlwaysOn = capture.alwaysOn
        capture.preferredDeviceUID = updated.deviceUID
        capture.idleSeconds = updated.idleSeconds
        capture.alwaysOn = updated.alwaysOn

        // Close the mic only when it must be reopened differently, or when
        // always-on was switched off — otherwise there is no pending idle
        // timer and it would stay open forever.
        if deviceChanged || (wasAlwaysOn && !updated.alwaysOn) {
            capture.shutdown()
        }
        if updated.alwaysOn {
            try? capture.warmUp()
        }
    }

    /// Accessibility and Input Monitoring, the two the tap needs.
    private static var tapPermitted: Bool {
        AXIsProcessTrusted() && IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    /// What the menu names when the tap is not listening.
    private static var tapBlocked: MenuBarController.Blocked {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted ? .accessibility : .inputMonitoring
    }

    /// Takes that stay open with no key held: locked by the latch, by a tap
    /// under Sticky Keys, or started from the menu. Returns what reads
    /// Sticky Keys again, for the checks.
    @MainActor
    private static func wireLockedTakes(
        _ monitor: HotkeyMonitor, _ session: TakeSession, _ capture: AudioCapture, _ menuBar: MenuBarController
    ) -> @MainActor () -> Void {
        // The take locked open: by the latch, by a tap under Sticky Keys, or
        // from the menu. The pill shows hands-free too, so this waits for the
        // session. A take that could not open its mic is no locked take: the
        // key's next press starts one rather than ending nothing.
        let handsFree = { [weak menuBar, weak session, weak monitor] in
            guard capture.isRecording else {
                monitor?.endLock()
                return
            }
            menuBar?.setRecording(true)
            menuBar?.setHandsFree()
            session?.enterHandsFree()
        }
        // The tap delivers on the main queue (see HotkeyMonitor.handle).
        monitor.onLock = { MainActor.assumeIsolated { handsFree() } }
        // Start Dictation in the menu, for anyone who cannot hold a key: a
        // take with no key held, locked like a hands-free one, so a tap of
        // the key ends it as Stop Dictation does. Free, as holding the key is.
        menuBar.onDictation = { [weak monitor, weak session] start in
            guard let monitor, let session else { return }
            guard start else {
                monitor.endLock()
                return session.finish()
            }
            guard !capture.isRecording else { return }
            monitor.lockFromMenu()
            session.begin(monitor: monitor)
            handsFree()
        }
        // Sticky Keys turns holding into tapping: read now, at each check,
        // when HoldFn comes forward, as from Accessibility settings, and as
        // the menu or the welcome window name the key; the monitor reads it
        // too as the key goes down (`HotkeyMonitor.readSticky`).
        let readStickyKeys: @MainActor () -> Void = { [weak monitor] in monitor?.readSticky() }
        readStickyKeys()
        menuBar.stickyKeys = { [weak monitor] in monitor?.readSticky() ?? false }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { readStickyKeys() } }
        return readStickyKeys
    }

    /// Sleep, a locked screen and a switch to another user end the take in
    /// flight (`Absence`); coming back puts the key state right.
    @MainActor
    private static func watchAbsence(_ monitor: HotkeyMonitor, _ session: TakeSession) {
        var away: TimeInterval?
        let absent: @MainActor (Absence) -> Void = { [weak monitor, weak session] absence in
            guard let monitor, let session else { return }
            // A take begun since the Mac came back owns the key: leave both be.
            guard let cutoff = absence.cutoff(
                takeBegan: session.takeBegan, away: &away, now: ProcessInfo.processInfo.systemUptime)
            else { return }
            let released = absence == .back && monitor.resync() != nil
            guard absence.interrupts(busy: session.isBusy || monitor.isLocked, released: released) else { return }
            if session.isBusy { logStamped("\(absence): the take in flight is interrupted") }
            session.interrupt(startedBefore: cutoff)
            monitor.reset()
        }
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        // A recovery copy's two minutes run only while someone can paste it.
        let noted: @MainActor (Notification.Name) -> Void = { name in
            TranscriptRecall.onScreen.note(name, at: ProcessInfo.processInfo.systemUptime)
            Absence(name).map(absent)
        }
        for name in Absence.workspaceNames {
            workspace.addObserver(forName: name, object: nil, queue: .main) { note in
                let name = note.name
                MainActor.assumeIsolated { noted(name) }
            }
        }
        for name in Absence.distributedNames {
            distributed.addObserver(forName: name, object: nil, queue: .main) { note in
                let name = note.name
                MainActor.assumeIsolated { noted(name) }
            }
        }
    }

    /// Register the event tap. Separated out so it can be retried: granting
    /// Input Monitoring from the menu should actually bring the hotkey up, not
    /// just clear a warning label.
    @MainActor
    private func startHotkey(_ monitor: HotkeyMonitor, _ session: TakeSession) -> Bool {
        do {
            try monitor.start { event in
                switch event {
                case .pressed: session.begin(monitor: monitor)
                case .released: session.finish()
                }
            }
            return true
        } catch {
            FileHandle.standardError.write(Data(
                "failed to register hotkey tap: \(error)\n".utf8))
            return false
        }
    }

    /// Ask for the microphone as holdfn.app, which is the identity that needs
    /// the grant.
    ///
    /// The daemon runs with --skip-doctor, so nothing else here ever looked at
    /// the microphone. A denied grant does not fail: the engine starts, the
    /// overlay appears, and every take captures zero buffers — holdfn looks
    /// like it is listening and records silence. Not asked when `ask` is
    /// false (the welcome window will), and not said either: nothing is
    /// refused yet.
    @MainActor
    private func requestMicrophoneAccess(menuBar: MenuBarController, ask: Bool = true) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            break
        case .notDetermined:
            guard ask else { return }
            // Fire and forget: the prompt is the point, and a take before the
            // answer arrives simply captures nothing, as it does today.
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                if !granted {
                    FileHandle.standardError.write(Data(
                        "microphone refused — every take will capture silence\n".utf8))
                }
            }
        default:
            FileHandle.standardError.write(Data(
                "microphone not granted — every take will capture silence\n".utf8))
            menuBar.setBlocked(.microphone)
        }
    }

    /// The self-check and heartbeat: at launch, once a minute and on wake.
    ///
    /// A permission can vanish while holdfn runs — an update that changes the
    /// signature resets Accessibility — and the hotkey then simply stops
    /// working. Checked from inside the agent, so it is the agent's own grant;
    /// the microphone level probe is left out, it opens the mic. Secure input
    /// is in, because it blocks the hotkey and typing at once and says nothing.
    /// `alsoEveryMinute` rides the same timer.
    @MainActor
    private func startHealthChecks(
        _ health: Health, hotkey: Hotkey, alsoEveryMinute: @escaping @MainActor () -> Void
    ) {
        if let gone = Heartbeat.uncleanExit(Heartbeat.read()) {
            logStamped("previous run ended unexpectedly")
            // After Notifications.prepare has put its delegate in place, or
            // the banner is never shown; held, like a problem, while the
            // welcome window is up or the permission is unanswered.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                health.notify(title: "HoldFn stopped unexpectedly", body: gone)
            }
        }
        // Secure input counts once it has lasted from one check to the next:
        // a password being typed at the minute is not a problem, a field left
        // focused or an app that never lets go is. Not at all while the
        // screen is locked, when loginwindow holds it by design.
        nonisolated(unsafe) var secureHolder: String?
        let check: @MainActor @Sendable () -> Void = {
            // Permission answered in System Settings rather than in the
            // prompt: the held alerts can go now.
            Notifications.refresh(onDecided: { health.releaseDeferred() })
            for result in [
                DoctorReport.checkMicrophone(hotkey: hotkey), DoctorReport.checkAccessibility(),
                DoctorReport.checkInputMonitoring(),
            ] {
                guard let wording = DoctorReport.appWording(result.name) else { continue }
                if case .fail = result.status {
                    health.report("doctor.\(result.name)", wording.title, detail: wording.detail)
                } else {
                    health.clear("doctor.\(result.name)", resolved: wording.resolved)
                }
            }
            switch DoctorReport.secureInputVerdict(
                holder: SecureInput.holderName(), session: CGSessionCopyCurrentDictionary() as? [String: Any])
            {
            case .skip:
                secureHolder = nil
            case .clear:
                secureHolder = nil
                health.clear("doctor.secure input", resolved: "secure input is off again")
                // A take that hit it raised its own row, which otherwise
                // waited for the next take to clear it.
                health.clear("take.secureInput")
            case .held(let holder):
                if holder == secureHolder {
                    let wording = DoctorReport.secureInputWording(holder: holder)
                    health.report("doctor.secure input", wording.title, detail: wording.detail)
                }
                secureHolder = holder
            }
            // Changes made since would not be saved, and the file's own
            // settings are not in use.
            if Config.isUnreadable {
                health.report("config.unreadable", Config.unreadableTitle, detail: Config.unreadableDetail)
            } else {
                health.clear("config.unreadable", resolved: "its settings file reads again")
            }
            // A quiet return that has lasted a minute is news after all.
            health.releaseDeferred()
            Heartbeat.write(.init(at: Date(), clean: false))
            alsoEveryMinute()
        }
        check()
        // Six seconds' give lets macOS fire it with another wake-up rather
        // than its own: nothing here needs the minute to be exact.
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in MainActor.assumeIsolated { check() } }
            .tolerance = 6
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { check() } }
        // Every orderly quit — the menu, Sparkle, logout, SIGTERM above — goes
        // through terminate; a crash does not, which is what the next launch
        // reads.
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { _ in
            Heartbeat.write(.init(at: Date(), clean: true))
        }
    }

    /// The one line that says what this run will actually do.
    @MainActor
    private func startupSummary(_ settings: Settings, model: TranscriptionModel) -> String {
        let micPolicy =
            settings.alwaysOn
            ? "mic: always on"
            : (settings.idleSeconds > 0
                ? String(
                    format: "mic: opens on demand, closes after %.0fs idle", settings.idleSeconds)
                : "mic: opens only during a take")
        let mic = settings.deviceUID.flatMap { AudioDevices.find($0)?.name } ?? "default mic"
        return "listening on \(settings.key.name) hold · \(mic) · \(micPolicy) · model: \(model.id) · ^C to quit\n"
    }
}

struct ConfigCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "config",
        abstract: "Show the effective settings and where each one came from."
    )

    func run() throws {
        let file = Config.load()
        print("config: \(Config.path.path)\(file == nil ? "  (not present)" : "")")
        print()

        func row(_ key: String, _ value: String, _ fromFile: Bool) {
            print("  \(key.padding(toLength: 18, withPad: " ", startingAt: 0)) \(value.padding(toLength: 26, withPad: " ", startingAt: 0)) \(fromFile ? "config" : "default")")
        }
        print("  \("setting".padding(toLength: 18, withPad: " ", startingAt: 0)) \("value".padding(toLength: 26, withPad: " ", startingAt: 0)) source")
        row("hotkey", Config.string("hotkey") ?? Hotkey.default.name, Config.string("hotkey") != nil)
        row("model", Config.string("model") ?? "recommended", Config.string("model") != nil)
        let dev = Config.string("input_device")
        row("input_device", dev.flatMap { AudioDevices.find($0)?.name } ?? dev ?? "system default", dev != nil)
        row("mic_idle", "\(Config.double("mic_idle") ?? 30)s", Config.double("mic_idle") != nil)
        row("mic_always_on", "\(Config.bool("mic_always_on") ?? false)", Config.bool("mic_always_on") != nil)
        row("overlay", "\(Config.bool("overlay") ?? true)", Config.bool("overlay") != nil)
        row("preview", "\(Config.bool("preview") ?? true)", Config.bool("preview") != nil)
        row("stop_phrase", Config.stopPhrase() ?? "off", Config.load()?["stop_phrase"] != nil)
        row("keep_fillers", "\(Config.bool("keep_fillers") ?? false)", Config.bool("keep_fillers") != nil)
        row("log_transcripts", "\(Config.bool("log_transcripts") ?? false)", Config.bool("log_transcripts") != nil)
        row("clipboard", "\(Config.bool("clipboard") ?? false)", Config.bool("clipboard") != nil)
        row("transcript_recall", "\(Config.bool("transcript_recall") ?? true)", Config.bool("transcript_recall") != nil)
        print()
        print("Command-line flags override both. Edit the file, then restart the daemon.")
    }
}

struct Last: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "last",
        abstract: "Print the most recent transcript (recover one that went to the wrong window)."
    )

    @Flag(name: .long, help: "Copy it to the clipboard instead of printing.")
    var copy: Bool = false

    @Flag(name: .long, help: "Delete the stored transcript.")
    var clear: Bool = false

    func run() throws {
        if clear {
            try TranscriptRecall.clear()
            print("cleared")
            return
        }
        guard let text = TranscriptRecall.load() else {
            FileHandle.standardError.write(Data("no transcript stored yet\n".utf8))
            throw ExitCode(1)
        }
        if copy {
            MainActor.assumeIsolated { TranscriptRecall.copyToClipboard(text) }
            FileHandle.standardError.write(Data("copied \(text.count) chars\n".utf8))
        } else {
            print(text)
        }
    }
}

struct Devices: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "devices",
        abstract: "List microphone input devices."
    )

    func run() throws {
        let devices = AudioDevices.inputs()
        guard !devices.isEmpty else {
            print("no input devices found")
            return
        }
        let current = AudioDevices.defaultInput()
        for d in devices {
            print("\(d == current ? "*" : " ") \(d.name)")
            print("    uid: \(d.uid)")
        }
        print()
        print("* = system default. Pass any name or uid to --input-device.")
    }
}

struct Doctor: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Check microphone, accessibility, input monitoring, and hotkey configuration."
    )

    @Option(name: .long, help: "Hotkey to check for. Defaults to the configured one.")
    var hotkey: String?

    @Flag(name: .long, help: "Open the mic for a few seconds and show the level, to prove it hears you.")
    var mic: Bool = false

    @Option(name: .long, help: "Microphone to test, by name or uid. Defaults to the configured or system input.")
    var inputDevice: String?

    func run() throws {
        if mic {
            try micCheck()
            return
        }
        // Same resolution order as `run` — otherwise doctor reports on a
        // hotkey you are not using and flags an fn mapping that is irrelevant.
        let name = hotkey ?? Config.string("hotkey") ?? Hotkey.default.name
        // Same resolution as `run`: the level probe should listen to the mic
        // holdfn would actually record from, not whatever the system default is.
        let device =
            inputDevice.map { AudioDevices.find($0)?.uid ?? $0 }
            ?? Config.string("input_device").map { AudioDevices.find($0)?.uid ?? $0 }
        let checks = DoctorReport.run(hotkey: Hotkey.named(name) ?? .default, deviceUID: device)
        DoctorReport.print(checks)
        if !DoctorReport.allOK(checks) {
            throw ExitCode(1)
        }
    }

    /// Answers "is the microphone actually hearing me" without needing a full
    /// dictation take — the question that is otherwise only answerable by
    /// speaking into the void and seeing whether text appears.
    private func micCheck() throws {
        final class Level: @unchecked Sendable {
            private let lock = NSLock()
            private var latest: Float = 0
            private var peak: Float = 0
            func push(_ v: Float) {
                lock.lock(); defer { lock.unlock() }
                latest = v
                peak = max(peak, v)
            }
            func read() -> (Float, Float) {
                lock.lock(); defer { lock.unlock() }
                return (latest, peak)
            }
        }

        let query = inputDevice ?? Config.string("input_device")
        var device: AudioDevices.Device?
        if let query {
            guard let found = AudioDevices.find(query) else {
                FileHandle.standardError.write(Data("unknown input device: \(query)\n".utf8))
                throw ExitCode(1)
            }
            device = found
        }

        // Without this, an undetermined permission makes engine.start() block
        // on a prompt with no explanation printed — the command just hangs.
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .denied, .restricted:
            print("✗ microphone access denied")
            print("  → System Settings → Privacy & Security → Microphone")
            throw ExitCode(1)
        case .notDetermined:
            print("macOS is about to ask for microphone access — approve the prompt to continue.")
            guard try runBlocking({ await AVCaptureDevice.requestAccess(for: .audio) }) else {
                print("✗ microphone access refused")
                throw ExitCode(1)
            }
        default:
            break
        }

        let capture = AudioCapture()
        capture.preferredDeviceUID = device?.uid
        capture.idleSeconds = 0
        // The format actually opened is the whole answer when a device is
        // enumerable but silent, so a diagnostic that hides it is no use.
        capture.debug = true
        let level = Level()
        capture.onLevel = { level.push($0) }

        // Whose microphone this actually is.
        //
        // macOS attributes capture to the process that asked, so a binary run
        // from a terminal records under the terminal's grant — and an ungranted
        // capture returns zeroed buffers rather than an error. The verdict
        // below then reads "silence — is the input muted?", which is a
        // confident wrong answer about hardware that is working perfectly.
        // The same trap `holdfn setup` exists to explain, and the one this
        // command walked into.
        let onBehalfOf = Responsible.appName()
        if let onBehalfOf, onBehalfOf != "holdfn" {
            print("note: recording as \(onBehalfOf), not as holdfn.app — macOS grants the")
            print("      microphone to whoever asked. A silent result here can mean")
            print("      \(onBehalfOf) lacks the grant, not that the device is muted.\n")
        }
        print("listening on \(device?.name ?? "the system default") for 4s — say something\n")
        try capture.start()
        for _ in 0..<40 {
            Thread.sleep(forTimeInterval: 0.1)
            let (latest, peak) = level.read()
            let bars = Int((min(latest, 0.5) / 0.5) * 40)
            let meter = String(repeating: "█", count: bars)
                + String(repeating: "·", count: 40 - bars)
            FileHandle.standardError.write(
                Data("\r  \(meter)  peak \(String(format: "%.3f", peak))".utf8))
        }
        let samples = capture.stop()
        capture.shutdown()
        FileHandle.standardError.write(Data("\n\n".utf8))

        let (_, peak) = level.read()
        let seconds = Double(samples.count) / AudioCapture.targetSampleRate
        print(String(format: "captured %.2fs, peak level %.3f", seconds, peak))
        if samples.isEmpty {
            print("✗ no audio at all — the device produced no buffers")
            print("  → check Privacy & Security → Microphone, and `holdfn devices`")
            throw ExitCode(1)
        }
        switch MicLevel.of(peak: peak) {
        case .silent:
            print("✗ silence — buffers arrived but carried no signal")
            if let onBehalfOf, onBehalfOf != "holdfn" {
                print("  → most likely \(onBehalfOf) has no microphone grant: System Settings →")
                print("    Privacy & Security → Microphone. This says nothing about holdfn.app,")
                print("    which holds its own and is what the background agent records with.")
            }
            print("  → is the input muted, or is this the wrong device? `holdfn devices`")
            throw ExitCode(1)
        case .tooQuiet:
            print("! very quiet — if you were speaking normally, this is too low to transcribe")
            print("  → System Settings → Sound → Input: raise the input volume for this device")
            print("  → or try a closer microphone: `holdfn devices`")
            throw ExitCode(1)
        case .fine:
            print("✓ the microphone is working")
        }
    }
}

struct Models: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Manage transcription models.",
        subcommands: [List.self, Download.self]
    )

    struct List: ParsableCommand {
        func run() throws {
            for m in ModelRegistry.shared {
                let star = m.recommended ? "★" : " "
                let id = m.id.padding(toLength: 26, withPad: " ", startingAt: 0)
                let langs = "[\(m.languages.joined(separator: ","))]"
                    .padding(toLength: 9, withPad: " ", startingAt: 0)
                let size = String(format: "%5d MB", m.sizeMB)
                print("\(star) \(id) \(size)  \(langs)  \(m.displayName)")
            }
        }
    }

    struct Download: ParsableCommand {
        @Argument(help: "Model id to download.") var id: String

        func run() throws {
            guard let m = ModelRegistry.find(id) else {
                print("unknown model: \(id)")
                throw ExitCode(1)
            }
            let t = TranscriberFactory.make(for: m)
            try runBlocking { try await t.warmUp() }
        }
    }
}

/// The first model load failed, so the menu says it did not load — but a take
/// loads it on demand, and may since have done so, or the cause may have gone.
/// Tried again from the minute check, only for weights already on disk (a
/// failed download is not retried behind anyone's back), shown as loading
/// while it runs, never beside a swap the person started, and less often each
/// time it fails (`RetryBackoff`).
@MainActor
final class ModelRetry {
    private var backoff = RetryBackoff()

    func tick(_ transcribers: TranscriberHolder, menuBar: MenuBarController?, now: Date = Date()) {
        guard let menuBar, menuBar.model.active == nil, menuBar.model.loading == nil,
            menuBar.model.failed != nil, let model = ModelRegistry.find(transcribers.modelID),
            model.isDownloaded, backoff.isDue(now)
        else { return }
        backoff.failed(at: now)
        let id = model.id
        let engine = transcribers.current
        menuBar.setModelLoading(model)
        let load = menuBar.modelLoad
        Task.detached { [weak menuBar, weak self] in
            let failure: String?
            do {
                try await engine.warmUp()
                failure = nil
            } catch {
                failure = ModelFailure.text(error)
            }
            await MainActor.run {
                // A swap the person started since owns the model line now.
                guard let menuBar, menuBar.modelLoad == load else { return }
                menuBar.setModel(id, failure: failure)
                if failure == nil { self?.backoff = RetryBackoff() }
            }
        }
    }
}

/// When to try again: a minute after the first failure, then twice as long
/// each time, up to half an hour.
struct RetryBackoff: Equatable {
    static let first: TimeInterval = 60
    static let longest: TimeInterval = 30 * 60

    private(set) var delay = RetryBackoff.first
    private(set) var next = Date.distantPast

    func isDue(_ now: Date) -> Bool { now >= next }

    mutating func failed(at now: Date) {
        next = now.addingTimeInterval(delay)
        delay = min(delay * 2, Self.longest)
    }
}

/// The hotkey's event tap between permission checks: made or not, and deaf
/// when a permission it needs was taken away after it was made. Pure, so
/// `selftest` can drive it.
struct TapLife {
    private(set) var live = false
    private(set) var deaf = false

    /// A check found the permissions, `idle` when no take is in flight:
    /// whether to make the tap now.
    ///
    /// A tap made without the permissions hears nothing. Neither does one
    /// whose Input Monitoring was switched off and back on between two
    /// checks — and then no check saw it go, and nothing else can tell. So a
    /// live tap is made again at every idle check: cheaper than polling the
    /// permission every couple of seconds, which still misses a toggle
    /// faster than that, and it mends any other way of going deaf too. A
    /// tap not made at all is made once permitted. Never mid-take: making
    /// it again forgets the key state the take's end depends on.
    @discardableResult
    mutating func checked(permitted: Bool, idle: Bool = false) -> Bool {
        if live, !permitted || idle { deaf = true }
        return permitted && idle && (deaf || !live)
    }

    /// Make the tap if it is not listening: true once it is. A deaf one is
    /// taken down and made again once permitted, and stays deaf until that
    /// works — so a failed attempt is tried again, not forgotten.
    mutating func bringUp(permitted: Bool, stop: () -> Void, start: () -> Bool) -> Bool {
        if deaf {
            guard permitted else { return false }
            stop()
            live = false
        }
        if !live { live = start() }
        if live { deaf = false }
        return live
    }
}
