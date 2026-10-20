import AVFoundation
import AppKit
import ApplicationServices
import IOKit.hid
import SwiftUI

/// The first launch: one window that takes a new install to its first
/// dictated sentence.
///
/// Before this, a fresh install raised two system prompts at once, put an
/// icon in the menu bar and said nothing else. A refused prompt left a ⚠ in a
/// menu nobody had opened yet, and 1.2.2 — signed without the audio
/// entitlement — recorded silence with every permission switched on. Both
/// look like "installed, does nothing". This window asks for each permission
/// with the reason beside it, lets you see the microphone move, and ends with
/// a take you watch land in a text box.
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

    /// `startHotkey` registers the event tap and is safe to call repeatedly.
    /// `onClose` runs however the window goes away — finished or closed
    /// early — and is where the daemon's ordinary startup checks pick up.
    func show(
        menuBar: MenuBarController, startHotkey: @escaping () -> Bool,
        onClose: @escaping () -> Void
    ) {
        self.onClose = onClose
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 480),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false)
        window.title = "Welcome to HoldFn"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(
            rootView: OnboardingView(
                menuBar: menuBar, startHotkey: startHotkey,
                finish: { [weak window] in window?.performClose(nil) }))
        window.center()
        self.window = window
        // A regular app while the window is open, as the hub does: an
        // accessory app's window does not come forward or take the keyboard.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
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
    let finish: () -> Void

    enum Step: Int, CaseIterable { case welcome, permissions, micCheck, tryIt }

    @State private var step = Step.welcome
    @State private var mic = AVCaptureDevice.authorizationStatus(for: .audio)
    @State private var accessibility = AXIsProcessTrusted()
    @State private var inputMonitoring = Self.inputMonitoringGranted
    @State private var hotkeyLive = false
    @State private var fnClean = true
    /// Each system prompt shows once; after that the button opens the pane.
    @State private var askedAccessibility = false
    @State private var askedInputMonitoring = false
    @State private var micName: String?
    @State private var micFailed = false
    @State private var level = 0.0
    @State private var modelReady = false
    @State private var tried = ""
    @FocusState private var tryFocused: Bool

    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let meterTick = Timer.publish(every: 1.0 / 20, on: .main, in: .common).autoconnect()

    nonisolated static var inputMonitoringGranted: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    static var allGranted: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            && AXIsProcessTrusted() && inputMonitoringGranted
    }

    private var keyName: String { menuBar.current.hotkey.name }
    private var usesFn: Bool { menuBar.current.hotkey == .default }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                switch step {
                case .welcome: welcome
                case .permissions: permissions
                case .micCheck: micCheck
                case .tryIt: tryIt
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(Studio.Space.xl)
            Divider().overlay(Studio.lineSubtle)
            footer
        }
        .background(Studio.surface)
        .tint(Studio.accentInk)
        .onReceive(tick) { _ in refresh() }
        .onReceive(meterTick) { _ in
            guard step == .micCheck, micName != nil else { return }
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

    // MARK: - Steps

    private var welcome: some View {
        VStack(alignment: .leading, spacing: Studio.Space.l) {
            Image(nsImage: BrandMark.iconImage(points: 64))
                .accessibilityHidden(true)
            title("Hold \(keyName), speak, let go.")
            para("HoldFn types what you said wherever your cursor is: a mail, a chat, a document, a terminal.")
            para("It transcribes on this Mac. There is no account, and your voice never leaves it.")
            para("Setting up takes a minute: three permissions, a quick mic check, and your first sentence.")
        }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: Studio.Space.l) {
            title("Three permissions")
            para("macOS asks for each one separately. They belong to HoldFn, and nothing works until all three are on.")
            permissionRow(
                "Microphone", symbol: "mic",
                why: "To hear you while you hold the key.",
                granted: mic == .authorized, action: askMicrophone)
            permissionRow(
                "Accessibility", symbol: "accessibility",
                why: "To type the text where your cursor is.",
                granted: accessibility, action: askAccessibility)
            permissionRow(
                "Input Monitoring", symbol: "keyboard",
                why: "To notice when you hold \(keyName).",
                granted: inputMonitoring, action: askInputMonitoring)
            if usesFn && !fnClean {
                permissionRow(
                    "Press 🌐 key to: Do Nothing", symbol: "globe",
                    why: "Recommended, so holding Fn does not also open emoji or switch keyboards.",
                    granted: false, button: "Open Keyboard Settings…"
                ) {
                    open("x-apple.systempreferences:com.apple.Keyboard-Settings.extension")
                }
            }
        }
    }

    private var micCheck: some View {
        VStack(alignment: .leading, spacing: Studio.Space.l) {
            title("Say something")
            para("The bar should move when you talk. If it stays flat, pick another microphone from the HoldFn menu bar icon, or check that it is not muted.")
            VStack(alignment: .leading, spacing: Studio.Space.s) {
                Text(micFailed ? "⚠ Could not open the microphone" : "Listening on \(micName ?? "…")")
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.textSecondary)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Studio.lineSubtle)
                        Capsule().fill(Studio.accentFill)
                            .frame(width: geo.size.width * level)
                    }
                }
                .frame(height: 10)
                .accessibilityLabel("Microphone level")
                .accessibilityValue("\(Int(level * 100)) percent")
            }
            .padding(Studio.Space.m)
            .background(Studio.raised, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var tryIt: some View {
        VStack(alignment: .leading, spacing: Studio.Space.l) {
            title("Your first sentence")
            para("Hold \(keyName), say a sentence, and let go. It appears below.")
            TextEditor(text: $tried)
                .font(.system(size: 14))
                .focused($tryFocused)
                .frame(height: 110)
                .scrollContentBackground(.hidden)
                .padding(Studio.Space.s)
                .background(Studio.raised, in: RoundedRectangle(cornerRadius: 8))
            Group {
                if !tried.isEmpty {
                    Text("✓ That is all there is to it. Hold \(keyName) in any app and talk.")
                        .foregroundStyle(Studio.accentInk)
                } else if !modelReady {
                    Text("The speech model is still downloading. This happens once, and your first take waits for it.")
                        .foregroundStyle(Studio.textSecondary)
                } else {
                    Text("The menu bar icon shows HoldFn listening while you hold the key.")
                        .foregroundStyle(Studio.textSecondary)
                }
            }
            .font(.system(size: 12))
        }
    }

    private var footer: some View {
        HStack {
            Text("Step \(step.rawValue + 1) of \(Step.allCases.count)")
                .font(.system(size: 12))
                .foregroundStyle(Studio.textSecondary)
            Spacer()
            if step != .welcome {
                Button("Back") { move(-1) }
            }
            switch step {
            case .welcome, .micCheck:
                Button("Continue") { move(1) }
                    .keyboardShortcut(.defaultAction)
            case .permissions:
                Button("Continue") { move(1) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!(mic == .authorized && accessibility && inputMonitoring && hotkeyLive))
            case .tryIt:
                Button(tried.isEmpty ? "Skip" : "Start Using HoldFn", action: finish)
                    .keyboardShortcut(tried.isEmpty ? .cancelAction : .defaultAction)
            }
        }
        .padding(Studio.Space.l)
    }

    // MARK: - Pieces

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(Studio.textPrimary)
    }

    private func para(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Studio.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func permissionRow(
        _ name: String, symbol: String, why: String, granted: Bool,
        button: String = "Allow…", action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: Studio.Space.m) {
            Image(systemName: symbol)
                .frame(width: 22)
                .foregroundStyle(Studio.accentInk)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Studio.textPrimary)
                Text(why)
                    .font(.system(size: 12))
                    .foregroundStyle(Studio.textSecondary)
            }
            Spacer()
            if granted {
                Label("On", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Studio.accentInk)
            } else {
                Button(button, action: action)
            }
        }
        .padding(Studio.Space.m)
        .background(Studio.raised, in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Actions

    private func move(_ by: Int) {
        if let next = Step(rawValue: step.rawValue + by) { step = next }
    }

    /// macOS says nothing when a permission is granted in Settings, so look
    /// once a second, and bring the hotkey up the moment it can work.
    private func refresh() {
        mic = AVCaptureDevice.authorizationStatus(for: .audio)
        accessibility = AXIsProcessTrusted()
        inputMonitoring = Self.inputMonitoringGranted
        modelReady = menuBar.isModelReady
        if accessibility && inputMonitoring && !hotkeyLive {
            hotkeyLive = startHotkey()
        }
        // Spawns `defaults`, so only while the row can be on screen.
        if step == .permissions && usesFn {
            if case .ok = DoctorReport.checkFnKeyMapping().status {
                fnClean = true
            } else {
                fnClean = false
            }
        }
    }

    private func askMicrophone() {
        if mic == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        } else {
            open(MenuBarController.Blocked.microphone.settingsURL.absoluteString)
        }
    }

    private func askAccessibility() {
        if askedAccessibility {
            open(MenuBarController.Blocked.accessibility.settingsURL.absoluteString)
        } else {
            askedAccessibility = true
            let promptKey = "AXTrustedCheckOptionPrompt"  // see HotkeyMonitor.start
            _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
        }
    }

    private func askInputMonitoring() {
        if askedInputMonitoring
            || IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeDenied {
            open(MenuBarController.Blocked.inputMonitoring.settingsURL.absoluteString)
        } else {
            askedInputMonitoring = true
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        }
    }

    private func startMicCheck() {
        level = 0
        micFailed = false
        do {
            micName = try menuBar.onSoundCheckStart?() ?? "microphone"
        } catch {
            micName = nil
            micFailed = true
        }
    }

    private func stopMicCheck() {
        if micName != nil { menuBar.onSoundCheckStop?() }
        micName = nil
    }

    private func open(_ url: String) {
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
    }
}
