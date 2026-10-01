import AppKit
import SwiftUI

// MARK: - General

struct GeneralPane: View {
    @Binding var appearance: AppearanceMode
    /// Studio's colours are read at each lookup, so the window only repaints
    /// when something tells it to. This is that something.
    let onThemeChange: () -> Void

    @State private var theme = Config.string("theme") ?? Studio.Theme.ocean.id

    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var commandQQuits = Config.commandQQuits()
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.xl) {
            HubSection(
                title: "Startup",
                note: "HoldFn lives in the menu bar. Without this it only runs when you open it."
            ) {
                Toggle("Open HoldFn at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { setLoginItem() }
            }

            HubSection(
                title: "Theme",
                note: "Only the accent changes. The greys are the material the app is made of; swapping those would make five apps rather than one in five moods."
            ) {
                Picker("Theme", selection: $theme) {
                    ForEach(Studio.Theme.all) { option in
                        Label {
                            Text(option.label)
                        } icon: {
                            Image(systemName: "circle.fill")
                                .foregroundStyle(Color(hex: option.fill))
                        }
                        .tag(option.id)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .onChange(of: theme) {
                    Studio.current = Studio.Theme.named(theme)
                    try? Config.set("theme", to: theme)
                    onThemeChange()
                }
            }

            HubSection(title: "Appearance") {
                Picker("Appearance", selection: $appearance) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Label(mode.label, systemImage: mode.symbol).tag(mode)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .onChange(of: appearance) {
                    try? Config.set("appearance", to: appearance.rawValue)
                }
            }

            HubSection(title: "Closing") {
                Picker("⌘Q", selection: $commandQQuits) {
                    Text("Closes this window, HoldFn keeps listening").tag(false)
                    Text("Quits HoldFn").tag(true)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                .onChange(of: commandQQuits) {
                    try? Config.set("cmd_q_quits", to: commandQQuits)
                }
                hubNote("Quitting takes the push-to-talk key down with it. ⌘W always just closes the window.")
            }

            HubSection(
                title: "Settings file",
                note: "Everything here, plus a few options that have no control yet. Editing it by hand takes effect on the next restart."
            ) {
                HStack(spacing: Studio.Space.s) {
                    Text(Config.path.path)
                        .font(.system(size: 12).monospaced())
                        .foregroundStyle(Studio.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .textSelection(.enabled)
                    Spacer(minLength: Studio.Space.s)
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Config.path])
                    }
                }
            }

            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.errorInk)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func setLoginItem() {
        do {
            try LoginItem.set(enabled: launchAtLogin)
            failure = nil
        } catch {
            // Put the switch back: a toggle that stays on after the write
            // failed is a promise the app cannot keep.
            launchAtLogin = LoginItem.isEnabled
            failure = "\(error.localizedDescription)"
        }
    }
}

// MARK: - Dictation

struct DictationPane: View {
    let menuBar: MenuBarController?

    @State private var key: Hotkey = Config.hotkey() ?? .default
    @State private var recording = false
    @State private var micPreset: Int = -1
    @State private var sticky = Config.bool("sticky_hold") ?? true
    @State private var latch: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.xl) {
            if let menuBar {
                HubSection(
                    title: "Push-to-talk key",
                    note: "Held down to dictate. A modifier you do not otherwise use is the point — holdfn only listens while it is down."
                ) {
                    HStack(spacing: Studio.Space.m) {
                        Text(recording ? "Press and hold a key…" : key.name)
                            .font(.system(size: 15, weight: .medium).monospaced())
                            .foregroundStyle(recording ? Studio.accentInk : Studio.textPrimary)
                            .frame(minWidth: 150, alignment: .leading)
                            .padding(.horizontal, Studio.Space.m)
                            .padding(.vertical, Studio.Space.s)
                            .background(
                                RoundedRectangle(cornerRadius: 8).fill(Studio.surface))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8).stroke(
                                    recording ? Studio.accentInk : Studio.lineSubtle,
                                    lineWidth: recording ? 2 : 1))
                        if menuBar.canRecordHotkey {
                            Button(recording ? "Cancel" : "Record a Key") { toggleRecording(menuBar) }
                        }
                        Spacer(minLength: 0)
                    }
                    hubNote(recording
                        ? "Hold any modifier key on the keyboard you actually type on. Whatever holdfn hears is what it will listen for — it does not have to be one it has a name for."
                        : "Record whichever key suits your keyboard. fn is worth knowing about: macOS only creates it for Apple keyboards, so on a third-party one it is pressed and nothing is sent at all.")
                }

                HubSection(title: "Sticky hold") {
                    if LicenceStore.allowsPro {
                        Toggle("Latch a take with a second key", isOn: $sticky)
                            .onChange(of: sticky) { applyLatch(menuBar) }
                        Picker("Latch key", selection: $latch) {
                            ForEach(latchOptions, id: \.name) { key in
                                Text(key.name).tag(key.name)
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        .disabled(!sticky)
                        .onChange(of: latch) { applyLatch(menuBar) }
                        hubNote("Hold the push-to-talk key and tap this one: the microphone stays open after you let go. Tap the push-to-talk key again to finish, or say the stop phrase.")
                    } else {
                        ProLocked(
                            feature: .stickyHold,
                            note: "Without it, dictation works exactly as it does now — the key is held for the length of a take.")
                    }
                }

                HubSection(title: "Keep the microphone open") {
                    Picker("Idle", selection: $micPreset) {
                        ForEach(
                            Array(MenuBarController.micPresetTitles.enumerated()), id: \.offset
                        ) { index, title in
                            Text(title).tag(index)
                        }
                        // Only reachable by editing the config file by hand,
                        // and shown rather than silently snapped to a preset.
                        if micPreset == -1 { Text("Custom (from the settings file)").tag(-1) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .onChange(of: micPreset) {
                        if micPreset >= 0 { menuBar.choose(micPreset: micPreset) }
                    }
                    hubNote("Opening a microphone takes a moment. Holding it open makes the first word of a take land reliably; letting it close turns the indicator light off between takes.")
                }
            } else {
                notRunning
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            key = menuBar?.current.hotkey ?? Config.hotkey() ?? .default
            micPreset = menuBar?.micPresetIndex ?? -1
            latch = resolvedLatch?.name ?? ""
        }
        .onChange(of: key) {
            // The hotkey decides which latches are legal, so a change here can
            // invalidate the chosen one.
            latch = resolvedLatch?.name ?? ""
        }
    }

    private func toggleRecording(_ menuBar: MenuBarController) {
        guard !recording else {
            // Nothing to cancel on the monitor's side beyond ignoring the
            // answer: it clears itself after one key either way.
            recording = false
            return
        }
        recording = true
        menuBar.recordHotkey { recorded in
            key = recorded
            recording = false
        }
    }

    /// Latches this hotkey can actually use. A key cannot latch itself.
    private var latchOptions: [LatchKey] { key.latchOptions }

    private var resolvedLatch: LatchKey? {
        LatchKey.resolve(Config.string("latch_key"), for: key)
    }

    private func applyLatch(_ menuBar: MenuBarController) {
        menuBar.chooseLatch(enabled: sticky, key: latch.isEmpty ? nil : latch)
    }

    @ViewBuilder
    private var notRunning: some View {
        HubSection(title: "Push-to-talk key") {
            Text("These apply to the running holdfn, which is not this process. Open the settings from the menu bar icon.")
                .font(.system(size: 12))
                .foregroundStyle(Studio.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Model

struct ModelPane: View {
    let menuBar: MenuBarController?

    @State private var chosen: String = ""
    /// Speech models the oMLX server is serving, by the name it answers to.
    @State private var served: [String] = []
    @State private var omlxTrouble: String?
    @State private var omlxLoaded = false
    @State private var typedHost = Config.omlxHost()?.absoluteString ?? ""
    @State private var typedKey = ""
    @State private var keySource = OMLXKey.source
    @State private var failure: String?
    /// Bumped after a removal. `isDownloaded` reads the disk rather than any
    /// state SwiftUI watches, so something has to say the rows are stale.
    @State private var disk = 0

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.xl) {
            if menuBar == nil {
                HubSection(title: "Transcription model") {
                    Text("The model belongs to the running holdfn, which is not this process. Open the settings from the menu bar icon.")
                        .font(.system(size: 12))
                        .foregroundStyle(Studio.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                builtIn
                custom
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.errorInk)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { chosen = menuBar?.current.modelID ?? "" }
        .task { await refresh() }
    }

    // MARK: - HoldFn's own models

    /// Split by family rather than listed flat. Parakeet and Whisper are the
    /// choice people actually make — one is faster, the other knows more
    /// languages — and five rows in a row hid that there were two answers.
    private var builtIn: some View {
        HubSection(
            title: "Transcription model",
            note: "Parakeet is chosen for you and downloads the first time you dictate. Everything here runs on this Mac: nothing is sent anywhere, and none of it needs an account or an internet connection once the weights are down."
        ) {
            family("Parakeet", "Fast, and the default. Built for Apple Silicon.", .parakeet)
            Divider().overlay(Studio.lineSubtle).padding(.vertical, Studio.Space.xs)
            family("Whisper", "Slower, and better on accents and mixed languages.", .whisperKit)
        }
    }

    @ViewBuilder
    private func family(_ title: String, _ note: String, _ engine: Engine) -> some View {
        VStack(alignment: .leading, spacing: Studio.Space.xs) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Studio.textPrimary)
            Text(note)
                .font(.system(size: 12))
                .foregroundStyle(Studio.textSecondary)
            ForEach(ModelRegistry.shared.filter { $0.engine == engine }, id: \.id) { model in
                row(model)
            }
        }
    }

    private func row(_ model: TranscriptionModel) -> some View {
        let downloaded = model.isDownloaded
        return HStack(alignment: .firstTextBaseline, spacing: Studio.Space.m) {
            VStack(alignment: .leading, spacing: 3) {
                label(model.displayName, chosen: model.id == chosen)
                Text(downloaded ? "\(size(model)) · on this Mac" : "\(size(model)) · not downloaded")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.textSecondary)
            }
            Spacer(minLength: 0)
            if model.id != chosen {
                // Named for what it actually does. A multi-gigabyte download
                // should never start behind a button labelled "Use".
                Button(downloaded ? "Use" : "Download & Use") { choose(model) }
                if downloaded {
                    Button("Remove") { remove(model) }
                        .help("Deletes the weights from this Mac. Choosing it again downloads it again.")
                }
            }
        }
        .padding(.vertical, Studio.Space.xs)
    }

    // MARK: - Somebody else's models

    private var custom: some View {
        HubSection(
            title: "Custom models through oMLX",
            note: onThisMac
                ? "oMLX is a local inference server for Apple Silicon. HoldFn lists whatever speech models it is serving — a Whisper build for your language, or anything else you installed there. Models are added in oMLX's own dashboard, not here."
                : "Dictation is transcribed by \(OMLX.host.host() ?? "that server"), not on this Mac. Your recording is sent there, so it leaves this machine — where that server is, and who else can reach it, is down to you."
        ) {
            if omlxLoaded && !served.isEmpty {
                ForEach(served, id: \.self) { name in
                    servedRow(name)
                }
                Divider().overlay(Studio.lineSubtle).padding(.vertical, Studio.Space.xs)
            } else if omlxLoaded {
                Text(omlxTrouble ?? "oMLX is running but serving no speech model. Add one from its dashboard.")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            serverRow
            keyRow
            HStack(spacing: Studio.Space.s) {
                Button("Get oMLX") {
                    if let url = URL(string: "https://github.com/jundot/omlx") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button("Open oMLX Dashboard") {
                    NSWorkspace.shared.open(OMLX.host.appending(path: "/admin"))
                }
                .disabled(served.isEmpty && omlxTrouble != nil)
                Spacer(minLength: 0)
            }
        }
    }

    private func servedRow(_ name: String) -> some View {
        let id = OMLX.id(for: name)
        return HStack(alignment: .firstTextBaseline, spacing: Studio.Space.m) {
            VStack(alignment: .leading, spacing: 3) {
                label(name, chosen: id == chosen)
                Text("served by oMLX")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.textSecondary)
            }
            Spacer(minLength: 0)
            if id != chosen {
                Button("Use") {
                    choose(
                        TranscriptionModel(
                            id: id, displayName: name, engine: .omlx, whisperKitID: nil,
                            sizeMB: 0, languages: ["multi"], recommended: false))
                }
            }
        }
        .padding(.vertical, Studio.Space.xs)
    }

    private var serverRow: some View {
        VStack(alignment: .leading, spacing: Studio.Space.xs) {
            HStack(spacing: Studio.Space.s) {
                TextField(OMLX.defaultHost.absoluteString, text: $typedHost)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)
                    .onSubmit(saveHost)
                Button("Connect", action: saveHost)
                    .disabled(typedHost == (Config.omlxHost()?.absoluteString ?? ""))
                if Config.omlxHost() != nil {
                    Button("Use This Mac") {
                        typedHost = ""
                        saveHost()
                    }
                }
                Spacer(minLength: 0)
            }
            if let warning = insecureHost {
                Text(warning)
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.errorInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Why the configured server receives recordings in the clear, or nil.
    ///
    /// Read from the saved host rather than from `typedHost`, so it describes
    /// what dictation will actually do and not what is half-typed in the
    /// field. Nothing here blocks the address: this transfer is the user's to
    /// make, and a Mac Studio on a wired LAN with no certificate is a real
    /// reason to accept it. Being unable to miss it is the whole requirement.
    private var insecureHost: String? {
        Config.omlxHost().flatMap(OMLX.insecureWarning(for:))
    }

    /// Only shown when it is needed or already in use. oMLX writes a key into
    /// its own settings and holdfn reads it from there, so for most people
    /// this row never appears.
    @ViewBuilder
    private var keyRow: some View {
        if keySource != .omlxSettings || !typedKey.isEmpty {
            HStack(spacing: Studio.Space.s) {
                SecureField("oMLX API key", text: $typedKey)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)
                Button("Save") {
                    OMLXKey.store(typedKey)
                    keySource = OMLXKey.source
                    Task { await refresh() }
                }
                .disabled(typedKey.isEmpty)
                if keySource == .typed {
                    Button("Clear") {
                        OMLXKey.store(nil)
                        typedKey = ""
                        keySource = OMLXKey.source
                        Task { await refresh() }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: -

    private var onThisMac: Bool {
        OMLX.host.host().map(OMLX.isLoopback) ?? false
    }

    private func label(_ text: String, chosen isChosen: Bool) -> some View {
        HStack(spacing: Studio.Space.s) {
            Text(text)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Studio.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            if isChosen {
                Text("In use")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Studio.accentInk)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Studio.accentInk.opacity(0.12), in: Capsule())
            }
        }
    }

    private func size(_ model: TranscriptionModel) -> String {
        model.sizeMB >= 1000
            ? String(format: "%.1f GB", Double(model.sizeMB) / 1000)
            : "\(model.sizeMB) MB"
    }

    private func choose(_ model: TranscriptionModel) {
        menuBar?.choose(modelID: model.id)
        chosen = model.id
        failure = nil
    }

    private func remove(_ model: TranscriptionModel) {
        do {
            try model.removeWeights()
            disk += 1
            failure = nil
        } catch {
            failure = "\(model.displayName) could not be removed: \(error.localizedDescription)"
        }
    }

    private func saveHost() {
        let wanted = typedHost.trimmingCharacters(in: .whitespaces)
        do {
            if wanted.isEmpty {
                try Config.remove("omlx_host")
            } else {
                guard OMLX.address(wanted) != nil else {
                    failure = "\(wanted) is not an address oMLX could be at"
                    return
                }
                try Config.set("omlx_host", to: wanted)
            }
            failure = nil
            Task { await refresh() }
        } catch {
            failure = "\(error.localizedDescription)"
        }
    }

    private func refresh() async {
        typedHost = Config.omlxHost()?.absoluteString ?? ""
        do {
            served = try await OMLX.speechModels()
            omlxTrouble = nil
        } catch {
            served = []
            omlxTrouble = error.localizedDescription
        }
        omlxLoaded = true
    }
}

// MARK: - About

struct AboutPane: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "\(short) (\($0))" } ?? short
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.xl) {
            HStack(spacing: Studio.Space.m) {
                if let bird = MenuBarController.holdfnImage() {
                    Image(nsImage: bird)
                        .renderingMode(.template)
                        .resizable()
                        .frame(width: 40, height: 40)
                        .foregroundStyle(Studio.accentInk)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("HoldFn")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Studio.textPrimary)
                    Text("Version \(version)")
                        .font(.system(size: 12))
                        .foregroundStyle(Studio.textSecondary)
                        .textSelection(.enabled)
                }
            }

            HubSection(title: "Updates") {
                Button {
                    Updater.shared.checkForUpdates()
                } label: {
                    Label("Check for Updates…", systemImage: "arrow.down.circle")
                }
            }

            HubSection(
                title: "Acknowledgements",
                note: "What HoldFn is built from, and the obligations that come with it."
            ) {
                Button {
                    let dir = FileManager.default.temporaryDirectory
                    if let url = try? Notices.write(to: dir) { NSWorkspace.shared.open(url) }
                } label: {
                    Label("Open Acknowledgements", systemImage: "doc.text")
                }
            }

            Text("HoldFn transcribes on this Mac. There is no account, no server, and nothing to switch off. It keeps the last transcript so a lost take can be recovered, and no history beyond that.")
                .font(.system(size: 12))
                .foregroundStyle(Studio.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
