import SwiftUI

/// Settings (§5.5): one grouped form, in its own NavigationStack.
struct SettingsView: View {
    @Environment(Engine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Prefs.language) private var language = Language.preferred
    @AppStorage(Prefs.summariseAutomatically) private var automatically = true
    @AppStorage(Prefs.appearance) private var appearance = AppearanceMode.system
    /// `-HoldFnFixture recentlyDeleted -HoldFnScreen settings` opens the list itself.
    @State private var showsDeleted = Launch.fixture == .recentlyDeleted
    /// `-HoldFnScreen lab` opens the Call Lab in lab builds.
    @State private var showsLab = Launch.screen == .lab

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Language", selection: $language) {
                        ForEach(Language.allCases) { Text($0.name).tag($0) }
                    }
                } footer: {
                    footer("HoldFn transcribes each recording in one language. To change it for a recording, use Transcribe Again.")
                }

                Section {
                    ForEach(Language.allCases) { SpeechModelRow(language: $0) }
                } header: {
                    Text("Speech Model")
                } footer: {
                    footer("Speech is turned into text on this iPhone. The model downloads once and is kept in system storage, not in HoldFn's.")
                }

                Section {
                    if let why = engine.summaryUnavailable[language] {
                        Text(why).foregroundStyle(Studio.textPrimary)
                    } else {
                        LabeledContent("Apple Intelligence") { Text("Available").foregroundStyle(Studio.textSecondary) }
                    }
                    Toggle("Summarise Automatically", isOn: $automatically)
                        // The system's green: the white knob on Ocean ink would be 1.55:1 in dark (§2).
                        .tint(.green)
                } header: {
                    Text("Summaries")
                } footer: {
                    footer("By Apple Intelligence on this iPhone, for recordings of 2 minutes or more. Otherwise a recording has a Summarise button.")
                }

                Section {
                    LabeledContent("Recordings") {
                        Text(engine.storageBytes.formatted(.byteCount(style: .file))).foregroundStyle(Studio.textSecondary)
                    }
                    NavigationLink {
                        RecentlyDeletedView()
                    } label: {
                        LabeledContent("Recently Deleted") { Text("\(engine.deleted.count)").foregroundStyle(Studio.textSecondary) }
                    }
                } header: {
                    Text("Storage")
                } footer: {
                    footer("Recordings are in Files › On My iPhone › HoldFn and in this iPhone's backups.")
                }

                Section {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(AppearanceMode.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
                    }
                } footer: {
                    footer("The Live Activity and the control follow the system.")
                }

                Section {
                    HStack(spacing: 14) {
                        AppIconImage(size: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("HoldFn").font(.headline).foregroundStyle(Studio.textPrimary)
                            Text("Version \(Self.version)").font(.subheadline).foregroundStyle(Studio.textSecondary)
                        }
                    }
                    .padding(.vertical, Studio.Space.xs)
                    .accessibilityElement(children: .combine)
                    #if CALL_LAB
                    // Lab builds only (§3.4): `scripts/ios-release.sh --lab`.
                    NavigationLink("Call Lab") { CallLabView() }
                    #endif
                } header: {
                    Text("About")
                } footer: {
                    footer("Speak. Continue. HoldFn sends nothing anywhere. Recordings are included in this iPhone's backups.")
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .navigationDestination(isPresented: $showsDeleted) { RecentlyDeletedView() }
            #if CALL_LAB
            .navigationDestination(isPresented: $showsLab) { CallLabView() }
            #endif
        }
    }

    private func footer(_ text: String) -> some View {
        Text(text).foregroundStyle(Studio.textSecondary)
    }

    /// "1.0 (20261010T1200)".
    static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "dev") (\(info?["CFBundleVersion"] as? String ?? "0"))"
    }
}

/// One language's speech model (§5.5): Downloaded, Downloading… 40 %, or
/// Not downloaded with Download.
struct SpeechModelRow: View {
    @Environment(Engine.self) private var engine
    let language: Language

    var body: some View {
        LabeledContent(language.name) {
            switch engine.models[language] {
            case .downloaded?:
                Text("Downloaded").foregroundStyle(Studio.textSecondary)
            case .downloading(let fraction)?:
                Text("Downloading… \(Format.percent(fraction))").monospacedDigit().foregroundStyle(Studio.textSecondary)
            case .notDownloaded?:
                HStack(spacing: Studio.Space.m) {
                    Text("Not downloaded").foregroundStyle(Studio.textSecondary)
                    Button("Download") { engine.downloadModel(language) }.buttonStyle(.borderless)
                }
            case .unavailable?:
                Text("Not available on this iPhone").foregroundStyle(Studio.textSecondary)
            case nil:
                ProgressView()
            }
        }
    }
}

/// Recently Deleted (§5.5, §7): kept 30 days; Recover, or Delete Now after
/// "This can't be undone."
struct RecentlyDeletedView: View {
    @Environment(Engine.self) private var engine
    @State private var deleting: Recording?

    var body: some View {
        List {
            Section {
                ForEach(engine.deleted) { recording in
                    VStack(alignment: .leading, spacing: Studio.Space.xs) {
                        Text(recording.title).font(.body.weight(.semibold)).foregroundStyle(Studio.textPrimary)
                        Text(Self.detail(recording)).font(.subheadline).foregroundStyle(Studio.textSecondary)
                        HStack(spacing: Studio.Space.xl) {
                            Button("Recover") { Task { await engine.restore(recording) } }
                            Button("Delete Now") { deleting = recording }.foregroundStyle(Studio.errorInk)
                        }
                        .buttonStyle(.borderless)
                        .padding(.top, Studio.Space.xs)
                    }
                    .padding(.vertical, Studio.Space.xs)
                }
            } footer: {
                if !engine.deleted.isEmpty {
                    Text("A recording is removed for good 30 days after it was deleted.").foregroundStyle(Studio.textSecondary)
                }
            }
        }
        .overlay {
            if engine.deleted.isEmpty {
                ContentUnavailableView("No Recently Deleted Recordings", systemImage: "trash")
            }
        }
        .navigationTitle("Recently Deleted")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Delete this recording now?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } },
               presenting: deleting) { recording in
            Button("Delete Now", role: .destructive) { Task { await engine.deleteNow(recording) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This can't be undone.")
        }
    }

    /// "Today, 14:20 · 3:12 · removed in 27 days".
    private static func detail(_ r: Recording) -> String {
        let deleted = r.meta.deletedAt ?? r.meta.started
        let days = max(0, Int(((Store.keptDeleted - Date.now.timeIntervalSince(deleted)) / 86_400).rounded(.up)))
        return [Format.dayAndTime(r.meta.started), Format.duration(r.duration),
                days == 1 ? "removed in 1 day" : "removed in \(days) days"].joined(separator: " · ")
    }
}
