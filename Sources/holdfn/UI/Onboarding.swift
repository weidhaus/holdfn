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
    /// Showing the lessons alone (Learn HoldFn…), not the welcome: closing
    /// it records nothing.
    private var lessonsOnly = false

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
    /// `lessons` opens the lessons alone, from Learn HoldFn…, for someone
    /// past the welcome.
    func show(
        menuBar: MenuBarController, startHotkey: @escaping () -> Bool,
        preview: OnboardingView.Step? = nil, lessons: Bool = false, previewPro: Bool? = nil,
        onClose: @escaping () -> Void
    ) {
        // Asked for again while it is up (Finish Setting Up HoldFn…): the
        // one on screen comes forward, where it was, with its own onClose.
        // The welcome has the lessons in it, so asked for them, it stays.
        if preview == nil, let window, window.isVisible, window.delegate === self, lessons || !lessonsOnly {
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
        lessonsOnly = lessons
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 520),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.title = lessons ? "Learn HoldFn" : "Welcome to HoldFn"
        window.isReleasedWhenClosed = false
        window.delegate = preview == nil ? self : nil
        window.contentView = NSHostingView(
            rootView: OnboardingView(
                menuBar: menuBar, startHotkey: startHotkey, preview: preview,
                finish: { [weak self, weak window] in
                    self?.finished = true
                    window?.performClose(nil)
                },
                reached: preview == nil && !lessons ? Self.reached : nil,
                offersLogin: preview == nil && !lessons ? Self.offersLogin : true,
                lessonsOnly: lessons, pro: previewPro ?? Relaunch.runsPro))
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
        if finished, !lessonsOnly {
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
    /// The lessons alone, from Learn HoldFn…: no permissions, no Done screen.
    var lessonsOnly = false
    /// This run may use Pro: the Pro lessons are tried, not just shown.
    var pro = false
    /// What macOS says about each permission. Read live; a window drawn for
    /// a check gives its own.
    var permissions = Permissions()

    enum Step: String, CaseIterable {
        case welcome, languages, microphone, accessibility, inputMonitoring, globeKey, micCheck, tryIt
        case rephrase, command, snippets, vocabulary, tones
        case done

        /// The screens it cannot do without: the permissions.
        var isPermission: Bool { [.microphone, .accessibility, .inputMonitoring].contains(self) }

        /// One feature each, tried in the window where the screen allows:
        /// after the first sentence, and again from Learn HoldFn….
        static let lessons: [Step] = [.rephrase, .command, .snippets, .vocabulary, .tones]
        var isLesson: Bool { Self.lessons.contains(self) }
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
    /// The languages ticked on their screen (`SpokenLanguage`), stored by
    /// its Continue.
    @State private var languages: [String] = ["en"]
    @FocusState private var tryFocused: Bool
    /// The lessons' own: what the keys did, in the box to practise in.
    @State private var lessonKeys = LessonKeys(key: "Fn", rephraseOn: true, rephrase: "⇧", styleWords: [], command: "⌃", pro: false)
    @State private var practised: [Step: String] = [:]
    @State private var snippetTrigger = "my email"
    @State private var snippetText = ""
    @State private var snippetSaved = false
    @State private var term = ""
    /// What adding the term came to (`VocabularyAddition.add`).
    @State private var termResult: String?
    @FocusState private var practiceFocused: Bool
    @FocusState private var formFocused: Bool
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
        // A key chosen on Try It is the key the lessons teach.
        .onChange(of: key) { lessonKeys = LessonKeys.read(hotkey: key, pro: pro) }
        // A key recorded in Settings while a lesson is up shows at once.
        .onReceive(NotificationCenter.default.publisher(for: .functionKeysChanged)) { _ in
            lessonKeys = LessonKeys.read(hotkey: key, pro: pro)
        }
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
            // Typed and not yet saved, Continue saves it: Return, in the
            // field, is Continue.
            if old == .snippets { saveSnippet() }
            if old == .vocabulary, termResult == nil { addTerm() }
            // Where to open again, should it be closed before Done.
            if preview == nil, !lessonsOnly { try? Config.set("onboarding_step", to: new.rawValue) }
            if new == .tryIt || new.isLesson {
                // A take from an earlier step is not this step's to report.
                stage = nil
            }
            if new == .tryIt { tryFocused = true }
            if [.rephrase, .command].contains(new) || (new == .snippets && snippetSaved) { practiceFocused = true }
            if (new == .snippets && !snippetSaved) || new == .vocabulary { formFocused = true }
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
        case .languages:
            screen(
                symbol: "character.bubble", title: title(.languages),
                text: "Tick every one you dictate in. HoldFn’s ready-made voice commands come in those languages. You can change this in Settings › General.") {
                languageChoice
            }
        case .microphone:
            screen(
                symbol: "mic", title: title(.microphone),
                text: denied.contains(.microphone) ? Self.deniedText(.microphone) ?? ""
                    : (sticky ? "It transcribes only from one tap of \(keyName) to the next."
                        : "It transcribes only while you hold \(keyName).") + " Between takes, nothing it hears is kept.")
        case .accessibility:
            screen(
                symbol: "character.cursor.ibeam", title: title(.accessibility),
                text: Self.protectionOverride
                    ? "Accessibility lets it put your words where your cursor is, in any app. macOS now calls it System & App Protection Override."
                    : "Accessibility lets it put your words where your cursor is, in any app. Turn on HoldFn in the list that opens.") {
                if Self.protectionOverride { overrideNote }
            }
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
        case .rephrase, .command, .snippets, .vocabulary, .tones:
            lesson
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

    // MARK: - Lessons

    /// One feature a screen: its keys drawn, a line on how, and a box to try
    /// it in. A Pro feature this run cannot use says so, and shows what it
    /// would do instead of a box that would do nothing.
    @ViewBuilder
    private var lesson: some View {
        let k = lessonKeys
        switch step {
        case .rephrase:
            if let own = k.rephraseKey {
                screen(
                    hero: keysHero([own]), title: title(.rephrase),
                    text: "Hold \(own), ramble, let go. Or end with “\(k.styleWords.first ?? "as email")” or “\(k.styleWords.last ?? "shorter")”.") {
                    practice(.rephrase, label: "Practice rephrasing")
                }
            } else if let modifier = k.rephrase {
                screen(
                    hero: keysHero([k.key, modifier]), title: title(.rephrase),
                    text: "Hold \(k.key) and \(modifier), ramble, let go. Or end with “\(k.styleWords.first ?? "as email")” or “\(k.styleWords.last ?? "shorter")”.") {
                    practice(.rephrase, label: "Practice rephrasing")
                }
            } else {
                screen(
                    symbol: "wand.and.stars", title: title(.rephrase),
                    text: k.rephraseOn
                        ? "End a take with “rephrase”, “\(k.styleWords.first ?? "as email")” or “\(k.styleWords.last ?? "shorter")”."
                        : "Rephrase is off. Turn it on in Settings › Rephrase & Commands.") {
                    if k.rephraseOn { practice(.rephrase, label: "Practice rephrasing") }
                }
            }
        case .command:
            let modifier = k.command ?? "⌃"
            if !k.pro {
                screen(
                    hero: keysHero([k.key, modifier]), title: title(.command), pro: true,
                    text: "Select text in any app, hold \(k.key) and \(modifier), and say the change.") {
                    example(Self.commandSample, said: "“make it friendlier”", after: Self.commandResult)
                }
            } else if let own = k.commandKey {
                screen(
                    hero: keysHero([own]), title: title(.command),
                    text: "Select the text below. Hold \(own), say “make it friendlier”, let go.") {
                    practice(.command, label: "Practice a command")
                }
            } else if k.command == nil {
                screen(
                    symbol: "text.cursor", title: title(.command),
                    text: "Command Mode is off. Turn it on in Settings › Rephrase & Commands.")
            } else {
                screen(
                    hero: keysHero([k.key, modifier]), title: title(.command),
                    text: "Select the text below. Hold \(k.key) and \(modifier), say “make it friendlier”, let go.") {
                    practice(.command, label: "Practice a command")
                }
            }
        case .snippets:
            if k.pro {
                screen(
                    symbol: "text.insert", title: title(.snippets),
                    text: snippetSaved ? "Hold \(k.key) and say “\(snippetTrigger)”." : "Save something you type often.") {
                    if snippetSaved {
                        practice(.snippets, label: "Practice a snippet")
                    } else {
                        snippetForm
                    }
                }
            } else {
                screen(
                    symbol: "text.insert", title: title(.snippets), pro: true,
                    text: "Say a short phrase, and HoldFn types the long text you saved for it.") {
                    example(nil, said: "“my email”", after: "jane@example.com")
                }
            }
        case .vocabulary:
            screen(
                symbol: "character.book.closed", title: title(.vocabulary),
                text: "A name or term it spells wrong? Add it once.") {
                termForm
            }
        default:
            screen(
                symbol: "theatermasks", title: title(.tones), pro: !k.pro,
                text: "Casual in Messages, formal in Mail: a tone for each app.") {
                Button("Set Up Tones…") { HubWindowController.shared.show(pane: .tones) }
                    .controlSize(.large)
            }
        }
    }

    nonisolated static let commandSample = "hey can u send me the report by friday i need it for the meeting"
    nonisolated static let commandResult = "Hi! Could you send me the report by Friday? I need it for the meeting. Thanks!"

    /// The keys to hold, drawn as keys, in the hero's place.
    private func keysHero(_ keys: [String]) -> AnyView {
        AnyView(
            HStack(spacing: Studio.Space.s) {
                ForEach(Array(keys.enumerated()), id: \.offset) { i, key in
                    if i > 0 {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Studio.textSecondary)
                    }
                    KeyCap(label: key)
                }
            }
            .fixedSize()
            // As big as the other screens' heroes.
            .scaleEffect(1.5)
            .accessibilityElement()
            .accessibilityLabel(keys.joined(separator: " plus ")))
    }

    /// The box to try a lesson in, with the take's progress under it.
    private func practice(_ lesson: Step, label: String) -> some View {
        VStack(spacing: Studio.Space.s) {
            TextEditor(text: Binding(
                get: { practised[lesson] ?? (lesson == .command ? Self.commandSample : "") },
                set: { practised[lesson] = $0 }))
                .font(.system(size: 14))
                .focused($practiceFocused)
                .accessibilityLabel(label)
                .scrollContentBackground(.hidden)
                .padding(Studio.Space.s)
                .frame(height: 64)
                .background(Studio.raised, in: RoundedRectangle(cornerRadius: Studio.Radius.control))
                .overlay(RoundedRectangle(cornerRadius: Studio.Radius.control).stroke(Studio.controlBorder))
            stageLine
            // A key of its own, instead of the pair: recorded in Settings.
            if lesson != .snippets {
                Button(action: { HubWindowController.shared.show(pane: .rephrase) }) {
                    Text("Choose a Different Key…").underline()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(Studio.accentInk)
            }
        }
    }

    /// What a Pro feature would do, for a run without Pro: before, what is
    /// said, after.
    private func example(_ before: String?, said: String, after: String) -> some View {
        HStack(alignment: .center, spacing: Studio.Space.s) {
            if let before {
                Text(before)
                    .foregroundStyle(Studio.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Studio.Space.s)
                    .studioCard()
            }
            VStack(spacing: 2) {
                Image(systemName: "mic.fill")
                Text(said)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Studio.accentInk)
            .frame(width: 96)
            Text(after)
                .foregroundStyle(Studio.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Studio.Space.s)
                .studioCard()
        }
        .font(.system(size: 12))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 420)
        .accessibilityElement(children: .combine)
    }

    /// A trigger and what it types: saved here, then tried.
    private var snippetForm: some View {
        VStack(spacing: Studio.Space.s) {
            HStack(spacing: Studio.Space.s) {
                TextField("my email", text: $snippetTrigger)
                    .frame(width: 120)
                    .accessibilityLabel("When I say")
                Image(systemName: "arrow.right")
                    .foregroundStyle(Studio.textSecondary)
                    .accessibilityHidden(true)
                TextField("you@example.com", text: $snippetText)
                    .focused($formFocused)
                    .accessibilityLabel("Type")
                    .onSubmit(saveSnippet)
                Button("Save", action: saveSnippet)
                    .disabled(snippetText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: 420)
            Text("More in Settings › Snippets.")
                .font(.system(size: 12))
                .foregroundStyle(Studio.textSecondary)
        }
    }

    /// One word for the vocabulary, added to the same file the pane edits.
    private var termForm: some View {
        VStack(spacing: Studio.Space.s) {
            HStack(spacing: Studio.Space.s) {
                TextField("Kowalczyk", text: $term)
                    .textFieldStyle(.roundedBorder)
                    .focused($formFocused)
                    .accessibilityLabel("Word")
                    .onSubmit(addTerm)
                    .onChange(of: term) { termResult = nil }
                Button("Add", action: addTerm)
                    .disabled(term.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .frame(maxWidth: 300)
            Text(termResult ?? " ")
                .font(.system(size: 12))
                .foregroundStyle(Studio.textSecondary)
                .opacity(termResult == nil ? 0 : 1)
        }
    }

    private func saveSnippet() {
        guard preview == nil, lessonKeys.pro,
            let all = LessonSnippet.saving(trigger: snippetTrigger, text: snippetText, into: Snippets.read())
        else {
            if !snippetText.trimmingCharacters(in: .whitespaces).isEmpty { snippetSaved = true }
            return
        }
        do {
            try Snippets.write(all)
            snippetSaved = true
            practiceFocused = true
        } catch {
            logStamped("snippet from the lesson not saved: \(error.localizedDescription)")
        }
    }

    private func addTerm() {
        guard !term.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        termResult = preview == nil ? VocabularyAddition.add(term) : "Added “\(term)” to Vocabulary"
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
        case .languages: return "Which languages do you speak?"
        case .microphone: return "Let HoldFn hear you"
        case .accessibility: return "Let HoldFn type for you"
        case .inputMonitoring: return "Let HoldFn notice \(keyName)"
        case .globeKey: return "Give Fn to HoldFn"
        case .micCheck: return "Say something"
        case .tryIt: return "Your first sentence"
        case .rephrase: return "Tidy it up as you talk"
        case .command: return "Edit by saying so"
        case .snippets: return "Say a little, type a lot"
        case .vocabulary: return "Teach it your words"
        case .tones: return "Sound right in every app"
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

    /// From macOS 27.3 this permission is granted through System & App
    /// Protection Override: a red sheet that lists the same rows for every
    /// app (hidden photos, browsing history, everything typed) and keeps
    /// Allow grey until each row has its OK. Said here, before it shows.
    static let protectionOverride = ProcessInfo.processInfo.isOperatingSystemAtLeast(
        OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))

    private var overrideNote: some View {
        HStack(alignment: .firstTextBaseline, spacing: Studio.Space.s) {
            Image(systemName: "exclamationmark.shield")
                .foregroundStyle(Studio.accentInk)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("macOS will show a red warning")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Studio.textPrimary)
                Text("It lists the same things for every app that gets this, like your photos and browsing history. HoldFn never opens those and keeps nothing you type. Press OK on every row, then Allow.")
                    .font(.system(size: 13))
                    .foregroundStyle(Studio.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(Studio.Space.m)
        .frame(maxWidth: 400)
        .studioCard()
        .accessibilityElement(children: .combine)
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
        hero: AnyView? = nil, symbol: String = "", title: String, pro: Bool = false, text: String,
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
            HStack(alignment: .firstTextBaseline, spacing: Studio.Space.s) {
                Text(title)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(Studio.textPrimary)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($titleFocused)
                // A Pro feature this run cannot use: shown, and said so.
                if pro {
                    Text("PRO")
                        .font(.system(size: 11, weight: .bold))
                        .kerning(0.4)
                        .foregroundStyle(Studio.accentInk)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .overlay(Capsule().stroke(Studio.accentInk, lineWidth: 1))
                        // Room for the stroke, which was clipped at its ends.
                        .padding(1)
                        .accessibilityLabel("Part of HoldFn Pro")
                }
            }
            .padding(.top, Studio.Space.s)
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

    /// One button a language, ticked or not; the last one ticked stays.
    private var languageChoice: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), spacing: Studio.Space.s)], spacing: Studio.Space.s) {
            ForEach(SpokenLanguage.all) { language in
                let on = languages.contains(language.code)
                Button {
                    if on {
                        if languages.count > 1 { languages.removeAll { $0 == language.code } }
                    } else {
                        languages = SpokenLanguage.all.map(\.code).filter { languages.contains($0) || $0 == language.code }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(on ? Studio.accentInk : Studio.textSecondary)
                        Text(language.name)
                            .foregroundStyle(Studio.textPrimary)
                    }
                    .font(.system(size: 14))
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .background(on ? Studio.accentFill.opacity(0.18) : Studio.raised,
                                in: RoundedRectangle(cornerRadius: Studio.Radius.control))
                    .overlay(RoundedRectangle(cornerRadius: Studio.Radius.control)
                        .stroke(on ? Studio.accentInk : Studio.controlBorder))
                    .contentShape(RoundedRectangle(cornerRadius: Studio.Radius.control))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.name)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .frame(maxWidth: 380)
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
            Button(secondaryTitle ?? " ") { step.isLesson ? skipLessons() : advance() }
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
        case .welcome, .languages: return "Continue"
        case .microphone:
            return denied.contains(.microphone) ? "Open System Settings" : "Continue"
        case .accessibility, .inputMonitoring:
            return asked.contains(step) || denied.contains(step) ? "Open System Settings" : "Continue"
        case .globeKey: return "Open Keyboard Settings"
        case .micCheck, .tryIt: return "Continue"
        case .rephrase, .command, .snippets, .vocabulary, .tones:
            return index + 1 >= steps.count ? "Done" : "Continue"
        case .done: return "Done"
        }
    }

    private var secondaryTitle: String? {
        switch step {
        case .globeKey: return "Not Now"
        // Mic Check has none: its Continue did the same, and there is
        // nothing here to put off.
        case .tryIt: return tried.isEmpty ? "Not Now" : nil
        // Every lesson can be passed with Continue; this passes them all.
        case .rephrase, .command, .snippets, .vocabulary:
            return lessonsOnly ? "Close" : "Skip the Lessons"
        default: return nil
        }
    }

    // MARK: - Actions

    private func plan() {
        key = menuBar.current.hotkey
        sticky = menuBar.stickyKeys()
        denied = readDenied()
        lessonKeys = LessonKeys.read(hotkey: key, pro: pro)
        languages = SpokenLanguage.fromFile()
        if let existing = Snippets.read().first(where: { $0.trigger.caseInsensitiveCompare(snippetTrigger) == .orderedSame }) {
            snippetText = existing.text
        }
        if let preview {
            steps = lessonsOnly ? Step.lessons : Step.allCases
            index = steps.firstIndex(of: preview) ?? 0
            if preview == .languages { languages = ["en", "de"] }
            if preview == .micCheck { micName = "MacBook Pro Microphone"; level = 0.62 }
            if preview == .tryIt { tried = "Hello from HoldFn. This sentence was dictated." }
            if preview == .rephrase { practised[.rephrase] = "I think we should move the launch to next week, because the videos aren't ready." }
            if preview == .snippets { snippetText = "jane@example.com" }
            if preview == .vocabulary { term = "Kowalczyk"; termResult = "Added “Kowalczyk” to Vocabulary" }
            return
        }
        if lessonsOnly {
            steps = Step.lessons
            index = 0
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

    /// Past every lesson: to the last screen, or closed when the lessons
    /// are all there is.
    private func skipLessons() {
        guard !lessonsOnly, let done = steps.firstIndex(of: .done) else { return finish() }
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .easeInOut(duration: 0.35)) { index = done }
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
        case .welcome, .micCheck, .tryIt, .rephrase, .command, .snippets, .vocabulary, .tones:
            advance()
        case .languages:
            if preview == nil {
                do {
                    try SpokenLanguage.save(languages)
                } catch {
                    logStamped("languages were not saved: \(error.localizedDescription)")
                }
            }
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
        AccessibilityNotification.Announcement("Recording. Hold one modifier key, or up to three together, then let go.").post()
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
