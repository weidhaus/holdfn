import SwiftUI

/// Settings › Translate: speak one language, write in another. The
/// switch, the language, and the model: HoldFn's own, downloaded here as
/// the speech models are, or a text model on oMLX. Pro.
struct TranslatePane: View {
    let pro: Bool
    let menuBar: MenuBarController?
    /// oMLX's text models, given rather than asked for, so a snapshot needs
    /// no server.
    private let preset: [String]?
    /// Dictation's key and hands-free key, which Translate's modifier
    /// avoids, as `RephrasePane` reads them.
    private let hotkey: Hotkey
    private let latch: LatchKey?

    init(pro: Bool = LicenceStore.allowsPro, menuBar: MenuBarController? = nil, preset: [String]? = nil) {
        self.pro = pro
        self.menuBar = menuBar
        self.preset = preset
        let key = menuBar?.current.hotkey ?? Config.hotkey() ?? .default
        hotkey = key
        latch = (Config.bool("sticky_hold") ?? true) ? LatchKey.resolve(Config.string("latch_key"), for: key) : nil
        _served = State(initialValue: preset ?? [])
        _asked = State(initialValue: preset != nil)
    }

    @State private var on = false
    @State private var target = TranslateSettings().target
    @State private var model = TranslateModel.local.stored
    @State private var timeout = TranslateSettings.defaultTimeout
    @State private var storedModifier: String?
    /// Rephrase's and Command Mode's modifiers, which Translate's avoids.
    @State private var taken: [RephraseModifier] = []
    @State private var served: [String]
    @State private var asked: Bool
    @State private var looking = false
    @State private var failure: String?
    private var download = TranslateModelDownload.shared

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.xl) {
            if pro {
                settings
                FunctionKeysSection(
                    menuBar: menuBar, hotkey: hotkey, latch: latch, pro: pro, translateOnly: true,
                    note: modifierOptions.isEmpty
                        ? "Your push-to-talk key, hands-free key, Rephrase and Command already use every modifier, so there is none left to hold with \(FunctionKeys.label(hotkey)) for Translate."
                        : nil)
                modelSection
            } else {
                HubSection(title: "Translate") {
                    ProLocked(feature: .translate)
                }
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.errorInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear(perform: load)
        .task {
            guard pro, preset == nil else { return }
            download.refresh()
            await look()
        }
    }

    private func load() {
        let file = TranslateSettings.fromFile()
        on = file.on
        target = file.target
        model = file.model.stored
        timeout = file.timeout
        storedModifier = file.modifier
        let rephrase = RephraseSettings.fromFile()
        let rephraseModifier = rephrase.on ? RephraseModifier.resolve(rephrase.modifier, hotkey: hotkey, latch: latch) : nil
        let commands = CommandSettings.fromFile()
        let commandModifier = rephrase.on && commands.on
            ? CommandSettings.resolve(commands.modifier, hotkey: hotkey, latch: latch, rephrase: rephraseModifier) : nil
        taken = [rephraseModifier, commandModifier].compactMap { $0 }
    }

    private var modifierOptions: [RephraseModifier] {
        TranslateSettings.options(hotkey: hotkey, latch: latch, taken: taken)
    }

    /// Translate's modifier, held with the push-to-talk key: one take
    /// translated, whatever the switch says.
    @ViewBuilder
    private var modifierRow: some View {
        if !modifierOptions.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: Studio.Space.m) {
                label("Translate one take")
                Picker("Translate one take", selection: modifierBinding) {
                    Text("Off").tag(RephraseModifier.off)
                    ForEach(modifierOptions, id: \.self) { Text($0.label).tag($0.rawValue) }
                }
                .labelsHidden()
                .fixedSize()
                Text("held with \(FunctionKeys.label(hotkey))")
                    .font(.system(size: 13))
                    .foregroundStyle(Studio.textSecondary)
            }
            .hubHelp("Hold it with your push-to-talk key to translate that take, even with Translate every take off.")
        }
    }

    private var modifierBinding: Binding<String> {
        Binding(
            get: {
                TranslateSettings.resolve(storedModifier, hotkey: hotkey, latch: latch, taken: taken)?.rawValue
                    ?? RephraseModifier.off
            },
            set: {
                storedModifier = $0
                do {
                    try Config.set(TranslateSettings.modifierKey, to: $0)
                    failure = nil
                } catch {
                    failure = error.localizedDescription
                }
            })
    }

    private var settings: some View {
        HubSection(
            title: "Translate",
            help: "Speak in any language; HoldFn types the take in the one you choose. A take already in that language is typed as it is. Numbers, names from your vocabulary, addresses and every “not” are checked: if the translation loses one, you get what you said instead. Tones can choose their own language. Changes apply from the next take."
        ) {
            Toggle("Translate every take", isOn: saved($on, as: TranslateSettings.onKey))
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Studio.Space.m, verticalSpacing: Studio.Space.s) {
                GridRow {
                    label("Write in")
                    Picker("Write in", selection: saved($target, as: TranslateSettings.targetKey)) {
                        ForEach(TranslateLanguage.all) { Text($0.name).tag($0.code) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                GridRow {
                    label("Give up after")
                    Picker("Give up after", selection: saved($timeout, as: TranslateSettings.timeoutKey)) {
                        ForEach(RephraseSection.timeouts(with: timeout), id: \.self) { seconds in
                            Text("\(seconds.formatted()) seconds").tag(seconds)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .hubHelp("If the model is slow or can’t run, the take is typed as you said it. Press Esc while it works to do that at once.")
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            // Not disabled with the switch off: the Translate key uses the
            // same language and wait, and greyed-out pickers were all but
            // unreadable in dark mode.
            .padding(.leading, 20)
            modifierRow
        }
    }

    private var modelSection: some View {
        HubSection(
            title: "Model",
            help: "HoldFn’s model is Google’s TranslateGemma 4B, downloaded from Hugging Face once and run on this Mac: nothing you say leaves it. Or use a text model your oMLX server runs."
        ) {
            ViewThatFits(in: .horizontal) {
                modelPicker.fixedSize()
                modelPicker.frame(maxWidth: 320, alignment: .leading)
            }
            switch TranslateModel(stored: model) {
            case .local: localRow
            case .omlx(let chosen): omlxNote(chosen)
            }
        }
    }

    private var modelPicker: some View {
        Picker("Model", selection: saved($model, as: TranslateSettings.modelKey)) {
            Text("HoldFn’s model (\(TranslateGemma.displayName))").tag(TranslateModel.local.stored)
            if !omlxChoices.isEmpty {
                Section("oMLX") {
                    ForEach(omlxChoices, id: \.self) { name in
                        Text("\(name) · oMLX").tag(OMLX.id(for: name))
                    }
                }
            }
        }
        .labelsHidden()
    }

    /// HoldFn's own model: where it stands, and the one thing to do next.
    private var localRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: Studio.Space.m) {
            VStack(alignment: .leading, spacing: 3) {
                Text(TranslateGemma.displayName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Studio.textPrimary)
                Text([TranslateGemma.sizeLabel, Self.status(download.state)].joined(separator: " · "))
                    .font(.system(size: 12))
                    .foregroundStyle(download.state.isFailure ? Studio.errorInk : Studio.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if case .downloading(let done) = download.state {
                    ProgressView(value: done)
                        .frame(maxWidth: 260)
                        .accessibilityLabel("Downloading \(TranslateGemma.displayName)")
                }
            }
            Spacer(minLength: 0)
            switch download.state {
            case .absent:
                Button("Download") { download.start() }
                    .modelAction("Download", TranslateGemma.displayName)
            case .failed:
                Button("Try Again") { download.start() }
                    .modelAction("Try Again", TranslateGemma.displayName)
            case .downloading:
                Button("Cancel") { download.cancel() }
                    .modelAction("Cancel", TranslateGemma.displayName)
            case .checking:
                EmptyView()
            case .ready:
                Button("Delete") { download.delete() }
                    .help("Deletes the model from this Mac. Download it again to translate with it.")
                    .modelAction("Delete", TranslateGemma.displayName)
            }
        }
        .padding(.vertical, Studio.Space.xs)
    }

    /// The row's second line. Pure.
    nonisolated static func status(_ state: TranslateModelDownload.State) -> String {
        switch state {
        case .absent: return "not downloaded"
        case .downloading(let done): return "downloading, \(Int((done * 100).rounded(.down)))%"
        case .checking: return "checking the download…"
        case .ready: return "on this Mac"
        case .failed(let why): return "couldn’t download: \(why)"
        }
    }

    @ViewBuilder
    private func omlxNote(_ chosen: String) -> some View {
        let host = OMLX.host.host() ?? OMLX.host.absoluteString
        if asked, !served.contains(chosen) {
            HStack(alignment: .firstTextBaseline, spacing: Studio.Space.s) {
                Label("oMLX isn’t serving this model now.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.errorInk)
                Spacer(minLength: Studio.Space.s)
                Button(looking ? "Looking…" : "Look Again") { Task { await look() } }
                    .disabled(looking)
            }
        }
        hubNote(OMLX.isLoopback(host) ? "Stays on this Mac." : "Text is sent to \(host).", indented: false)
    }

    /// oMLX's text models, and the chosen one even while it is not served.
    private var omlxChoices: [String] {
        guard case .omlx(let chosen) = TranslateModel(stored: model), !served.contains(chosen) else { return served }
        return served + [chosen]
    }

    private func look() async {
        looking = true
        served = (try? await OMLX.languageModels()) ?? []
        asked = true
        looking = false
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Studio.textPrimary)
    }

    private func saved<T>(_ state: Binding<T>, as key: String) -> Binding<T> {
        Binding(get: { state.wrappedValue }, set: {
            state.wrappedValue = $0
            do {
                try Config.set(key, to: $0)
                failure = nil
            } catch {
                failure = error.localizedDescription
            }
        })
    }
}

extension TranslateModelDownload.State {
    var isFailure: Bool { if case .failed = self { return true } else { return false } }
}
