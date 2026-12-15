import AppKit
import SwiftUI

/// What this Mac is entitled to, where a licence key goes, and exactly what
/// leaves the Mac when it is activated.
///
/// The one screen that says plainly what state you are in. A trial that ends
/// silently, a licence that is installed but invisible, and a licence that
/// has quietly stopped validating all produce the same support email — so the
/// state is a sentence, not an inference from which buttons are greyed.
///
/// Nothing here waits on the network. The pane opens on the cached
/// entitlement and a re-check, if one is due, lands underneath it.
struct LicencePane: View {
    /// The general pasteboard; another in `selftest`.
    private let pasteboard: NSPasteboard
    /// The keychain and Polar, or stand-ins where neither may be touched.
    private let vault: LicenceVault
    private let transport: PolarTransport
    private let trialStarted: Date?

    @State private var entitlement: Entitlement
    @State private var record: LicenceRecord?
    @State private var diagnostics: [String]
    @State private var typed = ""
    /// Pre-filled with the Mac's name, and editable.
    ///
    /// The Mac's name is the right default — it is the only value that makes the
    /// entry in somebody's customer portal recognisable, which is the whole
    /// reason to send a label at all. But it is usually a person's name, and
    /// this is the one piece of personal data the activation puts on the wire,
    /// so it should be a name they chose rather than one taken from them.
    @State private var label = PolarConfig.deviceLabel
    /// What activating a typed key ran into, beside its button.
    @State private var failure: String?
    /// What Activate Again ran into, beside its button.
    @State private var againFailure: String?
    /// What Remove Licence did at Polar: whether the key can go on another Mac.
    @State private var removal: PolarDeactivateResult?
    @State private var busy = false
    @State private var showingDisclosure = false
    @State private var removing = false
    /// A licence key on the clipboard, offered instead of pasted.
    @State private var clipboardKey: String?

