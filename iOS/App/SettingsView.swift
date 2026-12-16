import SwiftUI

/// Settings (§5.5), the Mac window's way: a page of cards, each row a page
/// of its own, short labels, and the longer story behind each ⓘ.
struct SettingsView: View {
    @Environment(Engine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Prefs.language) private var language = Language.preferred
    @AppStorage(Prefs.appearance) private var appearance = AppearanceMode.system
    /// `-HoldFnFixture recentlyDeleted -HoldFnScreen settings` opens the list itself.
    @State private var showsDeleted = Launch.fixture == .recentlyDeleted
    /// `-HoldFnScreen lab` opens the Call Lab in lab builds.
    @State private var showsLab = Launch.screen == .lab
    @State private var showsAcknowledgements = Launch.screen == .acknowledgements
    /// `-HoldFnScreen mac` opens Your Mac; `pair` its pairing sheet too.
    @State private var showsMac = Launch.screen == .mac || Launch.screen == .pair
    @State private var mac = MacLinkStore.shared
    @State private var showsSummaries = Launch.screen == .summaries
    @State private var showsStorage = Launch.screen == .storage

    var body: some View {
        NavigationStack {
            StudioScroll {
                StudioSection("Recording") {
                    StudioPicker("Live Preview", selection: $language) {
                        ForEach(Language.allCases) { Text($0.name).tag($0) }
                    }
                    .info("HoldFn recognises each recording's language by itself. The live preview while you record is in this language.")
                    StudioLink(title: "Speech Model", symbol: "waveform", value: speechValue) { SpeechModelPage() }
                    StudioLink(title: "Your Mac", symbol: "laptopcomputer", value: macValue) { MacPage() }
                }
                StudioSection("After Recording") {
                    StudioLink(title: "Summaries", symbol: "text.alignleft", value: summaryValue) { SummariesPage() }
                }
                StudioSection("HoldFn") {
                    StudioLink(title: "Storage", symbol: "internaldrive",
                               value: engine.storageBytes.formatted(.byteCount(style: .file))) { StoragePage() }
                    StudioPicker("Appearance", selection: $appearance) {
                        ForEach(AppearanceMode.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
                    }
                    StudioLink(title: "About", symbol: "info.circle", value: Self.version) { AboutPage() }
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .navigationDestination(isPresented: $showsDeleted) { RecentlyDeletedView() }
            .navigationDestination(isPresented: $showsMac) { MacPage() }
            .navigationDestination(isPresented: $showsSummaries) { SummariesPage() }
            .navigationDestination(isPresented: $showsStorage) { StoragePage() }
            .navigationDestination(isPresented: $showsAcknowledgements) { AcknowledgementsView() }
            #if CALL_LAB
            .navigationDestination(isPresented: $showsLab) { CallLabView() }
            #endif
        }
    }

    private var speechValue: String {
        switch engine.parakeet {
        case .downloaded?: "Parakeet v3"
        case .downloading(let fraction)?: "Downloading… \(Format.percent(fraction))"
        case .preparing?: "Preparing…"
        case .notDownloaded?: engine.waitsForWiFi ? "Waiting for Wi-Fi" : "Not downloaded"
        case .unavailable?, nil: "Apple"
        }
    }

    private var macValue: String {
        guard mac.mode != .off, let first = mac.pairings.first else { return "Off" }
        return mac.pairings.count == 1 ? first.name : "\(mac.pairings.count) Macs"
    }

    private var summaryValue: String {
        if engine.summaryChoice == .automatic, mac.summariser != nil { return "Your Mac" }
        return engine.summaryChoice.name
    }

    /// "1.0 (20261010T1200)".
    static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "dev") (\(info?["CFBundleVersion"] as? String ?? "0"))"
    }
}

/// A picker in a card: its name on the left, the choice as a menu on the right.
struct StudioPicker<Value: Hashable, Options: View>: View {
    let title: String
    @Binding var selection: Value
    @ViewBuilder var options: Options

    init(_ title: String, selection: Binding<Value>, @ViewBuilder options: () -> Options) {
        self.title = title
        _selection = selection
        self.options = options()
    }

