import AVFoundation
import AppKit
import ApplicationServices
import Combine
import IOKit.hid
import SwiftUI

/// The first launch: one screen at a time, from "installed" to a first
/// dictated sentence.
///
/// Before this, a fresh install raised two system prompts at once, put an
/// icon in the menu bar and said nothing else. A refused prompt left a ⚠ in a
/// menu nobody had opened yet, and 1.2.2 — signed without the audio
/// entitlement — recorded silence with every permission switched on. Both
/// look like "installed, does nothing". Here each permission gets its own
/// screen, saying why, and its Continue button raises that one system prompt.
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    static let shared = OnboardingWindowController()
    private var window: NSWindow?
    private var onClose: (() -> Void)?
    private weak var menuBar: MenuBarController?
    /// Done was clicked: the window closes finished, not just closed.
    private var finished = false

    /// Never finished, and something it walks through is still missing —
    /// or it was begun and left before its end (`reached`), which System
    /// Settings' "Quit & Reopen" after a permission does as well as the
    /// close button. An existing install that already works, and never saw
    /// this window, is left alone after an update.
    static var isNeeded: Bool {
        Config.bool("onboarded") != true && (!OnboardingView.allGranted || reached != nil)
    }

    /// The screen it was last on, while it is unfinished.
    static var reached: OnboardingView.Step? {
        Config.string("onboarding_step").flatMap(OnboardingView.Step.init(rawValue:))
    }

    /// The last screen offers to open at login: not set up already (the
    /// LaunchAgent's plist), an app bundle, not one running from its disk
    /// image (`AppLocation`), and a first install. A reinstall, or a
    /// download after Uninstall, never offers it again (owner's call,
    /// holdfn#83): Settings › Startup still has the switch.
    static var offersLogin: Bool {
        offersLogin(installedBefore: installedBefore, begun: reached != nil)
            && !LoginItem.isEnabled && !AppLocation.isTemporary && Bundle.main.bundlePath.hasSuffix(".app")
    }

    /// HoldFn's trial was on record when this run began (`Run`): it was on
    /// this Mac before.
    static var installedBefore = false

    /// A first install, or one whose welcome was begun and left: its trial
    /// is this install's own, written on the launch that began it. Pure.
    nonisolated static func offersLogin(installedBefore: Bool, begun: Bool) -> Bool {
        !installedBefore || begun
    }

    /// On screen now. Alerts wait until it is not (`Health.holdAlerts`).
    var isShowing: Bool { window?.isVisible == true }

    /// `startHotkey` registers the event tap and is safe to call repeatedly.
    /// `onClose` runs however the window goes away — finished or closed
    /// early — and is where the daemon's ordinary startup checks pick up.
    /// `preview` opens on one screen and leaves the config file alone.
    func show(
        menuBar: MenuBarController, startHotkey: @escaping () -> Bool,
        preview: OnboardingView.Step? = nil, onClose: @escaping () -> Void
    ) {
        // Asked for again while it is up (Finish Setting Up HoldFn…): the
        // one on screen comes forward, where it was, with its own onClose.
        if preview == nil, let window, window.isVisible, window.delegate === self {
            bringForward()
            return
        }
        // One being replaced goes without its close running: that would end
        // the new window's onClose, not its own, and mark nothing finished.
        if let old = self.window {
            old.delegate = nil
            old.close()
        }
        self.onClose = onClose
        self.menuBar = menuBar
        finished = false
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 520),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.title = "Welcome to HoldFn"
        window.isReleasedWhenClosed = false
        window.delegate = preview == nil ? self : nil
        window.contentView = NSHostingView(
            rootView: OnboardingView(
                menuBar: menuBar, startHotkey: startHotkey, preview: preview,
                finish: { [weak self, weak window] in
                    self?.finished = true
                    window?.performClose(nil)
                },
                reached: preview == nil ? Self.reached : nil,
                offersLogin: preview == nil ? Self.offersLogin : true))
        window.center()
        self.window = window
        bringForward()
    }

    /// On screen and in front: opened, or HoldFn opened again while it is up.
    func bringForward() {
        guard let window else { return }
        // A regular app while the window is open, as the hub does: an
        // accessory app's window does not come forward or take the keyboard.
        NSApp.setActivationPolicy(.regular)
        // ⌘W, ⌘A, ⌘Z and ⌘V, the hub's menu: without a main menu none of
        // them reached the first-sentence editor.
        HubWindowController.shared.installMainMenu()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// The window's contents as a PNG, for `onboarding-test`.
    func snapshot(to path: String) {
        guard let view = window?.contentView,
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    func windowWillClose(_ notification: Notification) {
        // A key being recorded is abandoned with the window, as the hub's is;
        // SwiftUI's onDisappear is not a promise for a window managed by hand.
        menuBar?.cancelRecordHotkey()
        // Only Done finishes it. Closed, it opens again where it was left.
        if finished {
            try? Config.set("onboarded", to: true)
            try? Config.remove("onboarding_step")
        }
        // Settings, open beside it, keeps HoldFn a regular app (`HubWindowController`).
        if !HubWindowController.shared.isShowing { NSApp.setActivationPolicy(.accessory) }
        window = nil
        onClose?()
        onClose = nil
    }
}

struct OnboardingView: View {
    let menuBar: MenuBarController
    let startHotkey: () -> Bool
    let preview: Step?
    let finish: () -> Void
    /// The screen an unfinished window was left on, to open again at
    /// (`resumeIndex`).
    var reached: Step?
    /// The last screen offers to open HoldFn at login
    /// (`OnboardingWindowController.offersLogin`).
    var offersLogin = false
    /// What macOS says about each permission. Read live; a window drawn for
    /// a check gives its own.
    var permissions = Permissions()

    enum Step: String, CaseIterable {
        case welcome, microphone, accessibility, inputMonitoring, globeKey, micCheck, tryIt, done

        /// The screens it cannot do without: the permissions.
        var isPermission: Bool { [.microphone, .accessibility, .inputMonitoring].contains(self) }
    }

    struct Permissions {
        var microphone: () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .audio) }
        var accessibility: () -> Bool = { AXIsProcessTrusted() }
        var inputMonitoring: () -> IOHIDAccessType = { IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) }
    }

    /// Worked out once, when the window opens: a permission already granted
    /// is not a screen.
    @State private var steps: [Step] = []
    @State private var index = 0
    /// Each system prompt shows once; after that the button opens the pane.
    @State private var asked: Set<Step> = []
    @State private var micName: String?
    @State private var level = 0.0
    @State private var tried = ""
    /// The push-to-talk key, which this window can change.
    @State private var key: Hotkey = .default
    @State private var recordingKey = false
    /// Why the key just pressed was not taken.
    @State private var keyProblem: String?
    /// Where the take in Try It is (`TakeStage`), live.
    @State private var stage: TakeStage?
    /// Sticky Keys is on: the key is tapped, once to start and again to
    /// finish, and the words say so.
    @State private var sticky = false
    /// The permissions refused already, which no prompt can ask for again:
    /// their screens name the place to turn them on.
    @State private var denied: Set<Step> = []
    /// The last screen's "Open HoldFn when you log in", applied by Done.
    @State private var openAtLogin = true
    @FocusState private var tryFocused: Bool
    /// VoiceOver's cursor, put on each screen's title as it arrives: the
    /// button it was on may be gone with the screen.
    @AccessibilityFocusState private var titleFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private let tick = Timer.publish(every: 1, tolerance: 0.1, on: .main, in: .common).autoconnect()
    private let meterTick = Timer.publish(every: 1.0 / 20, tolerance: 0.005, on: .main, in: .common).autoconnect()

    nonisolated static var inputMonitoringGranted: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    static var allGranted: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            && AXIsProcessTrusted() && inputMonitoringGranted
    }

    private var step: Step { steps.indices.contains(index) ? steps[index] : .welcome }

    /// "right-command" reads as "Right Command"; fn is written Fn on the key.
    private var keyName: String { key.label }

    private var usesFn: Bool { key == .default }

    /// The first model load failed and nothing can transcribe: Try It says
    /// so, with a way to try again, instead of "say anything".
    private var modelFailure: String? {
        let model = menuBar.model
        return model.active == nil && model.loading == nil ? model.failure : nil
    }

    private var modelReady: Bool { menuBar.model.loading == nil && modelFailure == nil }

    private static var fnClean: Bool {
        DoctorReport.fnConflict(DoctorReport.fnUsage()) == nil
    }

    var body: some View {
        VStack(spacing: 0) {
            page
                .id(step)
                // The same slide as Meetfacts' welcome: the two are siblings.
                // With Reduce Motion, a crossfade: the screen changes in place.
                .transition(reduceMotion ? .opacity : .push(from: .trailing))
                // From the top, not centred: centred, the title stood
                // anywhere from 173 to 217 pt and hopped as the screens slid.
                .padding(.top, 48)
            Spacer(minLength: Studio.Space.l)
            dots
                .padding(.bottom, Studio.Space.l)
            buttons
                .padding(.bottom, Studio.Space.l)
        }
        .padding(.horizontal, 56)
        .frame(width: 560, height: 520)
        .background(Studio.surface)
        // The ink, not the fill: the fill is a pastel that put black text
        // on a pale button.
        .tint(Studio.accentInk)
        .onAppear(perform: plan)
        .onReceive(tick) { _ in refresh() }
        .onReceive(meterTick) { _ in
            guard preview == nil, step == .micCheck, micName != nil else { return }
            // Same scale and fall-off as the menu's Mic Check.
            let target = SoundCheckView.meterFraction(menuBar.soundCheckLevel?() ?? 0)
            level = target >= level ? target : max(target, level * 0.8)
        }
        .onReceive(NotificationCenter.default.publisher(for: .takeStageChanged)) { note in
            stage = (note.userInfo?["stage"] as? String).flatMap(TakeStage.init(rawValue:))
        }
        .onChange(of: step) { old, new in
            titleFocused = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { titleFocused = true }
            if old == .micCheck { stopMicCheck() }
            if new == .micCheck { startMicCheck() }
            // Where to open again, should it be closed before Done.
            if preview == nil { try? Config.set("onboarding_step", to: new.rawValue) }
            if new == .tryIt {
                tryFocused = true
                // A take from an earlier step is not this step's to report.
                stage = nil
            }
            if recordingKey { cancelKey() }
        }
        // Closing the window mid-check must close the mic with it, and a
        // key being recorded is abandoned with it.
        .onDisappear {
            stopMicCheck()
            if recordingKey { cancelKey() }
        }
    }

    // MARK: - Screens

    @ViewBuilder
    private var page: some View {
        switch step {
        case .welcome:
            screen(
                hero: AnyView(BrandTile(points: 80)),
                title: title(.welcome),
                text: "Your words appear wherever you are typing. Your speech is transcribed on this Mac.")
        case .microphone:
            screen(
                symbol: "mic", title: title(.microphone),
                text: denied.contains(.microphone) ? Self.deniedText(.microphone) ?? ""
                    : (sticky ? "It transcribes only from one tap of \(keyName) to the next."
                        : "It transcribes only while you hold \(keyName).") + " Between takes, nothing it hears is kept.")
        case .accessibility:
            screen(
                symbol: "character.cursor.ibeam", title: title(.accessibility),
                text: "Accessibility lets it put your words where your cursor is, in any app. Turn on HoldFn in the list that opens.")
        case .inputMonitoring:
            screen(
                symbol: "keyboard", title: title(.inputMonitoring),
                text: denied.contains(.inputMonitoring) ? Self.deniedText(.inputMonitoring) ?? ""
                    : "Input Monitoring tells it when you press and let go. It looks at other keys only to tell a shortcut from dictation, and keeps nothing you type.")
        case .globeKey:
            screen(
                symbol: "globe", title: title(.globeKey),
                text: "Set “Press 🌐 key to” to Do Nothing, so holding Fn does not also open emoji or switch keyboards.") {
                keyChooser
            }
        case .micCheck:
            screen(
                symbol: "waveform", title: title(.micCheck),
                text: micName.map { "Listening on \($0). The bar should move as you talk." }
                    ?? "Could not open the microphone. Pick another one from the HoldFn menu bar icon.") {
                meter
            }
        case .tryIt:
            screen(symbol: "text.bubble", title: title(.tryIt), text: tryItText) {
                VStack(spacing: Studio.Space.s) {
                    if let modelFailure {
                        modelTrouble(modelFailure)
                    } else {
                        TextEditor(text: $tried)
                            .font(.system(size: 15))
                            .focused($tryFocused)
                            .accessibilityLabel("Your first sentence")
                            .scrollContentBackground(.hidden)
                            .padding(Studio.Space.m)
                            .frame(height: 72)
                            .background(Studio.raised, in: RoundedRectangle(cornerRadius: Studio.Radius.control))
                            .overlay(RoundedRectangle(cornerRadius: Studio.Radius.control).stroke(Studio.controlBorder))
                        stageLine
                    }
                    keyChooser
                }
            }
        case .done:
            screen(
                symbol: "menubar.arrow.up.rectangle", title: title(.done),
                text: "Its icon, at the top right of your screen, has your last transcript, the microphone and the settings.") {
                VStack(spacing: Studio.Space.m) {
                    handsFreeTip
                    if offersLogin {
                        Toggle("Open HoldFn when you log in", isOn: $openAtLogin)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 13))
                    }
                }
            }
        }
    }

    /// A refused permission's screen: no prompt can ask again, so it says
    /// where the switch is. Pure.
    nonisolated static func deniedText(_ step: Step) -> String? {
        switch step {
        case .microphone:
            return "Microphone access is off for HoldFn. Turn on HoldFn in System Settings › Privacy & Security › Microphone."
        case .inputMonitoring:
            return "Input Monitoring is off for HoldFn. Turn on HoldFn in System Settings › Privacy & Security › Input Monitoring."
        default:
            return nil
        }
    }

    private func title(_ step: Step) -> String {
        switch step {
        case .welcome: return sticky ? "Tap \(keyName). Talk. Tap it again." : "Hold \(keyName). Talk. Let go."
        case .microphone: return "Let HoldFn hear you"
        case .accessibility: return "Let HoldFn type for you"
        case .inputMonitoring: return "Let HoldFn notice \(keyName)"
        case .globeKey: return "Give Fn to HoldFn"
        case .micCheck: return "Say something"
        case .tryIt: return "Your first sentence"
        case .done: return "HoldFn is in your menu bar"
        }
    }

    private var tryItText: String {
        if modelFailure != nil { return "The speech model did not load, so nothing can be typed yet." }
        let use = sticky ? "Tap" : "Hold"
        if !tried.isEmpty { return "That is all there is to it. \(use) \(keyName) in any app." }
        let size = downloadSize.map { " (\($0))" } ?? ""
        return modelReady
            ? (sticky ? "Tap \(keyName), say anything, and tap it again." : "Hold \(keyName), say anything, and let go.")
            : "The speech model\(size) is downloading, once. \(use) \(keyName) and talk; it types as soon as it is ready."
    }

    /// The model's size while it downloads: a first run fetches a gigabyte
    /// or more, and should say so.
    private var downloadSize: String? {
        guard menuBar.model.downloading, let id = menuBar.model.loading else { return nil }
        return ModelRegistry.find(id).map(ModelStatus.size)
    }

    /// The take as it happens: listening, transcribing, typed or copied.
    /// Room kept when there is none, so the buttons below never jump.
    private var stageLine: some View {
        let downloaded = menuBar.model.loading != nil ? menuBar.model.downloadFraction : nil
        let line = TryItStage.line(stage, key: keyName, downloaded: downloaded, size: downloadSize, sticky: sticky)
        return Label(line?.text ?? " ", systemImage: line?.symbol ?? "circle")
            .labelStyle(.titleAndIcon)
            .font(.system(size: 12))
            .foregroundStyle(stage == .failed ? Studio.errorInk : Studio.textSecondary)
            .opacity(line == nil ? 0 : 1)
            .frame(height: 16)
            .accessibilityHidden(line == nil)
    }

    private func modelTrouble(_ failure: String) -> some View {
        VStack(spacing: Studio.Space.s) {
            Label(failure, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Studio.errorInk)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 380)
            Button("Try Again") {
                if let failed = menuBar.model.failed { menuBar.choose(modelID: failed) }
            }
        }
    }

    /// For a keyboard that does not send Fn — most that are not Apple's —
    /// or anyone who would rather hold something else. The same recording
    /// as Settings ▸ Dictation, with the same cancel.
    @ViewBuilder
    private var keyChooser: some View {
        if menuBar.canRecordHotkey {
            VStack(spacing: Studio.Space.xs) {
                if recordingKey {
                    HStack(spacing: Studio.Space.s) {
                        Text("Press the key you want to use, then let go…")
                            .foregroundStyle(Studio.accentInk)
                        Button("Cancel", action: cancelKey)
                            .keyboardShortcut(.cancelAction)
                    }
                } else {
                    HStack(spacing: Studio.Space.xs) {
                        Text(usesFn ? "No Fn key on your keyboard?" : "Dictating with \(keyName).")
                            .foregroundStyle(Studio.textSecondary)
                        // Plain, not .link: a link button is out of Full
                        // Keyboard Access's reach, and this is the only way
                        // off Fn here. Drawn as the link it was.
                        Button(action: recordKey) {
                            Text("Use a Different Key…").underline()
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Studio.accentInk)
                    }
                }
                if let problem = keyProblem ?? keyWarning {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Studio.errorInk)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.system(size: 12))
        }
    }

    private var keyWarning: String? {
        if case .warning(let why) = key.fit(voiceOver: NSWorkspace.shared.isVoiceOverEnabled) { return why }
        return nil
    }

    /// The last screen names what the first sentence did not show.
    @ViewBuilder
    private var handsFreeTip: some View {
        // What this run can do: Pro as it started (`Relaunch`).
        // Sticky Keys makes every take hands-free already.
        let latch = Relaunch.runsPro && !sticky ? Config.latch(for: key) : nil
        if let tip = HandsFreeTip.text(key: key, latch: latch, phrase: Config.stopPhrase()) {
            HStack(alignment: .firstTextBaseline, spacing: Studio.Space.s) {
                // Not a lock: the tip shows only when hands-free works, trial
                // or licence, and a lock read as Pro withheld.
                Image(systemName: "hand.raised.slash")
                    .foregroundStyle(Studio.accentInk)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Keep talking, hands-free")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Studio.textPrimary)
                    Text(tip)
                        .font(.system(size: 13))
                        .foregroundStyle(Studio.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(Studio.Space.m)
            .frame(maxWidth: 400)
            .studioCard()
        }
    }

    private func screen(
        hero: AnyView? = nil, symbol: String = "", title: String, text: String,
        @ViewBuilder extra: () -> some View = { EmptyView() }
    ) -> some View {
        VStack(spacing: Studio.Space.l) {
            // Every hero in the same 96 pt box, every symbol outlined.
            if let hero {
                hero.frame(width: 96, height: 96).accessibilityHidden(true)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 40, weight: .medium))
                    .foregroundStyle(Studio.accentInk)
                    .frame(width: 96, height: 96)
                    .background(Studio.accentFill.opacity(0.18), in: Circle())
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(Studio.textPrimary)
                .multilineTextAlignment(.center)
                .padding(.top, Studio.Space.s)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($titleFocused)
            Text(text)
                .font(.system(size: 15))
                .foregroundStyle(Studio.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 380)
            extra()
                .padding(.top, Studio.Space.s)
        }
        .frame(maxWidth: .infinity)
    }

    private var meter: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Studio.lineSubtle)
                Capsule().fill(Studio.accentInk)
                    .frame(width: max(12, geo.size.width * level))
            }
        }
        .frame(width: 280, height: 12)
        .accessibilityLabel("Microphone level")
        .accessibilityValue("\(Int(level * 100)) percent")
    }

    // MARK: - Buttons

    private var buttons: some View {
        VStack(spacing: Studio.Space.s) {
            Button(action: primary) {
                Text(primaryTitle)
                    .fontWeight(.semibold)
                    .frame(width: 240, height: 30)
                    .onAccentLabel()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(step == .tryIt && tried.isEmpty && preview == nil)

            // Room kept even when empty, so the primary button never jumps.
            // Esc, unless a key is being recorded: then Esc is that Cancel.
            Button(secondaryTitle ?? " ") { advance() }
                .keyboardShortcut(secondaryTitle != nil && !recordingKey ? .cancelAction : nil)
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(Studio.textSecondary)
                .opacity(secondaryTitle == nil ? 0 : 1)
                .disabled(secondaryTitle == nil)
        }
    }

    /// The current step is longer as well as coloured, so it does not rest
    /// on colour alone. The others are the control border, 3:1 and more on
    /// the surface (lineSubtle was 1.37:1), and the secondary text under
    /// Increase Contrast.
    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(steps.indices, id: \.self) { i in
                Capsule()
                    .fill(i == index ? Studio.accentInk
                        : contrast == .increased ? Studio.textSecondary : Studio.controlBorder)
                    .frame(width: i == index ? 16 : 6, height: 6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(index + 1) of \(steps.count)")
    }

    private var primaryTitle: String {
        switch step {
        case .welcome: return "Continue"
        case .microphone:
            return denied.contains(.microphone) ? "Open System Settings" : "Continue"
        case .accessibility, .inputMonitoring:
            return asked.contains(step) || denied.contains(step) ? "Open System Settings" : "Continue"
        case .globeKey: return "Open Keyboard Settings"
        case .micCheck, .tryIt: return "Continue"
        case .done: return "Done"
        }
    }

    private var secondaryTitle: String? {
        switch step {
        case .globeKey: return "Not Now"
        // Mic Check has none: its Continue did the same, and there is
        // nothing here to put off.
        case .tryIt: return tried.isEmpty ? "Not Now" : nil
        default: return nil
        }
    }

    // MARK: - Actions

    private func plan() {
        key = menuBar.current.hotkey
        sticky = menuBar.stickyKeys()
        denied = readDenied()
        if let preview {
            steps = Step.allCases
            index = steps.firstIndex(of: preview) ?? 0
            if preview == .micCheck { micName = "MacBook Pro Microphone"; level = 0.62 }
            if preview == .tryIt { tried = "Hello from HoldFn. This sentence was dictated." }
            return
        }
        let planned = Step.allCases.filter { step in
            switch step {
            case .microphone: return permissions.microphone() != .authorized
            case .accessibility: return !permissions.accessibility()
            case .inputMonitoring: return permissions.inputMonitoring() != kIOHIDAccessTypeGranted
            case .globeKey: return usesFn && !Self.fnClean
            default: return true
            }
        }
        let start = Self.resumeIndex(planned, reached: reached)
        steps = planned
        index = start
        // onChange does not see the first screen.
        try? Config.set("onboarding_step", to: planned[start].rawValue)
    }

    /// Where a window left unfinished opens again: the first screen at or
    /// past the one it was on — or a permission before that, still
    /// missing, since nothing works without it. A screen skipped with Not
    /// Now stays skipped. Pure.
    nonisolated static func resumeIndex(_ steps: [Step], reached: Step?) -> Int {
        guard let reached, let at = Step.allCases.firstIndex(of: reached) else { return 0 }
        return steps.firstIndex { $0.isPermission || (Step.allCases.firstIndex(of: $0) ?? 0) >= at }
            ?? max(steps.count - 1, 0)
    }

    private func readDenied() -> Set<Step> {
        var found: Set<Step> = []
        if [.denied, .restricted].contains(permissions.microphone()) { found.insert(.microphone) }
        if permissions.inputMonitoring() == kIOHIDAccessTypeDenied { found.insert(.inputMonitoring) }
        return found
    }

    /// `said`: the move happened on its own — a permission granted in
    /// System Settings, a key recorded — and VoiceOver hears where it went,
    /// wherever its cursor is.
    private func advance(said: String? = nil) {
        if index + 1 >= steps.count { return finish() }
        let next = index + 1
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .easeInOut(duration: 0.35)) { index = next }
        if let said {
            AccessibilityNotification.Announcement(
                Self.arrival(said, step: next + 1, of: steps.count, title: title(steps[next]))).post()
        }
    }

    /// "Accessibility is on. Step 4 of 7: Let HoldFn notice Fn". Pure.
    nonisolated static func arrival(_ said: String, step: Int, of count: Int, title: String) -> String {
        "\(said) Step \(step) of \(count): \(title)"
    }

    private func primary() {
        switch step {
        case .welcome, .micCheck, .tryIt:
            advance()
        case .done:
            if offersLogin, openAtLogin, preview == nil {
                do {
                    try LoginItem.set(enabled: true)
                } catch {
                    logStamped("open at login was not set up: \(error.localizedDescription)")
                }
            }
            advance()
        case .microphone:
            switch permissions.microphone() {
            case .authorized: advance()
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .audio) { _ in }
            default:
                open(MenuBarController.Blocked.microphone.settingsURL)
            }
        case .accessibility:
            if permissions.accessibility() { return advance() }
            if asked.contains(.accessibility) {
                open(MenuBarController.Blocked.accessibility.settingsURL)
            } else {
                asked.insert(.accessibility)
                let promptKey = "AXTrustedCheckOptionPrompt"  // see HotkeyMonitor.start
                _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
            }
        case .inputMonitoring:
            if permissions.inputMonitoring() == kIOHIDAccessTypeGranted { return advance() }
            if asked.contains(.inputMonitoring) || denied.contains(.inputMonitoring) {
                open(MenuBarController.Blocked.inputMonitoring.settingsURL)
            } else {
                asked.insert(.inputMonitoring)
                _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            }
        case .globeKey:
            if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
                open(url)
            }
        }
    }

    /// macOS says nothing when a permission is granted, in the prompt or in
    /// Settings, so look once a second and move on the moment it is.
    private func refresh() {
        sticky = menuBar.stickyKeys()
        guard preview == nil else { return }
        // A prompt just answered no: the screen says where to turn it on.
        let refused = readDenied()
        if refused != denied { denied = refused }
        let inputMonitoring = permissions.inputMonitoring() == kIOHIDAccessTypeGranted
        if permissions.accessibility() && inputMonitoring { _ = startHotkey() }
        let done: Bool
        switch step {
        case .microphone: done = permissions.microphone() == .authorized
        case .accessibility: done = permissions.accessibility()
        case .inputMonitoring: done = inputMonitoring
        case .globeKey: done = Self.fnClean
        default: done = false
        }
        if done { advance(said: granted(step)) }
    }

    /// What a step that moves on by itself has just seen.
    private func granted(_ step: Step) -> String {
        switch step {
        case .microphone: return "Microphone allowed."
        case .accessibility: return "Accessibility is on."
        case .inputMonitoring: return "Input Monitoring is on."
        case .globeKey: return "Fn is set."
        default: return ""
        }
    }

    private func startMicCheck() {
        guard preview == nil else { return }
        level = 0
        micName = (try? menuBar.onSoundCheckStart?()) ?? nil
    }

    private func stopMicCheck() {
        guard preview == nil else { return }
        if micName != nil { menuBar.onSoundCheckStop?() }
        micName = nil
    }

    private func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    private func recordKey() {
        keyProblem = nil
        recordingKey = true
        AccessibilityNotification.Announcement("Recording. Press one key on its own, then let go.").post()
        menuBar.recordHotkey { captured in
            recordingKey = false
            let line = Hotkey.recordedLine(captured, voiceOver: NSWorkspace.shared.isVoiceOverEnabled)
            if let refusal = captured.refusal {
                keyProblem = refusal
            } else if case .key(let recorded) = captured {
                key = recorded
                // Giving Fn to HoldFn is moot once the key is not Fn.
                if step == .globeKey, !usesFn { return advance(said: line) }
            }
            AccessibilityNotification.Announcement(line).post()
        }
    }

    private func cancelKey() {
        menuBar.cancelRecordHotkey()
        recordingKey = false
    }
}

