import SwiftUI

/// Settings › Dictation › Rephrase: the switch, each style's words, the
/// modifier, the model and how long to wait for it.
struct RephraseSection: View {
    let hotkey: Hotkey
    /// The hands-free latch, which the modifier must not share.
    let latch: LatchKey?
    /// Stand-ins for what is otherwise read on appear — whether Apple's model
    /// can run, oMLX's text models — so the section can be rendered without
    /// asking the system or a server.
    private let preset: (apple: AppleRephrase.Problem?, served: [String])?

    // The settings file's values, read by `load` as the section appears.
    @State private var on = true
    @State private var words: [RephraseStyle: String] = [:]
    @State private var storedModifier: String?
    @State private var model = RephraseModel.apple.stored
    @State private var timeout = RephraseSettings.defaultTimeout
    @State private var served: [String]
    /// What Ollama and LM Studio serve on this Mac; none when not running.
    @State private var local: [LocalModelServer: [String]] = [:]
    /// oMLX answered at all, so "serves no text models" can be told apart
    /// from "not running".
    @State private var omlxAnswered = false
    @State private var looking = false
    /// oMLX has been asked what it serves, so a choice it lacks is news.
    @State private var asked: Bool
    @State private var appleProblem: AppleRephrase.Problem?
    @State private var failure: String?
    /// The words field being edited, saved as it is left (`saveWords`).
    @FocusState private var editing: RephraseStyle?

    init(hotkey: Hotkey, latch: LatchKey?, preset: (apple: AppleRephrase.Problem?, served: [String])? = nil) {
        self.hotkey = hotkey
        self.latch = latch
        self.preset = preset
        _served = State(initialValue: preset?.served ?? [])
        _asked = State(initialValue: preset != nil)
        _appleProblem = State(initialValue: preset?.apple)
    }

    /// The settings file, read as the section appears: not in `init`, which
    /// every render of the pane runs.
    private func load() {
        let file = RephraseSettings.fromFile()
        on = file.on
        // A style still on its defaults shows them as the placeholder.
        words = Dictionary(uniqueKeysWithValues: RephraseStyle.allCases.map { style in
            let list = file.words[style] ?? []
            return (style, list == style.defaultWords ? "" : list.joined(separator: ", "))
        })
        storedModifier = file.modifier
        model = file.model.stored
        timeout = file.timeout
    }

    var body: some View {
        HubSection(title: "Rephrase") {
            controls
        }
        .onAppear(perform: load)
        .onDisappear { if let editing { saveWords(editing) } }
        .task {
            guard preset == nil else { return }
            appleProblem = AppleRephrase.problem
            await look()
        }
    }

