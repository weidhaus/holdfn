import SwiftUI

/// Settings › Dictation › Rephrase: the switch, each style's words, the
/// modifier, the model and how long to wait for it.
struct RephraseSection: View {
    let hotkey: Hotkey
    /// The hands-free latch, which the modifier must not share.
    let latch: LatchKey?
    let pro: Bool
    /// Stand-ins for what is otherwise read on appear — whether Apple's model
    /// can run, oMLX's text models — so the section can be rendered without
    /// asking the system or a server.
    private let preset: (apple: AppleRephrase.Problem?, served: [String])?

    @State private var on: Bool
    @State private var words: [RephraseStyle: String]
    @State private var storedModifier: String?
    @State private var model: String
    @State private var timeout: Double
    @State private var served: [String]
    @State private var appleProblem: AppleRephrase.Problem?
    @State private var failure: String?

    init(hotkey: Hotkey, latch: LatchKey?, pro: Bool, preset: (apple: AppleRephrase.Problem?, served: [String])? = nil) {
        self.hotkey = hotkey
        self.latch = latch
        self.pro = pro
        self.preset = preset
        let file = RephraseSettings.fromFile()
        let fresh = RephraseSettings()
        _on = State(initialValue: file.on)
        // A style still on its defaults shows them as the placeholder.
        _words = State(initialValue: Dictionary(uniqueKeysWithValues: RephraseStyle.allCases.map { style in
            let list = file.words[style] ?? []
            return (style, list == fresh.words[style] ? "" : list.joined(separator: ", "))
        }))
        _storedModifier = State(initialValue: file.modifier)
        _model = State(initialValue: file.model.stored)
        _timeout = State(initialValue: file.timeout)
        _served = State(initialValue: preset?.served ?? [])
        _appleProblem = State(initialValue: preset?.apple)
    }

    var body: some View {
        HubSection(title: "Rephrase", note: pro ? "Changes apply from the next take." : nil) {
            if pro {
                controls
            } else {
                ProLocked(
                    feature: .rephrase, note: "Without it, a trigger word is typed as you said it.", showsBuy: false)
            }
        }
        .task {
            guard pro, preset == nil else { return }
            appleProblem = AppleRephrase.problem
            served = (try? await OMLX.languageModels()) ?? []
        }
    }

    @ViewBuilder
    private var controls: some View {
        Toggle("Rephrase a take when you ask for it", isOn: $on)
            .onChange(of: on) { save(RephraseSettings.onKey, on) }
        hubNote("Pause, then say one of these words to end a take, or hold the key below while you dictate, and a language model tidies what you said before it is typed. Said without a pause, as in “send it as an email”, they are typed as words. Text you already typed is never touched, and Copy Last Transcript keeps what you said.")
        Group {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Studio.Space.m, verticalSpacing: Studio.Space.s) {
                ForEach(RephraseStyle.allCases, id: \.self) { style in
                    GridRow {
                        Text(style.title)
                            .font(.system(size: 13))
                            .foregroundStyle(Studio.textPrimary)
                        VStack(alignment: .leading, spacing: 2) {
                            TextField(style.defaultWords.joined(separator: ", "), text: wordsBinding(style))
                                .textFieldStyle(.roundedBorder)
                                .frame(maxWidth: 260)
                                .accessibilityLabel("Words for \(style.title)")
                            Text(style.blurb)
                                .font(.system(size: 12))
                                .foregroundStyle(Studio.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(.leading, 20)
            hubNote("Separate words with commas. English and German words both work in a take of either language.")

            Picker("Or hold while you dictate", selection: modifierBinding) {
                Text("Off").tag(RephraseModifier.off)
                ForEach(RephraseModifier.options(hotkey: hotkey, latch: latch), id: \.self) { modifier in
                    Text(modifier.label).tag(modifier.rawValue)
                }
            }
            .fixedSize()
            hubNote("Held with your key at any moment of a take, with nothing said, it rephrases that take. In a hands-free take, hold it as you tap the key to finish. Your push-to-talk key and the hands-free key are left out.")

            Picker("Model", selection: $model) {
                Text("Apple Intelligence, on this Mac").tag(RephraseModel.apple.stored)
                ForEach(omlxChoices, id: \.self) { name in
                    Text(served.contains(name) ? "\(name) · oMLX" : "\(name) · oMLX, not answering")
                        .tag(OMLX.id(for: name))
                }
            }
            .fixedSize()
            .onChange(of: model) { save(RephraseSettings.modelKey, model) }
            modelNote

            Picker("Type it as spoken after", selection: $timeout) {
                ForEach([10.0, 15, 20, 30, 60], id: \.self) { seconds in
                    Text("\(Int(seconds)) seconds").tag(seconds)
                }
            }
            .fixedSize()
            .onChange(of: timeout) { save(RephraseSettings.timeoutKey, timeout) }
            hubNote("If the model is slow, can’t run or declines, the take is typed as you said it, and the overlay says why. Press Esc while it is rephrasing to do that at once.")
        }
        .disabled(!on)
        if let failure {
            Label(failure, systemImage: "exclamationmark.triangle")
                .font(.system(size: 12))
                .foregroundStyle(Studio.errorInk)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Under the model: where the text goes, and why Apple's model cannot
    /// run when it cannot.
    @ViewBuilder
    private var modelNote: some View {
        if case .omlx = RephraseModel(stored: model) {
            let host = OMLX.host.host() ?? OMLX.host.absoluteString
            hubNote(OMLX.isLoopback(host)
                ? "The text of each take you rephrase goes to oMLX on this Mac, and stays on it."
                : "The text of each take you rephrase is sent to \(host), so it leaves this Mac. Without Rephrase only audio goes there, and only when an oMLX speech model transcribes.")
            if OMLX.insecureWarning(for: OMLX.host) != nil {
                problem("\(host) is plain HTTP, so the text travels to it unencrypted.")
            }
        } else if let appleProblem {
            problem(appleProblem.detail)
        } else {
            hubNote("Apple’s on-device model: nothing you say leaves this Mac.")
        }
    }

    private func problem(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 12))
            .foregroundStyle(Studio.errorInk)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 20)
    }

    /// oMLX's text models, and the chosen one even while the server is not
    /// answering, so the picker never shows a blank.
    private var omlxChoices: [String] {
        guard case .omlx(let chosen) = RephraseModel(stored: model), !served.contains(chosen) else { return served }
        return served + [chosen]
    }

    private func wordsBinding(_ style: RephraseStyle) -> Binding<String> {
        Binding(
            get: { words[style] ?? "" },
            set: { typed in
                words[style] = typed
                do {
                    try RephraseSettings.save(words: typed, for: style)
                    failure = nil
                } catch {
                    failure = error.localizedDescription
                }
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