/// What Try It says while the take happens.
enum TryItStage {
    /// `downloaded` is how much of the first model has arrived, while it
    /// does: said before a take and while one waits for it, rather than
    /// minutes of "Waiting…". Nothing, before a take, otherwise.
    static func line(
        _ stage: TakeStage?, key: String, downloaded: Double? = nil, size: String? = nil, sticky: Bool = false
    ) -> (text: String, symbol: String)? {
        if stage == nil || stage == .waitingForModel, let downloaded {
            let of = size.map { " of \($0)" } ?? ""
            return ("Downloading the speech model · \(ModelStatus.percent(downloaded))\(of)", "arrow.down.circle")
        }
        guard let stage else { return nil }
        switch stage {
        case .listening:
            return (sticky ? "Listening · tap \(key) again when you are done" : "Listening · let go of \(key) when you are done",
                    "waveform")
        case .transcribing: return ("Transcribing…", "ellipsis")
        case .waitingForModel: return ("Waiting for the speech model to finish loading…", "arrow.down.circle")
        case .typed: return ("Typed.", "checkmark.circle")
        case .copied: return ("It went to the clipboard instead: click the box and press ⌘V.", "doc.on.clipboard")
        case .failed: return ("Nothing came through. Check the microphone and try again.", "exclamationmark.triangle")
        }
    }
}

/// Hands-free, in a sentence, for the last screen — or nothing, when this
/// run cannot do it (no Pro, or hands-free switched off).
enum HandsFreeTip {
    static func text(key: Hotkey, latch: LatchKey?, phrase: String?) -> String? {
        guard let latch else { return nil }
        let finish = phrase.map { "Tap \(key.label) again, or say “\($0)”, to finish." }
            ?? "Tap \(key.label) again to finish."
        return "Hold \(key.label), tap \(latch.label), then let go: HoldFn keeps listening. " + finish
    }
}
