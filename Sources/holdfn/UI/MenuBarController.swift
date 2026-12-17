import AVFoundation
import AppKit
import ApplicationServices
import IOKit.hid
import Observation
import SwiftUI

/// Status bar item in the top-right of the menu bar. Shows recording state at
/// a glance and provides the only persistent control surface for the daemon
/// (since we run as `.accessory` — no dock icon, no main window).
///
/// The menu reads top down as: what HoldFn is doing (the header), what is
/// wrong (one item per problem, each a way to fix it), the last take, then
/// the controls.
@MainActor
final class MenuBarController: NSObject {
    /// The settings the menu can change. Everything here applies live and is
    /// written to the config file, so a change survives the next restart
    /// without anyone re-running `holdfn install`.
    struct Settings {
        var hotkey: Hotkey
        var deviceUID: String?
        var idleSeconds: Double
        var alwaysOn: Bool
        var modelID: String
    }

    /// Called after a setting changes so the daemon can apply it immediately.
    var onApply: ((Settings) -> Void)?

    /// Called when a different model is picked. Loading one can take minutes on
    /// first use (the weights download), so this is separate from `onApply`:
    /// the daemon reports back through `setModelLoading` / `setModel`.
    var onModelChange: ((TranscriptionModel) -> Void)?

    /// Called when the model in use is chosen while the settings name
    /// another (`choose`): nothing loads, and the settings now name it.
    var onModelKept: (() -> Void)?

    /// Which model is serving takes, which is loading, and what last failed.
    /// Observable, so the hub's Model pane follows it while it is open.
    let model = ModelStatus()

    /// nil in `selftest`, which walks the menu without putting it on screen.
    private let statusItem: NSStatusItem?
    let menu = NSMenu()
    /// The licence record and when the trial began, as stored. `selftest`
    /// gives its own: it must not read the real keychain items.
    private let storedLicence: @MainActor () -> (record: LicenceRecord?, trialStarted: Date?)
    /// What HoldFn is doing, with the key, mic and model under it.
    private let header = MenuHeaderModel()
    private let headerItem = NSMenuItem()
    /// Start Dictation, or Stop Dictation while a take is open: dictation
    /// without holding a key, for anyone who cannot hold one — Switch
    /// Control, Voice Control and the keyboard all reach a menu item.
    private let dictationItem = NSMenuItem(title: "Start Dictation", action: nil, keyEquivalent: "")
    /// The app in front as the menu opened: where Start Dictation's words go.
    private var frontBeforeMenu: NSRunningApplication?
    /// The last take: its opening words and how it ended. Click to copy.
    private let lastTakeItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let copyLastItem = NSMenuItem(title: "Copy Last Transcript", action: nil, keyEquivalent: "")
    /// Shown while the model is loading or has failed: the header says so,
    /// this is the way to the pane that can do something about it.
    private let modelLabel = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let restartItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    /// Check for Updates…, or the update it found. Always there: Sparkle's
    /// own question about automatic checks says it is in this menu.
    private let updateItem = NSMenuItem(title: "Check for Updates…", action: nil, keyEquivalent: "")
    /// The welcome window was closed before its end (`OnboardingWindowController.isNeeded`).
    private let setupItem = NSMenuItem(title: "Finish Setting Up HoldFn…", action: nil, keyEquivalent: "")
    /// An update the last copy began installing and this one is not
    /// (`UpdateAttempt`): a problem row, with the download.
    private var failedUpdate: UpdateAttempt?
    /// The trial's last days, and its end (`TrialReminder`).
    private let trialItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    /// Names the hands-free combination. Not a control — the place it is set
    /// is the window — but the shortcut is unguessable without being told,
    /// which is how this feature shipped for months with nobody using it.
    private let stickyHint = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    /// The concept's two switches, over the settings each take reads.
    private let previewItem = NSMenuItem(title: "Live Preview", action: nil, keyEquivalent: "")
    private let fillersItem = NSMenuItem(title: "Clean Up Fillers", action: nil, keyEquivalent: "")
    /// Translate's language (Pro): "As spoken", or one to write in.
    private let writeInItem = NSMenuItem(title: "Write In", action: nil, keyEquivalent: "")
    private let writeInMenu = NSMenu()
    /// "Press 🌐 key to", as last read (`refreshFnUsage`).
    private var fnUsage = DoctorReport.fnUsage()
    /// A header row clicked: done once the menu it is in has closed.
    private var pendingRow: MenuHeaderRow?
    /// While a model loads, a look at how much of it has arrived.
    private var downloadTimer: Timer?
    /// The problem rows currently in the menu, and the separator under them.
    private var problemItems: [NSMenuItem] = []
    /// What `problems` last found. Kept, because finding it reads the
    /// keychain and the device list, and the glyph changes on every take.
    private var shownProblems: [MenuProblem] = []
    private var settings: Settings
    private var isRecording = false
    /// What the glyph shows besides recording (`refreshGlyph`).
    private var isTranscribing = false
    private var isHandsFree = false
    private var blocked: Blocked?
    private var healthProblems: [Health.Problem] = []
    private var recheckTimer: Timer?
    /// Short-lived feedback on the state line: a silent take, a copy.
    private var message = MessageSlot()

    /// Start a take (true) or end the one open (false), from the menu. Set
    /// by the daemon; nil leaves the item disabled.
    var onDictation: ((Bool) -> Void)?

    /// Sticky Keys is on, so the key is tapped, not held: the words for it
    /// follow. Set by the daemon (`HotkeyMonitor.readSticky`).
    var stickyKeys: () -> Bool = { false }

    /// Ask the daemon to retry registering the hotkey. Returns true if it
    /// worked — granting a permission should bring the hotkey up, not just
    /// clear a warning label.
    var onRecheck: (() -> Bool)?

    private let deviceMenu = NSMenu()

    /// Mic Check: a live level for the microphone holdfn would record from.
    /// The daemon owns the mic, so it opens and reads it; the menu only asks.
    /// Start returns the device's name, or throws when the mic cannot open.
    var onSoundCheckStart: (() throws -> String)?
    var onSoundCheckStop: (() -> Void)?
    var soundCheckLevel: (() -> Float)?
    private let soundCheckMenu = NSMenu()
    /// Mic Check opened on its own (`openMicCheck`), while it is open.
    private var micCheckPopup: NSMenu?
    private let soundCheckView = SoundCheckView(rows: 1)
    private var soundCheckTimer: Timer?

    /// Idle presets offered in the menu, in seconds. `nil` means always on.
    private static let micPresets: [(title: String, idle: Double?, always: Bool)] = [
        ("Only during a take", 0, false),
        ("30 seconds after", 30, false),
        ("2 minutes after", 120, false),
        ("Always on (indicator stays lit)", nil, true),
    ]

