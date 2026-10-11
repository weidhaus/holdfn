import SwiftUI

/// Settings (§5.5): one grouped form, in its own NavigationStack.
struct SettingsView: View {
    @Environment(Engine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Prefs.language) private var language = Language.preferred
    @AppStorage(Prefs.summariseAutomatically) private var automatically = true
    @AppStorage(Prefs.appearance) private var appearance = AppearanceMode.system
    /// The last Open in HoldFn and what came of it (§6.5); nothing until one arrives.
    @AppStorage(Prefs.lastOpen) private var lastOpen: String?
    /// `-HoldFnFixture recentlyDeleted -HoldFnScreen settings` opens the list itself.
    @State private var showsDeleted = Launch.fixture == .recentlyDeleted
    /// `-HoldFnScreen lab` opens the Call Lab in lab builds.
    @State private var showsLab = Launch.screen == .lab
    @State private var showsAcknowledgements = Launch.screen == .acknowledgements

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Live Preview", selection: $language) {
                        ForEach(Language.allCases) { Text($0.name).tag($0) }
                    }
                } footer: {
                    footer("HoldFn recognises the language of each recording by itself. The live preview while you record is in this language, and so is Apple's transcriber when it stands in for Parakeet.")
                }

                Section {
                    SpeechModelRow(title: "Parakeet v3", status: engine.parakeet,
                                   size: engine.parakeetBytes.formatted(.byteCount(style: .file)),
                                   waitsForWiFi: engine.waitsForWiFi) { engine.downloadParakeet() }
                    ForEach(Language.allCases) { language in
                        SpeechModelRow(title: language.name, status: engine.models[language]) { engine.downloadModel(language) }
                    }
                } header: {
                    Text("Speech Model")
                } footer: {
                    footer("Speech is turned into text on this iPhone. Parakeet recognises the language and, in a conversation, who spoke. It downloads once from Hugging Face, about 500 MB, and isn't in backups. Apple's models show the live preview and transcribe until Parakeet is ready.")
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

                if let lastOpen, !lastOpen.isEmpty {
                    Section {
                        Text(lastOpen).foregroundStyle(Studio.textPrimary).textSelection(.enabled)
                    } header: {
                        Text("Last Shared File")
                    } footer: {
                        footer("The last file opened in HoldFn from a share sheet or from Files, and what came of it. Nothing here after a share means the open never reached HoldFn.")
                    }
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
                    NavigationLink("Acknowledgements") { AcknowledgementsView() }
                    #if CALL_LAB
                    // Lab builds only (§3.4): `scripts/ios-release.sh --lab`.
                    NavigationLink("Call Lab") { CallLabView() }
                    #endif
                } header: {
                    Text("About")
                } footer: {
                    footer("Speak. Continue. HoldFn downloads its speech model once. Your recordings and transcripts stay on this iPhone, and recordings are included in its backups.")
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .navigationDestination(isPresented: $showsDeleted) { RecentlyDeletedView() }
            .navigationDestination(isPresented: $showsAcknowledgements) { AcknowledgementsView() }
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

/// A speech model (§5.5), Parakeet's or one language's of Apple's:
/// Downloaded, Downloading… 40 %, Preparing…, or Not downloaded with Download;
/// Parakeet's also Waiting for Wi-Fi with Download Now (D17).
struct SpeechModelRow: View {
    let title: String
    let status: SpeechModel.Status?
    /// "483 MB", after Downloaded.
    var size: String?
    var waitsForWiFi = false
    let download: () -> Void

    var body: some View {
        LabeledContent(title) {
            switch status {
            case .downloaded?:
                Text(["Downloaded", size].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(Studio.textSecondary)
            case .downloading(let fraction)?:
                Text("Downloading… \(Format.percent(fraction))").monospacedDigit().foregroundStyle(Studio.textSecondary)
            case .preparing?:
                Text("Preparing…").foregroundStyle(Studio.textSecondary)
            case .notDownloaded?:
                HStack(spacing: Studio.Space.m) {
                    Text(waitsForWiFi ? "Waiting for Wi-Fi" : "Not downloaded").foregroundStyle(Studio.textSecondary)
                    Button(waitsForWiFi ? "Download Now" : "Download", action: download).buttonStyle(.borderless)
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

/// Settings › About › Acknowledgements (§5.5): FluidAudio and what it
/// compiles in, and the models HoldFn downloads, as `MODELS.md` records them.
/// fastcluster's BSD licence asks for its notice in full.
struct AcknowledgementsView: View {
    var body: some View {
        Form {
            entry("FluidAudio", "Apache License 2.0. Fluid Inference.", "https://github.com/FluidInference/FluidAudio", licence: Self.apache)
            entry("Parakeet TDT 0.6B v3", "CC BY 4.0. NVIDIA, converted to Core ML by Fluid Inference.",
                  "https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml", licence: Self.ccBy)
            entry("Speaker model", "CC BY 4.0. From pyannote's community-1 and WeSpeaker, converted to Core ML by Fluid Inference.",
                  "https://huggingface.co/FluidInference/speaker-diarization-coreml", licence: Self.ccBy)
            entry("VBx", "Apache License 2.0. Copyright 2021–2024 BUT Speech@FIT. Compiled into FluidAudio.",
                  "https://github.com/BUTSpeechFIT/VBx", licence: Self.apache)
            Section {
                Text(Self.fastcluster).font(.footnote).foregroundStyle(Studio.textPrimary).textSelection(.enabled)
            } header: {
                Text("fastcluster")
            } footer: {
                Text("Compiled into FluidAudio.").foregroundStyle(Studio.textSecondary)
            }
        }
        .navigationTitle("Acknowledgements")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The licence texts (Apache 2.0 §4(a), CC BY 4.0 §3(a)(1)(C)).
    private static let apache = "https://www.apache.org/licenses/LICENSE-2.0"
    private static let ccBy = "https://creativecommons.org/licenses/by/4.0/"

    private func entry(_ name: String, _ detail: String, _ link: String, licence: String) -> some View {
        Section {
            VStack(alignment: .leading, spacing: Studio.Space.xs) {
                Text(name).foregroundStyle(Studio.textPrimary)
                Text(detail).font(.subheadline).foregroundStyle(Studio.textSecondary)
            }
            .accessibilityElement(children: .combine)
            ForEach([link, licence], id: \.self) { url in
                Link(url.replacingOccurrences(of: "https://", with: ""), destination: URL(string: url)!).font(.subheadline)
            }
        }
    }

    /// FluidAudio's `ThirdPartyLicenses/fastcluster-LICENSE.md`, as it is.
    static let fastcluster = """
        Copyright:
          * Until package version 1.1.23: © 2011 Daniel Müllner <https://danifold.net>
          * All changes from version 1.1.24 on: © Google Inc. <https://www.google.com>
        All rights reserved.

        Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:

          * Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.
          * Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.

        THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
        """
}