    @ViewBuilder
    private var controls: some View {
        Toggle("Rephrase when you ask", isOn: saved($on, as: RephraseSettings.onKey))
            .hubHelp("End a take with a pause and one of these words, or hold the key below while you dictate. A language model tidies the take before it is typed. Said mid-sentence, as in “send it as an email”, the words are typed as usual. Separate words with commas; English and German both work. Copy Last Transcript keeps what you said. Changes apply from the next take.")
        // One grid, at the switch's label: the words, then the modifier, the
        // model and the wait, every control in one column. A note outside a
        // row runs the grid's whole width, under the labels. Only controls in
        // the rows: a note in one was measured at another width than it got.
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Studio.Space.m, verticalSpacing: Studio.Space.s) {
            ForEach(RephraseStyle.allCases, id: \.self) { style in
                GridRow {
                    label(style.title)
                    TextField(style.defaultWords.joined(separator: ", "), text: wordsBinding(style))
                        .focused($editing, equals: style)
                        .onSubmit { saveWords(style) }
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 260)
                        .accessibilityLabel("Words for \(style.title)")
                        .hubHelp(style.blurb)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            GridRow {
                label("Or hold")
                Picker("Or hold", selection: modifierBinding) {
                    Text("Off").tag(RephraseModifier.off)
                    ForEach(RephraseModifier.options(hotkey: hotkey, latch: latch), id: \.self) { modifier in
                        Text(modifier.label).tag(modifier.rawValue)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .hubHelp("Hold it with your key at any moment of a take to rephrase it without a word. Hands-free, hold it as you tap the key to finish.")
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GridRow {
                label("Model")
                // As wide as its title when that fits, and no wider than the
                // card when it does not: fixed to its title, a long oMLX name
                // widened the card past the window. AppKit cuts the title's
                // end, so what the choice's state is goes in the note below.
                ViewThatFits(in: .horizontal) {
                    modelPicker.fixedSize()
                    modelPicker.frame(maxWidth: 320, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            modelNote
            onlyApple

            GridRow {
                label("Give up after")
                Picker("Give up after", selection: saved($timeout, as: RephraseSettings.timeoutKey)) {
                    ForEach(Self.timeouts(with: timeout), id: \.self) { seconds in
                        Text("\(seconds.formatted()) seconds").tag(seconds)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .hubHelp("If the model is slow, can’t run or declines, the take is typed as you said it. Press Esc while it works to do that at once.")
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.leading, 20)
        .onChange(of: editing) { left, _ in if let left { saveWords(left) } }
        .disabled(!on)
        if let failure {
            Label(failure, systemImage: "exclamationmark.triangle")
                .font(.system(size: 12))
                .foregroundStyle(Studio.errorInk)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var modelPicker: some View {
        Picker("Model", selection: saved($model, as: RephraseSettings.modelKey)) {
            Text("Apple Intelligence, on this Mac").tag(RephraseModel.apple.stored)
            if !omlxChoices.isEmpty {
                Section("oMLX") {
                    ForEach(omlxChoices, id: \.self) { name in
                        Text("\(name) · oMLX").tag(OMLX.id(for: name))
                    }
                }
            }
            ForEach(LocalModelServer.allCases) { server in
                let names = localChoices(server)
                if !names.isEmpty {
                    Section(server.name) {
                        ForEach(names, id: \.self) { name in
                            Text("\(name) · \(server.name)").tag(server.id(for: name))
                        }
                    }
                }
            }
        }
        .labelsHidden()
    }

    /// Ask every server what it serves now: on appear, and from Look Again
    /// after one was started.
    private func look() async {
        looking = true
        async let omlx: [String]? = try? OMLX.languageModels()
        async let ollama = LocalModelServer.ollama.models()
        async let lmStudio = LocalModelServer.lmStudio.models()
        let (o, ol, lm) = await (omlx, ollama, lmStudio)
        served = o ?? []
        omlxAnswered = o != nil
        local = [.ollama: ol, .lmStudio: lm]
        asked = true
        looking = false
    }

    /// Only Apple's model to choose: why, and a way to look again once a
    /// server is running.
    @ViewBuilder
    private var onlyApple: some View {
        if asked, preset == nil, served.isEmpty, local.values.allSatisfy(\.isEmpty) {
            let omlxHost = OMLX.host.host() ?? OMLX.host.absoluteString
            HStack(alignment: .firstTextBaseline, spacing: Studio.Space.s) {
                // A warning, not a grey note: it is why the picker holds
                // one model, and it was read past.
                problem(omlxAnswered ? "oMLX is running but serves no text models." : "No oMLX, Ollama or LM Studio found.")
                    .hubHelp(omlxAnswered
                        ? "oMLX at \(omlxHost) answered but serves no text (LLM) models, and Ollama and LM Studio aren’t running on this Mac. Load a text model in any of them, then look again."
                        : "Models from oMLX (\(omlxHost)), or Ollama or LM Studio on this Mac, appear here while one runs with a text model loaded.")
                Spacer(minLength: Studio.Space.s)
                Button(looking ? "Looking…" : "Look Again") { Task { await look() } }
                    .disabled(looking)
            }
        }
    }

    /// Under the model: where the text goes, and why Apple's model cannot
    /// run when it cannot.
    @ViewBuilder
    private var modelNote: some View {
        if case .omlx(let chosen) = RephraseModel(stored: model) {
            let host = OMLX.host.host() ?? OMLX.host.absoluteString
            if asked, !served.contains(chosen) {
                problem("oMLX isn’t serving this model now.")
            }
            hubNote(OMLX.isLoopback(host) ? "Stays on this Mac." : "Text is sent to \(host).", indented: false)
            if OMLX.insecureWarning(for: OMLX.host) != nil {
                problem("Plain HTTP: the text travels unencrypted.")
            }
        } else if case .local(let server, let chosen) = RephraseModel(stored: model) {
            if asked, !(local[server] ?? []).contains(chosen) {
                problem("\(server.name) isn’t serving this model now.")
            }
            hubNote("Stays on this Mac.", indented: false)
        } else if let appleProblem {
            problem(appleProblem.detail)
        } else {
            hubNote("Stays on this Mac.", indented: false)
        }
    }

    /// A row's label, in the grid's first column.
    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Studio.textPrimary)
    }

    private func problem(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 12))
            .foregroundStyle(Studio.errorInk)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// oMLX's text models, and the chosen one even while the server is not
    /// answering, so the picker never shows a blank.
    private var omlxChoices: [String] {
        guard case .omlx(let chosen) = RephraseModel(stored: model), !served.contains(chosen) else { return served }
        return served + [chosen]
    }

    /// A local server's models, and the chosen one even while it is not
    /// running, so the picker never shows a blank.
    private func localChoices(_ server: LocalModelServer) -> [String] {
        let names = local[server] ?? []
        guard case .local(server, let chosen) = RephraseModel(stored: model), !names.contains(chosen) else { return names }
        return names + [chosen]
    }

    /// The timeout picker's choices: the presets, with a value set by hand
    /// in the settings file (25, 120) among them rather than shown as a
    /// blank. Pure.
    nonisolated static func timeouts(with current: Double) -> [Double] {
        let presets: [Double] = [10, 15, 20, 30, 60]
        return presets.contains(current) ? presets : (presets + [current]).sorted()
    }

    private func wordsBinding(_ style: RephraseStyle) -> Binding<String> {
        Binding(get: { words[style] ?? "" }, set: { words[style] = $0 })
    }

    /// A style's words, written back once typed: on Return, or as the field
    /// is left — not at every keystroke.
    private func saveWords(_ style: RephraseStyle) {
        do {
            try RephraseSettings.save(words: words[style] ?? "", for: style)
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }

    /// `state`, written to the settings file as it is changed here — never
    /// as `load` sets it.
    private func saved<T>(_ state: Binding<T>, as key: String) -> Binding<T> {
        Binding(get: { state.wrappedValue }, set: {
            state.wrappedValue = $0
            save(key, $0)
        })
    }

    /// The modifier in effect: a stored one that now clashes with the key
    /// shows, and is, the one that replaces it.
    private var modifierBinding: Binding<String> {
        Binding(
            get: { RephraseModifier.resolve(storedModifier, hotkey: hotkey, latch: latch)?.rawValue ?? RephraseModifier.off },
            set: {
                storedModifier = $0
                save(RephraseSettings.modifierKey, $0)
            })
    }

    private func save(_ key: String, _ value: Any) {
        do {
            try Config.set(key, to: value)
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }
}