    init(
        pasteboard: NSPasteboard = .general, vault: LicenceVault = LicenceStore.keychain,
        transport: PolarTransport = PolarURLSessionTransport(), trialStarted: Date? = Trial.started()
    ) {
        self.pasteboard = pasteboard
        self.vault = vault
        self.transport = transport
        self.trialStarted = trialStarted
        let stored = vault.read()
        _record = State(initialValue: stored)
        _entitlement = State(initialValue: Entitlement.resolve(record: stored, trialStarted: trialStarted, now: Date()))
        _diagnostics = State(initialValue: LicenceStore.diagnostics(for: stored))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.xl) {
            status
            if let record { installed(record) }
            // A licence that no longer grants Pro keeps the way to a key open:
            // "activate the key here again" was a sentence with no field.
            if !grants { entry }
            features
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task {
            // Asked for by holdfn://licence: once per link, not each time
            // the pane is opened after it.
            let asked = ClipboardKey.takeRequest()
            if !grants { clipboardKey = ClipboardKey.peek(asked: asked, from: pasteboard) }
            // Fire-and-forget on open, so somebody who has just been told
            // their licence stopped working can fix it by looking at this
            // screen rather than by relaunching — Pro included.
            let after = await LicenceStore.refreshIfDue(transport: transport, vault: vault, trialStarted: trialStarted)
            LicenceStore.turnOnProForThisRun(after.allowsPro)
            reload()
        }
        .confirmationDialog(
            "Remove this licence from this Mac?",
            isPresented: $removing, titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) { remove() }
            Button("Cancel", role: .cancel) { removing = false }
        } message: {
            Text(
                "Dictation keeps working; Pro features stop when HoldFn next starts. HoldFn also asks "
                    + "Polar to free this Mac's activation, so the key can go on another Mac.")
        }
    }

    // MARK: -

    /// The stored licence still turns Pro on.
    private var grants: Bool { record?.grantsPro(now: Date()) == true }

    private var status: some View {
        HubSection(title: "Status") {
            HStack(spacing: 0) {
                // The headline beside it says it: VoiceOver read "circle".
                // In the checkboxes' column, so the notes below sit under its words.
                Image(systemName: symbol)
                    .font(.system(size: 13))
                    .foregroundStyle(entitlement.allowsPro ? Studio.accentInk : Studio.textSecondary)
                    .frame(width: 20, alignment: .leading)
                    .accessibilityHidden(true)
                Text(headline)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Studio.textPrimary)
            }
            hubNote(detail)
            if let removal {
                Label(
                    LicenceMessage.removed(removal),
                    systemImage: removal == .deactivated ? "checkmark.circle" : "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !grants {
                // Before the key field: the person reading "Free" or "Trial"
                // has no key yet, and this is where one comes from.
                BuyPro(offerBundle: true)
                    .padding(.leading, 20)
                hubNote("Polar's checkout opens in your browser. The key arrives by email; paste it below.")
            }
            RestartForPro(allowsPro: entitlement.allowsPro)
            ForEach(diagnostics, id: \.self) { line in
                Label(line, systemImage: "info.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var symbol: String {
        switch entitlement {
        case .pro: return "checkmark.seal"
        case .trial: return "clock"
        // An empty circle read as a radio button.
        case .free: return trialEnded == nil ? "seal" : "clock.badge.xmark"
        }
    }

    private var headline: String {
        switch entitlement {
        case .pro: return "Pro"
        case .trial(let days): return days == 1 ? "Trial — 1 day left" : "Trial — \(days) days left"
        case .free:
            if record != nil { return "Pro is off" }
            return trialEnded.map { "Trial ended on \(LicenceMessage.day($0))" } ?? "Free"
        }
    }

    private var trialEnded: Date? {
        TrialReminder.ended(entitlement, trialStarted: trialStarted, hasLicence: record != nil)
    }

    private var detail: String {
        switch entitlement {
        case .pro:
            guard let record else { return "" }
            return "Licensed to \(record.customerEmail.isEmpty ? "this Mac" : record.customerEmail)."
        case .trial:
            return "Every Pro feature, with nothing to sign up for. When it ends, dictation keeps working and the features below switch off."
        case .free:
            if let record {
                if record.refusalIsConfirmed(now: Date()) {
                    return "Dictation keeps working. If the licence should still be good, activate it again; otherwise use another key, or buy Pro."
                }
                return record.offOnlyForACheck(now: Date())
                    ? "Dictation keeps working. Once this Mac is online, Check Now brings Pro back."
                    : "Dictation keeps working. Use the key for this app, or buy Pro."
            }
            return trialEnded == nil
                ? "Dictation, vocabulary and Rephrase work without Pro. Pro adds the features below."
                : "Dictation keeps working. Buy Pro to turn the features below back on."
        }
    }

    // MARK: - Entering a key

    private var entry: some View {
        HubSection(
            title: record == nil ? "Licence" : "Another key",
            note: record == nil
                ? "Your key is in the confirmation email and in your Polar customer portal. "
                    + "Activating it tells Polar that this Mac is one of yours."
                : "Activating another key replaces the licence above on this Mac."
        ) {
            if let clipboardKey, typed.isEmpty { clipboardOffer(clipboardKey) }
            // The placeholder shows the key's shape; read out, it was
            // "HOLDFN X X X X X X X X…", and the field had no name at all.
            TextField(
                "Licence key", text: $typed,
                prompt: Text(verbatim: "HOLDFN-XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX")
                    .accessibilityLabel("Starts with HOLDFN, from your confirmation email"))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12).monospaced())
                .disabled(busy)
                .accessibilityLabel("Licence key")
                .onSubmit { if canActivate { activate() } }
                // Pasted with the sentence around it from the email: the key
                // alone is what the field keeps.
                .onChange(of: typed) {
                    if let key = LicenceKey.extract(from: typed), key != typed { typed = key }
                }

            // Always visible, never behind the toggle below. This is the one
            // field in the request that is personal data, and a disclosure a
            // user can activate without ever having opened is not a disclosure.
            HStack(alignment: .firstTextBaseline, spacing: Studio.Space.s) {
                Text("This Mac")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.textSecondary)
                    .frame(width: 92, alignment: .leading)
                TextField("This Mac", text: $label)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .disabled(busy)
                    .accessibilityLabel("This Mac")
            }
            hubNote(
                "Sent to Polar so you can recognise this Mac in your customer portal, and "
                    + "deactivate it there. Change it to anything you like.", indented: false)

            // A button rather than a DisclosureGroup, whose triangle Full
            // Keyboard Access could not reach.
            Button {
                showingDisclosure.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(showingDisclosure ? 90 : 0))
                        .accessibilityHidden(true)
                    Text("What gets sent to Polar")
                        .font(.system(size: 12))
                }
                .foregroundStyle(Studio.textSecondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showingDisclosure ? "Expanded" : "Collapsed")
            if showingDisclosure {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(disclosureRows, id: \.0) { field in
                        row(field.0, field.1)
                    }
                    Text(
                        "Nothing else. No recordings, no transcripts, no text you have dictated, "
                            + "no filenames, no usage counts. Afterwards HoldFn re-checks the "
                            + "same key with Polar about once a week.")
                        .font(.system(size: 12))
                        .foregroundStyle(Studio.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, Studio.Space.xs)
                }
                .padding(.top, Studio.Space.xs)
                .padding(.leading, 13)
            }

            HStack(spacing: Studio.Space.s) {
                Button { activate() } label: { Text(busy ? "Activating…" : "Activate").onAccentLabel() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canActivate)
                problem(failure)
            }
        }
    }

    private var canActivate: Bool {
        !busy && !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func clipboardOffer(_ key: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Studio.Space.s) {
            Image(systemName: "doc.on.clipboard")
                .foregroundStyle(Studio.accentInk)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Studio.Space.xs) {
                Text("There is a licence key on your clipboard")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Studio.textPrimary)
                Text(key)
                    .font(.system(size: 12).monospaced())
                    .foregroundStyle(Studio.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Button {
                    typed = key
                    activate()
                } label: {
                    Text("Use the Key on Your Clipboard").onAccentLabel()
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy)
                .padding(.top, Studio.Space.xs)
            }
            Spacer(minLength: 0)
        }
        .padding(Studio.Space.m)
        .background(Studio.accentInk.opacity(0.10), in: RoundedRectangle(cornerRadius: Studio.Radius.card))
    }

    private var disclosureRows: [(String, String)] {
        PolarClient.disclosure(
            key: LicenceKey.extract(from: typed) ?? typed.trimmingCharacters(in: .whitespacesAndNewlines),
            label: sendableLabel,
            app: LicenceStore.product,
            version: PolarConfig.appVersion)
    }

    /// What actually goes in the `label` field.
    private var sendableLabel: String { Self.sendable(label) }

    /// An emptied box sends "Mac": something, so the portal entry is not
    /// blank — and never this Mac's own name, which the person just deleted
    /// because it is theirs. Pure.
    nonisolated static func sendable(_ typed: String) -> String {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Mac" : trimmed
    }

    // MARK: - An installed licence

    private func installed(_ record: LicenceRecord) -> some View {
        HubSection(title: "Licence") {
            if !record.customerName.isEmpty { row("Name", record.customerName) }
            if !record.customerEmail.isEmpty { row("Email", record.customerEmail) }
            // The label that was actually sent, so this can be checked
            // against the entry in the Polar customer portal. It used to
            // read `PolarConfig.deviceLabel`, which showed this Mac's real
            // name to anybody who had typed something else — on the one
            // screen whose job is saying exactly what left the Mac.
            row("This Mac", record.label ?? PolarConfig.deviceLabel)
            row("Last checked", lastChecked(record))
            HStack(spacing: Studio.Space.s) {
                // The same key and label as before, for a licence Polar
                // refused: an activation removed in the portal, or a licence
                // bought again. Not for one that only needs a check — that
                // would spend an activation where Check Now spends none.
                if !grants, record.refusalIsConfirmed(now: Date()) {
                    Button { activateAgain(record) } label: {
                        Text(busy ? "Activating…" : "Activate Again").onAccentLabel()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy)
                }
                Button(busy ? "Checking…" : "Check Now") { recheck() }
                    .disabled(busy)
                Button("Remove Licence…", role: .destructive) { removing = true }
                    .disabled(busy)
                problem(againFailure)
            }
            .padding(.top, Studio.Space.xs)
        }
    }

    @ViewBuilder
    private func problem(_ text: String?) -> some View {
        if let text {
            Label(text, systemImage: "exclamationmark.triangle")
                .font(.system(size: 12))
                .foregroundStyle(Studio.errorInk)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Studio.Space.s) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Studio.textSecondary)
                .frame(width: 92, alignment: .leading)
            Text(value)
                .font(.system(size: 12))
                .foregroundStyle(Studio.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var features: some View {
        HubSection(title: "What Pro adds") {
            ForEach(ProFeature.allCases) { feature in
                HStack(alignment: .firstTextBaseline, spacing: Studio.Space.s) {
                    Image(systemName: entitlement.allowsPro ? "checkmark" : "lock")
                        .font(.system(size: 11))
                        .foregroundStyle(
                            entitlement.allowsPro ? Studio.accentInk : Studio.textSecondary)
                        .frame(width: 14)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(feature.label)
                            .font(.system(size: 13))
                            .foregroundStyle(Studio.textPrimary)
                        Text(feature.blurb)
                            .font(.system(size: 12))
                            .foregroundStyle(Studio.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: -

    private func lastChecked(_ record: LicenceRecord) -> String {
        guard let last = record.lastCheck else { return "never" }
        let stamp = LicenceMessage.day(last)
        return record.lastOutcome == .granted ? stamp : "\(stamp) — did not succeed"
    }

    /// The typed key, or the key in what was pasted. A key for the other
    /// app is named as such here rather than sent to Polar and refused.
    private func activate() {
        if let why = LicenceKey.notAKey(typed) {
            failure = why
            return
        }
        let key = LicenceKey.extract(from: typed) ?? typed.trimmingCharacters(in: .whitespacesAndNewlines)
        typed = key
        activate(key: key, label: sendableLabel) { failure = $0 }
    }

    private func activateAgain(_ record: LicenceRecord) {
        activate(key: record.key, label: record.label ?? PolarConfig.deviceLabel) { againFailure = $0 }
    }

    /// Pro comes on for this run the moment Polar grants it: the take after
    /// this one has it, with no restart.
    private func activate(key: String, label: String, failed: @escaping (String) -> Void) {
        busy = true
        failure = nil
        againFailure = nil
        removal = nil
        Task { @MainActor in
            switch await LicenceStore.activate(key: key, label: label, transport: transport, vault: vault) {
            case .success(let stored):
                typed = ""
                clipboardKey = nil
                LicenceStore.turnOnProForThisRun(stored.grantsPro(now: Date()))
            case .failure(let problem): failed(problem.message)
            }
            busy = false
            reload()
        }
    }

    private func recheck() {
        busy = true
        againFailure = nil
        Task { @MainActor in
            let after = await LicenceStore.refreshIfDue(
                transport: transport, vault: vault, force: true, trialStarted: trialStarted)
            LicenceStore.turnOnProForThisRun(after.allowsPro)
            busy = false
            reload()
        }
    }

    private func reload() {
        record = vault.read()
        entitlement = Entitlement.resolve(record: record, trialStarted: trialStarted, now: Date())
        diagnostics = LicenceStore.diagnostics(for: record)
    }

    /// Frees the activation at Polar first, then removes the record whatever
    /// Polar said: offline, the record still goes, and the pane says the
    /// activation may still be counted.
    private func remove() {
        removing = false
        guard let stored = record else { return }
        busy = true
        failure = nil
        againFailure = nil
        Task { @MainActor in
            let outcome = await LicenceStore.deactivate(stored, transport: transport)
            if case .unreachable(let why) = outcome { logStamped("licence removed; Polar did not free its activation: \(why)") }
            LicenceStore.remove(in: vault)
            // Removed on purpose, so the next launch without Pro has nothing
            // to announce (`ProEnded`).
            UserDefaults.standard.set(false, forKey: ProEnded.ranWithPro)
            removal = outcome
            busy = false
            reload()
        }
    }
}

/// holdfn://licence: the thank-you page after a purchase links here. Polar's
/// success URL can carry only the checkout id, never the key, so the key
/// comes from the clipboard (`ClipboardKey`), copied from the email.
enum LicenceLink {
    static func matches(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "holdfn" else { return false }
        let target = (url.host() ?? url.path).lowercased()
        return target == "licence" || target == "license"
    }
}

/// A licence key, as Polar issues them: the product's prefix and a UUID —
/// HOLDFN, or AVIARY for the bundle — or the UUID alone.
enum LicenceKey {
    private static let uuid = "[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}"
    nonisolated(unsafe) private static let shape = try? Regex("(?:(?:HOLDFN|AVIARY)-)?" + uuid).ignoresCase()
    nonisolated(unsafe) private static let prefixed = try? Regex("(?:HOLDFN|AVIARY)-" + uuid).ignoresCase()

    /// The key `text` is, give or take surrounding whitespace, or nil.
    static func find(in text: String) -> String? {
        let candidate = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard candidate.count <= 64, let shape, (try? shape.wholeMatch(in: candidate)) != nil else { return nil }
        return candidate
    }

    /// The key in `text`: a HOLDFN- or AVIARY- key anywhere in it, on its
    /// own or in the paragraph of the purchase email it was copied with, or
    /// a bare UUID when that is all there is — among other words, a bare
    /// UUID is as likely the order's number. Split into words first, so the
    /// UUID inside a Meetfacts key is not taken for one.
    static func extract(from text: String) -> String? {
        let words = text.split { !($0.isLetter || $0.isNumber || $0 == "-") }.map(String.init)
        if let prefixed, let key = words.first(where: { (try? prefixed.wholeMatch(in: $0)) != nil }) { return key }
        return find(in: text)
    }

    /// Why `text` will not be sent, or nil to send it: only what is clearly
    /// no key — nothing, or a Meetfacts key — said before any request.
    /// Anything else goes to Polar, which knows every key it issued, one in
    /// a shape this build has not seen included.
    static func notAKey(_ text: String) -> String? {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Paste the licence key from your purchase email."
        }
        guard extract(from: text) == nil, text.range(of: "MEETFACTS-", options: .caseInsensitive) != nil
        else { return nil }
        return "That is a Meetfacts key. HoldFn takes the key from a HoldFn or bundle purchase, "
            + "starting HOLDFN- or AVIARY-."
    }
}

/// A licence key on the clipboard, if one is there and it may be looked at.
enum ClipboardKey {
    /// Set by holdfn://licence, after buying: the person has just copied
    /// their key, so looking at the clipboard is what they expect, even where
    /// macOS asks before letting an app read it. Taken by the next Licence
    /// pane to open.
    @MainActor static var requested = false

    @MainActor
    static func takeRequest() -> Bool {
        defer { requested = false }
        return requested
    }

    /// Read only when that cannot raise macOS's paste alert — the person set
    /// HoldFn to Always Allow — or when they just asked for it by following
    /// holdfn://licence. Opening the pane must not make the Mac ask whether
    /// HoldFn may read the clipboard.
    @MainActor
    static func peek(asked: Bool, from board: NSPasteboard = .general) -> String? {
        guard board.accessBehavior != .alwaysDeny, asked || board.accessBehavior == .alwaysAllow,
            let text = board.string(forType: .string)
        else { return nil }
        return LicenceKey.find(in: text)
    }
}
