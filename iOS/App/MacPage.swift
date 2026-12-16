import SwiftUI
import VisionKit

/// Settings › Your Mac (HoldFn Link): HoldFn or Meetfacts on the owner's Mac
/// transcribes for this iPhone, and Meetfacts summarises. Paired once by its
/// QR code; then When Available, Mac Only or Off.
struct MacPage: View {
    @State private var store = MacLinkStore.shared
    /// `-HoldFnScreen pair`: the pairing sheet over the page.
    @State private var pairing = Launch.screen == .pair
    @State private var forgetting: [MacLink.Pairing]?
    @State private var sync = LibrarySync.shared
    @Environment(Engine.self) private var engine

    var body: some View {
        StudioScroll {
            if store.pairings.isEmpty {
                intro
            } else {
                StudioSection("Use My Mac", help: Self.modeHelp) {
                    Picker("Use My Mac", selection: $store.mode) {
                        ForEach(MacMode.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                StudioSection("Macs") {
                    ForEach(macs, id: \.first?.id) { mac in row(mac) }
                    Button { self.pairing = true } label: {
                        Label("Pair Another Mac", systemImage: "qrcode.viewfinder")
                    }
                }
                StudioSection("What It Does", help: Self.doesHelp) {
                    StudioValue("Transcription", transcriptionValue)
                    NavigationLink {
                        SummariesPage()
                    } label: {
                        HStack {
                            StudioValue("Summaries", summaryValue)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Studio.textSecondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
                if sync.hasMeetfacts {
                    StudioSection("Sync", help: Self.syncHelp) {
                        Toggle("Sync with Meetfacts", isOn: $sync.isOn).tint(.green)
                        if sync.isOn {
                            HStack {
                                Text(syncStatus).font(.subheadline).foregroundStyle(Studio.textSecondary)
                                Spacer(minLength: Studio.Space.s)
                                if sync.running {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Button("Sync Now") { Task { await engine.syncWithMac(force: true) } }
                                }
                            }
                        }
                    }
                    .disabled(store.mode == .off)
                }
            }
        }
        .navigationTitle("Your Mac")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.checkAll() }
        .refreshable { await store.checkAll() }
        .sheet(isPresented: $pairing) { PairSheet() }
        .alert("Forget \(forgetting?.first?.name ?? "this Mac")?", isPresented: Binding { forgetting != nil } set: { if !$0 { forgetting = nil } },
               presenting: forgetting) { mac in
            Button("Forget", role: .destructive) { mac.forEach(store.remove) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("To use it again, scan its code again.")
        }
    }

    /// Nothing paired: what it is, in a line, and the one button.
    private var intro: some View {
        VStack(spacing: Studio.Space.l) {
            Image(systemName: "laptopcomputer.and.iphone")
                .font(.system(size: 44))
                .foregroundStyle(Studio.accentInk)
                .accessibilityHidden(true)
            VStack(spacing: Studio.Space.xs) {
                Text("Use Your Mac").font(.title3.weight(.bold)).foregroundStyle(Studio.textPrimary)
                Text("HoldFn or Meetfacts on your Mac transcribes for this iPhone.")
                    .font(.subheadline)
                    .foregroundStyle(Studio.textSecondary)
                    .multilineTextAlignment(.center)
            }
            Button { pairing = true } label: {
                Label("Pair with Your Mac", systemImage: "qrcode.viewfinder").frame(maxWidth: 260)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            HStack(spacing: 4) {
                Text("On the Mac: Settings › iPhone").font(.footnote).foregroundStyle(Studio.textSecondary)
                InfoButton(text: Self.pairHelp)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Studio.Space.xxl)
        .padding(.horizontal, Studio.Space.l)
        .studioCard()
    }

    /// One row per Mac, with HoldFn and Meetfacts on it together.
    private func row(_ mac: [MacLink.Pairing]) -> some View {
        HStack(spacing: Studio.Space.m) {
            Image(systemName: "laptopcomputer")
                .foregroundStyle(Studio.accentInk)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(mac[0].name) · \(mac.map(\.app.name).joined(separator: ", "))").foregroundStyle(Studio.textPrimary)
                status(mac).font(.subheadline)
            }
            Spacer(minLength: Studio.Space.s)
            Menu {
                Button("Check Again", systemImage: "arrow.clockwise") {
                    Task { for pairing in mac { await store.check(pairing) } }
                }
                Button("Forget", systemImage: "trash", role: .destructive) { forgetting = mac }
            } label: {
                Image(systemName: "ellipsis.circle").foregroundStyle(Studio.textSecondary).frame(minWidth: 32, minHeight: 32)
            }
            .accessibilityLabel("More for \(mac[0].name)")
        }
        .accessibilityElement(children: .combine)
    }

    /// Ready when one of its apps answered: what they can do together.
    @ViewBuilder private func status(_ mac: [MacLink.Pairing]) -> some View {
        let welcomes = mac.compactMap { pairing -> MacLink.Welcome? in
            if case .ready(let welcome)? = store.states[pairing.id] { return welcome }
            return nil
        }
        if !welcomes.isEmpty {
            HStack(spacing: 6) {
                Circle().fill(.green).frame(width: 7, height: 7).accessibilityHidden(true)
                Text(Self.abilities(welcomes)).foregroundStyle(Studio.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
        } else if mac.allSatisfy({ if case .unreachable? = store.states[$0.id] { true } else { false } }) {
            Text("Can't be reached").foregroundStyle(Studio.textSecondary)
        } else {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Checking…").foregroundStyle(Studio.textSecondary)
            }
        }
    }

    /// "Parakeet v3, speakers, summaries".
    static func abilities(_ welcomes: [MacLink.Welcome]) -> String {
        // Meetfacts' model first: it is the one that also tells speakers apart.
        let sorted = welcomes.sorted { $0.app == .meetfacts && $1.app != .meetfacts }
        let model = sorted.first { !$0.model.isEmpty }?.model
        let can = Set(welcomes.flatMap(\.can))
        var parts = [model ?? "Ready"]
        if can.contains(.speakers) { parts.append("speakers") }
        if can.contains(.summarise) { parts.append("summaries") }
        if can.contains(.sync) { parts.append("sync") }
        return parts.joined(separator: ", ")
    }

    /// The pairings by Mac, in the order they were paired.
    private var macs: [[MacLink.Pairing]] {
        var order: [String] = []
        var byName: [String: [MacLink.Pairing]] = [:]
        for pairing in store.pairings {
            if byName[pairing.name] == nil { order.append(pairing.name) }
            byName[pairing.name, default: []].append(pairing)
        }
        return order.map { byName[$0] ?? [] }
    }

    /// Where a recording is transcribed, from Use My Mac.
    private var transcriptionValue: String {
        guard store.mode != .off, let mac = store.transcribers.first else { return "On this iPhone" }
        return store.mode == .only ? "On \(mac.name)" : "On \(mac.name) when reachable"
    }

    /// Where a summary is written, from Settings › Summaries.
    private var summaryValue: String {
        let choice = engine.summaryChoice
        guard choice == .automatic || choice == .mac else { return choice.name }
        if let mac = store.summariser { return "On \(mac.name)" }
        return choice == .mac ? "Pair Meetfacts" : "On this iPhone"
    }

    static let doesHelp = """
        Transcription follows Use My Mac. Summaries follow Settings › Summaries: Automatic and Your Mac use \
        Meetfacts on your Mac; HoldFn on the Mac transcribes only. Each recording says where it was transcribed \
        and summarised, under its transcript and summary.
        """

    private var syncStatus: String {
        if let problem = sync.problem { return problem }
        if sync.mac == nil, !sync.running { return "Turn on Sync in Meetfacts › Settings › iPhone." }
        return sync.lastSynced.map { "Synced \($0.formatted(.relative(presentation: .named)))" } ?? "Not synced yet"
    }

    static let syncHelp = """
        Your recordings and the meetings in Meetfacts on your Mac, the same on both, straight between the two: \
        nothing goes through a server. Transcripts, summaries and names follow the newest change. Your recordings \
        go to the Mac with their audio; meetings from the Mac come here without theirs. Deleting on one side \
        doesn't delete on the other. It syncs when you open HoldFn and after each recording.
        """

    static let modeHelp = """
        When Available: your Mac does the work whenever it can be reached, and this iPhone does it otherwise. \
        Mac Only: recordings wait for your Mac. Off: everything stays on this iPhone.

        The recording goes to your Mac encrypted, with a key only your Mac's code carries. The Mac transcribes it \
        and keeps nothing.
        """

    static let pairHelp = """
        On your Mac, open HoldFn or Meetfacts, go to Settings › iPhone and turn it on. A code appears: scan it here.

        On the same Wi-Fi, this iPhone finds your Mac by itself. Away from home, it reaches it through Tailscale \
        or another VPN that both are on.
        """
}

/// Scan the Mac's code, or paste it (Copy Code on the Mac).
struct PairSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var pasted = ""
    @State private var problem: String?
    @State private var paired: MacLink.Pairing?

    var body: some View {
        NavigationStack {
            StudioScroll {
                if let paired {
                    VStack(spacing: Studio.Space.m) {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(.green)
                            .accessibilityHidden(true)
                        Text("Paired with \(paired.name)").font(.title3.weight(.bold)).foregroundStyle(Studio.textPrimary)
                        Text(paired.app == .meetfacts ? "Meetfacts transcribes and summarises for this iPhone."
                                                      : "HoldFn transcribes for this iPhone.")
                            .font(.subheadline).foregroundStyle(Studio.textSecondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Studio.Space.xxl)
                    .studioCard()
                } else {
                    if QRScanner.isAvailable {
                        QRScanner { found in take(found) }
                            .frame(height: 320)
                            .clipShape(RoundedRectangle(cornerRadius: Studio.Radius.card, style: .continuous))
                            .accessibilityLabel("Camera. Point it at the code on your Mac.")
                    }
                    StudioSection(QRScanner.isAvailable ? "Or Paste the Code" : "Paste the Code",
                                  help: "On the Mac, Copy Code puts it on the clipboard. With Universal Clipboard it pastes here.") {
                        HStack {
                            TextField("holdfn://pair?…", text: $pasted)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .onSubmit { take(pasted) }
                            PasteButton(payloadType: String.self) { strings in
                                if let first = strings.first { Task { @MainActor in take(first) } }
                            }
                            .labelStyle(.iconOnly)
                            .buttonBorderShape(.capsule)
                        }
                    }
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                            .foregroundStyle(Studio.errorInk)
                    }
                }
            }
            .navigationTitle("Pair with Your Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(paired == nil ? "Cancel" : "Done") { dismiss() }
                }
            }
        }
        .sensoryFeedback(.success, trigger: paired?.id)
    }

    private func take(_ text: String) {
        guard paired == nil else { return }
        let all = MacLink.Pairing.all(text: text)
        guard let first = all.first else {
            problem = "That isn't a HoldFn pairing code."
            return
        }
        all.forEach { MacLinkStore.shared.pair($0) }
        paired = all.first { $0.app == .meetfacts } ?? first
        problem = nil
    }
}

/// VisionKit's live scanner, QR codes only.
struct QRScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    @MainActor static var isAvailable: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
                                                isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void

        init(found: @escaping (String) -> Void) { self.found = found }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in items {
                if let text = code.payloadStringValue, MacLink.Pairing(text: text) != nil {
                    found(text)
                    return
                }
            }
        }
    }
}
