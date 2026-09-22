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
    /// without anyone re-running `parrot install`.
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
    private let loginItem: NSMenuItem
    private let updateItem: NSMenuItem
    private var settings: Settings
    private var isRecording = false
    private var blocked: Blocked?
    private var fixItem: NSMenuItem?
    private var recheckTimer: Timer?

    /// Ask the daemon to retry registering the hotkey. Returns true if it
    /// worked — granting a permission should bring the hotkey up, not just
    /// clear a warning label.
    var onRecheck: (() -> Bool)?

    private let hotkeyMenu = NSMenu()
    private let modelMenu = NSMenu()
    private let deviceMenu = NSMenu()
    private let micMenu = NSMenu()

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

        loginItem = NSMenuItem(title: "Open at Login", action: nil, keyEquivalent: "")
        updateItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        updateItem.isHidden = true

        // Every stored property is set; the menu items below take `self` as
        // their target, which is only legal once super.init has run.
        super.init()

        modelLabel.isEnabled = false
        menu.addItem(modelLabel)

        loginItem.action = #selector(loginItemToggled)
        updateItem.action = #selector(checkForUpdatesClicked)
        updateItem.target = self

        menu.addItem(.separator())

        let hotkeyItem = NSMenuItem(title: "Push-to-talk key", action: nil, keyEquivalent: "")
        hotkeyItem.submenu = hotkeyMenu
        menu.addItem(hotkeyItem)

        let modelItem = NSMenuItem(title: "Model", action: nil, keyEquivalent: "")
        modelItem.submenu = modelMenu
        menu.addItem(modelItem)

        let deviceItem = NSMenuItem(title: "Microphone", action: nil, keyEquivalent: "")
        deviceItem.submenu = deviceMenu
        menu.addItem(deviceItem)

        let micItem = NSMenuItem(title: "Keep mic open", action: nil, keyEquivalent: "")
        micItem.submenu = micMenu
        menu.addItem(micItem)

        menu.addItem(.separator())

        let copyLast = NSMenuItem(
            title: "Copy Last Transcript", action: #selector(copyLastClicked), keyEquivalent: "")
        copyLast.target = self
        menu.addItem(copyLast)

        let openConfig = NSMenuItem(
            title: "Open Config File…", action: #selector(openConfigClicked), keyEquivalent: "")
        openConfig.target = self
        menu.addItem(openConfig)

        loginItem.target = self
        menu.addItem(updateItem)
        menu.addItem(loginItem)

        let updates = NSMenuItem(
            title: "Check for Updates…", action: #selector(checkForUpdatesClicked),
            keyEquivalent: "")
        updates.target = self
        menu.addItem(updates)

        let notices = NSMenuItem(
            title: "Acknowledgements…", action: #selector(showNoticesClicked),
            keyEquivalent: "")
        notices.target = self
        menu.addItem(notices)

        menu.addItem(.separator())

        let quit = NSMenuItem(
            title: "Quit parrot",
            action: #selector(quitClicked),
            keyEquivalent: "q"
        )
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
        menu.delegate = self
        configureButton()
        rebuildSubmenus()
        refreshStateLabel()
        refreshModelLabel()
        refreshLoginItem()
    }

    // MARK: - Submenus

    /// Set by `rebuildSubmenus` from the device list it already enumerates: a
    /// specific microphone is remembered but is not currently connected, so
    /// parrot is recording through the system default instead. Buried in a
    /// submenu this was easy to miss — a Bluetooth dongle drops off the moment
    /// the headset idles, and the take that follows records the wrong mic, or
    /// nothing at all.
    private var deviceMissing = false

    private func rebuildSubmenus() {
        hotkeyMenu.removeAllItems()
        for key in Hotkey.all {
            let item = NSMenuItem(
                title: key.name, action: #selector(hotkeyPicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = key.name
            item.state = key == settings.hotkey ? .on : .off
            hotkeyMenu.addItem(item)
        }

        modelMenu.removeAllItems()
        for model in ModelRegistry.shared {
            let size = model.sizeMB >= 1000
                ? String(format: "%.1f GB", Double(model.sizeMB) / 1000)
                : "\(model.sizeMB) MB"
            let item = NSMenuItem(
                title: "\(model.displayName)  ·  \(size)",
                action: #selector(modelPicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = model.id
            item.state = model.id == settings.modelID ? .on : .off
            modelMenu.addItem(item)
        }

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

        micMenu.removeAllItems()
        for (index, preset) in Self.micPresets.enumerated() {
            let item = NSMenuItem(
                title: preset.title, action: #selector(micPresetPicked(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            let matches =
                preset.always
                ? settings.alwaysOn
                : (!settings.alwaysOn && preset.idle == settings.idleSeconds)
            item.state = matches ? .on : .off
            micMenu.addItem(item)
        }
    }

    // MARK: - Actions

    @objc private func hotkeyPicked(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String,
            let key = Hotkey.named(name), key != settings.hotkey
        else { return }
        settings.hotkey = key
        persist("hotkey", key.name)
        applyChange()
    }

    @objc private func modelPicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, id != settings.modelID,
            let model = ModelRegistry.find(id)
        else { return }
        settings.modelID = id
        persist("model", id)
        rebuildSubmenus()
        // The daemon calls back once it has actually loaded; until then the
        // old model stays in use rather than leaving takes with nothing.
        setModelLoading(model.displayName)
        onModelChange?(model)
    }


    /// Start at login, as a checkbox rather than a command-line flag.
    ///
    /// Writing the plist is the whole operation — see LoginItem for why this
    /// deliberately does not load or unload the running agent.
    @objc private func loginItemToggled() {
        do {
            if LoginItem.isEnabled {
                try LoginItem.remove()
            } else {
                guard let executable = Bundle.main.executablePath else { return }
                try LoginItem.write(executable: executable)
            }
        } catch {
            FileHandle.standardError.write(Data(
                "could not change the login item: \(error)\n".utf8))
        }
        refreshLoginItem()
    }

    private func refreshLoginItem() {
        loginItem.state = LoginItem.isEnabled ? .on : .off
    }


    /// Show that an update is waiting. The menu is where it stays visible —
    /// a notification is a moment, this is a state.
    func setUpdateAvailable(_ version: String) {
        updateItem.title = "Update to \(version) — Install…"
        updateItem.isHidden = false
    }

    /// Attribution has to reach the user — Apache-2.0 and CC-BY-4.0 both
    /// require it — so it is a menu item, not a file in the repository.
    @objc private func showNoticesClicked() {
        let dir = FileManager.default.temporaryDirectory
        guard let url = try? Notices.write(to: dir) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Why the hotkey cannot work, when it cannot.
    enum Blocked {
        case inputMonitoring
        case accessibility
        /// Not a hotkey problem, which is why it went unnoticed: the key
        /// fires, the overlay appears, the mic yields nothing, and parrot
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

    /// Report that the hotkey could not be registered. parrot keeps running so
    /// the reason is visible in the menu bar instead of only in a log file.
    func setBlocked(_ reason: Blocked) {
        blocked = reason
        stateLabel.title = reason.label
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
    }

    /// Show that a model is being loaded. Also the first-run state: the
    /// initial download is several hundred megabytes and the menu bar is the
    /// only place a user can see it is happening at all.
    func setModelLoading(_ displayName: String) {
        modelLabel.title = "model: loading \(displayName)…"
    }

    /// Called by the daemon once a model swap finished (or failed).
    func setModel(_ modelID: String, failed: Bool = false) {
        settings.modelID = modelID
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

    @objc private func micPresetPicked(_ sender: NSMenuItem) {
        let preset = Self.micPresets[sender.tag]
        settings.alwaysOn = preset.always
        if let idle = preset.idle { settings.idleSeconds = idle }
        persist("mic_always_on", preset.always)
        if let idle = preset.idle { persist("mic_idle", idle) }
        applyChange()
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

    @objc private func openConfigClicked() {
        // Make sure there is something to open — an editor on a missing file
        // is a worse answer than an empty one.
        if !FileManager.default.fileExists(atPath: Config.path.path) {
            try? Config.set("hotkey", to: settings.hotkey.name)
        }
        NSWorkspace.shared.open(Config.path)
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
        } else {
            stateLabel.title = "idle · hold \(settings.hotkey.name) to dictate"
        }
    }

    func setRecording(_ recording: Bool) {
        isRecording = recording
        refreshStateLabel()
    }

    func setTranscribing() {
        stateLabel.title = "transcribing…"
    }

    private func configureButton() {
        guard let button = statusItem.button else { return }
        let image = Self.birdImage()
        image?.isTemplate = true
        button.image = image
    }

    // Inlined Lucide bird SVG. Keeping it in source means the executable has
    // no separate resource bundle to install alongside it — true single-binary.
    private static let birdSVG = """
    <svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" \
    viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" \
    stroke-linecap="round" stroke-linejoin="round">\
    <path d="M16 7h.01"/>\
    <path d="M3.4 18H12a8 8 0 0 0 8-8V7a4 4 0 0 0-7.28-2.3L2 20"/>\
    <path d="m20 7 2 .5-2 .5"/>\
    <path d="M10 18v3"/>\
    <path d="M14 17.75V21"/>\
    <path d="M7 18a6 6 0 0 0 3.84-10.61"/>\
    </svg>
    """

    private static func birdImage() -> NSImage? {
        guard let data = birdSVG.data(using: .utf8),
              let image = NSImage(data: data)
        else { return nil }
        // Menu-bar status icons are nominally 18pt tall; size the SVG to match.
        image.size = NSSize(width: 16, height: 16)
        return image
    }

    @objc private func quitClicked() {
        NSApp.terminate(nil)
    }
}

extension MenuBarController: NSMenuDelegate {
    /// Someone opening the menu after granting a permission should see the
    /// warning gone, without waiting for a poll or restarting parrot.
    func menuWillOpen(_ menu: NSMenu) {
        recheckNow()
        // Devices come and go while the menu is closed, so the list and the
        // "not connected" warning are only true at the moment they are built.
        // Without this, `recheckNow` returns early whenever nothing is blocked
        // and the menu shows whatever was true when it was last rebuilt —
        // which is what made the comment above the device list a lie.
        rebuildSubmenus()
        refreshStateLabel()
    }
}