    init(
        settings: Settings, statusBar: NSStatusBar? = .system,
        storedLicence: @escaping @MainActor () -> (record: LicenceRecord?, trialStarted: Date?) = {
            LicenceStore.stored()
        }
    ) {
        self.settings = settings
        self.storedLicence = storedLicence
        // A fixed length, wide enough for the widest state: sized to each
        // image, a badge appearing shifted every item to HoldFn's left. The
        // image is as wide as the item, its mark in the middle.
        self.statusItem = statusBar?.statusItem(withLength: BrandMark.widestGlyph)
        // Every stored property is set; the menu items below take `self` as
        // their target, which is only legal once super.init has run.
        super.init()

        menu.autoenablesItems = false
        let headerView = NSHostingView(rootView: MenuHeaderView(header: header))
        // As wide as the menu, which a long item makes wider than the header.
        headerView.frame.size = headerView.fittingSize
        headerView.autoresizingMask = [.width]
        headerItem.view = headerView
        // Each row opens the place that changes it, once the menu is gone.
        header.onRow = { [weak self] row in
            self?.pendingRow = row
            self?.menu.cancelTracking()
        }
        menu.addItem(headerItem)
        // Problems are inserted here, under the header (`refreshProblems`).

        setupItem.action = #selector(setupClicked)
        setupItem.target = self
        setupItem.image = NSImage(systemSymbolName: "checklist", accessibilityDescription: nil)
        setupItem.isHidden = true
        menu.addItem(setupItem)

        dictationItem.action = #selector(dictationClicked)
        dictationItem.target = self
        menu.addItem(dictationItem)

        lastTakeItem.action = #selector(copyLastClicked)
        lastTakeItem.target = self
        lastTakeItem.image = NSImage(systemSymbolName: "text.quote", accessibilityDescription: nil)
        lastTakeItem.isHidden = true
        menu.addItem(lastTakeItem)

        // The model line opens the pane that can do something about it.
        modelLabel.action = #selector(modelClicked)
        modelLabel.target = self
        menu.addItem(modelLabel)

        restartItem.action = #selector(restartClicked)
        restartItem.target = self
        restartItem.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        restartItem.isHidden = true
        menu.addItem(restartItem)

        trialItem.action = #selector(trialClicked)
        trialItem.target = self
        trialItem.image = NSImage(systemSymbolName: "clock", accessibilityDescription: nil)
        trialItem.isHidden = true
        menu.addItem(trialItem)

        updateItem.action = #selector(checkForUpdatesClicked)
        updateItem.target = self

        menu.addItem(.separator())

        // The microphone stays: devices come and go, and picking the wrong
        // one is discovered mid-sentence. Everything set once — the key, the
        // model, how long the mic stays open, startup, updates — is in the
        // window, where there is room to say what it does.
        let deviceItem = NSMenuItem(title: "Microphone", action: nil, keyEquivalent: "")
        deviceItem.submenu = deviceMenu
        menu.addItem(deviceItem)

        // A submenu, so the mic opens only while someone is pointing at the
        // meter — not on every glance at the menu, which would light the
        // recording indicator for nothing.
        let soundCheckItem = NSMenuItem(title: "Mic Check", action: nil, keyEquivalent: "")
        soundCheckItem.submenu = soundCheckMenu
        let meter = NSMenuItem()
        meter.view = soundCheckView
        soundCheckMenu.addItem(meter)
        soundCheckMenu.delegate = self
        menu.addItem(soundCheckItem)

        // Read by each take, so a click applies from the next one.
        previewItem.action = #selector(previewClicked)
        previewItem.target = self
        menu.addItem(previewItem)
        fillersItem.action = #selector(fillersClicked)
        fillersItem.target = self
        menu.addItem(fillersItem)
        writeInItem.submenu = writeInMenu
        menu.addItem(writeInItem)

        stickyHint.isEnabled = false
        menu.addItem(stickyHint)

        menu.addItem(.separator())

        // The recovery path for a take that landed in the wrong window. It is
        // the one thing here that is urgent.
        copyLastItem.action = #selector(copyLastClicked)
        copyLastItem.target = self
        menu.addItem(copyLastItem)

        // Vocabulary from use: the name the model just got wrong, selected
        // where it landed.
        let addSelection = NSMenuItem(
            title: "Add Selection to Vocabulary", action: #selector(addSelectionClicked), keyEquivalent: "")
        addSelection.target = self
        menu.addItem(addSelection)

        menu.addItem(.separator())

        // Still in the menu rather than only in the window: an available
        // update is news, and news belongs where it will be seen.
        menu.addItem(updateItem)

        // The lessons again, for anyone past the welcome or who skipped them.
        let learnItem = NSMenuItem(title: "Learn HoldFn…", action: #selector(learnClicked), keyEquivalent: "")
        learnItem.target = self
        menu.addItem(learnItem)

        let settingsItem = NSMenuItem(
            title: "Settings…", action: #selector(settingsClicked), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quit = NSMenuItem(
            title: "Quit HoldFn",
            action: #selector(quitClicked),
            keyEquivalent: "q"
        )
        quit.target = self
        menu.addItem(quit)

        statusItem?.menu = menu
        menu.delegate = self
        rebuildSubmenus()
        refresh()
        refreshToggles()
        sizeHeader()
    }

    /// The header's view, sized to what it says: its state line takes one
    /// line or two.
    private func sizeHeader(keepingWidth: Bool = true) {
        if let view = headerItem.view { view.frame.size = Self.headerSize(view, keepingWidth: keepingWidth) }
    }

    /// The menu stretches the header to its own width (`autoresizingMask`),
    /// and a refresh while it is open — a download's progress, a flash, a
    /// take starting — keeps that: back at 344 pt, it left a gap at the
    /// right. As the menu opens it asks for 344 again, so a menu a long item
    /// had widened can narrow once the item is gone. Pure, but for the view.
    static func headerSize(_ view: NSView, keepingWidth: Bool) -> NSSize {
        NSSize(
            width: keepingWidth ? max(view.frame.width, MenuHeaderView.width) : MenuHeaderView.width,
            height: view.fittingSize.height)
    }

    // MARK: - What the hub window changes

    /// Read by the settings window. The menu owns this state because the
    /// daemon hands it here at startup; the window borrows it rather than
    /// keeping a second copy that can disagree.
    var current: Settings { settings }

    /// Not private, because the hub window offers the same choices. Each one
    /// writes the config file *and* tells the daemon, which is the part a
    /// window writing straight to Config would miss — the setting would
    /// survive a restart and do nothing until then.
    static var micPresetTitles: [String] { micPresets.map(\.title) }

    /// Which preset the current settings correspond to, or nil for a value
    /// that was typed into the config file by hand.
    var micPresetIndex: Int? {
        Self.micPresets.firstIndex { preset in
            preset.always ? settings.alwaysOn
                : (!settings.alwaysOn && preset.idle == settings.idleSeconds)
        }
    }

    func choose(hotkey key: Hotkey) {
        guard key != settings.hotkey else { return }
        settings.hotkey = key
        // The whole key, not its name: a recorded one may not have a name.
        persist("hotkey", key.stored)
        applyChange()
    }

    /// Record the next key pressed as the push-to-talk key.
    ///
    /// Wired to the live monitor in HoldFn.swift, because the tap that would
    /// hear the key is the daemon's and this window may be in another process.
    /// nil there means recording is not available, and the pane says so
    /// rather than arming a button that can never fire.
    var onRecordHotkey: ((@escaping (HotkeyMonitor.Captured) -> Void) -> Void)?

    var canRecordHotkey: Bool { onRecordHotkey != nil }

    /// Disarms what `onRecordHotkey` armed.
    var onCancelRecordHotkey: (() -> Void)?

    /// `done` gets whatever was pressed, a refused key or a chord too, so the
    /// window can say why it was not taken; only a key that can work becomes
    /// the hotkey.
    /// Wait for one key. `asHotkey`: it becomes the push-to-talk key; off
    /// for a Rephrase, Command or Translate key, which only `done` stores.
    func recordHotkey(asHotkey: Bool = true, _ done: @escaping (HotkeyMonitor.Captured) -> Void) {
        onRecordHotkey? { [weak self] captured in
            var captured = captured
            if asHotkey, case .key(let key) = captured, let self,
                let clash = FunctionKeys.hotkeyClash(key, uses: FunctionKeys.modifiersInUse(hotkey: self.settings.hotkey, pro: Relaunch.runsPro))
            {
                captured = .refused(clash)
            }
            if asHotkey, case .key(let key) = captured, captured.refusal == nil { self?.choose(hotkey: key) }
            done(captured)
        }
    }

    func cancelRecordHotkey() { onCancelRecordHotkey?() }

    /// Sticky hold: on or off, and which key latches.
    ///
    /// Stored even when the feature is not licensed, so the choice is still
    /// there when a licence arrives — a setting that silently resets on
    /// purchase is its own support email.
    func chooseLatch(enabled: Bool, key: String?) {
        persist("sticky_hold", enabled)
        if let key { persist("latch_key", key) }
        applyChange()
    }

    /// Say what latches a take, or say nothing at all when it cannot.
    private func refreshStickyHint() {
        // Pro as this run started, as the latch itself is (`Run.apply`).
        // Sticky Keys makes every take hands-free already.
        guard Relaunch.runsPro, !stickyKeys(), let latch = Config.latch(for: settings.hotkey) else {
            stickyHint.isHidden = true
            return
        }
        stickyHint.isHidden = false
        stickyHint.title = "Hands-free: hold \(settings.hotkey.label), tap \(latch.label)"
    }

    func choose(micPreset index: Int) {
        guard Self.micPresets.indices.contains(index) else { return }
        let preset = Self.micPresets[index]
        settings.alwaysOn = preset.always
        if let idle = preset.idle { settings.idleSeconds = idle }
        persist("mic_always_on", preset.always)
        if let idle = preset.idle { persist("mic_idle", idle) }
        applyChange()
    }

    /// The settings name a model this build lacks, so the one in use stands
    /// in for it (`Run.resolveModel`).
    nonisolated static var storedModelUnknown: Bool {
        Config.string("model").map { ModelRegistry.find($0) == nil } ?? false
    }

    /// `persist` false for the retry of the stand-in for a model the
    /// settings name and this build lacks (`Run.downloadAgain`): the
    /// settings keep naming that one.
    func choose(modelID id: String, persist keep: Bool = true) {
        // The one in use, while the settings name another — the stand-in
        // for one this build lacks: kept, with no reload.
        if keep, model.active == id, model.loading == nil, Config.string("model") != id {
            persist("model", id)
            onModelKept?()
            return
        }
        // The same id again is a retry, when it is not the one serving takes.
        guard model.active != id, model.loading != id, let picked = ModelRegistry.find(id) else { return }
        settings.modelID = id
        if keep { persist("model", id) }
        rebuildSubmenus()
        setModelLoading(picked)
        onModelChange?(picked)
    }

    // MARK: - Submenus

    /// Set by `rebuildSubmenus` from the device list it already enumerates: a
    /// specific microphone is remembered but is not currently connected, so
    /// holdfn is recording through the system default instead. Buried in a
    /// submenu this was easy to miss — a Bluetooth dongle drops off the moment
    /// the headset idles, and the take that follows records the wrong mic, or
    /// nothing at all.
    private var deviceMissing = false

    /// The remembered microphone's name, for saying which one is missing.
    /// Written beside the uid when it is chosen, because an absent device has
    /// no name to look up.
    private var rememberedName: String? {
        settings.deviceUID.flatMap { AudioDevices.find($0)?.name } ?? Config.string("input_device_name")
    }

    private func rebuildSubmenus() {
        // Runs on every menu open and after every change, which is exactly
        // when the hint can have gone stale.
        refreshStickyHint()
        deviceMenu.removeAllItems()
        deviceItems().forEach(deviceMenu.addItem)
        writeInItem.isHidden = !Relaunch.runsPro
        writeInMenu.removeAllItems()
        writeInItems(TranslateSettings.fromFile()).forEach(writeInMenu.addItem)
    }

    /// "As spoken", then the languages, the one in use ticked.
    private func writeInItems(_ settings: TranslateSettings) -> [NSMenuItem] {
        let spoken = NSMenuItem(title: "As Spoken", action: #selector(writeInPicked(_:)), keyEquivalent: "")
        spoken.target = self
        spoken.representedObject = ""
        spoken.state = settings.on ? .off : .on
        let languages = TranslateLanguage.all.map { language in
            let item = NSMenuItem(title: language.name, action: #selector(writeInPicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = language.code
            item.state = settings.on && settings.target == language.code ? .on : .off
            return item
        }
        return [spoken, .separator()] + languages
    }

    /// Read by each take, so the next one is written in it.
    @objc private func writeInPicked(_ sender: NSMenuItem) {
        guard let code = sender.representedObject as? String else { return }
        if code.isEmpty {
            persist(TranslateSettings.onKey, false)
        } else {
            persist(TranslateSettings.targetKey, code)
            persist(TranslateSettings.onKey, true)
        }
        rebuildSubmenus()
    }

    /// The microphones to choose from, enumerated fresh: devices come and go.
    private func deviceItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        let fallback = AudioDevices.defaultInput()?.name
        let systemDefault = NSMenuItem(
            title: fallback.map { "System Default (\($0))" } ?? "System Default",
            action: #selector(devicePicked(_:)), keyEquivalent: "")
        systemDefault.target = self
        systemDefault.representedObject = ""
        systemDefault.state = settings.deviceUID == nil ? .on : .off
        items += [systemDefault, .separator()]
        let available = AudioDevices.inputs()
        for device in available {
            let item = NSMenuItem(
                title: device.name, action: #selector(devicePicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = device.uid
            item.state = device.uid == settings.deviceUID ? .on : .off
            items.append(item)
        }
        // Show a remembered device that is currently absent, rather than
        // silently appearing to fall back to the default forever.
        deviceMissing = settings.deviceUID.map { uid in
            !available.contains { $0.uid == uid }
        } ?? false
        if deviceMissing {
            items.append(.separator())
            // Kept, not a warning: AirPods in their case are simply off.
            let missing = NSMenuItem(
                title: "\(rememberedName ?? "Your chosen microphone") is not connected",
                action: nil, keyEquivalent: "")
            missing.image = NSImage(systemSymbolName: "mic.slash", accessibilityDescription: nil)
            missing.isEnabled = false
            items.append(missing)
            let forget = NSMenuItem(
                title: "Forget It and Use System Default", action: #selector(devicePicked(_:)),
                keyEquivalent: "")
            forget.target = self
            forget.representedObject = ""
            // Beside the warning's icon, one of its own, or it sat indented.
            forget.image = NSImage(systemSymbolName: "arrow.uturn.backward", accessibilityDescription: nil)
            items.append(forget)
        }
        return items
    }

    // MARK: - Actions

    /// Show that an update is waiting. The menu is where it stays visible —
    /// a notification is a moment, this is a state.
    func setUpdateAvailable(_ version: String) {
        updateItem.title = "Update to \(version)…"
    }

    /// The last copy began installing an update that this one is not
    /// (`UpdateAttempt.verdict`). The row stays until it is clicked.
    func setUpdateFailed(_ attempt: UpdateAttempt?) {
        failedUpdate = attempt
        refresh()
    }

    /// Finish Setting Up HoldFn…: the welcome window again, where it was
    /// left. Set by the daemon; nil keeps the item hidden.
    var onFinishSetup: (() -> Void)?

    /// The item shows while the welcome window has not been finished and is
    /// not on screen. Read as the menu opens.
    private func refreshSetupItem() {
        setupItem.isHidden = onFinishSetup == nil || !OnboardingWindowController.isNeeded
            || OnboardingWindowController.shared.isShowing
    }

    @objc private func setupClicked() {
        onFinishSetup?()
    }

    /// Learn HoldFn…: the lessons alone. Set by the daemon.
    var onLearn: (() -> Void)?

    @objc private func learnClicked() {
        onLearn?()
    }

    /// HoldFn opened again while it runs: from Finder or the Dock, which
    /// Launch Services hands to this copy as a reopen event, or as a second
    /// copy, which says so and quits (`Reopen`). Either way someone is
    /// looking for it, and the menu-bar icon is easy to miss: the welcome
    /// window if that is up, Settings otherwise.
    func reopen() {
        if OnboardingWindowController.shared.isShowing {
            OnboardingWindowController.shared.bringForward()
        } else {
            openHub(nil)
        }
    }

    /// The reopen event. Installed by `LaunchLink.listen`.
    @objc func handleReopenEvent(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        reopen()
    }

    /// Why the hotkey cannot work, when it cannot.
    enum Blocked {
        case inputMonitoring
        case accessibility
        /// Not a hotkey problem, which is why it went unnoticed: the key
        /// fires, the overlay appears, the mic yields nothing, and holdfn
        /// looks like it is listening while recording silence.
        case microphone

        /// The doctor check this is, whose app wording the menu uses.
        var checkName: String {
            switch self {
            case .inputMonitoring: return "input monitoring"
            case .accessibility: return "accessibility"
            case .microphone: return "microphone"
            }
        }

        var label: String { DoctorReport.appWording(checkName)?.title ?? checkName }

        /// Deep link straight to the relevant Privacy & Security pane.
        var settingsURL: URL {
            switch self {
            case .inputMonitoring:
                return URL(
                    string:
                        "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
                )!
            case .accessibility:
                return URL(
                    string:
                        "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                )!
            case .microphone:
                return URL(
                    string:
                        "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
                )!
            }
        }
    }

    /// Report that the hotkey could not be registered. holdfn keeps running so
    /// the reason is visible in the menu bar instead of only in a log file.
    func setBlocked(_ reason: Blocked) {
        blocked = reason
        refresh()
    }

    /// macOS does not tell an app when a permission is granted, so poll after
    /// sending someone to Settings. Give up after a minute — if they did not
    /// grant it, the next menu open will check again anyway.
    private func startRecheckPolling() {
        recheckTimer?.invalidate()
        let deadline = Date().addingTimeInterval(60)
        // Stop via the stored reference rather than the closure's `timer`
        // argument, which cannot cross into the main-actor body.
        recheckTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.recheckNow() || Date() > deadline {
                    self.recheckTimer?.invalidate()
                    self.recheckTimer = nil
                    self.refreshStateLabel()
                }
            }
        }
        recheckTimer?.tolerance = 0.1
        refreshStateLabel()
    }

    /// Retry the hotkey if the permission it needs now looks granted.
    @discardableResult
    func recheckNow() -> Bool {
        guard let blocked else { return true }
        switch blocked {
        case .microphone:
            // Nothing to restart: the event tap is unaffected by the
            // microphone grant, unlike the two below which need it recreated.
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
                return false
            }
            clearBlocked()
            return true
        case .inputMonitoring, .accessibility:
            let granted =
                blocked == .inputMonitoring
                ? IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
                : AXIsProcessTrusted()
            guard granted, onRecheck?() == true else { return false }
            clearBlocked()
            return true
        }
    }

    /// Drop the problem once the hotkey is live.
    func clearBlocked() {
        guard blocked != nil else { return }
        blocked = nil
        recheckTimer?.invalidate()
        recheckTimer = nil
        refresh()
    }

    /// Show that a model is being loaded. Also the first-run state: the
    /// initial download is several hundred megabytes and the menu bar is the
    /// only place a user can see it is happening at all. "Downloading" only
    /// when the weights are not on disk: no percentage, because the loaders
    /// report none and an invented one is worse than an honest ellipsis.
    /// Counts model loads begun. A load keeps the count it started with
    /// and reports its result only while that is still the count: one
    /// begun since — the latest pick — owns the model line, even when it
    /// is the same model picked again.
    private(set) var modelLoad = 0

    func setModelLoading(_ loading: TranscriptionModel) {
        modelLoad += 1
        model.loading = loading.id
        model.downloading = loading.weightsURL != nil && !loading.isDownloaded
        watchDownload(loading)
        refreshModelLabel()
        refreshStateLabel()
        refreshGlyph()
    }

    /// How much of the weights has arrived, once a second while `loading`
    /// loads — in common modes, so it moves while the menu is open. A load
    /// that finds weights arriving is a download, whatever it began as.
    private func watchDownload(_ loading: TranscriptionModel?) {
        downloadTimer?.invalidate()
        downloadTimer = nil
        model.downloadFraction = nil
        guard let loading, loading.weightsURL != nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.downloadTicked(loading) }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        downloadTimer = timer
        downloadTicked(loading)
    }

    private func downloadTicked(_ loading: TranscriptionModel) {
        let fraction = loading.downloadedFraction
        let was = model.downloadFraction
        guard fraction != was else { return }
        model.downloadFraction = fraction
        // Arrived, and now being loaded: "Loading…" from here.
        if fraction != nil { model.downloading = true } else if was != nil { model.downloading = false }
        refreshModelLabel()
        refreshStateLabel()
    }

    /// Called by the daemon once a model load finished. `modelID` is the model
    /// serving takes afterwards — on a failed swap, the one that was already
    /// in use — and `failure` says why the attempt did not work.
    /// `attempted` names the model the failure is about, when the caller
    /// knows it: `model.loading` may already be another pick's.
    func setModel(_ modelID: String, failure: String? = nil, attempted: String? = nil) {
        let attempted = attempted ?? model.loading ?? modelID
        settings.modelID = modelID
        model.loading = nil
        model.downloading = false
        watchDownload(nil)
        if let failure {
            let name = ModelRegistry.find(attempted)?.displayName ?? attempted
            model.failed = attempted
            model.failure = "\(name) could not load: \(failure)"
            // `active` is left alone: a failed swap keeps the engine that
            // works, and a failed first load has none, which nil says. The
            // file follows the engine in use, so the next launch does not
            // start on the one that just failed.
            if attempted != modelID { persist("model", modelID) }
        } else {
            model.active = modelID
            model.failed = nil
            model.failure = nil
        }
        rebuildSubmenus()
        refresh()
    }

    private func refreshModelLabel() {
        func name(_ id: String) -> String { ModelRegistry.find(id)?.displayName ?? id }
        let row = HeaderLine.modelRow(
            active: model.active, loading: model.loading, failed: model.failed, chosen: settings.modelID,
            downloading: model.downloading, fraction: model.downloadFraction)
        header.model = name(row.id)
        header.modelNote = row.note
        modelLabel.isHidden = false
        // An icon, as every item beside it has: without one it sat indented
        // over the empty column, on every first run.
        let symbol: String
        if let loading = model.loading {
            let size = ModelRegistry.find(loading).map { ModelStatus.size($0) } ?? ""
            symbol = model.downloading ? "arrow.down.circle" : "hourglass"
            modelLabel.title = !model.downloading ? "Model: loading \(name(loading))…"
                : model.downloadFraction.map { "Model: downloading \(name(loading)) · \(ModelStatus.percent($0)) of \(size)" }
                ?? "Model: downloading \(name(loading)) (\(size))…"
        } else if let failed = model.failed {
            // Lasting, until a load works: the line someone opens the menu
            // to read an hour later must still say it.
            symbol = "exclamationmark.triangle.fill"
            modelLabel.title = model.active.map { "Model: \(name($0)) · \(name(failed)) did not load" }
                ?? "Model: \(name(failed)) did not load"
        } else {
            // Steady: the header has it, and there is nothing to fix.
            modelLabel.isHidden = true
            return
        }
        modelLabel.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }

    @objc private func devicePicked(_ sender: NSMenuItem) {
        guard let uid = sender.representedObject as? String else { return }
        if uid.isEmpty {
            settings.deviceUID = nil
            persist("input_device", nil)
            persist("input_device_name", nil)
        } else {
            guard let device = AudioDevices.find(uid) else { return }
            settings.deviceUID = device.uid
            // Store the uid: names are not unique and change with the port.
            // The name goes beside it, for saying which one is missing.
            persist("input_device", device.uid)
            persist("input_device_name", device.name)
        }
        applyChange()
    }

    @objc private func settingsClicked() {
        openHub(nil)
    }

    @objc private func modelClicked() {
        openHub(.model)
    }

    @objc private func trialClicked() {
        openHub(.licence)
    }

    @objc private func restartClicked() {
        if !Relaunch.restart() { flash(Relaunch.restartFailed, for: 30) }
    }

    /// Settings, on `pane` when given, on the pane open last otherwise.
    func openHub(_ pane: HubView.Pane?) {
        let hub = HubWindowController.shared
        hub.menuBar = self
        // Same exit as the menu's own Quit, so ⌘Q in the window and Quit
        // HoldFn in the menu cannot come to mean different things.
        hub.onQuit = { NSApp.terminate(nil) }
        hub.show(pane: pane)
    }

    /// holdfn://licence, from the thank-you page after buying. Installed by
    /// `LaunchLink.listen`.
    @objc func handleURLEvent(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        guard let url = LaunchLink.url(of: event), LicenceLink.matches(url) else { return }
        openLicenceFromLink()
    }

    /// The Licence pane, looking once for the key the person has just copied.
    func openLicenceFromLink() {
        ClipboardKey.requested = true
        openHub(.licence)
    }

    /// Mic Check, dropped from the menu-bar icon on its own: the action a
    /// failed take's notification and menu row offer.
    ///
    /// The meter is lent to a menu of its own and that menu clicked open from
    /// the icon, so it hangs where the menu does. `NSMenu.popUp` placed it by
    /// the pointer instead, in a corner of the screen, wherever that was.
    func openMicCheck() {
        // After the menu that asked has finished closing.
        DispatchQueue.main.async { [self] in
            guard let statusItem, let button = statusItem.button, let meter = soundCheckMenu.items.first
            else { return }
            let popup = NSMenu()
            popup.delegate = self
            popup.autoenablesItems = false
            soundCheckMenu.removeItem(meter)
            popup.addItem(meter)
            // The choice beside the check: a microphone that hears nothing
            // is most often the wrong one.
            popup.addItem(.separator())
            deviceItems().forEach(popup.addItem)
            micCheckPopup = popup
            statusItem.menu = popup
            button.performClick(nil)  // tracks until the menu closes
            statusItem.menu = menu
            popup.removeItem(meter)
            soundCheckMenu.addItem(meter)
            micCheckPopup = nil
        }
    }

    @objc private func copyLastClicked() {
        guard let text = TranscriptRecall.load() else {
            notice("No transcript stored yet")
            return
        }
        notice(LastTakeRow.copyNotice(copied: TranscriptRecall.copy(text, recovery: false)))
    }

    /// Shows a short line in the pill (`RecordingOverlay.showNotice`), set
    /// by the daemon. The menu that was clicked has closed by now, so a
    /// confirmation there is read by nobody.
    var onNotice: ((String) -> Void)?

    func notice(_ text: String) {
        if let onNotice { return onNotice(text) }
        // No pill at all (`--no-overlay`): the state line is read by nobody
        // now the menu has closed, so a notification says it as well.
        flash(text, for: 4)
        notifyUser(title: "HoldFn", body: text)
    }

    @objc private func addSelectionClicked() {
        VocabularyAddition.addSelection { [weak self] said in self?.notice(said) }
    }

    /// The last take's row and the copy command follow what is stored.
    func refreshLastTake(_ stored: String? = TranscriptRecall.load()) {
        copyLastItem.isEnabled = stored != nil
        lastTakeItem.isHidden = stored == nil
        guard let stored else { return }
        lastTakeItem.title = LastTakeRow.title(stored)
        lastTakeItem.subtitle = LastTakeRow.subtitle(LastTake.outcome)
    }

    @objc private func checkForUpdatesClicked() {
        Updater.shared.checkForUpdates()
    }

    @objc private func previewClicked() {
        persist("preview", !(Config.bool("preview") ?? true))
        refreshToggles()
    }

    @objc private func fillersClicked() {
        persist("keep_fillers", !(Config.bool("keep_fillers") ?? false))
        refreshToggles()
    }

    /// Pro as this run started, as each take reads these settings; the
    /// file says on or off.
    private func refreshToggles() {
        let pro = Relaunch.runsPro
        let later = Relaunch.proChanged && LicenceStore.allowsPro
        show(MenuToggle.preview(pro: pro, proAfterRestart: later,
                                overlay: Config.bool("overlay") ?? true, on: Config.bool("preview") ?? true),
             in: previewItem)
        show(MenuToggle.fillers(pro: pro, proAfterRestart: later, on: !(Config.bool("keep_fillers") ?? false)),
             in: fillersItem)
    }

    private func show(_ toggle: MenuToggle, in item: NSMenuItem) {
        item.state = toggle.on ? .on : .off
        item.isEnabled = toggle.enabled
        item.subtitle = toggle.note
    }

    /// The place a header row stands for.
    private func open(_ row: MenuHeaderRow) {
        switch row {
        case .key: openHub(.dictation)
        case .microphone: openMicCheck()
        case .model: openHub(.model)
        }
    }

    /// The minute check's look at "Press 🌐 key to": a problem row while it
    /// does something besides letting Fn dictate.
    func refreshFnUsage() {
        let usage = DoctorReport.fnUsage()
        guard usage != fnUsage else { return }
        fnUsage = usage
        refresh()
    }

    private func persist(_ key: String, _ value: Any?) {
        do {
            if let value {
                try Config.set(key, to: value)
            } else {
                try Config.remove(key)
            }
        } catch {
            FileHandle.standardError.write(Data("could not save \(key): \(error)\n".utf8))
            // The menu has closed: said in the pill, as Copy Last Transcript is.
            notice(error.localizedDescription)
        }
    }

    private func applyChange() {
        rebuildSubmenus()
        refresh()
        onApply?(settings)
    }

    // MARK: - State line, problems, glyph

    /// Everything that depends on state, in one place, so no caller can
    /// update the glyph and forget the line under it.
    private func refresh() {
        // Problems first: the state line says when one stops dictation.
        let stored = storedLicence()
        refreshProblems(licence: stored.record)
        refreshStateLabel()
        refreshModelLabel()
        refreshGlyph()
        refreshTrialItem(stored)
        refreshHeaderSettings()
        restartItem.isHidden = !(Relaunch.proChanged && LicenceStore.allowsPro)
        restartItem.title = Relaunch.canRestart ? "Restart HoldFn to Turn On Pro" : "Quit HoldFn to Turn On Pro"
    }

    /// The key and the microphone, as the header shows them.
    private func refreshHeaderSettings() {
        header.key = settings.hotkey.label.prefix(1).uppercased() + settings.hotkey.label.dropFirst()
        // The system default by its name: "System default" says nothing
        // about which microphone is listening.
        header.microphone = settings.deviceUID == nil ? AudioDevices.defaultInput()?.name ?? "System default"
            : rememberedName ?? "Chosen microphone"
        header.microphoneNote = settings.deviceUID != nil && deviceMissing ? MicrophoneNote.missing : nil
    }

    private func refreshTrialItem(_ stored: (record: LicenceRecord?, trialStarted: Date?)) {
        let now = Date()
        let row = TrialReminder.menuRow(
            Entitlement.resolve(record: stored.record, trialStarted: stored.trialStarted, now: now),
            trialStarted: stored.trialStarted, hasLicence: stored.record != nil, now: now)
        trialItem.isHidden = row == nil
        trialItem.title = row?.title ?? ""
        trialItem.subtitle = row?.detail
    }

    /// Put `text` on the state line until `seconds` have passed. Reopening the
    /// menu, or the take that caused it ending, leaves it there until then.
    private func flash(_ text: String, for seconds: TimeInterval) {
        message.show(text, for: seconds)
        refreshStateLabel()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.05) { [weak self] in
            self?.refreshStateLabel()
        }
    }

    private func refreshStateLabel() {
        let line = HeaderLine.line(
            key: settings.hotkey.label, recording: isRecording, transcribing: isTranscribing,
            handsFree: isHandsFree, message: message.current(), waitingForPermission: recheckTimer != nil,
            blocker: shownProblems.first(where: \.blocksDictation)?.title, model: headerModel, sticky: stickyKeys())
        header.state = line.text
        header.attention = line.attention
        // Not drawn — the view is — but what VoiceOver and type-select find
        // for the item, which was otherwise "NSMenuItem".
        headerItem.title = "HoldFn, " + HeaderLine.spoken(line.text)
        refreshDictationItem()
        sizeHeader()
    }

    /// The model, as far as the state line is concerned: only its absence.
    private var headerModel: HeaderLine.Model {
        guard model.active == nil else { return .ready }
        if model.loading != nil { return model.downloading ? .downloading(model.downloadFraction) : .loading }
        return model.failure != nil ? .failed : .ready
    }

    /// What is wrong, in fixing order.
    private func problems(licence: LicenceRecord?) -> [MenuProblem] {
        var found: [MenuProblem] = []
        if let blocked, let wording = DoctorReport.appWording(blocked.checkName) {
            found.append(MenuProblem(
                id: "doctor.\(blocked.checkName)", title: wording.title, detail: wording.detail,
                action: .permission(blocked)))
        }
        found += healthProblems.map(MenuProblem.init(health:))
        if deviceMissing {
            let fallback = AudioDevices.defaultInput()?.name ?? "the system default"
            found.append(MenuProblem(
                id: MenuProblem.micMissing, title: "\(rememberedName ?? "Your chosen microphone") is not connected",
                detail: "Recording through \(fallback) until it is back.", action: .micCheck))
        }
        if let fn = MenuProblem.fnUsage(hotkey: settings.hotkey, usage: fnUsage) { found.append(fn) }
        if let row = LicenceStore.licenceProblem(for: licence) {
            found.append(MenuProblem(id: row.id, title: row.title, detail: row.detail, action: .hub(.licence)))
        }
        if let failedUpdate { found.append(.failedUpdate(failedUpdate)) }
        return MenuProblem.ordered(found)
    }

    private func refreshProblems(licence: LicenceRecord?) {
        for item in problemItems { menu.removeItem(item) }
        problemItems = []
        shownProblems = problems(licence: licence)
        let current = shownProblems
        guard !current.isEmpty else { return }
        for problem in current {
            let item = NSMenuItem(title: problem.title, action: #selector(problemClicked(_:)), keyEquivalent: "")
            item.target = self
            item.subtitle = problem.detail
            item.image = NSImage(
                systemSymbolName: problem.symbol, accessibilityDescription: problem.quiet ? nil : "Problem")
            item.representedObject = problem.action
            item.toolTip = problem.detail
            problemItems.append(item)
        }
        problemItems.append(.separator())
        for (offset, item) in problemItems.enumerated() { menu.insertItem(item, at: 1 + offset) }
    }

    @objc private func problemClicked(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? MenuProblem.Action else { return }
        switch action {
        case .permission(let blocked):
            NSWorkspace.shared.open(blocked.settingsURL)
            if self.blocked == blocked { startRecheckPolling() }
        case .micCheck:
            openMicCheck()
        case .secureInput:
            // The app holding it, brought forward, is where the focused
            // password field can be clicked away from.
            if let pid = SecureInput.holderPID() {
                NSRunningApplication(processIdentifier: pid)?.activate()
            }
        case .hub(let pane):
            openHub(pane)
        case .keyboardSettings:
            NSWorkspace.shared.open(MenuProblem.keyboardSettings)
        case .failedUpdate:
            takeFailedUpdate()
        }
    }

    /// The failed update's download, from its row or its notification. Gone
    /// once taken: the download is in hand, and the next check offers the
    /// update again in any case. Only over https: the URL comes from a file
    /// in Caches.
    func takeFailedUpdate() {
        if let url = failedUpdate?.download ?? UpdateAttempt.read()?.download, url.scheme?.lowercased() == "https" {
            NSWorkspace.shared.open(url)
        } else {
            Updater.shared.checkForUpdates()
        }
        UpdateAttempt.clear()
        setUpdateFailed(nil)
    }

    func setRecording(_ recording: Bool) {
        isRecording = recording
        isTranscribing = false
        isHandsFree = false
        refreshStateLabel()
        refreshGlyph()
    }

    func setTranscribing() {
        isTranscribing = true
        refreshStateLabel()
        refreshGlyph()
    }

    /// The latch locked the take open: the key can be let go.
    func setHandsFree() {
        isHandsFree = true
        refreshStateLabel()
        refreshGlyph()
    }

    /// What Health says is wrong, kept in the menu and the glyph until it
    /// clears — a notification is a moment, this is a state.
    func setHealthProblems(_ problems: [Health.Problem]) {
        healthProblems = problems
        refresh()
    }

    /// A present-but-silent input passes every permission check; the menu is
    /// where people look first when takes come back empty, so name the device
    /// there, for six seconds.
    func setMicSilence(_ deviceName: String) {
        flash(HeaderLine.silence(device: deviceName), for: 6)
    }

    /// The menu-bar glyph, by shape and weight rather than colour
    /// (Branding/brand.md). A take outranks a problem, and a problem a model
    /// that is still loading. The tooltip and VoiceOver name the problem.
    private func refreshGlyph() {
        let state = glyphState
        let image = BrandMark.glyphImage(state)
        let description = Self.glyphDescription(state, problems: shownProblems.filter { !$0.quiet }.map(\.title))
        image.accessibilityDescription = description
        statusItem?.button?.image = image
        statusItem?.button?.toolTip = description
    }

    @objc private func dictationClicked() {
        guard !DictationItem.stops(recording: isRecording, transcribing: isTranscribing) else {
            onDictation?(false)
            return
        }
        // A status menu leaves the app in front where it was, and a take
        // types into the app in front as it begins (`FocusTarget`). Should
        // HoldFn have come forward meanwhile, that app goes back first.
        let me = NSRunningApplication.current.processIdentifier
        guard let before = frontBeforeMenu, before.processIdentifier != me, !before.isTerminated,
            NSWorkspace.shared.frontmostApplication?.processIdentifier == me
        else { return startDictation(once: nil) }
        before.activate()
        startDictation(once: before)
    }

    /// Start the take once `app` is in front, or after half a second anyway.
    private func startDictation(once app: NSRunningApplication?, tries: Int = 10) {
        guard let app, tries > 0, NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier
        else {
            onDictation?(true)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.startDictation(once: app, tries: tries - 1)
        }
    }

    /// The title follows the take; starting waits for what stops dictation
    /// to be fixed, and says what that is.
    private func refreshDictationItem() {
        let item = DictationItem.state(
            recording: isRecording, transcribing: isTranscribing,
            blocker: shownProblems.first(where: \.blocksMenuDictation)?.title)
        dictationItem.title = item.title
        dictationItem.isEnabled = item.enabled && onDictation != nil
        dictationItem.subtitle = item.note
        // The menu lines its title up with the last transcript's beside it,
        // icon or not: without one of its own it sat indented over nothing.
        dictationItem.image = NSImage(
            systemSymbolName: item.title == "Stop Dictation" ? "stop.circle" : "mic", accessibilityDescription: nil)
    }

    /// What the glyph shows. A quiet row (`MenuProblem.quiet`) is no badge.
    var glyphState: BrandMark.State {
        isTranscribing ? .transcribing
            : isRecording ? (isHandsFree ? .handsFree : .listening)
            : shownProblems.contains { !$0.quiet } ? .attention
            : model.loading != nil ? .loading
            : .idle
    }

    /// The glyph's tooltip and VoiceOver name: what it shows. During a take
    /// that is the take — it used to say "needs attention" over a glyph
    /// that was listening. Pure.
    nonisolated static func glyphDescription(_ state: BrandMark.State, problems: [String]) -> String {
        guard state == .attention, let first = problems.first else {
            return state == .idle ? "HoldFn" : "HoldFn, \(state.name)"
        }
        return "HoldFn, needs attention: \(first)" + (problems.count > 1 ? " (+\(problems.count - 1) more)" : "")
    }

    @objc private func quitClicked() {
        NSApp.terminate(nil)
    }

    // MARK: - Mic Check

    private func startSoundCheck() {
        soundCheckView.reset()
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .denied, .restricted:
            // Opening it anyway would show a flat bar, which reads as a dead mic.
            soundCheckView.setLabel(Blocked.microphone.label, row: 0)
            return
        default:
            break
        }
        do {
            let name = try onSoundCheckStart?() ?? "microphone"
            soundCheckView.setLabel("Listening on \(name)", row: 0)
        } catch {
            soundCheckView.setLabel("Could not open the microphone", row: 0)
            return
        }
        // Common modes: a menu being tracked runs the loop in event-tracking
        // mode, where a default-mode timer never fires.
        let timer = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.soundCheckView.setLevel(self.soundCheckLevel?(), row: 0)
            }
        }
        timer.tolerance = 0.005
        RunLoop.main.add(timer, forMode: .common)
        soundCheckTimer = timer
    }

    private func stopSoundCheck() {
        let wasRunning = soundCheckTimer != nil
        soundCheckTimer?.invalidate()
        soundCheckTimer = nil
        if wasRunning { onSoundCheckStop?() }
    }
}

