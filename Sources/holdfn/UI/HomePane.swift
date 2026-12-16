import AppKit
import SwiftUI

/// The window's first page: how to dictate, what HoldFn is set to, the last
/// take, and every other page one click away. What the menu bar's header
/// says, with room to say it and somewhere to go from each line.
struct HomePane: View {
    /// What the page shows, read as it is made (`current`), or fixed in a
    /// snapshot.
    struct Status: Equatable {
        var key: String
        var microphone: String
        var model: String
        var plan: String
        var pro: Bool
        var lastTake: String?

        @MainActor
        static func current(menuBar: MenuBarController?) -> Status {
            let settings = menuBar?.current
            let hotkey = settings?.hotkey ?? Config.hotkey() ?? .default
            let devices = AudioDevices.inputs()
            let microphone = settings?.deviceUID.flatMap { uid in devices.first { $0.uid == uid }?.name }
                ?? AudioDevices.defaultInput().map { "System default · \($0.name)" } ?? "System default"
            let modelID = menuBar?.model.active ?? settings?.modelID ?? ""
            let model = ModelRegistry.find(modelID)?.displayName ?? OMLX.name(in: modelID) ?? "Not chosen yet"
            let entitlement = LicenceStore.entitlement()
            let plan: String
            switch entitlement {
            case .pro: plan = "HoldFn Pro"
            case .trial(let days): plan = "Pro trial · \(days) \(days == 1 ? "day" : "days") left"
            case .free: plan = "HoldFn Free"
            }
            let recall = Config.bool("transcript_recall") ?? true
            return Status(
                key: Self.capitalised(hotkey.label), microphone: microphone, model: model, plan: plan,
                pro: entitlement.allowsPro, lastTake: recall ? TranscriptRecall.load() : nil)
        }

        static func capitalised(_ label: String) -> String { label.prefix(1).uppercased() + label.dropFirst() }
    }

    let status: Status
    let choose: (HubView.Pane) -> Void
    /// Learn HoldFn…: the lessons, in their own window.
    var learn: (() -> Void)?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.xl) {
            hero
            HStack(alignment: .top, spacing: Studio.Space.m) {
                fact("Microphone", status.microphone, symbol: "mic", opens: .dictation)
                fact("Speech model", status.model, symbol: "waveform", opens: .model)
                fact("Plan", status.plan, symbol: "key", opens: .licence)
            }
            if let lastTake = status.lastTake { last(lastTake) }
            VStack(alignment: .leading, spacing: Studio.Space.s) {
                Text("Everything in HoldFn")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Studio.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 230), spacing: Studio.Space.m, alignment: .top)],
                    alignment: .leading, spacing: Studio.Space.m
                ) {
                    ForEach(HubView.Pane.allCases.filter { $0 != .home }) { tile($0) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// How to dictate, in one line, with the key drawn as a key.
    private var hero: some View {
        HStack(alignment: .center, spacing: Studio.Space.xl) {
            BrandTile(points: 56)
            VStack(alignment: .leading, spacing: Studio.Space.s) {
                HStack(alignment: .center, spacing: Studio.Space.s) {
                    Text("Hold")
                    KeyCap(label: status.key)
                    Text("and speak.")
                }
                .font(.system(size: 26, weight: .bold))
                .kerning(-0.4)
                .foregroundStyle(Studio.textPrimary)
                .accessibilityElement(children: .combine)
                Text("It types wherever your cursor is.")
                    .font(.system(size: 13))
                    .foregroundStyle(Studio.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Studio.Space.m)
            VStack(alignment: .trailing, spacing: Studio.Space.s) {
                Button("Change Key…") { choose(.dictation) }
                    .controlSize(.large)
                if let learn {
                    Button("Learn HoldFn…", action: learn)
                        .controlSize(.large)
                }
            }
        }
        .padding(Studio.Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard()
    }

    /// One setting at a glance, which opens its page.
    private func fact(_ title: String, _ value: String, symbol: String, opens pane: HubView.Pane) -> some View {
        Button { choose(pane) } label: {
            HStack(alignment: .top, spacing: Studio.Space.m) {
                Image(systemName: symbol)
                    .font(.system(size: 15))
                    .foregroundStyle(Studio.accentInk)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12))
                        .foregroundStyle(Studio.textSecondary)
                    Text(value)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Studio.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(Studio.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .studioCard()
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens \(pane.rawValue)")
    }

    /// The take HoldFn keeps for a day, to copy again if it went astray.
    private func last(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: Studio.Space.s) {
            HStack {
                Text("Last transcript")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Studio.textSecondary)
                Spacer()
                Button(copied ? "Copied" : "Copy") {
                    TranscriptRecall.copyToClipboard(text)
                    copied = true
                }
                .disabled(copied)
            }
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(Studio.textPrimary)
                .lineLimit(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Text("Kept 24 hours, on this Mac only.")
                .font(.system(size: 11))
                .foregroundStyle(Studio.textSecondary)
        }
        .padding(Studio.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard()
    }

    /// A page, as a tile: its symbol, name and what it is for.
    private func tile(_ pane: HubView.Pane) -> some View {
        Button { choose(pane) } label: {
            HStack(alignment: .top, spacing: Studio.Space.m) {
                Image(systemName: pane.symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Studio.onAccentFill)
                    .frame(width: 32, height: 32)
                    .background(Studio.accentFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: Studio.Space.xs) {
                        Text(pane.rawValue)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Studio.textPrimary)
                        if pane.proOnly && !status.pro {
                            Text("PRO")
                                .font(.system(size: 9, weight: .bold))
                                .kerning(0.4)
                                .foregroundStyle(Studio.accentInk)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .overlay(Capsule().stroke(Studio.accentInk, lineWidth: 1))
                                .accessibilityLabel("Pro")
                        }
                    }
                    Text(pane.summary)
                        .font(.system(size: 12))
                        .foregroundStyle(Studio.textSecondary)
                        .lineLimit(2, reservesSpace: true)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(Studio.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .studioCard()
        }
        .buttonStyle(.plain)
    }
}

/// A key on the keyboard, as text: the push-to-talk key on Home.
struct KeyCap: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.system(size: 17, weight: .semibold).monospaced())
            .foregroundStyle(Studio.textPrimary)
            .padding(.horizontal, Studio.Space.m)
            .padding(.vertical, 5)
            .background(Studio.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(Studio.controlBorder, lineWidth: 1))
            // The key's lower edge, as a keycap has.
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Studio.controlBorder)
                    .offset(y: 2))
    }
}
