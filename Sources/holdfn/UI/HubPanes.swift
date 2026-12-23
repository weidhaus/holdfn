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
    @State private var languages = SpokenLanguage.fromFile()
    @State private var failure: String?

    /// A setting that could not be written says so here, rather than the
    /// switch moving while the file stays as it was.
    private func saveSetting(_ write: () throws -> Void) {
        do { try write() } catch { failure = error.localizedDescription }
    }
    /// Uninstall HoldFn…'s confirmation, while it is up.
    @State private var uninstall: Uninstall.Plan?
    @State private var uninstallRows: [(title: String, bytes: Int64, optIn: Bool)] = []
    @State private var hasLicence = false

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.xl) {
            HubColumns {
                HubSection(
                    title: "Startup",
                    note: LoginItem.startupNote ?? (AppLocation.isTemporary
                        ? "HoldFn is running from its disk image. Move it to Applications first, then turn this on."
                        : nil)
                ) {
                    Toggle("Open HoldFn at login", isOn: $launchAtLogin)
                        .onChange(of: launchAtLogin) { setLoginItem() }
                        .disabled(AppLocation.isTemporary && !launchAtLogin)
                }

                HubSection(title: "Theme") {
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
                        saveSetting { try Config.set("theme", to: theme) }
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
                        saveSetting { try Config.set("appearance", to: appearance.rawValue) }
                    }
                }

                HubSection(
                    title: "Languages you speak",
                    help: "HoldFn’s ready-made voice commands come in these. Commands you changed or added stay as they are. HoldFn’s own text stays English."
                ) {
                    ForEach(SpokenLanguage.all) { language in
                        Toggle(language.name, isOn: Binding(
                            get: { languages.contains(language.code) },
                            set: { on in
                                let now = SpokenLanguage.all.map(\.code).filter {
                                    $0 == language.code ? on : languages.contains($0)
                                }
                                languages = now
                                saveSetting { try SpokenLanguage.save(now) }
                            }))
                        .toggleStyle(.checkbox)
                        // The last one ticked stays: commands need a language.
                        .disabled(languages == [language.code])
                    }
                }
            } trailing: {
                HubSection(title: "Closing", help: "Quitting takes the push-to-talk key down with it. ⌘W always just closes the window.") {
                    Picker("⌘Q", selection: $commandQQuits) {
                        Text("Closes this window, HoldFn keeps listening").tag(false)
                        Text("Quits HoldFn").tag(true)
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                    .onChange(of: commandQQuits) {
                        saveSetting { try Config.set("cmd_q_quits", to: commandQQuits) }
                    }
                }

                HubSection(
                    title: "Settings file",
                    help: "Everything here, plus a few options with no control yet. Hand edits to Dictation switches apply from the next take; anything else from the next restart."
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

                HubSection(
                    title: "Uninstall",
                    help: "Removes HoldFn, its speech models, settings, caches and logs from this Mac. Your licence and trial stay."
                ) {
                    Button("Uninstall HoldFn…") {
                        let plan = Uninstall.live()
                        uninstallRows = Uninstall.present(plan, fileManager: .default)
                        hasLicence = LicenceStore.record() != nil
                        uninstall = plan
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
        .sheet(isPresented: Binding(get: { uninstall != nil }, set: { if !$0 { uninstall = nil } })) {
            if let plan = uninstall {
                UninstallSheet(
                    rows: uninstallRows, hasLicence: hasLicence, onCancel: { uninstall = nil },
                    onUninstall: { ticked, answer in
                        var plan = plan
                        plan.ticked = ticked
                        Uninstall.perform(plan, finished: answer)
                    },
                    onQuit: {
                        // The sheet down first: AppKit will not quit under one.
                        uninstall = nil
                        DispatchQueue.main.async { Uninstall.quit(plan) }
                    })
            }
        }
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
    /// Recording a key. The window's, so that closing the window lets it go.
    @Binding var recording: Bool

    @State private var key: Hotkey
    /// Why the key just pressed was not taken.
    @State private var refusal: String?
    @State private var micPreset: Int
    @State private var sticky = Config.bool("sticky_hold") ?? true
    @State private var latch: String
    // Read by each take, so these apply from the next one without a restart.
    @State private var overlay = Config.bool("overlay") ?? true
    @State private var preview = Config.bool("preview") ?? true
    @State private var removeFillers = !(Config.bool("keep_fillers") ?? false)
    @State private var clipboard = Config.bool("clipboard") ?? false
    @State private var recall = Config.bool("transcript_recall") ?? true
    @State private var british = Config.britishSpelling()
    @State private var phraseOn = Config.stopPhrase() != nil
    @State private var phrase = Config.stopPhrase() ?? "over and out"
    /// Read again when HoldFn comes forward, as from Accessibility settings.
    @State private var stickyKeys = StickyKeys.isOn
    /// Why the last switch was not saved (`save`).
    @State private var failure: String?

    /// The current values are read here rather than assigned in `onAppear`:
    /// an assignment there fires each `onChange` below, and every one of
    /// those writes the settings file — so merely opening the pane did.
    init(menuBar: MenuBarController?, recording: Binding<Bool>) {
        self.menuBar = menuBar
        _recording = recording
        let key = menuBar?.current.hotkey ?? Config.hotkey() ?? .default
        _key = State(initialValue: key)
        _micPreset = State(initialValue: menuBar?.micPresetIndex ?? -1)
        _latch = State(initialValue: LatchKey.resolve(Config.string("latch_key"), for: key)?.name ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.xl) {
            if let menuBar {
                HubColumns {
                    HubSection(
                        title: "Push-to-talk key",
                        help: "Hold it to dictate; HoldFn listens only while it is down. A modifier you don’t otherwise use works best. macOS sends Fn only from Apple keyboards, so record another key on a third-party one."
                    ) {
                        HStack(spacing: Studio.Space.m) {
                            Text(recording ? "Press a key, then let go…" : key.label.prefix(1).uppercased() + key.label.dropFirst())
                                .font(.system(size: 15, weight: .medium).monospaced())
                                .foregroundStyle(recording ? Studio.accentInk : Studio.textPrimary)
                                .frame(minWidth: 150, alignment: .leading)
                                .padding(.horizontal, Studio.Space.m)
                                .padding(.vertical, Studio.Space.s)
                                .background(
                                    RoundedRectangle(cornerRadius: Studio.Radius.control).fill(Studio.surface))
                                .overlay(
                                    RoundedRectangle(cornerRadius: Studio.Radius.control).stroke(
                                        recording ? Studio.accentInk : Studio.controlBorder,
                                        lineWidth: recording ? 2 : 1))
                            if menuBar.canRecordHotkey {
                                Button(recording ? "Cancel" : "Record a Key") { toggleRecording(menuBar) }
                                    .keyboardShortcut(recording ? .cancelAction : nil)
                            }
                            Spacer(minLength: 0)
                        }
                        if let refusal {
                            keyProblem(refusal)
                        } else if case .warning(let why) = key.fit(voiceOver: NSWorkspace.shared.isVoiceOverEnabled), !recording {
                            keyProblem(why)
                        }
                        if recording { hubNote("Hold one modifier key, or up to three together like ⌃⌥, then let go.", indented: false) }
                        if stickyKeys, !recording { hubNote(StickyKeys.note(key: key), indented: false) }
                    }

                    HubSection(title: "Hands-free", help: LicenceStore.allowsPro ? "Hold the push-to-talk key and tap the second key: the microphone stays open after you let go. Tap the push-to-talk key again to finish, or say the stop phrase." : nil) {
                        if LicenceStore.allowsPro {
                            Toggle("Go hands-free with a second key", isOn: $sticky)
                                .onChange(of: sticky) { applyLatch(menuBar) }
                            Picker("Second key", selection: $latch) {
                                ForEach(latchOptions, id: \.name) { key in
                                    Text(key.label).tag(key.name)
                                }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                            // The choices of the switch above, under its label.
                            .padding(.leading, 20)
                            .disabled(!sticky)
                            .onChange(of: latch) { applyLatch(menuBar) }
                            stopPhrase
                        } else {
                            ProLocked(feature: .stickyHold)
                        }
                    }

                    HubSection(title: "Keep the microphone open", help: "Opening a microphone takes a moment. Kept open, the first word of a take lands reliably; closed, the indicator light goes off between takes.") {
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
                    }
                } trailing: {
                    whileSpeaking
                    afterTake
                }
            } else {
                notRunning
            }

            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.errorInk)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Another pane, or the window closing: the capture must not outlive it.
        .onDisappear { if recording { cancelRecording() } }
        .onChange(of: key) {
            // The hotkey decides which latches are legal, so a change here can
            // invalidate the chosen one.
            latch = resolvedLatch?.name ?? ""
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            stickyKeys = StickyKeys.isOn
        }
    }

    /// The overlay and what it shows.
    private var whileSpeaking: some View {
        HubSection(title: "While you speak") {
            Toggle("Show the recording overlay", isOn: $overlay)
                .onChange(of: overlay) { save("overlay", overlay) }
                .hubHelp("The pill under your text cursor while you dictate, or at the bottom of the screen when the app doesn’t say where its cursor is. It never takes the keyboard.")
            if LicenceStore.allowsPro {
                Toggle("Live preview", isOn: $preview)
                    .onChange(of: preview) { save("preview", preview) }
                    .disabled(!overlay)
                    .hubHelp("Words appear in the overlay as you speak. The text you get is transcribed again when you let go. Needs the overlay.")
            } else {
                ProLocked(feature: .livePreview, showsBuy: false)
            }
        }
    }

    /// What happens to the words once they are typed.
    private var afterTake: some View {
        HubSection(title: "After a take") {
            Toggle("Also copy to the clipboard", isOn: $clipboard)
                .onChange(of: clipboard) { save("clipboard", clipboard) }
                .hubHelp("Off, HoldFn leaves your clipboard alone. A take it couldn’t type is copied either way, so ⌘V puts it where you meant, and cleared after two minutes. Copies stay on this Mac, not offered to your iPhone or iPad.")
            PasteAccessRow(clipboard: clipboard)
            Divider().overlay(Studio.lineSubtle).padding(.vertical, Studio.Space.xs)
            Toggle("British spelling", isOn: $british)
                .onChange(of: british) { save("british_spelling", british) }
                .hubHelp("Colour, organise, centre, travelled: typed the British way, also after Rephrase, Translate into English and Command Mode. Your Vocabulary and Snippets stay as you wrote them. Words that depend on meaning, such as program and check, are left alone.")
            Toggle("Keep the last transcript for 24 hours", isOn: $recall)
                .onChange(of: recall) { keepRecall() }
                .hubHelp("For Copy Last Transcript in the menu. Only the latest take, never a history, on this Mac only. Off, it is deleted now.")
            if LicenceStore.allowsPro {
                Toggle("Clean up fillers", isOn: $removeFillers)
                    .onChange(of: removeFillers) { save("keep_fillers", !removeFillers) }
                    .hubHelp("Removes um, uh, äh and ähm before the text is typed.")
            } else {
                ProLocked(feature: .fillerRemoval, showsBuy: false)
            }
        }
    }

    /// Finishing a hands-free take out loud. Off is stored as an empty phrase
    /// (`Config.stopPhrase`).
    @ViewBuilder
    private var stopPhrase: some View {
        Divider().overlay(Studio.lineSubtle).padding(.vertical, Studio.Space.xs)
        Toggle("Finish by saying a phrase", isOn: $phraseOn)
            .onChange(of: phraseOn) { savePhrase() }
            .hubHelp("Said at the end of a hands-free take, it finishes the take and is left out of the text.")
        HStack(spacing: Studio.Space.s) {
            TextField("over and out", text: $phrase)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 220)
                .disabled(!phraseOn)
                .onSubmit(savePhrase)
                // Named as the notes around it name it; the placeholder was all it had.
                .accessibilityLabel("Stop phrase")
                .accessibilityInputLabels(["Stop phrase", "Phrase"])
            Button("Save", action: savePhrase)
                .disabled(!phraseOn || phrase.trimmingCharacters(in: .whitespaces) == (Config.stopPhrase() ?? ""))
        }
        .padding(.leading, 20)
    }

    private func keepRecall() {
        save("transcript_recall", recall)
        guard !recall else { return }
        try? TranscriptRecall.clear()
        menuBar?.refreshLastTake()
    }

    private func savePhrase() {
        let typed = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        save("stop_phrase", phraseOn ? (typed.isEmpty ? "over and out" : typed) : "")
        if phraseOn && typed.isEmpty { phrase = "over and out" }
    }

    /// A setting that could not be written says so here, as General's do,
    /// rather than the switch moving while the file stays as it was.
    private func save(_ key: String, _ value: Any) {
        do {
            try Config.set(key, to: value)
            failure = nil
        } catch {
            FileHandle.standardError.write(Data("could not save \(key): \(error)\n".utf8))
            failure = error.localizedDescription
        }
    }

    private func toggleRecording(_ menuBar: MenuBarController) {
        guard !recording else { return cancelRecording() }
        refusal = nil
        recording = true
        AccessibilityNotification.Announcement("Recording. Hold one modifier key, or up to three together, then let go.").post()
        menuBar.recordHotkey { captured in
            recording = false
            refusal = captured.refusal
            if refusal == nil, case .key(let recorded) = captured { key = recorded }
            // Said, not only shown: the line appears away from the button.
            AccessibilityNotification.Announcement(
                Hotkey.recordedLine(captured, voiceOver: NSWorkspace.shared.isVoiceOverEnabled)).post()
        }
    }

    private func cancelRecording() {
        menuBar?.cancelRecordHotkey()
        recording = false
    }

    private func keyProblem(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 12))
            .foregroundStyle(Studio.errorInk)
            .fixedSize(horizontal: false, vertical: true)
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
            Text("These apply to the running HoldFn, which is not this process. Open the settings from the menu bar icon.")
                .font(.system(size: 12))
                .foregroundStyle(Studio.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Rephrase & Commands

/// Rephrase and Command Mode, which share a model, on a page of their own:
/// under Dictation they made it the longest page by far.
struct RephrasePane: View {
    let menuBar: MenuBarController?

    var body: some View {
        // Read as the page is made, which it is again each time it opens:
        // Dictation's key and hands-free key, which the modifiers avoid.
        let key = menuBar?.current.hotkey ?? Config.hotkey() ?? .default
        let sticky = Config.bool("sticky_hold") ?? true
        let latch = sticky ? LatchKey.resolve(Config.string("latch_key"), for: key) : nil
        VStack(alignment: .leading, spacing: Studio.Space.xl) {
            FunctionKeysSection(menuBar: menuBar, hotkey: key, latch: latch, pro: LicenceStore.allowsPro)
            RephraseSection(hotkey: key, latch: latch)
            CommandSection(hotkey: key, latch: latch, pro: LicenceStore.allowsPro)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Pasting instead of typing in Chrome, Slack, VS Code and Notion — what
/// macOS lets HoldFn do, read live, and how to change it. The pill's tip for
/// an app that drops typed letters sends people here to "paste instead".
private struct PasteAccessRow: View {
    let clipboard: Bool
    @State private var behavior = NSPasteboard.general.accessBehavior

    var body: some View {
        let row = PasteAccess.row(behavior, clipboard: clipboard)
        VStack(alignment: .leading, spacing: Studio.Space.xs) {
            Divider().overlay(Studio.lineSubtle).padding(.vertical, Studio.Space.xs)
            // The icon in the checkboxes' column, the words in their labels'.
            HStack(spacing: 0) {
                Image(systemName: row.pastes ? "checkmark.circle" : "keyboard")
                    .font(.system(size: 11))
                    .foregroundStyle(row.pastes ? Studio.accentInk : Studio.textSecondary)
                    .frame(width: 20, alignment: .leading)
                    .accessibilityHidden(true)
                Text(row.title)
                    .foregroundStyle(Studio.textPrimary)
                    .hubHelp([row.detail, row.steps].compactMap { $0 }.joined(separator: "\n\n"))
            }
            .font(.system(size: 13, weight: .medium))
            if !row.pastes {
                HStack(spacing: Studio.Space.s) {
                    Button("Open Paste from Other Apps") { NSWorkspace.shared.open(PasteAccess.settingsURL) }
                    if row.notListed {
                        Button("Ask macOS Now") {
                            PasteAccess.ask()
                            behavior = NSPasteboard.general.accessBehavior
                        }
                        .help("Reads the clipboard once, so macOS asks whether HoldFn may, and lists it in that pane. What it reads is not kept.")
                    }
                }
                .padding(.leading, 20)
                .padding(.bottom, Studio.Space.xs)
            }
        }
        // Back from System Settings: what it says now.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            behavior = NSPasteboard.general.accessBehavior
        }
    }
}

/// Chromium and Electron apps drop characters typed as fast as HoldFn types,
/// so there it pastes instead — only where putting the clipboard back is
/// silent (`TextInjector.insertion`): HoldFn's paste access is Allow, or the
/// transcript is meant to stay on the clipboard anyway.
enum PasteAccess {
    /// Privacy & Security › Paste from Other Apps, on macOS 26.
    static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard")!

    struct Row: Equatable {
        let title: String
        let detail: String
        /// How to make it paste, when it does not.
        var steps: String?
        /// HoldFn pastes in those apps.
        let pastes: Bool
        /// HoldFn is not in that pane's list yet: macOS lists an app once it
        /// has asked about it.
        let notListed: Bool
    }

    static let how = "To allow it: System Settings › Privacy & Security › Paste from Other Apps, turn on HoldFn, then restart HoldFn."
    static let alternative = "Or turn on “Also copy to the clipboard” above: HoldFn then pastes there and leaves the transcript on the clipboard."

    /// Pure.
    static func row(_ behavior: NSPasteboard.AccessBehavior, clipboard: Bool) -> Row {
        if clipboard {
            return Row(
                title: "Pastes instead of typing in Chrome, Slack, VS Code and Notion",
                detail: "Each transcript is on the clipboard anyway, so in those apps HoldFn pastes it, which they take more reliably than fast typing.",
                pastes: true, notListed: false)
        }
        if behavior == .alwaysAllow {
            return Row(
                title: "Pastes instead of typing in Chrome, Slack, VS Code and Notion",
                detail: "HoldFn may read the clipboard without asking, so in those apps it pastes each take (more reliable than fast typing) and then puts back what you had copied.",
                pastes: true, notListed: false)
        }
        let listed = behavior == .default ? " HoldFn is listed there once macOS has asked you about it." : ""
        return Row(
            title: "Paste instead of typing in Chrome, Slack, VS Code and Notion",
            detail: "HoldFn types there now, and those apps can drop letters typed this fast. Pasting is more reliable, but then HoldFn has to put back what you had copied, and macOS lets it read the clipboard only if you allow it.",
            steps: how + listed + " " + alternative,
            pastes: false, notListed: behavior == .default)
    }

    /// Read the clipboard once and drop what it held: macOS asks whether
    /// HoldFn may, and from then on lists it in Paste from Other Apps.
    @MainActor
    static func ask() {
        _ = NSPasteboard.general.data(forType: .string)
    }
}

// MARK: - Model

struct ModelPane: View {
    let menuBar: MenuBarController?

    /// Speech models the oMLX server is serving, by the name it answers to.
    @State private var served: [String] = []
    @State private var omlxTrouble: String?
    @State private var omlxLoaded = false
    /// Something answered at the address, even if only to refuse: its
    /// dashboard is worth opening, and with a missing key it is the way out.
    @State private var omlxAnswered = false
    @State private var omlxNeedsKey = false
    @State private var typedHost = Config.omlxHost()?.absoluteString ?? ""
    @State private var typedKey = ""
    @State private var keySource = OMLXKey.source
    @State private var failure: String?
    /// Bumped after a removal. `isDownloaded` reads the disk rather than any
    /// state SwiftUI watches, so something has to say the rows are stale.
    @State private var disk = 0
    /// The bulk clear asks before it deletes, in place: a sheet for two
    /// buttons is a window for one decision.
    @State private var confirmingClear = false
    /// What a clear removed, until the pane is opened again.
    @State private var clearedNote: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.xl) {
            if menuBar == nil {
                HubSection(title: "Transcription model") {
                    Text("The model belongs to the running HoldFn, which is not this process. Open the settings from the menu bar icon.")
                        .font(.system(size: 12))
                        .foregroundStyle(Studio.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                if let trouble = menuBar?.model.failure {
                    Label(trouble, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Studio.errorInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                activeEngine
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
        .task { await refresh() }
    }

    /// Which engine is transcribing now, first and above the sections: with
    /// an oMLX model chosen, everything below is about models that are not
    /// the one in use — and "connected to oMLX" reads as "using oMLX" from
    /// either side. One line at the top says which, and where.
    @ViewBuilder
    private var activeEngine: some View {
        if let active = menuBar?.model.active, let name = OMLX.name(in: active) {
            VStack(alignment: .leading, spacing: 3) {
                Label("Dictation runs through oMLX — \(name)", systemImage: "cpu")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Studio.textPrimary)
                Text(onThisMac
                    ? "The oMLX server on this Mac transcribes your audio. The models below are downloaded, but not in use."
                    : "Your audio is transcribed on \(OMLX.host.host() ?? "that server"), not on this Mac. The models below are not in use.")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - HoldFn's own models

    /// Split by family rather than listed flat. Parakeet and Whisper are the
    /// choice people actually make — one is faster, the other knows more
    /// languages — and five rows in a row hid that there were two answers.
    private var builtIn: some View {
        HubSection(
            title: "Transcription model",
            help: "Parakeet is chosen for you and downloads the first time HoldFn starts. These models run on this Mac: your audio is transcribed here, never uploaded. The network is used once per model, to download it."
        ) {
            family("Parakeet", "Fast, and the default. Built for Apple Silicon.", .parakeet)
            Divider().overlay(Studio.lineSubtle).padding(.vertical, Studio.Space.xs)
            family("Whisper", "Slower, and better on accents and mixed languages.", .whisperKit)
            if !downloadCandidates.isEmpty {
                Divider().overlay(Studio.lineSubtle).padding(.vertical, Studio.Space.xs)
                downloadedClear
            }
        }
    }

    /// HoldFn's own downloads a clear would take: every downloaded model but
    /// the one dictation runs on. Read per draw — the rows beside it read the
    /// disk the same way, and `disk` says when to.
    private var downloadCandidates: [TranscriptionModel] {
        _ = disk
        return TranscriptionModel.clearCandidates(
            ModelRegistry.shared, active: menuBar?.model.active,
            keeping: [menuBar?.model.loading, Config.string("model")], downloaded: \.isClearable)
    }

    /// The downloads in one line, and the way to reclaim them all: the per-row
    /// Remove is one model at a time, and dictation running through oMLX can
    /// leave every one of them sitting unused with nothing saying so.
    @ViewBuilder
    private var downloadedClear: some View {
        if let clearedNote {
            Text(clearedNote)
                .font(.system(size: 12))
                .foregroundStyle(Studio.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            let candidates = downloadCandidates
            let megabytes = candidates.reduce(0) { $0 + $1.sizeMB }
            let names = candidates.count == 1 ? candidates[0].displayName : "\(candidates.count) models"
            HStack(spacing: Studio.Space.s) {
                Text("HoldFn's downloads on this Mac: \(names) · \(ModelStatus.sizeLabel(megabytes))")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if confirmingClear {
                    Button("Delete now") { clearDownloaded() }
                    Button("Keep") { confirmingClear = false }
                } else {
                    Button("Clear…") { confirmingClear = true }
                        .help("Deletes the weights of every downloaded model but the one in use. Choosing a model again downloads it again.")
                }
            }
        }
    }

    private func clearDownloaded() {
        let candidates = downloadCandidates
        var removed: [String] = []
        var failed: [String] = []
        for model in candidates {
            do {
                try model.removeWeights()
                removed.append(model.displayName)
            } catch {
                failed.append(model.displayName)
            }
        }
        disk += 1
        confirmingClear = false
        if removed.isEmpty {
            failure = failed.isEmpty
                ? "No downloaded models were removed."
                : "Could not remove: \(failed.joined(separator: ", "))."
        } else {
            failure = failed.isEmpty
                ? nil
                : "Removed \(removed.joined(separator: ", ")) — \(failed.joined(separator: ", ")) could not be."
            clearedNote = "Removed \(removed.count == 1 ? removed[0] : "\(removed.count) models"). Choosing one again downloads it again."
        }
    }

    @ViewBuilder
    private func family(_ title: String, _ note: String, _ engine: Engine) -> some View {
        VStack(alignment: .leading, spacing: Studio.Space.xs) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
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
        let state = state(of: model.id)
        let found = Self.onDisk(model, state)
        let downloaded = found == .whole
        return HStack(alignment: .firstTextBaseline, spacing: Studio.Space.m) {
            VStack(alignment: .leading, spacing: 3) {
                label(model.displayName, state)
                Text(([model.technicalName, ModelStatus.size(model), found.note])
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.textSecondary)
            }
            Spacer(minLength: 0)
            switch state {
            case .inUse where MenuBarController.storedModelUnknown:
                // The stand-in for a model the settings name and this build
                // lacks, as the menu's row says: chosen, it is kept.
                Button("Use") {
                    choose(model)
                    disk += 1
                }
                .modelAction("Use", model.displayName)
            case .inUse, .loading:
                EmptyView()
            case .failed:
                Button("Try Again") { choose(model) }
                    .modelAction("Try Again", model.displayName)
            case .idle:
                // Named for what it actually does. A multi-gigabyte download
                // should never start behind a button labelled "Use".
                Button(downloaded ? "Use" : "Download & Use") { choose(model) }
                    .modelAction(downloaded ? "Use" : "Download & Use", model.displayName)
                if found != .none {
                    Button("Remove") { remove(model) }
                        .help("Deletes the weights from this Mac. Choosing it again downloads it again.")
                        .modelAction("Remove", model.displayName)
                }
            }
        }
        .padding(.vertical, Studio.Space.xs)
    }

    /// Where a model stands, from what the daemon reported — not from what was
    /// last clicked. "In use" only once it has loaded, and never after it failed.
    enum RowState: Equatable { case inUse, loading(downloading: Bool), failed, idle }

    /// What a row says of the weights on disk.
    enum OnDisk: Equatable {
        case none, whole
        /// The folder, but not all of it: a download that stopped part way,
        /// as one out of disk space does (holdfn#80). Download & Use fetches
        /// the rest; Remove clears it.
        case partial

        var note: String {
            switch self {
            case .none: return "not downloaded"
            case .whole: return "on this Mac"
            case .partial: return "download incomplete"
            }
        }
    }

    /// Whole only once all of it is there (`isWhole`). A model in use or
    /// loading is taken as found: its folder fills while it loads, and the
    /// row says so itself. `downloaded` and `whole` are parameters so the
    /// rule is checkable without a disk.
    static func onDisk(
        _ model: TranscriptionModel, _ state: RowState,
        downloaded: (TranscriptionModel) -> Bool = { $0.isDownloaded }, whole: (TranscriptionModel) -> Bool = { $0.isWhole }
    ) -> OnDisk {
        guard downloaded(model) else { return .none }
        switch state {
        case .inUse, .loading: return .whole
        case .failed, .idle: return whole(model) ? .whole : .partial
        }
    }

    private func state(of id: String) -> RowState {
        guard let status = menuBar?.model else { return .idle }
        if status.loading == id { return .loading(downloading: status.downloading) }
        if status.active == id { return .inUse }
        if status.failed == id { return .failed }
        return .idle
    }

    // MARK: - Somebody else's models

    private var custom: some View {
        HubSection(
            title: "Custom models through oMLX",
            note: onThisMac ? nil : "Your recordings are sent to \(OMLX.host.host() ?? "that server").",
            help: "oMLX is a local inference server for Apple Silicon. HoldFn lists the speech models it serves; add them in oMLX’s dashboard. On another machine, your recordings leave this Mac, and who can reach that server is up to you."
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
                .disabled(!omlxAnswered)
                Spacer(minLength: 0)
            }
        }
    }

    private func servedRow(_ name: String) -> some View {
        let id = OMLX.id(for: name)
        return HStack(alignment: .firstTextBaseline, spacing: Studio.Space.m) {
            VStack(alignment: .leading, spacing: 3) {
                label(name, state(of: id))
                Text(onThisMac
                    ? "served by oMLX on this Mac"
                    : "served by oMLX at \(OMLX.host.host() ?? "that server") — your audio goes there")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.textSecondary)
            }
            Spacer(minLength: 0)
            if state(of: id) == .idle || state(of: id) == .failed {
                Button(state(of: id) == .failed ? "Try Again" : "Use") {
                    choose(
                        TranscriptionModel(
                            id: id, displayName: name, engine: .omlx, whisperKitID: nil,
                            sizeMB: 0, languages: ["multi"], recommended: false))
                }
                .modelAction(state(of: id) == .failed ? "Try Again" : "Use", name)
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
                    .accessibilityLabel("oMLX server address")
                    .accessibilityInputLabels(["oMLX server", "Server address", "Address"])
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
        if keySource != .omlxSettings || !typedKey.isEmpty || omlxNeedsKey {
            HStack(spacing: Studio.Space.s) {
                SecureField("oMLX API key", text: $typedKey)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)
                    .accessibilityLabel("oMLX API key")
                Button("Save") {
                    storeKey(typedKey)
                    keySource = OMLXKey.source
                    Task { await refresh() }
                }
                .disabled(typedKey.isEmpty)
                if keySource == .typed {
                    Button("Clear") {
                        storeKey(nil)
                        typedKey = ""
                        keySource = OMLXKey.source
                        Task { await refresh() }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func storeKey(_ key: String?) {
        do {
            try OMLXKey.store(key)
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }

    // MARK: -

    private var onThisMac: Bool {
        OMLX.host.host().map(OMLX.isLoopback) ?? false
    }

    private func label(_ text: String, _ state: RowState) -> some View {
        HStack(spacing: Studio.Space.s) {
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Studio.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            switch state {
            case .inUse:
                badge("In use", Studio.accentInk)
            case .loading(let downloading):
                // The percentage is the bytes on disk (`downloadedFraction`);
                // the loaders report none, and a made-up one is worse.
                ProgressView().controlSize(.mini)
                Text(!downloading ? "Loading…"
                    : menuBar?.model.downloadFraction.map { "Downloading · \(ModelStatus.percent($0))" } ?? "Downloading…")
                    .font(.system(size: 11))
                    .foregroundStyle(Studio.textSecondary)
            case .failed:
                badge("Did not load", Studio.errorInk)
            case .idle:
                EmptyView()
            }
        }
    }

    private func badge(_ text: String, _ ink: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(ink)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(ink.opacity(0.08), in: Capsule())
    }

    private func choose(_ model: TranscriptionModel) {
        menuBar?.choose(modelID: model.id)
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
        keySource = OMLXKey.source
        do {
            served = try await OMLX.speechModels()
            omlxTrouble = nil
            omlxAnswered = true
            omlxNeedsKey = false
        } catch {
            served = []
            let trouble = error as? OMLX.Trouble
            // A timeout may be a host that never took the connection: no
            // dashboard to open there.
            omlxAnswered = trouble != .unreachable && trouble != .timedOut
            omlxNeedsKey = trouble == .needsKey
            // Said here, beside the field, rather than the error's own
            // wording, which points at this very pane from elsewhere.
            omlxTrouble = omlxNeedsKey
                ? "oMLX wants an API key. Paste the one from its dashboard below, or switch off its key check there."
                : error.localizedDescription
        }
        omlxLoaded = true
    }
}

extension View {
    /// Five rows each with a "Download & Use" were five buttons VoiceOver
    /// and Voice Control could not tell apart: each is named for its model.
    func modelAction(_ action: String, _ model: String) -> some View {
        accessibilityLabel("\(action) \(model)")
            // "&" is no word to say: "Download Parakeet v3" does too.
            .accessibilityInputLabels(["\(action) \(model)"] + (action.contains("&") ? ["Download \(model)"] : []))
    }
}

// MARK: - About

struct AboutPane: View {
    /// When a downloaded update goes in (`Updater.installIfIdle`).
    nonisolated static let feedbackHelp = "HoldFn is source-available on GitHub. Report an Issue opens a new issue with the app version, macOS version and Mac model filled in, and nothing else. You see it all before you send it; GitHub needs an account. Contribute shows how to send a fix."
    nonisolated static let installNote = "An update installs once the Mac is idle and no HoldFn window is open, or when HoldFn quits. Off, HoldFn asks first."

    /// Sparkle's switches, as it keeps them (`Updater.automaticallyChecks`).
    @State private var checks = Updater.shared.automaticallyChecks
    @State private var installs = Updater.shared.automaticallyInstalls
    /// The iPhone beta link; nil hides the row (`Feedback.testFlight`).
    var beta: URL? = Feedback.testFlight

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "\(short) (\($0))" } ?? short
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.xl) {
            // The lockup, as Meetfacts' About has it: the tile about twice
            // the cap height, half the cap height from the name (Branding/brand.md).
            HStack(spacing: 6) {
                BrandTile(points: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text("HoldFn")
                        .font(.system(size: 22, weight: .semibold))
                        .kerning(-0.3)
                        .foregroundStyle(Studio.textPrimary)
                    Text("Version \(version)")
                        .font(.system(size: 12))
                        .foregroundStyle(Studio.textSecondary)
                        .textSelection(.enabled)
                }
            }

            HubSection(title: "Updates") {
                Toggle("Check for updates automatically", isOn: $checks)
                    .onChange(of: checks) {
                        Updater.shared.automaticallyChecks = checks
                        installs = Updater.shared.automaticallyInstalls
                    }
                    .hubHelp("Once a day, from updates.holdfn.com.")
                Toggle("Download and install updates automatically", isOn: $installs)
                    .onChange(of: installs) { Updater.shared.automaticallyInstalls = installs }
                    .disabled(!checks)
                    .hubHelp(Self.installNote)
                Button {
                    Updater.shared.checkForUpdates()
                } label: {
                    Label("Check for Updates…", systemImage: "arrow.down.circle")
                }
            }
            .disabled(!Updater.shared.canCheck)

            HubSection(title: "Feedback", help: Self.feedbackHelp) {
                HStack(spacing: Studio.Space.s) {
                    Button {
                        NSWorkspace.shared.open(Feedback.currentIssue)
                    } label: {
                        Label("Report an Issue…", systemImage: "exclamationmark.bubble")
                    }
                    Button {
                        NSWorkspace.shared.open(Feedback.contributing)
                    } label: {
                        Label("Contribute", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                }
                if let beta {
                    Button {
                        NSWorkspace.shared.open(beta)
                    } label: {
                        Label("Try HoldFn for iPhone", systemImage: "iphone")
                    }
                    .hubHelp("Join the beta on TestFlight.")
                }
            }

            HubSection(title: "Acknowledgements") {
                Button {
                    let dir = FileManager.default.temporaryDirectory
                    if let url = try? Notices.write(to: dir) { NSWorkspace.shared.open(url) }
                } label: {
                    Label("Open Acknowledgements", systemImage: "doc.text")
                }
            }

            Text(PrivacyLine.text(omlxHost: Config.omlxHost()))
                .font(.system(size: 12))
                .foregroundStyle(Studio.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .hubHelp("Transcribing on an oMLX server sends it your recording; rephrasing there sends it the take’s text. HoldFn uses the network to activate a licence and check it with Polar about once a week, to check for updates, and to download speech models. It keeps the last transcript for 24 hours so a lost take can be recovered: no history, and you can turn it off under Dictation.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
