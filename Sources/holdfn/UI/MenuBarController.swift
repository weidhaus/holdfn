import AVFoundation
import AppKit
import ApplicationServices
import IOKit.hid

/// Status bar item in the top-right of the menu bar. Shows recording state at
/// a glance and provides the only persistent control surface for the daemon
/// (since we run as `.accessory` — no dock icon, no main window).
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

    private let statusItem: NSStatusItem
    private let stateLabel: NSMenuItem
    private let modelLabel: NSMenuItem
    private let updateItem: NSMenuItem
    /// Names the sticky-hold combination. Not a control — the place it is set
    /// is the window — but the shortcut is unguessable without being told,
    /// which is how this feature shipped for months with nobody using it.
    private let stickyHint = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    /// Says the offline grace window is running out, while there is still time
    /// to do something about it. Hidden until it is — see
    /// `LicenceStore.offlineWarning`. In the menu rather than only in the
    /// licence pane because somebody whose Mac has been off the network for
    /// three weeks has no reason to open the pane, and the alternative is Pro
    /// going off with nothing having said it was going to.
    private let licenceHint = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private var settings: Settings
    private var isRecording = false
    /// What the glyph shows besides recording (`refreshGlyph`).
    private var isTranscribing = false
    private var isHandsFree = false
    private var isLoadingModel = false
    private var blocked: Blocked?
    private var healthProblem: String?
    private var fixItem: NSMenuItem?
    private var recheckTimer: Timer?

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
    private let soundCheckView = SoundCheckView(rows: 1)
    private var soundCheckTimer: Timer?

    /// Idle presets offered in the menu, in seconds. `nil` means always on.
    private static let micPresets: [(title: String, idle: Double?, always: Bool)] = [
        ("Only during a take", 0, false),
        ("30 seconds after", 30, false),
        ("2 minutes after", 120, false),
        ("Always on (indicator stays lit)", nil, true),
    ]

    init(settings: Settings) {
        self.settings = settings
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        let menu = NSMenu()
        menu.autoenablesItems = false

        stateLabel = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        stateLabel.isEnabled = false
        menu.addItem(stateLabel)

        modelLabel = NSMenuItem(title: "", action: nil, keyEquivalent: "")

        updateItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        updateItem.isHidden = true

        // Every stored property is set; the menu items below take `self` as
        // their target, which is only legal once super.init has run.
        super.init()

        modelLabel.isEnabled = false
        menu.addItem(modelLabel)

        licenceHint.isEnabled = false
        licenceHint.isHidden = true
        menu.addItem(licenceHint)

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

        stickyHint.isEnabled = false
        menu.addItem(stickyHint)

        menu.addItem(.separator())

        // The recovery path for a take that landed in the wrong window. It is
        // the one thing here that is urgent.
        let copyLast = NSMenuItem(
            title: "Copy Last Transcript", action: #selector(copyLastClicked), keyEquivalent: "")
        copyLast.target = self
        menu.addItem(copyLast)

        menu.addItem(.separator())

        // Still in the menu rather than only in the window: an available
        // update is news, and news belongs where it will be seen.
        menu.addItem(updateItem)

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

        statusItem.menu = menu
        menu.delegate = self
        refreshGlyph()
        rebuildSubmenus()
        refreshStateLabel()
        refreshModelLabel()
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
    var onRecordHotkey: ((@escaping (Hotkey) -> Void) -> Void)?

    var canRecordHotkey: Bool { onRecordHotkey != nil }

    func recordHotkey(_ done: @escaping (Hotkey) -> Void) {
        onRecordHotkey? { [weak self] key in
            self?.choose(hotkey: key)
            done(key)
        }
    }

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
        guard LicenceStore.allowsPro, let latch = Config.latch(for: settings.hotkey) else {
            stickyHint.isHidden = true
            return
        }
        stickyHint.isHidden = false
        stickyHint.title = "Hold \(settings.hotkey.name) + \(latch.name) to keep talking"
    }

    /// Say the grace window is nearly up, or say nothing.
    private func refreshLicenceHint() {
        guard let warning = LicenceStore.offlineWarning() else {
            licenceHint.isHidden = true
            return
        }
        licenceHint.isHidden = false
        licenceHint.title = "⚠ \(warning)"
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

    func choose(modelID id: String) {
        guard id != settings.modelID, let model = ModelRegistry.find(id) else { return }
        settings.modelID = id
        persist("model", id)
        rebuildSubmenus()
        setModelLoading(model.displayName)
        onModelChange?(model)
    }

    // MARK: - Submenus

    /// Set by `rebuildSubmenus` from the device list it already enumerates: a
    /// specific microphone is remembered but is not currently connected, so
    /// holdfn is recording through the system default instead. Buried in a
    /// submenu this was easy to miss — a Bluetooth dongle drops off the moment
    /// the headset idles, and the take that follows records the wrong mic, or
    /// nothing at all.
    private var deviceMissing = false

    private func rebuildSubmenus() {
        // Runs on every menu open and after every change, which is exactly
        // when the hints can have gone stale.
        refreshStickyHint()
        refreshLicenceHint()
        deviceMenu.removeAllItems()
        let systemDefault = NSMenuItem(
            title: "System default", action: #selector(devicePicked(_:)), keyEquivalent: "")
        systemDefault.target = self
        systemDefault.representedObject = ""
        systemDefault.state = settings.deviceUID == nil ? .on : .off
        deviceMenu.addItem(systemDefault)
        deviceMenu.addItem(.separator())
        // Enumerated fresh each time the menu opens: devices come and go.
        let available = AudioDevices.inputs()
        for device in available {
            let item = NSMenuItem(
                title: device.name, action: #selector(devicePicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = device.uid
            item.state = device.uid == settings.deviceUID ? .on : .off
            deviceMenu.addItem(item)
        }
        // Show a remembered device that is currently absent, rather than
        // silently appearing to fall back to the default forever.
        deviceMissing = settings.deviceUID.map { uid in
            !available.contains { $0.uid == uid }
        } ?? false
        if deviceMissing {
            deviceMenu.addItem(.separator())
            let missing = NSMenuItem(
                title: "⚠ remembered device not connected", action: nil, keyEquivalent: "")
            missing.isEnabled = false
            deviceMenu.addItem(missing)
            let forget = NSMenuItem(
                title: "Forget it, use system default", action: #selector(devicePicked(_:)),
                keyEquivalent: "")
            forget.target = self
            forget.representedObject = ""
            deviceMenu.addItem(forget)
        }
    }

    // MARK: - Actions



    /// Show that an update is waiting. The menu is where it stays visible —
    /// a notification is a moment, this is a state.
    func setUpdateAvailable(_ version: String) {
        updateItem.title = "Update to \(version) — Install…"
        updateItem.isHidden = false
    }

    /// Why the hotkey cannot work, when it cannot.
    enum Blocked {
        case inputMonitoring
        case accessibility
        /// Not a hotkey problem, which is why it went unnoticed: the key
        /// fires, the overlay appears, the mic yields nothing, and holdfn
        /// looks like it is listening while recording silence.
        case microphone

        var label: String {
            switch self {
            case .inputMonitoring: return "⚠ Input Monitoring not granted"
            case .accessibility: return "⚠ Accessibility not granted"
            case .microphone: return "⚠ Microphone not granted"
            }
        }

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
        stateLabel.title = reason.label
        refreshGlyph()
        if fixItem == nil, let menu = statusItem.menu {
            let item = NSMenuItem(
                title: "Grant Permission…", action: #selector(fixClicked), keyEquivalent: "")
            item.target = self
            menu.insertItem(item, at: 1)
            menu.insertItem(.separator(), at: 2)
            fixItem = item
        }
    }

    @objc private func fixClicked() {
        guard let blocked else { return }
        NSWorkspace.shared.open(blocked.settingsURL)
        stateLabel.title = "waiting for permission…"
        startRecheckPolling()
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
                    if self.blocked != nil { self.refreshStateLabel() }
                }
            }
        }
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

    /// Drop the warning and the Grant Permission item once the hotkey is live.
    func clearBlocked() {
        guard blocked != nil else { return }
        blocked = nil
        recheckTimer?.invalidate()
        recheckTimer = nil
        if let fixItem, let menu = statusItem.menu {
            let index = menu.index(of: fixItem)
            if index >= 0 {
                menu.removeItem(at: index)
                // The separator inserted directly beneath it.
                if index < menu.numberOfItems, menu.item(at: index)?.isSeparatorItem == true {
                    menu.removeItem(at: index)
                }
            }
        }
        fixItem = nil
        refreshStateLabel()
        refreshGlyph()
    }

    /// Show that a model is being loaded. Also the first-run state: the
    /// initial download is several hundred megabytes and the menu bar is the
    /// only place a user can see it is happening at all.
    func setModelLoading(_ displayName: String) {
        modelLabel.title = "model: loading \(displayName)…"
        isLoadingModel = true
        refreshGlyph()
    }

    /// Called by the daemon once a model swap finished (or failed).
    func setModel(_ modelID: String, failed: Bool = false) {
        settings.modelID = modelID
        isLoadingModel = false
        refreshGlyph()
        rebuildSubmenus()
        if failed {
            modelLabel.title = "model: \(modelID) (load failed)"
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                self?.refreshModelLabel()
            }
        } else {
            refreshModelLabel()
        }
    }

    /// For the welcome window, which says so when the first take will wait.
    var isModelReady: Bool { !isLoadingModel }

    private func refreshModelLabel() {
        let name = ModelRegistry.find(settings.modelID)?.displayName ?? settings.modelID
        modelLabel.title = "model: \(name)"
    }

    @objc private func devicePicked(_ sender: NSMenuItem) {
        guard let uid = sender.representedObject as? String else { return }
        if uid.isEmpty {
            settings.deviceUID = nil
            persist("input_device", nil)
        } else {
            guard let device = AudioDevices.find(uid) else { return }
            settings.deviceUID = device.uid
            // Store the uid: names are not unique and change with the port.
            persist("input_device", device.uid)
        }
        applyChange()
    }

    @objc private func settingsClicked() {
        let hub = HubWindowController.shared
        hub.menuBar = self
        // Same exit as the menu's own Quit, so ⌘Q in the window and Quit
        // HoldFn in the menu cannot come to mean different things.
        hub.onQuit = { NSApp.terminate(nil) }
        hub.show()
    }

    @objc private func copyLastClicked() {
        guard let text = TranscriptRecall.load() else {
            stateLabel.title = "no transcript stored"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                self?.refreshStateLabel()
            }
            return
        }
        TranscriptRecall.copyToClipboard(text)
        stateLabel.title = "copied \(text.count) chars"
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.refreshStateLabel()
        }
    }

    @objc private func checkForUpdatesClicked() {
        Updater.shared.checkForUpdates()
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
        }
    }

    private func applyChange() {
        rebuildSubmenus()
        refreshStateLabel()
        onApply?(settings)
    }

    private func refreshStateLabel() {
        if let blocked {
            stateLabel.title = blocked.label
        } else if isRecording {
            stateLabel.title = "● recording"
        } else if deviceMissing {
            stateLabel.title = "⚠ chosen mic not connected · using system default"
        } else if let healthProblem {
            stateLabel.title = "⚠ \(healthProblem)"
        } else {
            stateLabel.title = "idle · hold \(settings.hotkey.name) to dictate"
        }
    }

    func setRecording(_ recording: Bool) {
        isRecording = recording
        isTranscribing = false
        isHandsFree = false
        refreshStateLabel()
        refreshGlyph()
    }

    func setTranscribing() {
        stateLabel.title = "transcribing…"
        isTranscribing = true
        refreshGlyph()
    }

    /// The latch locked the take open: the key can be let go.
    func setHandsFree() {
        isHandsFree = true
        refreshGlyph()
    }

    /// A present-but-silent input passes every permission check; the menu is
    /// where people look first when takes come back empty, so name the device
    /// there. Reverts to the ordinary state line after a few seconds.
    /// What Health says is wrong, kept in the state line and the glyph until
    /// it clears — a notification is a moment, this is a state.
    func setHealthProblem(_ text: String?) {
        healthProblem = text
        refreshStateLabel()
        refreshGlyph()
    }

    func setMicSilence(_ deviceName: String) {
        stateLabel.title = "⚠ no audio from \(deviceName) · check mic and mute"
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            self?.refreshStateLabel()
        }
    }

    /// The menu-bar glyph, by shape and weight rather than colour
    /// (Branding/brand.md). A take outranks a problem, and a problem a model
    /// that is still loading.
    private func refreshGlyph() {
        let state: BrandMark.State =
            isTranscribing ? .transcribing
            : isRecording ? (isHandsFree ? .handsFree : .listening)
            : blocked != nil || healthProblem != nil ? .attention
            : isLoadingModel ? .loading
            : .idle
        statusItem.button?.image = BrandMark.glyphImage(state)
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
            soundCheckView.setLabel("⚠ could not open the microphone", row: 0)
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
        if menu === soundCheckMenu {
            startSoundCheck()
            return
        }
        recheckNow()
        // Devices come and go while the menu is closed, so the list and the
        // "not connected" warning are only true at the moment they are built.
        // Without this, `recheckNow` returns early whenever nothing is blocked
        // and the menu shows whatever was true when it was last rebuilt —
        // which is what made the comment above the device list a lie.
        rebuildSubmenus()
        refreshStateLabel()
    }

    /// The meter stops reading — and a mic it opened closes — the moment the
    /// submenu does.
    func menuDidClose(_ menu: NSMenu) {
        if menu === soundCheckMenu { stopSoundCheck() }
    }
}
