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
                note: "Parrot lives in the menu bar. Without this it only runs when you open it."
            ) {
                Toggle("Open Parrot at login", isOn: $launchAtLogin)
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
                    Text("Closes this window, Parrot keeps listening").tag(false)
                    Text("Quits Parrot").tag(true)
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

    @State private var hotkey: String = ""
    @State private var micPreset: Int = -1
    @State private var sticky = Config.bool("sticky_hold") ?? true
    @State private var latch: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.xl) {
            if let menuBar {
                HubSection(
                    title: "Push-to-talk key",
                    note: "Held down to dictate. A modifier you do not otherwise use is the point — parrot only listens while it is down."
                ) {
                    Picker("Key", selection: $hotkey) {
                        ForEach(Hotkey.all, id: \.name) { key in
                            Text(key.name).tag(key.name)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .onChange(of: hotkey) {
                        if let key = Hotkey.named(hotkey) { menuBar.choose(hotkey: key) }
                    }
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
            hotkey = menuBar?.current.hotkey.name ?? ""
            micPreset = menuBar?.micPresetIndex ?? -1
            latch = resolvedLatch?.name ?? ""
        }
        .onChange(of: hotkey) {
            // The hotkey decides which latches are legal, so a change here can
            // invalidate the chosen one.
            latch = resolvedLatch?.name ?? ""
        }
    }

    /// Latches this hotkey can actually use. A key cannot latch itself.
    private var latchOptions: [LatchKey] {
        (Hotkey.named(hotkey) ?? .default).latchOptions
    }

    private var resolvedLatch: LatchKey? {
        LatchKey.resolve(Config.string("latch_key"), for: Hotkey.named(hotkey) ?? .default)
    }

    private func applyLatch(_ menuBar: MenuBarController) {
        menuBar.chooseLatch(enabled: sticky, key: latch.isEmpty ? nil : latch)
    }

    @ViewBuilder
    private var notRunning: some View {
        HubSection(title: "Push-to-talk key") {
            Text("These apply to the running parrot, which is not this process. Open the settings from the menu bar icon.")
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

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.xl) {
            HubSection(
                title: "Transcription model",
                note: "Downloaded once on first use, then run entirely on this Mac. Nothing is sent anywhere, and none of it needs an account or an internet connection afterwards."
            ) {
                if let menuBar {
                    VStack(spacing: 0) {
                        ForEach(ModelRegistry.shared, id: \.id) { model in
                            row(model, menuBar: menuBar)
                            if model.id != ModelRegistry.shared.last?.id {
                                Divider().overlay(Studio.lineSubtle)
                            }
                        }
                    }
                } else {
                    Text("The model belongs to the running parrot, which is not this process. Open the settings from the menu bar icon.")
                        .font(.system(size: 12))
                        .foregroundStyle(Studio.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { chosen = menuBar?.current.modelID ?? "" }
    }

    private func row(_ model: TranscriptionModel, menuBar: MenuBarController) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Studio.Space.m) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: Studio.Space.s) {
                    Text(model.displayName)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Studio.textPrimary)
                    if model.id == chosen {
                        Text("In use")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Studio.accentInk)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Studio.accentInk.opacity(0.12), in: Capsule())
                    }
                }
                Text(size(model))
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.textSecondary)
            }
            Spacer(minLength: 0)
            if model.id != chosen {
                Button("Use") {
                    menuBar.choose(modelID: model.id)
                    chosen = model.id
                }
            }
        }
        .padding(.vertical, Studio.Space.s)
    }

    private func size(_ model: TranscriptionModel) -> String {
        model.sizeMB >= 1000
            ? String(format: "%.1f GB", Double(model.sizeMB) / 1000)
            : "\(model.sizeMB) MB"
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
                if let bird = MenuBarController.parrotImage() {
                    Image(nsImage: bird)
                        .renderingMode(.template)
                        .resizable()
                        .frame(width: 40, height: 40)
                        .foregroundStyle(Studio.accentInk)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Parrot")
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
                note: "What Parrot is built from, and the obligations that come with it."
            ) {
                Button {
                    let dir = FileManager.default.temporaryDirectory
                    if let url = try? Notices.write(to: dir) { NSWorkspace.shared.open(url) }
                } label: {
                    Label("Open Acknowledgements", systemImage: "doc.text")
                }
            }

            Text("Parrot transcribes on this Mac. There is no account, no server, and nothing to switch off. It keeps the last transcript so a lost take can be recovered, and no history beyond that.")
                .font(.system(size: 12))
                .foregroundStyle(Studio.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
