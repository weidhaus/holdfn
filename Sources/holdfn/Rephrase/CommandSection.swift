import SwiftUI

/// Settings › Dictation › Command Mode: the switch, its modifier, the
/// check, and your saved commands.
struct CommandSection: View {
    let hotkey: Hotkey
    let latch: LatchKey?
    let pro: Bool
    /// The saved commands' file; a scratch one in `selftest`.
    var url: URL = SavedCommands.defaultURL

    @State private var on = true
    @State private var storedModifier: String?
    @State private var check = true
    @State private var rephraseOn = true
    @State private var rephraseModifier: RephraseModifier?
    @State private var commands: [SavedCommand] = []
    @State private var loaded = false
    @State private var failure: String?

    private func load() {
        let file = CommandSettings.fromFile()
        on = file.on
        storedModifier = file.modifier
        check = file.check
        let rephrase = RephraseSettings.fromFile()
        rephraseOn = rephrase.on
        rephraseModifier = RephraseModifier.resolve(rephrase.modifier, hotkey: hotkey, latch: latch)
        commands = SavedCommands.read(url)
        loaded = true
    }

    var body: some View {
        HubSection(title: "Command Mode", note: pro ? "Changes apply from the next take." : nil) {
            if pro {
                controls
            } else {
                ProLocked(feature: .commandMode, note: "Without it, holding the modifier does nothing.", showsBuy: false)
            }
        }
        .onAppear(perform: load)
    }

    @ViewBuilder
    private var controls: some View {
        Toggle("Edit selected text by saying what to change", isOn: saved($on, as: CommandSettings.onKey))
        hubNote("Select text in any app, hold the key below with your push-to-talk key, and say the change: “make this shorter”, “bullet points”, “translate to German”, “reply that Thursday works”. The result replaces your selection; ⌘Z undoes it. With nothing selected, say what to write and it is typed at the cursor. It uses Rephrase’s model, so it stays on this Mac unless you chose a remote oMLX server.")
        if !rephraseOn {
            Label("Turn on Rephrase above: Command Mode uses its model.", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Studio.errorInk)
        }
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Studio.Space.m, verticalSpacing: Studio.Space.s) {
            GridRow {
                Text("Hold with your key").font(.system(size: 13)).foregroundStyle(Studio.textPrimary)
                Picker("Hold with your key", selection: modifierBinding) {
                    Text("Off").tag(RephraseModifier.off)
                    ForEach(CommandSettings.options(hotkey: hotkey, latch: latch, rephrase: rephraseModifier), id: \.self) {
                        Text($0.label).tag($0.rawValue)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            hubNote("Not your push-to-talk key, the hands-free key or Rephrase’s. Hold it and say nothing to run your last command again on a new selection.", indented: false)
        }
        .padding(.leading, 20)
        .disabled(!on)
        Toggle("Check the result before it replaces anything", isOn: saved($check, as: CommandSettings.checkKey))
            .disabled(!on)
        hubNote("If the result drops a “not”, a number or a date, or adds one, that you didn’t ask to change, your selection stays as it was and the result goes to the clipboard instead, for ⌘V if you want it anyway.")

        Text("Saved commands")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Studio.textPrimary)
            .padding(.top, Studio.Space.s)
        hubNote("Say the phrase as the whole command, or first: “bullets, dates first” adds “dates first” to it.", indented: false)
        ForEach($commands) { $command in
            HStack(alignment: .firstTextBaseline, spacing: Studio.Space.s) {
                TextField("When I say", text: $command.phrase, prompt: Text("bullets"))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 120)
                    .accessibilityLabel("When I say")
                Image(systemName: "arrow.right")
                    .font(.system(size: 11))
                    .foregroundStyle(Studio.textSecondary)
                    .accessibilityHidden(true)
                TextField("Do", text: $command.instruction, prompt: Text("Turn this into a bulleted list"), axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                    .accessibilityLabel("Do")
                Button {
                    commands.removeAll { $0.id == command.id }
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help("Remove this command")
                .accessibilityLabel("Remove “\(command.phrase)”")
            }
        }
        HStack(spacing: Studio.Space.s) {
            Button {
                commands.append(SavedCommand(phrase: "", instruction: ""))
            } label: {
                Label("Add Command", systemImage: "plus")
            }
            Spacer(minLength: 0)
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.errorInk)
            }
        }
        .onChange(of: commands) { _, now in
            guard loaded else { return }
            do {
                try SavedCommands.write(now, to: url)
                failure = nil
            } catch {
                failure = "Could not save: \(error.localizedDescription)"
            }
        }
    }

    private var modifierBinding: Binding<String> {
        Binding(
            get: {
                CommandSettings.resolve(storedModifier, hotkey: hotkey, latch: latch, rephrase: rephraseModifier)?.rawValue
                    ?? RephraseModifier.off
            },
            set: {
                storedModifier = $0
                save(CommandSettings.modifierKey, $0)
            })
    }

    private func saved<T>(_ state: Binding<T>, as key: String) -> Binding<T> {
        Binding(get: { state.wrappedValue }, set: {
            state.wrappedValue = $0
            save(key, $0)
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
