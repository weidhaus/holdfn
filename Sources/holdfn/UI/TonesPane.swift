import AppKit
import SwiftUI

/// Settings › Tones: how dictation reads in one app, one kind of app, or a
/// website. A card each, saved as you change it.
struct TonesPane: View {
    let url: URL
    let pro: Bool

    init(url: URL = Tones.defaultURL, pro: Bool = LicenceStore.allowsPro) {
        self.url = url
        self.pro = pro
    }

    @State private var tones: [Tone] = []
    @State private var loaded = false
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.xl) {
            if pro {
                editor
            } else {
                HubSection(title: "Tones") {
                    ProLocked(feature: .tones)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear(perform: load)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: Studio.Space.l) {
            HubSection(
                title: "Tones",
                help: "A window title wins over an app, and an app over its kind. Capitals and the full stop change on every take, with no model. Tone, du or Sie and your rules go to Rephrase’s model: on a take you rephrase, or on every take where you tick it. Names, numbers and every “not” are kept. Tones stay on this Mac."
            ) {
                if tones.isEmpty { starter }
                HStack(spacing: Studio.Space.s) {
                    addMenu
                    Spacer(minLength: 0)
                    if let failure {
                        Label(failure, systemImage: "exclamationmark.triangle")
                            .font(.system(size: 12))
                            .foregroundStyle(Studio.errorInk)
                    }
                }
            }
            ForEach($tones) { $tone in
                ToneCard(tone: $tone) { tones.removeAll { $0.id == tone.id } }
            }
        }
        .onChange(of: tones) { _, now in save(now) }
    }

    private var starter: some View {
        HStack(alignment: .firstTextBaseline, spacing: Studio.Space.s) {
            Image(systemName: "lightbulb")
                .foregroundStyle(Studio.accentInk)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Sound like yourself in every app")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Studio.textPrimary)
                Text("Casual in chat, formal in mail. Start with a kind of app.")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, Studio.Space.xs)
    }

    private var addMenu: some View {
        Menu {
            Section("Kind of app") {
                ForEach(Tone.Category.allCases, id: \.self) { kind in
                    Button("\(kind.title) — \(kind.examples)") { add(.category(kind)) }
                        .disabled(tones.contains { $0.target == .category(kind) })
                }
            }
            Section("App") {
                ForEach(Self.runningApps(), id: \.id) { app in
                    Button(app.name) { add(.app(id: app.id, name: app.name)) }
                        .disabled(tones.contains { $0.target == .app(id: app.id, name: app.name) })
                }
                Button("Other App…") { pickApp() }
            }
            Section("Website or window") {
                Button("Window Title Contains…") { add(.title("")) }
            }
        } label: {
            Label("Add Tone", systemImage: "plus")
        }
        .fixedSize()
    }

    private func add(_ target: Tone.Target) {
        var tone = Tone(target: target)
        // A chat's habits, as a start: most people write them this way.
        if case .category(let kind) = target, kind == .personalChat {
            tone.style = .casual
            tone.dropFinalPeriod = true
        }
        tones.append(tone)
    }

    private func pickApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url: url), let id = bundle.bundleIdentifier
        else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        add(.app(id: id, name: name))
    }

    /// The apps open now with a window to type in, by name.
    static func runningApps() -> [(id: String, name: String)] {
        let own = Bundle.main.bundleIdentifier
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> (id: String, name: String)? in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier, id != own, let name = app.localizedName
            else { return nil }
            return (id, name)
        }
        return Dictionary(apps.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }).values
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func load() {
        guard !loaded else { return }
        tones = Tones.read(url)
        loaded = true
    }

    private func save(_ now: [Tone]) {
        guard loaded else { return }
        do {
            try Tones.write(now, to: url)
            failure = nil
        } catch {
            failure = "Could not save: \(error.localizedDescription)"
        }
    }
}

/// One tone's card: what it is for, and every choice in it.
struct ToneCard: View {
    @Binding var tone: Tone
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.s) {
            HStack(spacing: Studio.Space.s) {
                Image(systemName: symbol)
                    .foregroundStyle(Studio.accentInk)
                    .accessibilityHidden(true)
                if case .title = tone.target {
                    Text("Window title contains").font(.system(size: 13, weight: .semibold))
                    TextField("Gmail", text: titleBinding, prompt: Text("Gmail"))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                        .accessibilityLabel("Window title contains")
                } else {
                    Text(tone.target.label).font(.system(size: 13, weight: .semibold))
                }
                Spacer(minLength: 0)
                Button(action: remove) { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                    .help("Remove this tone")
                    .accessibilityLabel("Remove the tone for \(tone.target.label)")
            }
            if case .category(let kind) = tone.target {
                hubNote(kind.examples, indented: false)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Studio.Space.m, verticalSpacing: Studio.Space.s) {
                GridRow {
                    label("Tone")
                    Picker("Tone", selection: $tone.style) {
                        ForEach(Tone.Style.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                GridRow {
                    label("Address")
                    Picker("Address", selection: $tone.address) {
                        ForEach(Tone.Address.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                GridRow {
                    label("Write in")
                    Picker("Write in", selection: $tone.writeIn) {
                        Text("Default").tag(String?.none)
                        Text("Don’t translate").tag(String?.some(Tone.writeInOff))
                        Divider()
                        ForEach(TranslateLanguage.all) { Text($0.name).tag(String?.some($0.code)) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .hubHelp("Default follows the Translate page. A language here translates every take in this place into it, whatever the Translate page says.")
                }
                GridRow(alignment: .top) {
                    label("Your rules")
                    TextField("Your rules", text: $tone.instructions, prompt: Text("Sign off with – C. British spelling."), axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...4)
                        .accessibilityLabel("Your rules")
                }
            }
            Toggle("Rephrase every take here with this tone", isOn: $tone.everyTake)
                .disabled(!tone.shapesRewrite)
            Toggle("Start with a lowercase letter", isOn: $tone.lowercaseStart)
            Toggle("No full stop at the end", isOn: $tone.dropFinalPeriod)
        }
        .padding(Studio.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioCard()
    }

    private var symbol: String {
        switch tone.target {
        case .app: return "app"
        case .category: return "square.grid.2x2"
        case .title: return "macwindow"
        }
    }

    private var titleBinding: Binding<String> {
        Binding(
            get: { if case .title(let text) = tone.target { return text } else { return "" } },
            set: { tone.target = .title($0) })
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Studio.textPrimary)
    }
}