    var body: some View {
        HStack {
            Text(title).foregroundStyle(Studio.textPrimary)
            Spacer(minLength: Studio.Space.s)
            Picker(title, selection: $selection) { options }
                .labelsHidden()
                .pickerStyle(.menu)
        }
    }
}

/// Settings › Speech Model: Parakeet, the speaker model, Apple's per language.
struct SpeechModelPage: View {
    @Environment(Engine.self) private var engine

    var body: some View {
        StudioScroll {
            StudioSection("On This iPhone", help: Self.help) {
                SpeechModelRow(title: "Parakeet v3", status: engine.parakeet,
                               size: engine.parakeetBytes.formatted(.byteCount(style: .file)),
                               waitsForWiFi: engine.waitsForWiFi) { engine.downloadParakeet() }
                // Apart from Parakeet: without it a conversation has no speakers (D15). Its 21 MB
                // download reports no progress: a spinner while it runs.
                SpeechModelRow(title: "Speaker Model",
                               status: engine.hasSpeakerModel ? .downloaded : engine.fetchingParakeet ? nil : .notDownloaded,
                               size: "21 MB", downloadSize: "21 MB",
                               waitsForWiFi: engine.waitsForWiFi && engine.parakeet == .downloaded) { engine.downloadSpeakerModel() }
            }
            StudioSection("Apple", help: "Apple's models show the live preview, and transcribe until Parakeet is ready.") {
                ForEach(Language.allCases) { language in
                    SpeechModelRow(title: language.name, status: engine.models[language]) { engine.downloadModel(language) }
                }
            }
        }
        .navigationTitle("Speech Model")
        .navigationBarTitleDisplayMode(.inline)
    }

    static let help = "Speech is turned into text on this iPhone, or on your Mac when it's paired. Parakeet recognises the language; the speaker model, who spoke in a conversation. They download once from Hugging Face, about 500 MB, and aren't in backups."
}

/// Settings › Summaries: the engine, what it needs, Summarise Automatically.
struct SummariesPage: View {
    @Environment(Engine.self) private var engine
    @AppStorage(Prefs.summariseAutomatically) private var automatically = true
    @AppStorage(Prefs.claudeModel) private var claudeModel = CloudProvider.anthropic.models[0].id
    @AppStorage(Prefs.openAIModel) private var openAIModel = CloudProvider.openAI.models[0].id
    @AppStorage(Prefs.language) private var language = Language.preferred
    /// The one-time "Send transcripts to Anthropic?" (§5.5); `-HoldFnFixture cloudConfirm` shows it.
    @State private var confirming: CloudProvider? = Launch.fixture == .cloudConfirm ? .anthropic : nil
    @State private var mac = MacLinkStore.shared