extension MenuBarController: NSMenuDelegate {
    /// Someone opening the menu after granting a permission should see the
    /// warning gone, without waiting for a poll or restarting holdfn.
    func menuWillOpen(_ menu: NSMenu) {
        if menu === soundCheckMenu || menu === micCheckPopup {
            startSoundCheck()
            return
        }
        if menu === self.menu { frontBeforeMenu = NSWorkspace.shared.frontmostApplication }
        refreshSetupItem()
        recheckNow()
        fnUsage = DoctorReport.fnUsage()
        refreshToggles()
        // Devices come and go while the menu is closed, so the list and the
        // "not connected" warning are only true at the moment they are built.
        // Without this, `recheckNow` returns early whenever nothing is blocked
        // and the menu shows whatever was true when it was last rebuilt —
        // which is what made the comment above the device list a lie. The
        // state line keeps an unexpired message (`MessageSlot`).
        rebuildSubmenus()
        refresh()
        refreshLastTake()
        sizeHeader(keepingWidth: false)
    }

    /// The meter stops reading — and a mic it opened closes — the moment the
    /// submenu does.
    func menuDidClose(_ menu: NSMenu) {
        if menu === soundCheckMenu || menu === micCheckPopup { stopSoundCheck() }
        // After the close, so Mic Check can drop from the icon in its place.
        if menu === self.menu, let row = pendingRow {
            pendingRow = nil
            DispatchQueue.main.async { [weak self] in self?.open(row) }
        }
    }
}

