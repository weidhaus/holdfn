import AppKit
import SwiftUI

/// Settings › Rephrase & Commands › Keys: a key of its own for Rephrase and
/// for Command Mode, recorded as the push-to-talk key is (`FunctionKeys`).
struct FunctionKeysSection: View {
    let menuBar: MenuBarController?
    let hotkey: Hotkey
    let latch: LatchKey?
    let pro: Bool

    @State private var rephrase: Hotkey?
    @State private var command: Hotkey?
    /// Which row is waiting for a key.
    @State private var recording: String?
    @State private var problem: (row: String, text: String)?

    init(menuBar: MenuBarController?, hotkey: Hotkey, latch: LatchKey?, pro: Bool) {
        self.menuBar = menuBar
        self.hotkey = hotkey
        self.latch = latch
        self.pro = pro
        let file = Config.load() ?? [:]
        let keys = FunctionKeys.resolve(
            rephrase: Hotkey.fromStored(file[FunctionKeys.rephraseKey]),
            command: Hotkey.fromStored(file[FunctionKeys.commandKey]), hotkey: hotkey, latch: latch)
        _rephrase = State(initialValue: keys.rephrase)
        _command = State(initialValue: keys.command)
    }

    var body: some View {
        HubSection(
            title: "Keys",
            help: "Hold a key on its own to rephrase, or to give a command, instead of holding \(FunctionKeys.label(hotkey)) with a modifier. Both ways work. Any modifier key you don't otherwise use works best."
        ) {
            row("Dictate", key: hotkey, name: nil)
            row("Rephrase", key: rephrase, name: FunctionKeys.rephraseKey)
            if pro {
                row("Command", key: command, name: FunctionKeys.commandKey)
            } else {
                ProLocked(feature: .commandMode, showsBuy: false)
            }
        }
        .onDisappear { if recording != nil { cancel() } }
    }

    /// One function and its key. Dictate's is changed on the Dictation
    /// page, which this links to rather than repeating.
    private func row(_ title: String, key: Hotkey?, name: String?) -> some View {
        VStack(alignment: .leading, spacing: Studio.Space.xs) {
            HStack(spacing: Studio.Space.m) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(Studio.textPrimary)
                    .frame(width: 80, alignment: .leading)
                let waiting = name != nil && recording == name
                Text(waiting ? "Press a key, then let go…" : key.map(FunctionKeys.label) ?? "None")
                    .font(.system(size: 13, weight: .medium).monospaced())
                    .foregroundStyle(waiting ? Studio.accentInk : key == nil ? Studio.textSecondary : Studio.textPrimary)
                    .frame(minWidth: 170, alignment: .leading)
                    .padding(.horizontal, Studio.Space.m)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: Studio.Radius.control).fill(Studio.surface))
                    .overlay(
                        RoundedRectangle(cornerRadius: Studio.Radius.control).stroke(
                            waiting ? Studio.accentInk : Studio.controlBorder, lineWidth: waiting ? 2 : 1))
                if let name {
                    if menuBar?.canRecordHotkey == true {
                        Button(waiting ? "Cancel" : "Record a Key") { waiting ? cancel() : record(name) }
                            .keyboardShortcut(waiting ? .cancelAction : nil)
                            .disabled(recording != nil && !waiting)
                    }
                    if key != nil, !waiting {
                        Button("Clear") { store(nil, as: name) }
                    }
                } else {
                    Text("Change it under Dictation.")
                        .font(.system(size: 12))
                        .foregroundStyle(Studio.textSecondary)
                }
                Spacer(minLength: 0)
            }
            if let problem, problem.row == name {
                Label(problem.text, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.errorInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func record(_ name: String) {
        guard let menuBar else { return }
        problem = nil
        recording = name
        AccessibilityNotification.Announcement("Recording. Press one key on its own, then let go.").post()
        menuBar.recordHotkey { captured in
            recording = nil
            if let refusal = captured.refusal {
                problem = (name, refusal)
                return
            }
            guard case .key(let key) = captured else { return }
            let other = name == FunctionKeys.rephraseKey ? command : rephrase
            if let why = FunctionKeys.conflict(key, hotkey: hotkey, latch: latch, other: other) {
                problem = (name, why)
                AccessibilityNotification.Announcement(why).post()
                return
            }
            store(key, as: name)
            AccessibilityNotification.Announcement("\(FunctionKeys.label(key)) recorded.").post()
        }
    }

    private func cancel() {
        menuBar?.cancelRecordHotkey()
        recording = nil
    }

    private func store(_ key: Hotkey?, as name: String) {
        do {
            try FunctionKeys.save(key, as: name)
            if name == FunctionKeys.rephraseKey { rephrase = key } else { command = key }
            problem = nil
        } catch {
            problem = (name, "Not saved: \(error.localizedDescription)")
        }
    }
}