    var body: some View {
        StudioScroll {
            StudioSection("Engine", help: help) {
                StudioPicker("Engine", selection: Binding { engine.summaryChoice } set: { choose($0) }) {
                    ForEach(SummaryChoice.allCases.filter { $0 != .onDevice || SummaryModel.isSupported }) { Text($0.name).tag($0) }
                }
                switch engine.summaryChoice {
                case .automatic:
                    if let pairing = mac.summariser {
                        StudioValue("Your Mac", "Meetfacts on \(pairing.name)")
                    }
                    if let why = engine.summaryUnavailable[language] {
                        Text(why).font(.subheadline).foregroundStyle(Studio.textPrimary)
                    } else {
                        StudioValue("Apple Intelligence", "Available")
                    }
                    if SummaryModel.isSupported { summaryModelRow }
                case .mac:
                    if let pairing = mac.summariser {
                        StudioValue("Your Mac", "Meetfacts on \(pairing.name)")
                    } else {
                        NavigationLink {
                            MacPage()
                        } label: {
                            HStack {
                                Text("Pair Meetfacts on your Mac to summarise there.")
                                    .font(.subheadline).foregroundStyle(Studio.textPrimary)
                                Spacer(minLength: Studio.Space.s)
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Studio.textSecondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                case .onDevice:
                    summaryModelRow
                case .claude, .chatGPT:
                    let provider = engine.summaryChoice.provider ?? .anthropic
                    NavigationLink {
                        APIKeyView(provider: provider)
                    } label: {
                        HStack {
                            StudioValue("API Key", engine.cloudKeys.contains(provider) ? "Added" : "Not added")
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Studio.textSecondary)
                        }
                    }
                    .buttonStyle(.plain)
                    StudioPicker("Model", selection: provider == .anthropic ? $claudeModel : $openAIModel) {
                        ForEach(provider.models) { model in Text("\(model.name) · \(model.price)").tag(model.id) }
                    }
                }
            }
            StudioSection {
                Toggle("Summarise Automatically", isOn: $automatically)
                    // The system's green: the white knob on Ocean ink would be 2.3:1 in dark (§2).
                    .tint(.green)
                    .info("Recordings of 2 minutes or more. Shorter ones have a Summarise button.")
            }
        }
        .navigationTitle("Summaries")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Send transcripts to \(confirming?.company ?? "")?",
               isPresented: Binding { confirming != nil } set: { if !$0 { confirming = nil } }, presenting: confirming) { provider in
            Button("Use \(provider.product)") {
                if !engine.isFixture { Prefs.confirm(provider) }
                engine.choose(provider == .anthropic ? .claude : .chatGPT)
            }
            // Keeps the engine it was.
            Button("Cancel", role: .cancel) {}
        } message: { provider in
            Text("With \(provider.product), each summary sends the recording's transcript to \(provider.company) with your API key. Recordings you already have are sent only when you tap Summarise. Audio stays on this iPhone.")
        }
    }

    private var help: String {
        var text = Self.summaryFooter(engine.summaryChoice)
        if engine.summaryChoice == .automatic, mac.summariser != nil {
            text = "By Meetfacts on your Mac when it can be reached. Otherwise: " + text.prefix(1).lowercased() + text.dropFirst()
        }
        return text
    }

    /// Qwen3 4B (D18): downloads only when Download is tapped, on any network.
    private var summaryModelRow: some View {
        SpeechModelRow(title: "Summary Model", status: engine.summaryModel, size: SummaryModel.size, downloadSize: SummaryModel.size,
                       stopped: engine.summaryModelStopped) { engine.downloadSummaryModel() }
    }

    /// A cloud engine only after its one-time confirmation (§5.5).
    private func choose(_ choice: SummaryChoice) {
        if let provider = choice.provider, Prefs.confirmed(provider) == nil, !engine.isFixture {
            confirming = provider
        } else {
            engine.choose(choice)
        }
    }

    /// Where the transcript goes, by engine (§5.5).
    static func summaryFooter(_ choice: SummaryChoice) -> String {
        switch choice {
        case .automatic:
            SummaryModel.isSupported
                ? "By Apple Intelligence on this iPhone, or by the summary model once it's downloaded. Transcripts stay on this iPhone."
                : "By Apple Intelligence on this iPhone. Transcripts stay on this iPhone."
        case .mac:
            "By Meetfacts on your Mac, with the summary model chosen there. The transcript goes only to your Mac, over your own encrypted connection. When the Mac can't be reached, the recording waits for it."
        case .onDevice:
            "\(SummaryModel.name) runs on this iPhone while HoldFn is open. It downloads once from Hugging Face when you tap Download, about \(SummaryModel.size), and isn't in backups. Transcripts stay on this iPhone."
        case .claude:
            "Each summary sends the transcript to Anthropic with your API key; you pay Anthropic for it, per million tokens in / out. Claude Haiku 5.5's prices are for transcripts up to 100,000 tokens; above that, $0.50 / $2.50. Anthropic deletes API requests within 30 days, keeps any its safety systems flag up to 2 years, and doesn't train on them (its terms). Audio stays on this iPhone."
        case .chatGPT:
            "Each summary sends the transcript to OpenAI with your API key; you pay OpenAI for it. HoldFn asks OpenAI not to store the reply; OpenAI keeps abuse-monitoring logs up to 30 days and doesn't train on API data (its terms). Audio stays on this iPhone."
        }
    }
}

/// Settings › Storage: the recordings' size, Recently Deleted, the last shared file.
struct StoragePage: View {
    @Environment(Engine.self) private var engine
    /// The last Open in HoldFn and what came of it (§6.5); nothing until one arrives.
    @AppStorage(Prefs.lastOpen) private var lastOpen: String?
    @State private var deletingModel = false