/// One thing that is wrong, as the menu shows it: a sentence, the detail
/// under it, and what clicking it does.
struct MenuProblem: Equatable {
    enum Action: Equatable {
        case permission(MenuBarController.Blocked)
        case micCheck
        case secureInput
        case hub(HubView.Pane)
        case keyboardSettings
        /// An update that did not install: its download.
        case failedUpdate
    }

    /// "HoldFn couldn't install 1.2.18", and how to get it anyway. Pure.
    static func failedUpdate(_ attempt: UpdateAttempt) -> MenuProblem {
        MenuProblem(
            id: "update.failed", title: attempt.title,
            detail: attempt.download == nil
                ? "Something on this Mac stopped the update. Click to try again."
                : "Something on this Mac stopped the update. Click to download it, then drag HoldFn into Applications.",
            action: .failedUpdate)
    }

    static let keyboardSettings = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!

    /// "Press 🌐 key to" set to anything but Do Nothing while Fn is the
    /// push-to-talk key: every take also opens emoji or switches the input
    /// source. Skipped in the welcome window, this is where it is said. Pure.
    static func fnUsage(hotkey: Hotkey, usage: Int?) -> MenuProblem? {
        guard hotkey.flag.contains(.maskSecondaryFn), let title = DoctorReport.fnConflict(usage) else { return nil }
        return MenuProblem(
            id: "fn.usage", title: title,
            detail: "Set “Press 🌐 key to” to Do Nothing in Keyboard settings, so holding Fn only dictates.",
            action: .keyboardSettings)
    }

