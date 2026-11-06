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

    /// Never finished, and something it walks through is still missing. An
    /// existing install that already works is left alone after an update.
    static var isNeeded: Bool {
        Config.bool("onboarded") != true && !OnboardingView.allGranted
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
        self.onClose = onClose
        self.window?.close()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 480),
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
                finish: { [weak window] in window?.performClose(nil) }))
        window.center()
        self.window = window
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
        try? Config.set("onboarded", to: true)
        NSApp.setActivationPolicy(.accessory)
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

    enum Step: String, CaseIterable {
        case welcome, microphone, accessibility, inputMonitoring, globeKey, micCheck, tryIt
    }

    /// Worked out once, when the window opens: a permission already granted
    /// is not a screen.
    @State private var steps: [Step] = []
    @State private var index = 0
    /// Each system prompt shows once; after that the button opens the pane.
    @State private var asked: Set<Step> = []
    @State private var micName: String?
    @State private var level = 0.0
    @State private var modelReady = false
    @State private var tried = ""
    @FocusState private var tryFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let meterTick = Timer.publish(every: 1.0 / 20, on: .main, in: .common).autoconnect()

    nonisolated static var inputMonitoringGranted: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    static var allGranted: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            && AXIsProcessTrusted() && inputMonitoringGranted
    }

    private var step: Step { steps.indices.contains(index) ? steps[index] : .welcome }

    /// "right-command" reads as "Right Command"; fn is written Fn on the key.
    private var keyName: String { menuBar.current.hotkey.label }

    private var usesFn: Bool { menuBar.current.hotkey == .default }

    private static var fnClean: Bool {
        if case .ok = DoctorReport.checkFnKeyMapping().status { return true }
        return false
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: Studio.Space.xl)
            page
                .id(step)
                // The same slide as Meetfacts' welcome: the two are siblings.
                // With Reduce Motion, a crossfade: the screen changes in place.
                .transition(reduceMotion ? .opacity : .push(from: .trailing))
            Spacer(minLength: Studio.Space.l)
            dots
                .padding(.bottom, Studio.Space.l)
            buttons
                .padding(.bottom, Studio.Space.l)
        }
        .padding(.horizontal, 56)
        .frame(width: 560, height: 480)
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
        .onChange(of: step) { old, new in
            if old == .micCheck { stopMicCheck() }
            if new == .micCheck { startMicCheck() }
            if new == .tryIt { tryFocused = true }
        }
        // Closing the window mid-check must close the mic with it.
        .onDisappear { stopMicCheck() }
    }

    // MARK: - Screens

    @ViewBuilder
    private var page: some View {
        switch step {
        case .welcome:
            screen(
                hero: AnyView(Image(nsImage: BrandMark.iconImage(points: 96))),
                title: "Hold \(keyName). Talk. Let go.",
                text: "Your words appear wherever you are typing. Your speech is transcribed on this Mac.")
        case .microphone:
            screen(
                symbol: "mic.fill", title: "Let HoldFn hear you",
                text: "It transcribes only while you hold \(keyName). Between takes, nothing it hears is kept.")
        case .accessibility:
            screen(
                symbol: "character.cursor.ibeam", title: "Let HoldFn type for you",
                text: "Accessibility lets it put your words where your cursor is, in any app. Turn on HoldFn in the list that opens.")
        case .inputMonitoring:
            screen(
                symbol: "keyboard.fill", title: "Let HoldFn notice \(keyName)",
                text: "Input Monitoring tells it when you press and let go. It reads that one key and nothing you type.")
        case .globeKey:
            screen(
                symbol: "globe", title: "Give Fn to HoldFn",
                text: "Set “Press 🌐 key to” to Do Nothing, so holding Fn does not also open emoji or switch keyboards.")
        case .micCheck:
            screen(
                symbol: "waveform", title: "Say something",
                text: micName.map { "Listening on \($0). The bar should move as you talk." }
                    ?? "Could not open the microphone. Pick another one from the HoldFn menu bar icon.") {
                meter
            }
        case .tryIt:
            screen(
                symbol: "text.bubble.fill", title: "Your first sentence",
                text: tried.isEmpty
                    ? (modelReady
                        ? "Hold \(keyName), say anything, and let go."
                        : "The speech model is downloading, once. Hold \(keyName) and talk; it types as soon as it is ready.")
                    : "That is all there is to it. Hold \(keyName) in any app.") {
                TextEditor(text: $tried)
                    .font(.system(size: 15))
                    .focused($tryFocused)
                    .scrollContentBackground(.hidden)
                    .padding(Studio.Space.m)
                    .frame(height: 72)
                    .background(Studio.raised, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Studio.controlBorder))
            }
        }
    }

    private func screen(
        hero: AnyView? = nil, symbol: String = "", title: String, text: String,
        @ViewBuilder extra: () -> some View = { EmptyView() }
    ) -> some View {
        VStack(spacing: Studio.Space.l) {
            if let hero {
                hero.accessibilityHidden(true)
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
            Text(text)
                .font(.system(size: 14))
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
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 240, height: 30)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(step == .tryIt && tried.isEmpty && preview == nil)

            // Room kept even when empty, so the primary button never jumps.
            Button(secondaryTitle ?? " ") { advance() }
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
            return AVCaptureDevice.authorizationStatus(for: .audio) == .denied
                ? "Open System Settings" : "Continue"
        case .accessibility, .inputMonitoring:
            return asked.contains(step) ? "Open System Settings" : "Continue"
        case .globeKey: return "Open Keyboard Settings"
        case .micCheck: return "Continue"
        case .tryIt: return "Done"
        }
    }

    private var secondaryTitle: String? {
        switch step {
        case .globeKey: return "Not Now"
        case .micCheck: return "Not Now"
        case .tryIt: return tried.isEmpty ? "Not Now" : nil
        default: return nil
        }
    }

    // MARK: - Actions

    private func plan() {
        if let preview {
            steps = Step.allCases
            index = steps.firstIndex(of: preview) ?? 0
            modelReady = true
            if preview == .micCheck { micName = "MacBook Pro Microphone"; level = 0.62 }
            if preview == .tryIt { tried = "Hello from HoldFn. This sentence was dictated." }
            return
        }
        steps = Step.allCases.filter { step in
            switch step {
            case .microphone: return AVCaptureDevice.authorizationStatus(for: .audio) != .authorized
            case .accessibility: return !AXIsProcessTrusted()
            case .inputMonitoring: return !Self.inputMonitoringGranted
            case .globeKey: return usesFn && !Self.fnClean
            default: return true
            }
        }
    }

    private func advance() {
        if step == .tryIt || index + 1 >= steps.count { return finish() }
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .easeInOut(duration: 0.35)) { index += 1 }
    }

    private func primary() {
        switch step {
        case .welcome, .micCheck, .tryIt:
            advance()
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: advance()
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .audio) { _ in }
            default:
                open(MenuBarController.Blocked.microphone.settingsURL)
            }
        case .accessibility:
            if AXIsProcessTrusted() { return advance() }
            if asked.contains(.accessibility) {
                open(MenuBarController.Blocked.accessibility.settingsURL)
            } else {
                asked.insert(.accessibility)
                let promptKey = "AXTrustedCheckOptionPrompt"  // see HotkeyMonitor.start
                _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
            }
        case .inputMonitoring:
            if Self.inputMonitoringGranted { return advance() }
            if asked.contains(.inputMonitoring)
                || IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeDenied {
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
        guard preview == nil else { return }
        modelReady = menuBar.isModelReady
        if AXIsProcessTrusted() && Self.inputMonitoringGranted { _ = startHotkey() }
        let done: Bool
        switch step {
        case .microphone: done = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .accessibility: done = AXIsProcessTrusted()
        case .inputMonitoring: done = Self.inputMonitoringGranted
        // Spawns `defaults`, so only while this screen is up.
        case .globeKey: done = Self.fnClean
        default: done = false
        }
        if done { advance() }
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
}