    var body: some View {
        StudioScroll {
            StudioSection("Recordings", help: "Recordings are in Files › On My iPhone › HoldFn and in this iPhone's backups. A deleted one is kept 30 days.") {
                StudioValue("On This iPhone", engine.storageBytes.formatted(.byteCount(style: .file)))
                StudioLink(title: "Recently Deleted", symbol: "trash", value: "\(engine.deleted.count)") { RecentlyDeletedView() }
            }
            StudioSection("Models", help: "Downloaded once, not in backups. The speech model is needed to transcribe on this iPhone. The summary model can be deleted and downloaded again in Settings › Summaries.") {
                StudioValue("Speech Model", engine.speechModelBytes > 0 ? engine.speechModelBytes.formatted(.byteCount(style: .file)) : "Not downloaded")
                LabeledContent("Summary Model") {
                    if engine.summaryModelBytes > 0 {
                        HStack(spacing: Studio.Space.m) {
                            Text(engine.summaryModelBytes.formatted(.byteCount(style: .file))).foregroundStyle(Studio.textSecondary)
                            Button("Delete", role: .destructive) { deletingModel = true }
                                .disabled(engine.summaryModel != .downloaded)
                        }
                    } else {
                        Text("Not downloaded").foregroundStyle(Studio.textSecondary)
                    }
                }
            }
            if let lastOpen, !lastOpen.isEmpty {
                StudioSection("Last Shared File", help: "The last file opened in HoldFn from a share sheet or from Files, and what came of it. Nothing here after a share means the open never reached HoldFn.") {
                    Text(lastOpen).font(.subheadline).foregroundStyle(Studio.textPrimary).textSelection(.enabled)
                }
            }
        }
        .navigationTitle("Storage")
        .navigationBarTitleDisplayMode(.inline)
        .task { await engine.measureModels() }
        .confirmationDialog("Delete the summary model?", isPresented: $deletingModel, titleVisibility: .visible) {
            Button("Delete \(engine.summaryModelBytes.formatted(.byteCount(style: .file)))", role: .destructive) {
                Task { await engine.deleteSummaryModel() }
            }
        } message: {
            Text("Summaries on this iPhone then use Apple Intelligence, or your Mac. You can download it again in Settings › Summaries.")
        }
    }
}

/// Settings › About.
struct AboutPage: View {
    var body: some View {
        StudioScroll {
            VStack(spacing: Studio.Space.m) {
                AppIconImage(size: 88)
                Text("HoldFn").font(.title2.weight(.bold)).foregroundStyle(Studio.textPrimary)
                Text("Version \(SettingsView.version)").font(.subheadline).foregroundStyle(Studio.textSecondary)
                Text("Speak. Continue.").font(.subheadline).foregroundStyle(Studio.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Studio.Space.xl)
            .studioCard()
            .accessibilityElement(children: .combine)
            StudioSection(help: "Your recordings and transcripts stay on this iPhone, unless you pair your Mac (it transcribes them there and keeps nothing) or choose Claude or ChatGPT for summaries. Recordings are included in this iPhone's backups.") {
                StudioLink(title: "Acknowledgements", symbol: "doc.text", value: nil) { AcknowledgementsView() }
                Link(destination: URL(string: "https://holdfn.com/datenschutz/")!) {
                    HStack(spacing: Studio.Space.m) {
                        Image(systemName: "hand.raised").foregroundStyle(Studio.accentInk).frame(width: 26).accessibilityHidden(true)
                        Text("Privacy Policy").foregroundStyle(Studio.textPrimary)
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(Studio.textSecondary)
                    }
                }
                #if CALL_LAB
                // Lab builds only (§3.4): `scripts/ios-release.sh --lab`.
                StudioLink(title: "Call Lab", symbol: "phone", value: nil) { CallLabView() }
                #endif
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A model (§5.5), Parakeet's, the speaker model, one language's of
/// Apple's, the summary model: Downloaded, Downloading… 40 %, Preparing…, or
/// Not downloaded with Download; Parakeet's and the speaker model's also
/// Waiting for Wi-Fi with Download Now (D17); the summary model's Download stopped.
struct SpeechModelRow: View {
    let title: String
    let status: SpeechModel.Status?
    /// "483 MB", after Downloaded.
    var size: String?
    /// "2.3 GB", before the tap.
    var downloadSize: String?
    var waitsForWiFi = false
    /// The last download failed or was left (D18).
    var stopped = false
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
                    Text(stopped ? "Download stopped" : waitsForWiFi ? "Waiting for Wi-Fi"
                         : ["Not downloaded", downloadSize].compactMap { $0 }.joined(separator: " · "))
                        .foregroundStyle(Studio.textSecondary)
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

/// Settings › Summaries › API Key (§5.5, §7): the owner's key, into the
/// Keychain only; never shown again.
struct APIKeyView: View {
    @Environment(Engine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    let provider: CloudProvider
    @State private var key = ""

    var body: some View {
        Form {
            Section {
                SecureField(provider.keyPrompt, text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } footer: {
                Text("Create a key at \(provider.console). HoldFn keeps it in this iPhone's keychain. It isn't synced to your other devices.")
                    .foregroundStyle(Studio.textSecondary)
            }
            Section {
                Button("Save") {
                    engine.setKey(key, for: provider)
                    dismiss()
                }
                .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                // No confirmation: it can be added again.
                if engine.cloudKeys.contains(provider) {
                    Button("Remove Key", role: .destructive) {
                        engine.setKey(nil, for: provider)
                        dismiss()
                    }
                }
            }
        }
        .studioPage()
        .navigationTitle("\(provider.company) API Key")
        .navigationBarTitleDisplayMode(.inline)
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
        .studioPage()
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
            // The summary model and what runs it (D18), in builds that carry them.
            if SummaryModel.isSupported {
                entry("Qwen3 4B Instruct 2507", "Apache License 2.0. Qwen team, Alibaba Cloud; converted to MLX by mlx-community. Downloaded when you tap Download.",
                      "https://huggingface.co/mlx-community/Qwen3-4B-Instruct-2507-4bit", licence: Self.apache)
                entry("MLX Swift, mlx-swift-lm", "MIT License. ml-explore (Apple). The notice below.", "https://github.com/ml-explore/mlx-swift-lm",
                      licence: "https://opensource.org/license/mit")
                entry("metal-cpp", "Apache License 2.0. Apple Inc. Compiled into MLX.", "https://developer.apple.com/metal/cpp/", licence: Self.apache)
                entry("swift-transformers, swift-huggingface, swift-jinja", "Apache License 2.0. Hugging Face.",
                      "https://github.com/huggingface/swift-transformers", licence: Self.apache)
                entry("swift-collections, swift-crypto, swift-asn1, swift-numerics", "Apache License 2.0. Apple Inc. and the Swift project authors.",
                      "https://github.com/apple/swift-crypto", licence: Self.apache)
                entry("EventSource, yyjson", "MIT License. The notice below.", "https://github.com/ibireme/yyjson", licence: "https://opensource.org/license/mit")
                Section {
                    Text(Self.mit).font(.footnote).foregroundStyle(Studio.textPrimary).textSelection(.enabled)
                } header: {
                    Text("MIT License")
                }
                Section {
                    Text(Self.pocketFFT).font(.footnote).foregroundStyle(Studio.textPrimary).textSelection(.enabled)
                } header: {
                    Text("PocketFFT")
                } footer: {
                    Text("Compiled into MLX.").foregroundStyle(Studio.textSecondary)
                }
            }
        }
        .studioPage()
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

    /// MLX Swift's, mlx-swift-lm's, EventSource's and yyjson's notices (their `LICENSE` files).
    static let mit = """
        MLX Swift: Copyright (c) 2023 ml-explore
        mlx-swift-lm: Copyright (c) 2024 ml-explore
        EventSource: Copyright 2025 Mattt (https://mat.tt)
        yyjson: Copyright (c) 2020 YaoYuan <ibireme@gmail.com>

        Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

        The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

        THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
        """

    /// From MLX Swift's `ACKNOWLEDGMENTS.md`, as it is.
    static let pocketFFT = """
        Copyright (C) 2010-2018 Max-Planck-Society
        All rights reserved.

        Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:

        * Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.
        * Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.
        * Neither the name of the copyright holder nor the names of its contributors may be used to endorse or promote products derived from this software without specific prior written permission.

        THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
        """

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