    /// Worth a row, not a warning: no badge on the glyph, no triangle. A
    /// chosen microphone that is off — AirPods in their case — while the
    /// system default records, and a stored model this build doesn't know,
    /// stood in for by the recommended one. A take that fails still badges.
    var quiet: Bool { [Self.micMissing, Health.modelUnknownID].contains(id) }

    static let micMissing = "mic.missing"

    var symbol: String {
        !quiet ? "exclamationmark.triangle.fill" : id == Self.micMissing ? "mic.slash" : "info.circle"
    }

    /// Dictation cannot work until it is fixed: a permission, or another
    /// app holding secure input.
    var blocksDictation: Bool {
        switch action {
        case .permission, .secureInput: return true
        case .micCheck, .hub, .keyboardSettings, .failedUpdate: return false
        }
    }

    /// What stops Start Dictation in the menu: the same, but for Input
    /// Monitoring. A take started there needs no key heard, and the item is
    /// there for anyone who cannot use the key.
    var blocksMenuDictation: Bool {
        blocksDictation && action != .permission(.inputMonitoring)
    }

    let id: String
    let title: String
    let detail: String?
    let action: Action

    init(id: String, title: String, detail: String?, action: Action) {
        self.id = id
        // Sentence case: whatever raised it, the row starts with a capital.
        self.title = title.prefix(1).uppercased() + title.dropFirst()
        self.detail = detail
        self.action = action
    }

    init(health problem: Health.Problem) {
        let blocked: [String: MenuBarController.Blocked] = [
            "doctor.microphone": .microphone, "doctor.accessibility": .accessibility,
            "doctor.input monitoring": .inputMonitoring,
        ]
        // A take that hit secure input and the minute check that found it
        // are one problem, and get one row.
        let secure = ["doctor.secure input", "take.secureInput"].contains(problem.id)
        let action: Action =
            blocked[problem.id].map { .permission($0) }
            ?? (secure ? .secureInput
                : Health.category(for: problem.id) != nil ? .micCheck
                : problem.id == Health.modelUnknownID ? .hub(.model) : .hub(.general))
        self.init(
            id: secure ? "secure input" : problem.id, title: problem.text, detail: problem.detail,
            action: action)
    }

    /// What has to be fixed before anything else can work comes first: a
    /// permission, then a failing take, then secure input, then the rest.
    /// Within a rank, oldest first. One row per id, the first one kept.
    var rank: Int {
        switch action {
        case .permission: return 0
        case .micCheck where id.hasPrefix("take."): return 1
        case .secureInput: return 2
        case .micCheck, .keyboardSettings: return 3
        case .hub, .failedUpdate: return 4
        }
    }

    static func ordered(_ problems: [MenuProblem]) -> [MenuProblem] {
        var seen = Set<String>()
        let unique = problems.filter { seen.insert($0.id).inserted }
        return unique.enumerated()
            .sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }
            .map(\.element)
    }
}

/// The state line's short-lived message: one at a time, gone at its time.
struct MessageSlot {
    private var text: String?
    private var until = Date.distantPast

    mutating func show(_ text: String, for seconds: TimeInterval, now: Date = Date()) {
        self.text = text
        until = now.addingTimeInterval(seconds)
    }

    func current(now: Date = Date()) -> String? {
        now < until ? text : nil
    }
}

/// The speech model as the menu and the Model pane show it.
@MainActor
@Observable
final class ModelStatus {
    /// Serving takes. nil until the first load has finished, and after it failed.
    var active: String?
    /// Being loaded, in the background, while `active` keeps working.
    var loading: String?
    /// The weights are being fetched, not just read from disk.
    var downloading = false
    /// The model whose load did not work, until one does.
    var failed: String?
    /// What went wrong with it, for the Model pane.
    var failure: String?
    /// How much of the loading model's weights has arrived, while they do
    /// (`TranscriptionModel.downloadedFraction`).
    var downloadFraction: Double?

    /// "42%", as the pill, the menu and the Model pane all say it. Never
    /// 100% before the load says it is done, never below 0%, and 0% for a
    /// fraction that is no number, which `Int` would trap on.
    nonisolated static func percent(_ fraction: Double) -> String {
        guard fraction.isFinite else { return "0%" }
        return "\(Int(min(max(fraction, 0), 0.99) * 100))%"
    }

    nonisolated static func size(_ model: TranscriptionModel) -> String { sizeLabel(model.sizeMB) }

    /// "483 MB" / "1.6 GB": one model's registry size, or a clear's total.
    nonisolated static func sizeLabel(_ megabytes: Int) -> String {
        megabytes >= 1000
            ? String(format: "%.1f GB", Double(megabytes) / 1000)
            : "\(megabytes) MB"
    }
}

extension LatchKey {
    /// "Shift", as on the key.
    var label: String { name.capitalized }
}
