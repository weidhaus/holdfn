import AVFoundation
import AppKit
import ApplicationServices
import Combine
import Foundation

/// Checks for the UX round's take work. Kept in its own file so the two
/// halves of the round never edit the same lines of SelfTest.swift.
extension SelfTest {
    func uxTake(_ c: Checks) throws {
        print("\nUX · take")
        previewTrimming(c)
        shortHolds(c)
        focusLock(c)
        clipboardPlan(c)
        pillPlacement(c)
        try vocabularyReload(c)
        liveSettings(c)
        takeCopy(c)
        failureStreak(c)
        pillTiming(c)
        pillWrap(c)
        takeStages(c)
        handsFreeHint(c)
        editableTarget(c)
        pasteInsertion(c)
        roundThreeTake(c)
        roundFourTake(c)
        roundFiveTake(c)
        roundSixLicence(c)
    }

    private func previewTrimming(_ c: Checks) {
        print("\nRecordingOverlay.trimPreview")
        // Ten points a character, spaces included: a line of 100 holds ten.
        let measure: (String) -> CGFloat = { CGFloat($0.count * 10) }
        func trim(_ text: String) -> String { RecordingOverlay.trimPreview(text, width: 100, measure: measure) }
        let long = "one two three four five six seven eight nine ten"
        let trimmed = trim(long)
        c.expect(trimmed, "… eight nine ten", "a long hypothesis keeps its newest words, behind an ellipsis")
        c.expect(trimmed.hasSuffix("ten"), true, "the newest word is always visible")
        let words = Set(long.split(separator: " ").map(String.init))
        c.expect(
            trimmed.split(separator: " ").dropFirst().allSatisfy { words.contains(String($0)) }, true,
            "and never cut mid-word")
        c.expect(
            RecordingOverlay.lineCount(trimmed.split(separator: " ").map(String.init), width: 100, measure: measure),
            2, "it fills the two lines it has")
        c.expect(trim("hello world"), "hello world", "what fits is left whole, with no ellipsis")
        c.expect(trim(""), "", "nothing is nothing")
        c.expect(trim("Let’s"), "Let’s", "one word is one word")

        let first: CGFloat = MainActor.assumeIsolated {
            let model = OverlayModel()
            model.setPreview("Let’s")
            return model.previewTextWidth
        }
        c.expect(first < 80, true, "the first word is set at its own width, not the full pill (\(first) pt)")
        let full: CGFloat = MainActor.assumeIsolated {
            let model = OverlayModel()
            model.setPreview(String(repeating: "dictation goes on ", count: 30))
            return model.previewTextWidth
        }
        c.expect(full, OverlayModel.previewWidth, "a long one stops at the pill's measure")
    }

    private func shortHolds(_ c: Checks) {
        print("\nTakeSession.classify, short holds")
        typealias Signal = AudioCapture.TakeSignal
        let quiet = Signal(buffers: 30, peak: 0.004, leadingZeroSeconds: 0, signalSeen: true)
        let zeros = Signal(buffers: 30, peak: 0, leadingZeroSeconds: 0.5, signalSeen: false)
        let speech = Signal(buffers: 30, peak: 0.3, leadingZeroSeconds: 0, signalSeen: true)
        func classify(_ signal: Signal, held: Double) -> TakeSession.Outcome {
            TakeSession.classify(signal: signal, seconds: held, held: held)
        }
        c.expect(classify(quiet, held: 0.8), .tap, "a silent “never mind” under a second is not a failure")
        c.expect(classify(zeros, held: 0.6), .tap, "nor is a short hold of spin-up zeros")
        c.expect(classify(Signal(), held: 0.9), .tap, "nor a short hold with no buffers")
        c.expect(classify(speech, held: 0.6), .transcribe(realAudio: true), "a short “yes” is still typed")
        c.expect(classify(quiet, held: 1.2), .failed(.silence(peak: 0.004)), "a held silent take still fails")
        c.expect(classify(zeros, held: 2), .failed(.noSignal), "and exact zeros on a held take are a dead mic")
        c.expect(classify(Signal(), held: 2), .failed(.noBuffers), "as is no audio at all")
        c.expect(TakeSession.Outcome.tap.verdict, .inconclusive, "a short hold says nothing about the device")

        print("\nTakeSession.classify, a Bluetooth headset coming up")
        func settling(_ signal: Signal, held: Double) -> TakeSession.Outcome {
            TakeSession.classify(signal: signal, seconds: held, held: held, settling: true)
        }
        c.expect(settling(zeros, held: 2), .failed(.connecting), "zeros while the headset switches to its mic: still connecting")
        c.expect(settling(Signal(), held: 2), .failed(.connecting), "and so is no audio yet")
        c.expect(TakeSession.Outcome.failed(.connecting).verdict, .inconclusive, "so the pinned headset is not skipped next take")
        c.expect(TakeSession.reportsToHealth(.connecting, streak: 5), false, "and nothing is alerted")
        c.expect(settling(speech, held: 2), .transcribe(realAudio: true), "a headset that came up in time is transcribed")
        c.expect(classify(zeros, held: 4), .failed(.noSignal), "past the switch, zeros are a dead headset again")
        c.expect(
            TakeSession.pillLine(for: .connecting, device: "AirPods Pro", micGranted: true),
            "AirPods Pro is still connecting · nothing typed", "the pill says why nothing was typed")
        c.expect(
            (2...3).contains(AudioCapture.headsetSwitch), true,
            "the switch gets \(AudioCapture.headsetSwitch) s: room for HFP to come up, short of hiding a dead headset")
    }

    private func focusLock(_ c: Checks) {
        print("\nTakeSession.shouldType")
        func target(_ pid: pid_t, window: pid_t?) -> FocusTarget {
            FocusTarget(pid: pid, window: window.map { AXUIElementCreateApplication($0) })
        }
        let document = target(100, window: 100)
        c.expect(
            TakeSession.shouldType(from: document, to: target(100, window: 100)), true,
            "same app, same window: type, whichever field in it has focus now")
        c.expect(TakeSession.shouldType(from: document, to: target(200, window: 200)), false, "another app: copy instead")
        c.expect(TakeSession.shouldType(from: document, to: target(100, window: 101)), false, "another window: copy instead")
        c.expect(
            TakeSession.shouldType(from: document, to: target(100, window: nil)), true,
            "a window that cannot be read at the end is not a move")
        c.expect(TakeSession.shouldType(from: target(100, window: nil), to: document), true, "nor at the start")
        c.expect(TakeSession.shouldType(from: nil, to: document), true, "no frontmost app at the start: no judgement")

        print("\nFocusTarget.believable")
        let window = CGRect(x: 100, y: 100, width: 800, height: 600)
        c.expect(FocusTarget.believable(CGRect(x: 300, y: 400, width: 0, height: 18), in: window), true, "a caret in its window")
        c.expect(FocusTarget.believable(.zero, in: window), false, "a zero-sized rect is no caret")
        c.expect(
            FocusTarget.believable(CGRect(x: 2000, y: 400, width: 0, height: 18), in: window), false,
            "nor one outside the focused window")
        c.expect(
            FocusTarget.believable(CGRect(x: 300, y: 400, width: 0, height: 18), in: nil), true,
            "with no window to check against, a sized caret is believed")
    }

    private func clipboardPlan(_ c: Checks) {
        print("\nTranscriptRecall clipboard")
        typealias Use = TranscriptRecall.ClipboardUse
        c.expect(TranscriptRecall.clipboardUse(typed: true, keepCopy: false), Use.none, "typed, preference off: untouched")
        c.expect(TranscriptRecall.clipboardUse(typed: true, keepCopy: true), Use.keep, "preference on: a copy of each one")
        c.expect(
            TranscriptRecall.clipboardUse(typed: false, keepCopy: false), Use.recover,
            "not typed: copied whatever the preference says")
        typealias R = TranscriptRecall
        let marks: Set<NSPasteboard.PasteboardType> = [R.transientType, R.autoGeneratedType, R.concealedType]
        let recovery = Set(R.item("hi", .recovery).types)
        let paste = Set(R.item("hi", .paste).types)
        let ordinary = Set(R.item("hi", .ordinary).types)
        c.expect(recovery.intersection(marks), [R.autoGeneratedType, R.concealedType],
                 "a recovery copy is auto-generated and concealed")
        c.expect(paste.intersection(marks), [R.transientType, R.concealedType], "a paste's copy is transient and concealed")
        c.expect(ordinary.isDisjoint(with: marks), true, "Copy Last Transcript is an ordinary copy")
        c.expect(R.item("hi", .ordinary).string(forType: .string), "hi", "and carries the text")
    }

    private func pillPlacement(_ c: Checks) {
        print("\nRecordingOverlay.placement")
        let laptop = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let wide = CGRect(x: 1440, y: -300, width: 5120, height: 2135)
        let screens = [laptop, wide]
        let stage = RecordingOverlay.stage
        let inset = RecordingOverlay.inset
        func place(caret: CGRect? = nil, window: CGRect? = nil) -> RecordingOverlay.Placement {
            RecordingOverlay.placement(
                anchors: .init(caret: caret, window: window), screens: screens, fallback: laptop)
        }
        /// Where the pill can reach at its tallest.
        func pill(_ p: RecordingOverlay.Placement) -> CGRect {
            let y = p.hangsFromTop
                ? p.origin.y + stage.height - inset - RecordingOverlay.tallest : p.origin.y + inset
            return CGRect(x: p.origin.x, y: y, width: stage.width, height: RecordingOverlay.tallest)
        }
        func clear(_ caret: CGRect) -> Bool { !pill(place(caret: caret)).intersects(caret) }
        func onScreen(_ p: RecordingOverlay.Placement, _ screen: CGRect) -> Bool {
            let r = pill(p)
            return r.minX >= screen.minX && r.maxX <= screen.maxX && r.minY >= screen.minY && r.maxY <= screen.maxY
        }

        let middle = CGRect(x: 700, y: 500, width: 2, height: 18)
        c.expect(
            place(caret: middle), .init(origin: CGPoint(x: 658, y: 388), hangsFromTop: true, lead: 26),
            "mid-screen: the bars under the caret, its top 6 pt under the line")
        let nearBottom = CGRect(x: 700, y: 40, width: 2, height: 18)
        c.expect(place(caret: nearBottom).hangsFromTop, false, "near the bottom it flips above the line")
        c.expect(clear(nearBottom), true, "and still clears the caret line")
        let nearTop = CGRect(x: 700, y: 850, width: 2, height: 18)
        c.expect(place(caret: nearTop).hangsFromTop, true, "near the top it stays below")
        for caret in [middle, nearBottom, nearTop] {
            c.expect(clear(caret), true, "never over the caret line at y \(Int(caret.minY))")
            c.expect(onScreen(place(caret: caret), laptop), true, "and on the caret's screen at y \(Int(caret.minY))")
        }
        c.expect(place(caret: CGRect(x: 10, y: 500, width: 2, height: 18)).origin.x, 0, "at the left edge it slides on")
        c.expect(
            place(caret: CGRect(x: 1430, y: 500, width: 2, height: 18)).origin.x, 1440 - stage.width,
            "at the right edge too")

        let onWide = CGRect(x: 4000, y: 1000, width: 2, height: 20)
        c.expect(onScreen(place(caret: onWide), wide), true, "a caret on the ultrawide puts the pill there")
        c.expect(place(caret: onWide).origin.x, 3958, "its bars under that caret")
        let wideBottom = CGRect(x: 4000, y: -280, width: 2, height: 20)
        c.expect(place(caret: wideBottom).hangsFromTop, false, "its bottom flips too, below the laptop's origin")
        c.expect(clear(wideBottom), true, "clear of the line there as well")

        let window = CGRect(x: 3000, y: 200, width: 1200, height: 800)
        c.expect(
            place(window: window), .init(origin: CGPoint(x: wide.midX - 300, y: wide.minY + 32 - inset), hangsFromTop: false),
            "no caret: bottom centre of the screen holding the focused window, not the main one")
        c.expect(
            place(), .init(origin: CGPoint(x: laptop.midX - 300, y: 32 - inset), hangsFromTop: false),
            "nothing known: bottom centre of the main screen")
        c.expect(
            place(caret: CGRect(x: -9000, y: -9000, width: 2, height: 18)).origin.x, laptop.midX - 300,
            "a caret on no screen is not believed")
    }

    private func vocabularyReload(_ c: Checks) throws {
        print("\nVocabularyFile")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-vocab-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("vocabulary.txt")
        var file = VocabularyFile()
        c.expect(file.refresh(url: url), false, "no file at launch is no dictionary")
        c.expect(file.corrector == nil, true, "and nothing to correct with")
        try "Canton".write(to: url, atomically: true, encoding: .utf8)
        c.expect(file.refresh(url: url), true, "a file created after launch is picked up at the next take")
        c.expect(file.corrector?.count, 1, "with its term")
        c.expect(file.refresh(url: url), false, "an unchanged file is not read again")
        try "Canton\nMoltgraph".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: url.path)
        c.expect(file.refresh(url: url), true, "an edit is picked up by its modification time")
        c.expect(file.corrector?.count, 2, "with the new term")
        c.expect(file.corrector?.correct("cantun and moltgrap"), "Canton and Moltgraph", "which corrects at once")
        try FileManager.default.removeItem(at: url)
        c.expect(file.refresh(url: url), true, "a deleted file drops the dictionary")
        c.expect(file.corrector == nil, true, "entirely")
    }

    private func liveSettings(_ c: Checks) {
        print("\nTakeSession.Live.resolve")
        typealias Live = TakeSession.Live
        let file = Live(preview: true, keepFillers: false, stopPhrase: "over and out", clipboard: true, overlay: true)
        var edited = file
        edited.preview = false
        edited.stopPhrase = nil
        c.expect(
            Live.resolve(launch: file, fileAtLaunch: file, fileNow: edited), edited,
            "with no flags, the next take follows the file")
        var flagged = file
        flagged.preview = false
        flagged.stopPhrase = "done"
        let resolved = Live.resolve(launch: flagged, fileAtLaunch: file, fileNow: file)
        c.expect(resolved.preview, false, "--no-preview holds for the whole run")
        c.expect(resolved.stopPhrase, "done", "and so does --stop-phrase")
        c.expect(resolved.clipboard, true, "while the rest still follow the file")
    }

    private func takeCopy(_ c: Checks) {
        print("\nTakeSession copy")
        let failures: [TakeSession.TakeFailure] = [
            .noBuffers, .noSignal, .silence(peak: 0.003), .unstable("Jabra Link 390 kept reconfiguring"),
            .nothingRecognised(seconds: 2.4), .transcriptionFailed("Error Domain=FluidAudio Code=3"),
            .captureFailed("AUHAL failed (OSStatus -10875)"),
        ]
        for failure in failures {
            let message = TakeSession.message(for: failure, device: "Jabra Link 390", micGranted: true)
            let all = message.title + " " + message.body
            c.expect(message.title.hasPrefix("HoldFn"), true, "“\(message.title)” names HoldFn, capitalised")
            c.expect(
                all.contains("holdfn") || all.contains("0.003") || all.contains("Domain") || all.contains("OSStatus"),
                false, "and carries no raw error or measurement")
        }
        c.expect(
            TakeSession.pillLine(for: .noSignal, device: "Jabra Link 390", micGranted: true),
            "No signal from Jabra Link 390 · nothing typed", "the pill says what failed and that nothing was typed")
        c.expect(
            TakeSession.pillLine(for: .noSignal, device: "Jabra Link 390", micGranted: false),
            "Microphone access is off · nothing typed", "and blames the permission when that is it")
        c.expect(
            TakeSession.Delivery.blocked(holder: "Terminal", copied: true).pill,
            .ready("Terminal is blocking typing · copied, ⌘V"), "secure input names the app and the way out")
        c.expect(
            TakeSession.Delivery.focusMoved(copied: true).pill, .ready("Focus moved · copied, ⌘V"),
            "focus moved: the pill says so, and that the transcript waits on the clipboard")
        c.expect(
            TakeSession.Delivery.failed(copied: false).pill, .failed("Couldn’t type · nothing typed"),
            "no ⌘V when nothing was copied")
        c.expect(TakeSession.Delivery.typed.pill, nil, "a typed take just goes")

        typealias State = RecordingOverlay.State
        func lines(_ state: State, _ preview: String = "") -> String {
            let (main, helper) = state.lines(preview: preview)
            return [main, helper].compactMap { $0 }.joined(separator: " | ")
        }
        c.expect(lines(.recording(key: "Fn")), "Listening | Release Fn to finish", "listening, before any words")
        c.expect(lines(.recording(key: "Fn"), "Hi"), "Hi | Listening · release Fn to finish", "and with them")
        c.expect(
            lines(.handsFree(key: "Right Option", stopPhrase: "over and out"), "Hi"),
            "Hi | Hands-free · tap Right Option to finish or say “over and out”", "hands-free names key and phrase")
        c.expect(lines(.handsFree(key: "Fn", stopPhrase: nil)), "Hands-free | Tap Fn to finish", "no phrase, none named")
        c.expect(lines(.transcribing), "Transcribing", "transcribing says so")
        c.expect(State.ready("Copied · ⌘V").spoken, "Copied. Command V", "VoiceOver hears words, not symbols")
        c.expect(TakeSession.keyName(Hotkey.named("right-option")!), "Right Option", "keys are named as on the keyboard")
    }

    // MARK: - Round 2

    private func failureStreak(_ c: Checks) {
        print("\nTakeSession.reportsToHealth")
        let report = TakeSession.reportsToHealth
        c.expect(report(.silence(peak: 0.002), 1), false, "one silent take — a “never mind” held too long — alerts nobody")
        c.expect(report(.nothingRecognised(seconds: 1.4), 1), false, "nor one with sound but no words")
        c.expect(report(.silence(peak: 0.002), 2), true, "the second in a row does")
        c.expect(report(.nothingRecognised(seconds: 1.4), 2), true, "whichever of the two it is")
        for dead in [TakeSession.TakeFailure.noBuffers, .noSignal, .captureFailed("AUHAL")] {
            c.expect(report(dead, 1), true, "a dead device (\(dead)) is news at once")
        }
        c.expect(report(.transcriptionFailed("x"), 1), true, "and so is the model failing")
    }

    private func pillTiming(_ c: Checks) {
        print("\nRecordingOverlay.State.lingers")
        typealias State = RecordingOverlay.State
        c.expect(State.ready("Focus moved · copied, ⌘V").lingers, 4, "“Focus moved · copied, ⌘V” stays four seconds")
        c.expect(State.ready("Copied · ⌘V").lingers, 4, "as does every copy")
        c.expect(State.failed("No words recognised · nothing typed").lingers, 3, "a failure three")
        c.expect(State.notice("Copied 42 characters").lingers, 2.5, "a notice outside a take two and a half")
        for live in [State.recording(key: "Fn"), .handsFree(key: "Fn", stopPhrase: nil), .transcribing, .waitingForModel] {
            c.expect(live.lingers, nil, "\(live) lasts until the take moves on")
        }

        print("\nRecordingOverlay.State.spoken")
        c.expect(State.recording(key: "Fn").label(), "Listening", "the pill's label is only “Listening” while the mic is open")
        let handsFree = State.handsFree(key: "Right Option", stopPhrase: "over and out").label() ?? ""
        c.expect(handsFree, "Hands-free", "and only “Hands-free” once it locks")
        c.expect(handsFree.contains("over and out"), false, "never the stop phrase, which the mic would hear")
        c.expect(State.waitingForModel.spoken, "Waiting for the speech model…", "waiting for the model says so")
        c.expect(State.failed("Only silence from Jabra · nothing typed").spoken, "Only silence from Jabra. nothing typed",
            "a failure is read out once the mic is closed")
    }

    private func pillWrap(_ c: Checks) {
        print("\nOverlayModel.wrapWidth")
        let measure: (String) -> CGFloat = { CGFloat($0.count * 7) }
        let limit = OverlayModel.previewWidth
        c.expect(OverlayModel.wrapWidth("Listening", measure: measure), 65, "a short line is set at its own width")
        let long = "Couldn’t open External Microphone (USB Audio CODEC Device) · nothing typed"
        c.expect(OverlayModel.wrapWidth(long, measure: measure), limit, "a long failure stops at the preview’s measure")
        let real: CGFloat = MainActor.assumeIsolated {
            OverlayModel.wrapWidth(long) { OverlayModel.measure($0) }
        }
        let lines: Int = MainActor.assumeIsolated {
            RecordingOverlay.lineCount(long.split(separator: " ").map(String.init), width: real - 4) {
                OverlayModel.measure($0)
            }
        }
        c.expect(real <= limit, true, "set in the pill’s font it fits the panel (\(real) pt)")
        c.expect(lines, 2, "and wraps to two lines rather than running off both ends")
        // The widest glyph is the bars: six of 2.5 pt, 4 pt apart.
        c.expect(
            RecordingOverlay.stage.width - 2 * RecordingOverlay.inset
                >= OverlayPill.leading + 35 + 12 + 1 + 12 + 16 + limit + OverlayPill.trailing, true,
            "the widest pill — glyph, rule, lock and a full line — fits inside the stage, its shadow's room kept")
    }

    private func takeStages(_ c: Checks) {
        print("\nTakeStage sequence")
        typealias State = RecordingOverlay.State
        typealias Delivery = TakeSession.Delivery
        func ending(_ delivery: Delivery) -> TakeStage { delivery.pill?.stage ?? .typed }
        let typed = [State.recording(key: "Fn").stage, State.transcribing.stage, ending(.typed)]
        c.expect(typed, [.listening, .transcribing, .typed], "a typed take: listening, transcribing, typed")
        let firstRun = [State.recording(key: "Fn").stage, State.waitingForModel.stage, ending(.focusMoved(copied: true))]
        c.expect(firstRun, [.listening, .waitingForModel, .copied], "a first-run take waits for the model, then lands")
        c.expect(
            State.handsFree(key: "Fn", stopPhrase: nil).stage, .listening, "hands-free is still listening")
        c.expect(ending(.blocked(holder: "Terminal", copied: true)), .copied, "secure input with a copy: copied")
        c.expect(ending(.failed(copied: false)), .failed, "nothing copied either: failed")
        c.expect(ending(.notEditable(copied: true)), .copied, "no text field: copied")
        c.expect(State.failed("x").stage, .failed, "a failed take ends failed")
        c.expect(State.notice("Copied").stage, nil, "a notice is not a take")
        c.expect(State.hidden.stage, nil, "nor is hiding")

        print("\nTakeSession.Delivery")
        c.expect(Delivery.typed.outcome, .typed, "the menu’s last take: typed")
        c.expect(Delivery.blocked(holder: "1Password", copied: true).outcome, .copiedBlocked(app: "1Password"), "blocked, by whom")
        c.expect(Delivery.focusMoved(copied: true).outcome, .copiedFocusMoved, "focus moved")
        c.expect(Delivery.failed(copied: true).outcome, .copiedFailed, "typing failed")
        c.expect(Delivery.notEditable(copied: true).outcome, .copiedNotEditable, "no text field had focus")
        c.expect(
            Delivery.notEditable(copied: true).pill, .ready("No text field · copied, ⌘V"),
            "a target that takes no text gets the transcript on the clipboard instead, and says why")
        c.expect(
            Delivery.notEditable(copied: false).pill, .failed("No text field · nothing typed"), "and no ⌘V without a copy")

        print("\nRecordingOverlay.State.lines, round 2")
        func lines(_ state: State, _ preview: String = "", hint: String? = nil) -> String {
            let (main, helper) = state.lines(preview: preview, hint: hint)
            return [main, helper].compactMap { $0 }.joined(separator: " | ")
        }
        c.expect(lines(.waitingForModel), "Waiting for the speech model…", "the model still loading is named")
        c.expect(lines(.waitingForModel, "Hi"), "Hi | Waiting for the speech model…", "under the words too")
        c.expect(lines(.notice("Copied 42 characters")), "Copied 42 characters", "a notice is its one line")
    }

    private func handsFreeHint(_ c: Checks) {
        print("\nTakeSession.handsFreeHint")
        typealias State = RecordingOverlay.State
        let shift = LatchKey.named("shift")
        c.expect(
            TakeSession.handsFreeHint(latch: shift, locked: false, taught: false), "tap Shift to go hands-free",
            "a long hold learns the latch key")
        c.expect(TakeSession.handsFreeHint(latch: nil, locked: false, taught: false), nil, "not without one: free, or sticky hold off")
        c.expect(TakeSession.handsFreeHint(latch: shift, locked: true, taught: false), nil, "not once it is locked")
        c.expect(TakeSession.handsFreeHint(latch: shift, locked: false, taught: true), nil, "and once a run")
        c.expect(TakeSession.teachAfter, 6, "after six seconds of holding")
        let hint = TakeSession.handsFreeHint(latch: LatchKey.named("control"), locked: false, taught: false)
        let (main, helper) = State.recording(key: "Fn").lines(preview: "", hint: hint)
        c.expect([main, helper].compactMap { $0 }, ["Listening", "Tap Control to go hands-free"], "in place of how to finish")
        c.expect(
            State.recording(key: "Fn").lines(preview: "Hi", hint: hint).helper, "Listening · tap Control to go hands-free",
            "and under the words")
        c.expect(
            State.handsFree(key: "Fn", stopPhrase: nil).lines(preview: "", hint: hint).helper, "Tap Fn to finish",
            "a locked take is past the lesson")
    }

    private func editableTarget(_ c: Checks) {
        print("\nFocusTarget.editability")
        let decide = FocusTarget.editability
        c.expect(decide("AXTextArea", false, false), .editable, "a text area takes text")
        c.expect(decide("AXTextField", false, false), .editable, "so does a field")
        c.expect(decide("AXGroup", true, false), .editable, "and anything whose value can be set")
        c.expect(decide("AXGroup", false, true), .editable, "or that says AXEditable")
        c.expect(decide("AXButton", false, false), .notEditable, "a button does not: a space would press it")
        c.expect(decide("AXOutline", false, false), .notEditable, "nor a list, where letters jump and fire shortcuts")
        for sheet in ["AXTable", "AXCell", "AXGrid"] {
            c.expect(decide(sheet, false, false), .unknown, "\(sheet) is typed: a selected cell starts editing")
        }
        c.expect(decide("AXWebArea", false, false), .unknown, "a web area cannot be judged: typed as before")
        c.expect(decide("AXGroup", false, false), .unknown, "nor a group — terminals that draw their own text answer so")
        c.expect(decide("AXWindow", false, false), .unknown, "nor a bare window")
        c.expect(decide(nil, false, false), .unknown, "no answer is no judgement")
    }

    private func pasteInsertion(_ c: Checks) {
        print("\nTextInjector.insertion")
        func insert(_ id: String?, electron: Bool = false, keep: Bool = false, silent: Bool = true, lines: Bool = false)
            -> TextInjector.Insertion
        {
            TextInjector.insertion(bundleID: id, electron: electron, keepCopy: keep, readsSilently: silent, lines: lines)
        }
        c.expect(insert("com.tinyspeck.slackmacgap", electron: true), .paste, "Electron pastes")
        c.expect(insert("com.google.Chrome"), .paste, "so does Chrome")
        for id in ["com.google.Chrome.dev", "com.microsoft.edgemac.Beta", "com.operasoftware.OperaGX", "company.thebrowser.dia"] {
            c.expect(insert(id), .paste, "and \(id), whatever its case")
        }
        c.expect(insert("com.apple.Safari"), .type, "Safari types")
        c.expect(insert("com.apple.TextEdit"), .type, "as does every native app")
        c.expect(insert(nil), .type, "and an app with no bundle")
        c.expect(
            insert("com.google.Chrome", silent: false), .type,
            "a clipboard that cannot be read without the paste alert is not touched: Chrome is typed into")
        c.expect(
            insert("com.google.Chrome", keep: true, silent: false), .paste,
            "unless the person keeps each transcript there anyway: nothing to read or put back")
        c.expect(insert("com.apple.mail", keep: true, silent: false, lines: true), .paste,
                 "a rewrite with line breaks, the clipboard kept: pasted, nothing read")

        print("\nHow a take goes in: its kind × whether the clipboard can be put back")
        let email = "Hi Tom,\n\nThanks for the slides.", oneLine = "Thanks for the slides."
        let kinds: [(label: String, text: String, rewritten: Bool, code: Bool)] = [
            ("a multi-line rewrite", email, true, false), ("a single-line rewrite", oneLine, true, false),
            ("dictation with a line break", email, false, false), ("a multi-line rewrite into a code editor", email, true, true),
        ]
        let expected: [String: (restores: TextInjector.Insertion, cannot: TextInjector.Insertion)] = [
            "a multi-line rewrite": (.paste, .replace), "a single-line rewrite": (.type, .type),
            "dictation with a line break": (.type, .type), "a multi-line rewrite into a code editor": (.type, .type),
        ]
        for kind in kinds {
            let lines = TakeSession.keepsLines(kind.text, rewritten: kind.rewritten, code: kind.code)
            c.expect(insert("com.apple.mail", silent: true, lines: lines), expected[kind.label]?.restores,
                     "\(kind.label), the clipboard put back after")
            c.expect(insert("com.apple.mail", silent: false, lines: lines), expected[kind.label]?.cannot,
                     "\(kind.label), the clipboard not to be read")
        }
        c.expect(insert("com.google.Chrome", silent: false, lines: true), .replace, "Chrome the same, for a multi-line rewrite")
        c.expect(TakeSession.replacedNote(.email), "As email · pasted, clipboard replaced", "and the tip says the clipboard holds it")
        let replaced: (text: String?, types: Set<NSPasteboard.PasteboardType>) = MainActor.assumeIsolated {
            let general = TranscriptRecall.board, ledger = TranscriptRecall.ledger
            let board = NSPasteboard(name: .init("holdfn-selftest-\(UUID().uuidString)"))
            TranscriptRecall.board = board
            defer {
                TranscriptRecall.board = general
                TranscriptRecall.ledger = ledger
                board.releaseGlobally()
            }
            board.setString("the person’s", forType: .string)
            _ = TranscriptRecall.copy(TextInjector.typeable(email, lines: true), as: .paste)
            return (board.string(forType: .string), Set(board.types ?? []))
        }
        c.expect(replaced.text, email, "replaced: the rewrite, its lines kept, as TextInjector.paste writes it with nothing read")
        c.expect(replaced.types.isSuperset(of: [TranscriptRecall.transientType, TranscriptRecall.concealedType]), true,
                 "marked transient and concealed, so clipboard managers skip it")

        print("\nTranscriptRecall.Ledger")
        typealias Ledger = TranscriptRecall.Ledger
        let mine = TranscriptRecall.item("the person’s", .ordinary)
        func text(_ restore: Ledger.Restore?) -> String? { restore?.saved.first?.string(forType: .string) }
        var ledger = Ledger()
        // One paste: the person's text at 10, the transcript at 11.
        c.expect(ledger.owed(now: 10) == nil, true, "nothing owed before a paste")
        ledger.pasted(.init(saved: [mine], restorable: true, ours: false, written: 11))
        c.expect(text(ledger.due(written: 11, now: 11)), "the person’s", "untouched since: put back")
        c.expect(ledger.due(written: 11, now: 11) == nil, true, "and only once")

        // Two pastes inside the wait: the second covers the first's transcript.
        ledger = Ledger()
        ledger.pasted(.init(saved: [mine], restorable: true, ours: false, written: 11))
        var second = ledger.owed(now: 11)
        c.expect(text(second), "the person’s", "a second paste reuses what the first saved, not its transcript")
        second?.written = 12
        if let second { ledger.pasted(second) }
        c.expect(ledger.due(written: 11, now: 12) == nil, true, "the first paste's restore stands down")
        c.expect(text(ledger.due(written: 12, now: 12)), "the person’s", "the second puts the original back")

        // A recovery copy, then a paste: HoldFn's own concealed item is no password.
        ledger = Ledger()
        ledger.wrote(20)
        c.expect(ledger.isOwn(20), true, "HoldFn knows the copy it made by its change count")
        c.expect(ledger.isOwn(21), false, "and not one made after")
        c.expect(
            Ledger.restorable(ours: ledger.isOwn(20), concealed: true), true,
            "so its own concealed recovery copy is put back after a paste")
        c.expect(Ledger.restorable(ours: false, concealed: true), false, "while someone else's concealed item is not")
        ledger.wrote(nil)
        c.expect(ledger.isOwn(20), false,
                 "Copy Last Transcript is the person's copy: a paste over it puts it back as theirs, never cleared")

        // A person's concealed item, and a copy made during the wait.
        ledger = Ledger()
        ledger.pasted(.init(saved: [mine], restorable: Ledger.restorable(ours: false, concealed: true), ours: false, written: 31))
        let cleared = ledger.due(written: 31, now: 31)
        c.expect(cleared.map { $0.saved.isEmpty }, true,
                 "a password a manager put there is never put back: the clipboard is cleared, not left with the transcript")
        ledger.pasted(.init(saved: [mine], restorable: true, ours: false, written: 41))
        c.expect(ledger.due(written: 41, now: 42) == nil, true, "a copy made during the wait is the person’s: left alone")
        c.expect(ledger.owed(now: 41) == nil, true, "and nothing stays owed")
        ledger.restored(50, ours: true)
        c.expect(ledger.isOwn(50), true, "a restored recovery copy is still HoldFn's own")
        ledger.restored(51, ours: false)
        c.expect(ledger.isOwn(51), false, "a restored copy of the person's is theirs")
        c.expect(TextInjector.restoreAfter >= 0.5, true, "and nothing is put back before the app has read the paste")
    }
}

// MARK: - Round 3

extension SelfTest {
    fileprivate func roundThreeTake(_ c: Checks) {
        caretSpacing(c)
        fillersInTwoLanguages(c)
        channelMix(c)
        deliveryChecks(c)
        landingOrder(c)
        graphemeChunks(c)
        focusTitles(c)
        noticeRouting(c)
        pasteTipOnce(c)
        pillDelay(c)
        previewWindow(c)
    }

    private func caretSpacing(_ c: Checks) {
        print("\nTakeSession.spaced")
        let spaced = TakeSession.spaced
        c.expect(spaced("Let’s meet.", "y."), " Let’s meet.", "a take after a full stop gets its space")
        c.expect(spaced("and then", "rd"), " and then", "and after a word")
        c.expect(spaced("42 items", "is"), " 42 items", "a take that starts with a digit too")
        c.expect(spaced("Wir treffen uns", "t."), " Wir treffen uns", "the take's casing is left alone")
        c.expect(spaced("Let’s", "y "), "Let’s", "after a space: none added")
        c.expect(spaced("Let’s", "y\n"), "Let’s", "nor after a line break")
        c.expect(spaced("Let’s", ""), "Let’s", "nor at the start of the text")
        c.expect(spaced("Let’s", nil), "Let’s", "and when Accessibility cannot tell, as before")
        for opener in ["(", "[", "“", "‘", "«", "„", "¿"] {
            c.expect(spaced("quote", "a" + opener), "quote", "nor after an opening \(opener)")
        }
        c.expect(spaced("quote", " \""), "quote", "nor after a straight quote that opens a word")
        c.expect(spaced("quote", "\""), "quote", "or the whole text")
        c.expect(spaced("Next", ".\""), " Next", "while one that closes gets the space")
        c.expect(spaced(", and so", "t."), ", and so", "a take that starts with punctuation follows on as it is")
        c.expect(spaced("", "t."), "", "nothing is nothing")
        for joiner in ["/", "-", "@", "_", "#", "~"] {
            c.expect(spaced("name", "a" + joiner), "name", "none after \(joiner)")
        }
        for mark in ["。", "、", "，"] {
            c.expect(spaced("次に", "す" + mark), "次に", "none after the CJK \(mark)")
        }
        c.expect(spaced("Next", "t!"), " Next", "after sentence punctuation still one")

        print("\nTakeSession.writesCode")
        for id in [
            "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
            "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed", "com.apple.dt.Xcode",
            "com.jetbrains.intellij", "com.jetbrains.pycharm",
        ] {
            c.expect(TakeSession.writesCode(bundleID: id), true, "\(id): no space put in front")
        }
        for id in ["com.apple.TextEdit", "com.apple.mail", "com.tinyspeck.slackmacgap", nil] {
            c.expect(TakeSession.writesCode(bundleID: id), false, "\(id ?? "no app"): prose, spaced")
        }

        print("\nFocusTarget.Budget")
        let budget = FocusTarget.Budget(now: 10)
        c.expect(budget.left(now: 10).map { abs($0 - 0.1) < 0.0001 }, true, "the first question gets the whole 100 ms")
        c.expect(budget.left(now: 10.06).map { abs($0 - 0.04) < 0.0001 }, true, "a later one what the earlier left")
        c.expect(budget.left(now: 10.1), nil, "none once it is spent: the delivery goes on without asking")
    }

    private func fillersInTwoLanguages(_ c: Checks) {
        print("\nTextCleaner.removeFillers, German and English")
        let clean = TextCleaner.removeFillers
        c.expect(clean("Wir treffen uns um 10 Uhr."), "Wir treffen uns um 10 Uhr.", "German “um” before a time stays")
        c.expect(clean("Ich ziehe nächste Woche um."), "Ich ziehe nächste Woche um.", "and a separable verb's “um” before a full stop")
        c.expect(clean("Er dreht sich um, und dann geht er."), "Er dreht sich um, und dann geht er.", "and before a comma")
        c.expect(clean("Um zu gewinnen, müssen wir üben."), "Um zu gewinnen, müssen wir üben.", "and “um zu”")
        c.expect(clean("Ähm, wir treffen uns um 10 Uhr."), "Wir treffen uns um 10 Uhr.", "while “ähm” goes")
        c.expect(clean("Ich komme um, äh, drei."), "Ich komme um drei.", "an “äh” set off by commas after “um” takes both commas")
        c.expect(clean("Ich glaube, äh, dass er kommt."), "Ich glaube, dass er kommt.", "elsewhere it leaves the comma “dass” needs")
        c.expect(clean("Ich weiß nicht, öhm, ob er kommt."), "Ich weiß nicht, ob er kommt.", "and the one before “ob”")
        c.expect(clean("Ich bin ähnlich gut."), "Ich bin ähnlich gut.", "a word that starts with “äh” stays")
        c.expect(clean("Wir sind um, dann gehen wir."), "Wir sind um, dann gehen wir.", "a German take keeps every bare “um”")
        c.expect(clean("Um, I think so."), "I think so.", "English “um” before a comma goes")
        c.expect(clean("apples, um, oranges and pears"), "Apples, oranges and pears", "between commas, one comma stays for the list")
        c.expect(clean("I think um we should go."), "I think we should go.", "and a bare English “um” goes anywhere, as it did")
        c.expect(clean("We met at MIT, um, last spring."), "We met at MIT, last spring.", "MIT is not German “mit”")
        c.expect(clean("Das Boot was great, um, really."), "Das Boot was great, really.", "nor is one German word a German take")
        c.expect(clean("Umm I think so."), "I think so.", "“umm” goes anywhere")
        c.expect(clean("Erm, is it uhm umbrella weather?"), "Is it umbrella weather?", "uhm and erm go")

        print("\nTextCleaner.readsGerman")
        c.expect(TextCleaner.readsGerman("Wir treffen uns"), true, "two German words")
        c.expect(TextCleaner.readsGerman("Das Boot is a film"), false, "one alone is not enough")
        c.expect(TextCleaner.readsGerman("Ich ziehe nächste Woche um"), true, "one with a letter only German has is")
        c.expect(TextCleaner.readsGerman("Müller met us, um, at noon"), false, "an umlaut in a name without German words is not")
        c.expect(TextCleaner.readsGerman("MIT and DAS"), false, "words in capitals are acronyms, not German")
        c.expect(TextCleaner.readsGerman("Mit dem Zug und dann"), true, "a capital to start a sentence still counts")
    }

    private func channelMix(_ c: Checks) {
        print("\nTapConverter.ChannelPick")
        typealias Pick = TapConverter.ChannelPick
        /// Ten-millisecond buffers at these levels until `seconds` have gone.
        func run(_ pick: inout Pick, _ levels: [Float], for seconds: Double) -> Int {
            var channel = pick.channel
            for _ in 0..<Int((seconds * 100).rounded()) { channel = pick.next(levels: levels, seconds: 0.01) }
            return channel
        }
        var pick = Pick()
        c.expect(run(&pick, [0.1, 0.1, 0.1], for: 3), 0, "equal inputs: channel 1")
        c.expect(run(&pick, [0.1, 0.18], for: 3), 0, "one 5 dB louder is not enough, however long")
        c.expect(run(&pick, [0.1, 0.2], for: 0.9), 0, "6 dB louder for under a second: still channel 1")
        c.expect(run(&pick, [0.1, 0.2], for: 0.2), 1, "for a second on end: that channel")
        c.expect(run(&pick, [0.3, 0.2], for: 3), 1, "and it stays there while channel 1 is under 6 dB louder")
        c.expect(run(&pick, [0.5, 0.2], for: 1.1), 0, "back once channel 1 is 6 dB louder for a second")

        pick = Pick()
        _ = run(&pick, [0.1, 0.2], for: 0.6)
        _ = run(&pick, [0.1, 0.1], for: 0.1)
        c.expect(run(&pick, [0.1, 0.2], for: 0.6), 0, "a louder spell that breaks starts its second again")

        pick = Pick()
        c.expect(pick.next(levels: [0, 0.2], seconds: 0.01), 1, "channel 1 sending exact zeros: a voice on input 2 at once")
        pick = Pick()
        c.expect(run(&pick, [0, 0], for: 1), 0, "every input exact zeros: channel 1, so a dead device still reads dead")
        pick = Pick()
        _ = run(&pick, [0.001, 0], for: 0.1)
        c.expect(run(&pick, [0, 0.2], for: 0.5), 0, "a channel that has carried something is not left at once for a gap")

        guard let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | 2),
            let stereo48 = Optional(AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: 48_000, interleaved: false, channelLayout: layout)),
            let converter = TapConverter(from: stereo48), let opposed = TapConverter(from: stereo48)
        else {
            c.expect(false, true, "a two-channel converter can be made")
            return
        }
        func peak(_ s: [Float]) -> Float { s.map(abs).max() ?? 0 }
        // One second, in the 10 ms buffers a device delivers.
        var out: [Float] = []
        var cancelled: [Float] = []
        for n in 0..<100 {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: stereo48, frameCapacity: 480),
                let other = AVAudioPCMBuffer(pcmFormat: stereo48, frameCapacity: 480),
                let data = buffer.floatChannelData, let mirrored = other.floatChannelData
            else { break }
            buffer.frameLength = 480
            other.frameLength = 480
            for i in 0..<480 {
                let tone = Float(sin(Double(n * 480 + i) * 2 * .pi * 440 / 48_000)) * 0.3
                data[0][i] = 0
                data[1][i] = tone
                mirrored[0][i] = tone
                mirrored[1][i] = -tone
            }
            out += converter.convert(buffer) ?? []
            cancelled += opposed.convert(other) ?? []
        }
        c.expect(abs(out.count - 16_000) <= 160, true, "a second on two channels at 48 kHz is a second at 16 kHz (\(out.count) frames)")
        c.expect(peak(out) > 0.25, true, "carrying the voice from the second input (peak \(peak(out)))")
        c.expect(peak(Array(out.prefix(1_600))) > 0.25, true, "from its first tenth of a second")
        c.expect(peak(cancelled) > 0.25, true, "one channel is read, never a mean: two in opposite phase do not cancel")
    }

    private func deliveryChecks(_ c: Checks) {
        print("\nTakeSession.obstacle")
        let obstacle = TakeSession.obstacle
        c.expect(obstacle(false, nil, false, .editable), .noAccess, "Accessibility off: nothing can be typed")
        c.expect(obstacle(false, "Terminal", true, .notEditable), .noAccess, "and that is said first, whatever else holds")
        c.expect(obstacle(true, "Terminal", true, .editable), .secureInput(holder: "Terminal"), "then secure input")
        c.expect(obstacle(true, nil, true, .editable), .focusMoved, "then focus moved")
        c.expect(obstacle(true, nil, false, .notEditable), .notEditable, "then no text field")
        c.expect(obstacle(true, nil, false, .unknown), nil, "nothing in the way: type")
        typealias Delivery = TakeSession.Delivery
        c.expect(
            TakeSession.Obstacle.noAccess.delivery(copied: true).pill, .ready("Accessibility is off for HoldFn · copied, ⌘V"),
            "the pill says why, and that it was copied")
        c.expect(Delivery.noAccess(copied: true).outcome, .copiedFailed, "the menu's last take: not typed")
        c.expect(Delivery.noAccess(copied: false).pill, .failed("Accessibility is off for HoldFn · nothing typed"), "no ⌘V without a copy")

        print("\nTakeSession.Delivery.pill — why it was not typed")
        let lines: [(Delivery, String)] = [
            (.focusMoved(copied: true), "Focus moved · copied, ⌘V"),
            (.notEditable(copied: true), "No text field · copied, ⌘V"),
            (.blocked(holder: "1Password", copied: true), "1Password is blocking typing · copied, ⌘V"),
            (.failed(copied: true), "Couldn’t type · copied, ⌘V"),
            (.interrupted(copied: true), "Take interrupted · copied, ⌘V"),
        ]
        for (delivery, line) in lines {
            c.expect(delivery.pill, .ready(line), "“\(line)”")
            let words = line.split(separator: " ").map(String.init)
            let count: Int = MainActor.assumeIsolated {
                RecordingOverlay.lineCount(words, width: OverlayModel.previewWidth - 4) { OverlayModel.measure($0) }
            }
            c.expect(count <= 2, true, "fits the pill's two lines (\(count))")
        }
        c.expect(Delivery.interrupted(copied: true).outcome, .copiedFailed, "an interrupted take was not typed")
        let model = TakeSession.message(for: .transcriptionFailed("x"), device: "Mic", micGranted: true).body
        c.expect(model.contains("Settings › Model"), true, "a failing model points to where models are chosen")
        c.expect(model.contains("HoldFn menu"), false, "not to a menu that has none")
    }

    private func landingOrder(_ c: Checks) {
        print("\nTakeSession.inTurn")
        // landed is appended and read on the main actor — inTurn's landing task
        // inherits it; endedAt is written from the detached work tasks, under
        // the lock. Hence @unchecked: each piece of state has exactly one guard.
        final class Log: @unchecked Sendable {
            var landed: [Int] = []
            private let lock = NSLock()
            private var endedAt: [Int: Date] = [:]
            func markEnded(_ take: Int) { lock.lock(); endedAt[take] = Date(); lock.unlock() }
            func ended(_ take: Int) -> Date? { lock.lock(); defer { lock.unlock() }; return endedAt[take] }
        }
        let began = Date()
        let log = Log()
        let landed: [Int] = MainActor.assumeIsolated {
            var tail: Task<Void, Never>?
            // The first take transcribes slowest; all three run at once.
            for (take, delay) in [(1, 0.3), (2, 0.0), (3, 0.1)] {
                tail = TakeSession.inTurn(after: tail) { () -> Int in
                    try? await Task.sleep(for: .seconds(delay))
                    log.markEnded(take)
                    return take
                } land: { take in
                    log.landed.append(take)
                }
            }
            let deadline = Date().addingTimeInterval(3)
            while log.landed.count < 3, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            return log.landed
        }
        let took = Date().timeIntervalSince(began)
        c.expect(landed, [1, 2, 3], "takes land in the order they were spoken, whichever finished first")
        // Side by side means the short takes ended while the slow one was still
        // asleep. Wall clock alone cannot tell that apart once scheduling noise
        // pushes 0.3 s of overlap past the serial 0.4 s, as it does on a loaded
        // machine — the endings can.
        c.expect((log.ended(3) ?? .distantPast) < (log.ended(1) ?? .distantPast), true,
                 "while their transcriptions ran side by side (\(String(format: "%.2f", took)) s wall; the 0.1 s take ended before the 0.3 s one)")

        print("\nTakeSession.KeyWait")
        var wait = TakeSession.KeyWait(now: 0)
        c.expect(wait.holdsBack(keyDown: true, recording: true, now: 30), true, "the key held for a newer take: wait, however long")
        c.expect(wait.holdsBack(keyDown: false, recording: true, now: 31), false, "a newer take gone hands-free, key up: land")
        wait = TakeSession.KeyWait(now: 0)
        c.expect(wait.holdsBack(keyDown: true, recording: false, now: 1), true, "the key down after a key combination: wait")
        c.expect(
            wait.holdsBack(keyDown: true, recording: false, now: TakeSession.stuckKey), false,
            "but not for good, in case the modifier is stuck")
        c.expect(wait.holdsBack(keyDown: false, recording: false, now: 0), false, "nothing held: land at once")
        wait = TakeSession.KeyWait(now: 0)
        _ = wait.holdsBack(keyDown: true, recording: true, now: 60)
        c.expect(
            wait.holdsBack(keyDown: true, recording: false, now: 60.1), true,
            "a newer take held a minute, then dropped as a key combination: still wait for the key")
        c.expect(
            wait.holdsBack(keyDown: true, recording: false, now: 60 + TakeSession.stuckKey), false,
            "and give up only once it has been down that long with no take running")
    }

    private func graphemeChunks(_ c: Checks) {
        print("\nTextInjector.chunks")
        let family = "👨‍👩‍👧‍👦"
        let text = String(repeating: "a", count: 18) + family + "ok 🇩🇪 é" + String(repeating: "b", count: 25)
        let chunks = TextInjector.chunks(text)
        let pieces = chunks.map { String(utf16CodeUnits: $0, count: $0.count) }
        c.expect(pieces.joined(), text, "the chunks are the text")
        c.expect(chunks.allSatisfy { $0.count <= 20 }, true, "none over twenty UTF-16 units")
        c.expect(pieces.contains { $0.contains(family) }, true, "the family emoji goes whole, never split across two events")
        c.expect(
            pieces.allSatisfy { piece in piece.unicodeScalars.allSatisfy { $0.value != 0xFFFD } }, true,
            "and no chunk ends in half a character")
        c.expect(TextInjector.chunks("").isEmpty, true, "nothing is no events")
        let flags = String(repeating: "🏴󠁧󠁢󠁳󠁣󠁴󠁿", count: 3)
        c.expect(
            TextInjector.chunks(flags).map { String(utf16CodeUnits: $0, count: $0.count) }, ["🏴󠁧󠁢󠁳󠁣󠁴󠁿", "🏴󠁧󠁢󠁳󠁣󠁴󠁿", "🏴󠁧󠁢󠁳󠁣󠁴󠁿"],
            "fourteen-unit flags go one to an event")
    }

    private func focusTitles(_ c: Checks) {
        print("\nFocusTarget.moved, by title")
        let window = AXUIElementCreateApplication(100)
        func target(_ title: String?) -> FocusTarget { FocusTarget(pid: 100, window: window, title: title) }
        c.expect(TakeSession.shouldType(from: target("general — Slack"), to: target("general — Slack")), true, "same title: type")
        c.expect(
            TakeSession.shouldType(from: target("general — Slack"), to: target("random — Slack")), false,
            "another channel in the same window: copy instead")
        c.expect(
            TakeSession.shouldType(from: target("Issue #123 · GitHub"), to: target("Issue #456 · GitHub")), false,
            "another tab: copy instead")
        c.expect(
            TakeSession.shouldType(from: target("(3) Inbox — Mail"), to: target("(4) Inbox — Mail")), true,
            "an unread count ticking is not a move")
        c.expect(TakeSession.shouldType(from: target("• general"), to: target("general")), true, "nor an unread dot")
        c.expect(TakeSession.shouldType(from: target(nil), to: target("general")), true, "a title not known at the start is no move")
        c.expect(TakeSession.shouldType(from: target("general"), to: target(nil)), true, "nor one not known at the end")
        c.expect(
            TakeSession.shouldType(from: target("Notes.txt"), to: target("Notes.txt — Edited")), true,
            "a document marked Edited by the typing is no move")
        c.expect(
            TakeSession.shouldType(from: target("Notizen.txt"), to: target("Notizen.txt – Bearbeitet")), true,
            "nor in German")

        print("\nFocusTarget.rebased")
        let typedInto = target("jcw — vim notes.md")
        let waiting = FocusTarget.rebased(target("jcw — -zsh"), on: typedInto)
        c.expect(waiting.title, "jcw — vim notes.md", "a take waiting in the same window takes the title the last landing left")
        c.expect(TakeSession.shouldType(from: waiting, to: target("jcw — vim notes.md")), true, "so that title is no move")
        c.expect(
            TakeSession.shouldType(from: waiting, to: target("jcw — ssh prod")), false,
            "while a real switch after it still is")
        let elsewhere = FocusTarget(pid: 100, window: AXUIElementCreateApplication(101), title: "random — Slack")
        c.expect(
            FocusTarget.rebased(target("general — Slack"), on: elsewhere).title, "general — Slack",
            "a landing in another window changes nothing")
        c.expect(
            FocusTarget.rebased(FocusTarget(pid: 100, window: nil, title: "a"), on: target("b")).title, "a",
            "nor one where the window is not known")
    }

    private func noticeRouting(_ c: Checks) {
        print("\nTakeSession.showsInPill — the pill switched off")
        typealias State = RecordingOverlay.State
        let shows = TakeSession.showsInPill
        c.expect(shows(.recording(key: "Fn"), false), false, "no listening pill when it is off")
        c.expect(shows(.transcribing, false), false, "nor transcribing")
        c.expect(shows(.ready("Focus moved · copied, ⌘V"), false), true, "but a take not typed still shows, briefly")
        c.expect(shows(.failed("No words recognised · nothing typed"), false), true, "and a failed one")
        c.expect(shows(.notice("Copied 42 characters"), false), true, "and a notice")
        c.expect(shows(.recording(key: "Fn"), true), true, "everything shows when it is on")

        print("\nTakeSession.earlierLine — a take under a newer one")
        typealias Delivery = TakeSession.Delivery
        c.expect(
            TakeSession.earlierLine(.focusMoved(copied: true), stillOnClipboard: true),
            .ready("Earlier take: Focus moved · copied, ⌘V"), "a copied earlier take is named once the newer one is done")
        c.expect(
            TakeSession.earlierLine(.focusMoved(copied: true), stillOnClipboard: false),
            .failed("Earlier take: Focus moved · nothing typed"), "no ⌘V once the clipboard has been written since")
        c.expect(
            TakeSession.earlierLine(.notEditable(copied: false), stillOnClipboard: true),
            .failed("Earlier take: No text field · nothing typed"), "nor when the copy failed")
        c.expect(TakeSession.earlierLine(.typed, stillOnClipboard: true), nil, "a typed earlier take says nothing")
        c.expect(State.notice("Copied 42 characters").lingers, 2.5, "a short notice is read at a glance")
        c.expect(State.tip(TakeSession.pasteTip(app: "Slack")).lingers, 5, "a two-line tip stays long enough to read")
        c.expect(TakeSession.showsInPill(.tip("x"), pillOn: false), true, "and shows with the pill off, once")
        c.expect(State.tip("x").stage, nil, "a tip is not a take")
    }

    private func pasteTipOnce(_ c: Checks) {
        print("\nTakeSession.showsPasteTip")
        let tip = TakeSession.showsPasteTip
        c.expect(tip(.type, true, true, false), true, "typed key by key into Chromium or Electron: tell once")
        c.expect(tip(.type, true, true, true), false, "never twice")
        c.expect(tip(.paste, true, true, false), false, "not where HoldFn pasted")
        c.expect(tip(.type, false, true, false), false, "not for an app that takes typing")
        c.expect(tip(.type, true, false, false), false, "not for a take that was not typed")
        c.expect(
            TakeSession.pasteTip(app: "Slack"), "Slack may drop typed letters · to paste instead, see Settings › Dictation",
            "names the app, the risk and where to change it")
        c.expect(
            TakeSession.pasteTipNow(app: "Slack", shown: false), .tip(TakeSession.pasteTip(app: "Slack")),
            "decided when the pill can show it, after the take's own pill has gone")
        c.expect(TakeSession.pasteTipNow(app: "Slack", shown: true), nil, "and not twice when two takes owed it")
    }

    private func pillDelay(_ c: Checks) {
        print("\nTakeSession.pillDelay")
        c.expect(TakeSession.pillDelay, 0.12, "the pill waits 120 ms of hold")
        c.expect(
            TakeSession.pillDelay < HotkeyMonitor.latchDwell, true,
            "less than the latch dwell, so hands-free never finds it missing")
        c.expect(TakeSession.pillDelay < 0.6, true, "and before the first look at the microphone")

        print("\nRecordingOverlay.State.lines, the model downloading")
        typealias State = RecordingOverlay.State
        c.expect(
            State.waitingForModel.lines(preview: "", downloaded: 0.426).main,
            "Downloading the speech model · \(ModelStatus.percent(0.426))",
            "a known download shows its percentage, as the menu writes it")
        c.expect(
            State.waitingForModel.lines(preview: "Hi", downloaded: 1).helper,
            "Downloading the speech model · \(ModelStatus.percent(0.99))", "under the words too, and never 100 before it loads")
        c.expect(State.waitingForModel.lines(preview: "", downloaded: nil).main, "Waiting for the speech model…", "none without one")
    }

    private func previewWindow(_ c: Checks) {
        print("\nStreamingPreview.previewed")
        let fiveMinutes = (0..<(5 * 60 * 16_000)).map { Float($0) }
        let window = StreamingPreview.previewed(fiveMinutes)
        c.expect(window.count, 12 * 16_000, "a five-minute take is previewed from its last twelve seconds")
        c.expect(window.last, fiveMinutes.last, "up to the newest sample")
        let short = [Float](repeating: 0.1, count: 8 * 16_000)
        c.expect(StreamingPreview.previewed(short).count, short.count, "a short take whole")
    }
}

// MARK: - Round 4

extension SelfTest {
    fileprivate func roundFourTake(_ c: Checks) {
        nothingIntoTheMic(c)
        mixedFillers(c)
        spacingWithoutAccessibility(c)
        headsetConnecting(c)
        startCue(c)
    }

    private func nothingIntoTheMic(_ c: Checks) {
        print("\nRecordingOverlay.State.spoken — the announcement table")
        typealias State = RecordingOverlay.State
        let table: [(State, String?, String)] = [
            (.recording(key: "Fn"), nil, "listening: nothing — “Listening” 120 ms in was typed into the take"),
            (.handsFree(key: "Fn", stopPhrase: "over and out"), nil, "locked hands-free: nothing either"),
            (.hidden, nil, "a hidden pill says nothing"),
            (.transcribing, "Transcribing", "once the mic is closed, transcribing is said"),
            (.waitingForModel, "Waiting for the speech model…", "and waiting for the model"),
            (.failed("No signal from Jabra · nothing typed"), "No signal from Jabra. nothing typed", "a failure"),
            (.ready("Focus moved · copied, ⌘V"), "Focus moved. copied, Command V", "where a copied take went"),
            (.notice("Copied 42 characters"), "Copied 42 characters", "a notice"),
            (.tip("Slack may drop typed letters"), "Slack may drop typed letters", "and a tip"),
        ]
        for (state, said, why) in table { c.expect(state.spoken, said, why) }
        c.expect(
            State.recording(key: "Fn").label(connecting: "AirPods Pro"), "Connecting AirPods Pro…",
            "the pill's own label says it is connecting, for VoiceOver to find, never to announce")

        print("\nRecordingOverlay.showWhenFree — the mic open, pill or no pill")
        let (waited, said): (Int, Int) = MainActor.assumeIsolated {
            let overlay = RecordingOverlay()
            var open = true
            overlay.micOpen = { open }
            var made = 0
            // Nothing to show, so no window is ever made.
            overlay.showWhenFree {
                made += 1
                return nil
            }
            let waited = made
            open = false
            overlay.hide()
            return (waited, made)
        }
        c.expect(waited, 0, "an earlier take's word waits while a newer take's mic is open, with the pill off too")
        c.expect(said, 1, "and is said once that take has let the pill go")
    }

    private func mixedFillers(_ c: Checks) {
        print("\nTextCleaner.removeFillers, a take that mixes German and English")
        let clean = TextCleaner.removeFillers
        c.expect(
            clean("Das Meeting ist, um, also, on Thursday, um, right?"), "Das Meeting ist, also, on Thursday, right?",
            "an “um” between commas goes in a German take too")
        c.expect(TextCleaner.readsGerman("Das Boot, ähm, was great"), false, "“ähm” is no German evidence")
        c.expect(
            clean("Das Boot, ähm, was great um really."), "Das Boot, was great really.",
            "so a take German only by its “ähm” loses its bare “um”")
        c.expect(clean("Wir treffen uns um 10 Uhr."), "Wir treffen uns um 10 Uhr.", "German “um” before a time stays")
        c.expect(clean("Ich ziehe um."), "Ich ziehe um.", "and a separable verb's “um”")
        c.expect(clean("Er dreht sich um, und dann geht er."), "Er dreht sich um, und dann geht er.", "and one before a comma")
        c.expect(clean("Ich glaube, äh, dass er kommt."), "Ich glaube, dass er kommt.", "“äh” between commas leaves one")
        c.expect(clean("Ich komme um, äh, drei."), "Ich komme um drei.", "“um, äh, drei” is “um drei”")
    }

    private func spacingWithoutAccessibility(_ c: Checks) {
        print("\nTakeSession.typedBefore — Chromium and Electron")
        let window = AXUIElementCreateApplication(300)
        let slack = FocusTarget(pid: 300, window: window, title: "general — Slack")
        let last = TakeSession.Typed(target: slack, tail: "y.", at: 1_000, inputs: 7)
        let before = { (now: FocusTarget?, at: Double, inputs: UInt32) in
            TakeSession.typedBefore(last, now: now, at: at, inputs: inputs)
        }
        c.expect(before(slack, 1_030, 7), "y.", "the last take typed into this window says what is before the caret")
        c.expect(
            TakeSession.spaced("Let’s", after: before(slack, 1_030, 7)), " Let’s",
            "so “…Friday.” and “Let’s” make “…Friday. Let’s”")
        c.expect(before(slack, 1_000 + TakeSession.typedRecently, 7), nil, "not two minutes on")
        c.expect(before(slack, 1_030, 8), nil, "nor once a key was pressed or a click made — Return sent it, say")
        c.expect(
            before(FocusTarget(pid: 300, window: window, title: "random — Slack"), 1_030, 7), nil,
            "nor in another channel of the same window")
        c.expect(
            before(FocusTarget(pid: 300, window: AXUIElementCreateApplication(301), title: "general — Slack"), 1_030, 7),
            nil, "nor in another window")
        c.expect(before(FocusTarget(pid: 300, window: nil, title: nil), 1_030, 7), nil, "nor where the window is not known")
        c.expect(before(nil, 1_030, 7), nil, "nor with no app in front")
        c.expect(TakeSession.typedBefore(nil, now: slack, at: 1_030, inputs: 7), nil, "and nothing before the first take")

        print("\nTakeSession.othersInputs")
        let typed = TakeSession.Typed(
            target: slack, tail: "y.", at: 1_000, inputs: TakeSession.othersInputs(session: 5_000, own: 40))
        func next(session: UInt32, own: UInt32) -> String? {
            TakeSession.typedBefore(typed, now: slack, at: 1_030, inputs: TakeSession.othersInputs(session: session, own: own))
        }
        c.expect(next(session: 5_003, own: 43), "y.",
                 "HoldFn's own typing since — three key-downs, in the session's count and its own — moves nothing")
        c.expect(next(session: 5_004, own: 43), nil,
                 "one more there is someone else's: Return said to Voice Control, Switch Control or the Accessibility Keyboard")
        c.expect(next(session: 5_001, own: 40), nil, "and a click with no typing between")
        c.expect(TakeSession.othersInputs(session: 2, own: 14), TakeSession.othersInputs(session: UInt32.max - 1, own: 10),
                 "four of HoldFn's own across the counter's wrap still move nothing")
    }

    private func headsetConnecting(_ c: Checks) {
        print("\nRecordingOverlay.State.lines, a headset still connecting")
        typealias State = RecordingOverlay.State
        func lines(_ state: State, _ preview: String = "") -> String {
            let (main, helper) = state.lines(preview: preview, connecting: "AirPods Pro")
            return [main, helper].compactMap { $0 }.joined(separator: " | ")
        }
        c.expect(lines(.recording(key: "Fn")), "Connecting AirPods Pro… | Release Fn to finish", "“Connecting”, not “Listening”")
        c.expect(
            lines(.handsFree(key: "Fn", stopPhrase: nil)), "Connecting AirPods Pro… | Tap Fn to finish",
            "locked open from the menu too")
        c.expect(lines(.recording(key: "Fn"), "Hi"), "Hi | Listening · release Fn to finish", "words mean it is listening")
        c.expect(lines(.transcribing), "Transcribing", "and it is no part of what follows the take")
        c.expect(State.recording(key: "Fn").spoken, nil, "never announced: the mic is open")
        let cleared: String? = MainActor.assumeIsolated {
            let model = OverlayModel()
            model.connecting = "AirPods Pro"
            model.reset()
            return model.connecting
        }
        c.expect(cleared, nil, "a new take starts without it")
    }

    private func startCue(_ c: Checks) {
        print("\nStartCue.plays and AudioDevices.isHeadphones")
        var asked = false
        let quiet = StartCue.plays(voiceOver: false, headphones: { asked = true; return true }())
        c.expect(quiet, false, "no VoiceOver, no cue")
        c.expect(asked, false, "and the output is not even asked")
        c.expect(StartCue.plays(voiceOver: true, headphones: true), true, "VoiceOver on headphones: a tick")
        c.expect(StartCue.plays(voiceOver: true, headphones: false), false, "on speakers nothing — the mic would hear it")
        let builtIn = kAudioDeviceTransportTypeBuiltIn
        let phones = AudioDevices.headphonesSource
        let speakers: UInt32 = 0x6973_706B  // 'ispk'
        let outputs: [(String, UInt32, UInt32?, Bool, String)] = [
            ("MacBook Pro Speakers", builtIn, speakers, false, "the built-in speakers"),
            ("External Headphones", builtIn, phones, true, "the headphone jack"),
            ("Built-in Output", builtIn, phones, true, "the jack by its data source alone"),
            ("AirPods Pro", kAudioDeviceTransportTypeBluetooth, nil, true, "AirPods"),
            ("Sony WH-1000XM5", kAudioDeviceTransportTypeBluetoothLE, nil, true, "Bluetooth headphones"),
            ("Jabra USB Headset", kAudioDeviceTransportTypeUSB, nil, true, "a USB headset that says so"),
            ("Scarlett 2i2 USB", kAudioDeviceTransportTypeUSB, nil, false, "an interface, which drives monitors"),
            ("LG UltraFine Display Audio", kAudioDeviceTransportTypeDisplayPort, nil, false, "a display's speakers"),
            ("Living Room", kAudioDeviceTransportTypeAirPlay, nil, false, "an AirPlay speaker"),
        ]
        for (name, transport, source, expected, why) in outputs {
            c.expect(AudioDevices.isHeadphones(name: name, transport: transport, dataSource: source), expected, why)
        }
    }
}

// MARK: - Round 5

extension SelfTest {
    fileprivate func roundFiveTake(_ c: Checks) {
        levelGate(c)
        abandonedMic(c)
        modelFirst(c)
        wavBytes(c)
    }

    private func modelFirst(_ c: Checks) {
        print("\nTakeSession.inTurn, the main thread busy")
        // Written off the main thread, read once the take has landed.
        final class Stamp: @unchecked Sendable { var at: Double? }
        let stamp = Stamp()
        let freed: Double = MainActor.assumeIsolated {
            var landed = false
            _ = TakeSession.inTurn(after: nil) { () -> Int in
                stamp.at = ProcessInfo.processInfo.systemUptime
                return 0
            } land: { _ in landed = true }
            // The pill being placed over an app slow to answer Accessibility.
            Thread.sleep(forTimeInterval: 0.2)
            let freed = ProcessInfo.processInfo.systemUptime
            let deadline = Date().addingTimeInterval(2)
            while !landed, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            return freed
        }
        c.expect(
            stamp.at.map { $0 < freed } ?? false, true,
            "the model starts on release, not once the main thread has placed the pill")
    }

    private func abandonedMic(_ c: Checks) {
        print("\nTakeSession.closesMic(afterAbandon:)")
        c.expect(
            TakeSession.closesMic(afterAbandon: true, alwaysOn: false), true,
            "a Right-⌘ shortcut that opened a cold mic closes it at once")
        c.expect(
            TakeSession.closesMic(afterAbandon: false, alwaysOn: false), false,
            "one that found it warm from a real take leaves it warm")
        c.expect(TakeSession.closesMic(afterAbandon: true, alwaysOn: true), false, "an always-on mic stays on")
        c.expect(TakeSession.closesMic(afterAbandon: false, alwaysOn: true), false, "however it was opened")
        c.expect(
            TakeSession.closesMic(afterAbandon: true, alwaysOn: false, borrowing: true), false,
            "a borrowed headset keeps its hold: a burst of shortcuts switches the default input once")
        c.expect(
            TakeSession.closesMic(afterAbandon: true, alwaysOn: false, monitoring: true), false,
            "an open Mic Check keeps the mic its meter reads")
    }

    private func levelGate(_ c: Checks) {
        print("\nRecordingOverlay.LevelGate")
        var gate = RecordingOverlay.LevelGate()
        c.expect(gate.take(0.5, now: 1), nil, "no pill showing its bars: no level reaches the main thread")
        gate.open = true
        c.expect(gate.take(0.2, now: 1), 0.2, "the pill shows them: the first level at once")
        c.expect(gate.take(0.6, now: 1.01), nil, "the next ones within 1/16 s are held")
        c.expect(gate.take(0.1, now: 1.05), nil, "all of them")
        c.expect(gate.take(0.3, now: 1.063), 0.6, "then the loudest of them, so a peak still shows")
        // A built-in mic: 512 frames at 48 kHz, 94 buffers a second.
        var shown = 0
        for i in 0..<94 where gate.take(0.1, now: 2 + Double(i) * 512 / 48_000) != nil { shown += 1 }
        c.expect((12...20).contains(shown), true, "94 buffers a second reach the bars 12 to 20 times, as the spec asks (\(shown))")
        _ = gate.take(0.9, now: 3)
        _ = gate.take(0.8, now: 3.01)
        gate.open = false
        c.expect(gate.take(0.5, now: 3.05), nil, "the pill gone: nothing")
        gate.open = true
        c.expect(gate.take(0.05, now: 3.06), 0.05, "back for the next take: at once, with nothing held from the last")

        let (pill, bars): (Int, [Float]) = MainActor.assumeIsolated {
            let model = OverlayModel()
            var changes = 0
            let watching = model.objectWillChange.sink { changes += 1 }
            model.pushLevel(0.3)
            watching.cancel()
            return (changes, model.meter.levels)
        }
        c.expect(pill, 0, "a level leaves the pill's model alone: only the bars redraw")
        c.expect(bars.allSatisfy { $0 > 0 }, true, "and the bars move")
    }

    private func wavBytes(_ c: Checks) {
        print("\nWAVWriter.data, byte for byte")
        // The writer as it was before it filled one buffer: a sample at a time.
        func reference(_ samples: [Float], _ rate: Int) -> Data {
            func le<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
            var data = Data("RIFF".utf8) + le(UInt32(36 + samples.count * 2)) + Data("WAVEfmt ".utf8)
            data += le(UInt32(16)) + le(UInt16(1)) + le(UInt16(1)) + le(UInt32(rate)) + le(UInt32(rate * 2))
            data += le(UInt16(2)) + le(UInt16(16)) + Data("data".utf8) + le(UInt32(samples.count * 2))
            for s in samples { data += le(UInt16(bitPattern: Int16(max(-1.0, min(1.0, s)) * 32767.0))) }
            return data
        }
        let edges: [Float] = [0, -0.0, 1, -1, 1.5, -1.5, .infinity, -.infinity, .nan, 0.5, -0.5, 1e-6, -1e-6, 0.99999]
        var seed: UInt32 = 12_345
        let noise = (0..<48_000).map { _ -> Float in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Float(Int32(bitPattern: seed)) / Float(Int32.max) * 1.2
        }
        c.expect(WAVWriter.data(samples: edges, sampleRate: 16_000), reference(edges, 16_000), "edge values, NaN and ±∞ included")
        c.expect(WAVWriter.data(samples: noise, sampleRate: 16_000), reference(noise, 16_000), "three seconds of noise, some past full scale")
        c.expect(WAVWriter.data(samples: [], sampleRate: 48_000), reference([], 48_000), "no samples: the header alone")
        c.expect(WAVWriter.data(samples: noise, sampleRate: 16_000).count, 44 + noise.count * 2, "44 bytes of header, two a sample")
    }
}

// MARK: - Round 6: the licence and Pro

/// Polar, answered from a script: keyed by the endpoint's last path
/// component, remembering what was sent. No check may reach Polar.
private struct LicenceStub: PolarTransport {
    var answers: [String: PolarResponse]
    var sent: SentBodies? = nil

    func post(_ url: URL, body: Data) async -> PolarResponse {
        sent?.store(url.lastPathComponent, body)
        return answers[url.lastPathComponent] ?? .unreachable("no stub for \(url.lastPathComponent)")
    }
}

private final class SentBodies: @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [String: Data] = [:]
    private var requests = 0

    func store(_ name: String, _ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        bodies[name] = data
        requests += 1
    }

    /// Requests sent, to any endpoint.
    var count: Int { lock.withLock { requests } }

    func fields(_ name: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = bodies[name], let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [] }
        return object.keys.sorted()
    }
}

/// The vault, without the keychain: the real licence is never read or written.
private final class StubVault: LicenceVault, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: LicenceRecord?
    private var written = 0

    init(_ record: LicenceRecord? = nil) { stored = record }

    /// Writes made, as many as the keychain would have taken.
    var writes: Int { lock.withLock { written } }

    func read() -> LicenceRecord? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    @discardableResult
    func write(_ record: LicenceRecord) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        stored = record
        written += 1
        return true
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        stored = nil
    }
}

extension SelfTest {
    fileprivate static let r6t0 = Date(timeIntervalSince1970: 1_790_000_000)
    fileprivate static let r6day: TimeInterval = 86_400
    fileprivate static let r6uuid = "1A2B3C4D-5E6F-4A1B-8C2D-3E4F5A6B7C8D"

    fileprivate static func r6record(benefit: String = PolarConfig.holdfnBenefitID, created: Date = r6t0)
        -> LicenceRecord
    {
        LicenceRecord.make(
            key: "HOLDFN-\(r6uuid)", activationID: "ACT-1",
            validation: PolarValidation(
                benefitID: benefit, customerName: "Ada Example", customerEmail: "ada@example.com",
                licenceCreated: created, expiresAt: nil),
            label: "Ada's MacBook", now: r6t0)
    }

    fileprivate static func r6json(_ status: Int, _ object: [String: Any]) -> PolarResponse {
        .json(status, (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
    }

    /// Every licence state the menu, the pane and the Pro-ended notice tell
    /// apart, with the instant to read it at.
    fileprivate static var r6states: [(name: String, record: LicenceRecord?, now: Date)] {
        let t0 = r6t0, day = r6day
        let good = r6record()
        var offline = good
        offline.apply(.unreachable("offline"), now: t0 + day)
        var revoked = good
        revoked.apply(.refused(.notFound), now: t0)
        var notActivated = good
        notActivated.apply(.refused(.forbidden), now: t0)
        return [
            ("none", nil, t0),
            ("active", good, t0 + day),
            ("offline warning", offline, t0 + 24 * day),
            ("offline too long", offline, t0 + 31 * day),
            ("refusal unconfirmed", revoked, t0 + 3_600),
            ("revoked", revoked, t0 + 3 * day),
            ("not activated", notActivated, t0 + 3 * day),
            ("another app's key", r6record(benefit: "some-other-benefit"), t0),
        ]
    }

    fileprivate func roundSixLicence(_ c: Checks) {
        licenceProblemRow(c)
        trialRowWhileProRuns(c)
        proEndedOnce(c)
        keyInTheField(c)
        deactivation(c)
        liveProFlip(c)
        noUpdateCutoff(c)
        hourlyRefresh(c)
    }

    private func hourlyRefresh(_ c: Checks) {
        print("\nLicenceStore.refreshIfDue, called every hour")
        let t0 = SelfTest.r6t0, day = SelfTest.r6day
        /// Hourly calls for `hours` hours after `start`: the keychain writes
        /// they made, and the requests to Polar.
        func hourly(_ record: LicenceRecord, from start: Date, hours: Int) -> [Int] {
            let vault = StubVault(record)
            let sent = SentBodies()
            let stub = LicenceStub(answers: [:], sent: sent)
            for hour in 1...hours {
                _ = try? runBlocking {
                    await LicenceStore.refreshIfDue(
                        transport: stub, vault: vault, now: start + Double(hour) * 3_600, trialStarted: nil)
                }
            }
            return [vault.writes, sent.count]
        }
        let good = SelfTest.r6record()
        c.expect(hourly(good, from: t0, hours: 23), [0, 0], "a working licence, hourly for a day: no keychain write, no request")
        c.expect(hourly(good, from: t0, hours: 48), [2, 0], "for two days: the clock anchor written once a day")
        var revoked = good
        revoked.apply(.refused(.notFound), now: t0)
        c.expect(hourly(revoked, from: t0, hours: 3), [3, 3], "a refusal not yet confirmed: asked at every call, as before")
        c.expect(hourly(revoked, from: t0 + 3 * day, hours: 24), [1, 1],
                 "a confirmed revocation, which grants nothing until Polar says otherwise: asked once a day")
        c.expect(hourly(SelfTest.r6record(benefit: "some-other-benefit"), from: t0, hours: 24), [1, 1],
                 "another app's licence: once a day")
        var offline = good
        offline.apply(.unreachable("offline"), now: t0 + day)
        c.expect(hourly(offline, from: t0 + 31 * day, hours: 3), [3, 3],
                 "past the offline limit, where one good answer brings Pro back: still every hour")
    }

    private func licenceProblemRow(_ c: Checks) {
        print("\nLicenceStore.licenceProblem, every state")
        func row(_ state: String, runsPro: Bool = false) -> [String]? {
            guard let found = SelfTest.r6states.first(where: { $0.name == state }) else { return ["no state"] }
            return LicenceStore.licenceProblem(for: found.record, now: found.now, runsPro: runsPro)
                .map { [$0.id, $0.title, $0.detail] }
        }
        c.expect(row("none"), nil, "no licence: no licence row")
        c.expect(row("active"), nil, "a working licence: none")
        c.expect(row("offline warning")?.prefix(2).map { $0 }, ["licence.offline", "Pro needs to reach Polar soon"],
                 "six days from the offline limit: the warning, as before")
        c.expect(row("offline warning")?.last?.contains("another 6 days"), true, "saying how long is left")
        c.expect(row("refusal unconfirmed"), nil, "a refusal not yet confirmed: Pro is still on, so no row")
        c.expect(row("revoked")?.prefix(2).map { $0 }, ["licence.off", "HoldFn Pro is off"],
                 "revoked: the menu says Pro is off")
        c.expect(row("revoked")?.last, "Polar no longer recognises the licence: it was refunded, revoked or disabled.",
                 "and why")
        c.expect(row("not activated")?.last, "This Mac is no longer activated for the licence at Polar.",
                 "not activated on this Mac")
        c.expect(row("offline too long")?.first, "licence.off", "past the offline limit: Pro is off")
        c.expect(row("offline too long")?.last?.hasPrefix("HoldFn has not reached Polar since"), true,
                 "because Polar has not been reached")
        c.expect(row("another app's key")?.last, "The licence is for another app or version.",
                 "a key this build does not take")
        c.expect(row("revoked", runsPro: true)?.prefix(2).map { $0 }, ["licence.off", "Pro stays on until HoldFn restarts"],
                 "while this run still has Pro, the row says so instead of “off”")
        let viaMenu = LicenceStore.licenceProblem(for: SelfTest.r6states[5].record, now: SelfTest.r6states[5].now)
        c.expect(viaMenu?.title, "HoldFn Pro is off", "the menu's call, outside a daemon run, reads no run Pro")

        let expired = SelfTest.r6states[3]
        let sentence = LicenceStore.diagnostics(for: expired.record, now: expired.now).first ?? ""
        c.expect(sentence.contains("straight back"), false, "the pane no longer promises Pro the moment the Mac is online")
        c.expect(sentence.contains("one successful check"), true, "it says a successful check brings it back")
    }

    private func trialRowWhileProRuns(_ c: Checks) {
        print("\nTrialReminder.menuRow, the run still has Pro")
        let start = SelfTest.r6t0
        func row(_ daysIn: Double, runsPro: Bool) -> [String]? {
            let now = start.addingTimeInterval(daysIn * 86_400)
            let entitlement = Entitlement.resolve(record: nil, trialStarted: start, now: now)
            return TrialReminder.menuRow(
                entitlement, trialStarted: start, hasLicence: false, now: now, runsPro: runsPro
            ).map { [$0.title, $0.detail] }
        }
        c.expect(row(30.5, runsPro: true), ["Your trial has ended", "Pro stays on until HoldFn restarts."],
                 "ended, with Pro still on in this run: no “buy to turn it back on” over working features")
        c.expect(row(30.5, runsPro: false)?.first, "Pro trial ended on \(LicenceMessage.day(start + 30 * 86_400))",
                 "ended and off: as before")
        c.expect(row(45, runsPro: true)?.first, "Your trial has ended", "said for as long as the run lasts")
        c.expect(row(45, runsPro: false), nil, "and, off, let go after the week")
        c.expect(row(28, runsPro: true)?.first, "Pro trial: 2 days left", "the countdown is unchanged")
    }

    private func proEndedOnce(_ c: Checks) {
        print("\nProEnded: one notice, on the first launch without Pro")
        let start = SelfTest.r6t0
        let ended = start + 31 * 86_400
        // A run of launches, with the one remembered bit carried between them
        // as `noteProEndedIfNeeded` keeps it in the defaults.
        var remembered: Bool?
        func launch(runsPro: Bool, record: LicenceRecord? = nil, now: Date = ended) -> ProEnded.Notice? {
            defer { remembered = runsPro }
            return ProEnded.atLaunch(hadPro: remembered, runsPro: runsPro, record: record, trialStarted: start, now: now)
        }
        c.expect(launch(runsPro: true, now: start), nil, "the first launch, in the trial: nothing")
        let trialOver = launch(runsPro: false)
        c.expect(trialOver?.title, "Your HoldFn Pro trial has ended", "the first launch without Pro: the trial ended")
        c.expect(trialOver?.body.contains("buy Pro, or activate a key"), true, "with Buy and Licence in it")
        c.expect(launch(runsPro: false), nil, "the next launch says nothing more")
        c.expect(launch(runsPro: false), nil, "nor the one after")

        c.expect(
            ProEnded.atLaunch(hadPro: true, runsPro: false, record: nil, trialStarted: start, now: start + 86_400),
            nil, "a trial still running is never announced as ended")
        remembered = nil
        c.expect(launch(runsPro: false), nil,
                 "nothing remembered (a first launch after this update): no notice for a trial that ended long ago")

        let states = SelfTest.r6states
        func lost(_ index: Int) -> ProEnded.Notice? {
            ProEnded.atLaunch(
                hadPro: true, runsPro: false, record: states[index].record, trialStarted: start, now: states[index].now)
        }
        c.expect(lost(5)?.title, LicenceStore.proIsOffTitle, "a licence revoked since the last run: Pro is off")
        c.expect(lost(5)?.body.hasPrefix("Polar no longer recognises the licence"), true, "naming the revocation")
        c.expect(lost(5)?.body.hasSuffix("activate a key, or buy Pro."), true, "and the way back")
        c.expect(lost(3)?.body.contains("choose Check Now in Licence"), true,
                 "past the offline limit, the way back is a check, not a key")
        c.expect(lost(6)?.body.hasPrefix("This Mac is no longer activated"), true, "an activation removed")
        c.expect(
            ProEnded.atLaunch(hadPro: true, runsPro: true, record: states[3].record, trialStarted: start, now: ended),
            nil, "the launch's re-check put the licence right and Pro on: nothing to say")
        c.expect(
            ProEnded.atLaunch(
                hadPro: true, runsPro: false, record: states[1].record, trialStarted: start, now: states[1].now),
            nil, "a licence that still grants Pro is not announced")
    }

    private func keyInTheField(_ c: Checks) {
        print("\nLicenceKey.extract, and the shape checked before anything is sent")
        let uuid = SelfTest.r6uuid
        let email = """
            Thank you for buying HoldFn Pro!

            Your licence key: HOLDFN-\(uuid).
            Keep this email — the key is also in your customer portal.
            """
        c.expect(LicenceKey.extract(from: email), "HOLDFN-\(uuid)", "the key, out of the email paragraph it was copied with")
        c.expect(LicenceKey.extract(from: "  HOLDFN-\(uuid)\n"), "HOLDFN-\(uuid)", "on its own, trimmed")
        c.expect(LicenceKey.extract(from: "(aviary-\(uuid.lowercased()))"), "aviary-\(uuid.lowercased())",
                 "a bundle key in brackets, any case")
        c.expect(LicenceKey.extract(from: "Key: MEETFACTS-\(uuid)"), nil,
                 "the UUID inside a Meetfacts key is not taken for a bare one")
        c.expect(LicenceKey.notAKey("MEETFACTS-\(uuid)")?.hasPrefix("That is a Meetfacts key."), true,
                 "and is named for what it is, before any request")
        c.expect(LicenceKey.notAKey("  \n")?.hasPrefix("Paste the licence key"), true, "nothing typed is not sent either")
        c.expect(LicenceKey.extract(from: "HOLDFN-1A2B3C4D-5E6F"), nil, "half a key is not taken for a key")
        c.expect([LicenceKey.notAKey("HOLDFN-1A2B3C4D-5E6F"), LicenceKey.notAKey("HOLDFN2-7Q9X-ABCD")], [nil, nil],
                 "but goes to Polar, as a key in a shape this build has not seen must")
        c.expect(LicenceKey.notAKey(email), nil, "and a HoldFn key is sent")
        c.expect(LicenceKey.find(in: "Your key: HOLDFN-\(uuid)"), nil,
                 "the clipboard offer still wants the key alone")

        let order = "0F1E2D3C-4B5A-4968-8776-655443322110"
        let receipt = """
            Order \(order) — HoldFn Pro, 1 licence.
            Your licence key: HOLDFN-\(uuid)
            """
        c.expect(LicenceKey.extract(from: receipt), "HOLDFN-\(uuid)", "the order's UUID before the key is passed over")
        c.expect(LicenceKey.extract(from: "Order \(order)"), nil, "a bare UUID among other words is not taken")
        c.expect(LicenceKey.extract(from: " \(uuid)\n"), uuid, "on its own, a bare UUID is the key")
    }

    private func deactivation(_ c: Checks) {
        print("\nRemove Licence frees the activation at Polar")
        let stored = SelfTest.r6record()
        func remove(_ answer: PolarResponse?, sent: SentBodies? = nil) -> (PolarDeactivateResult?, Bool) {
            let vault = StubVault(stored)
            let stub = LicenceStub(answers: answer.map { ["deactivate": $0] } ?? [:], sent: sent)
            let outcome = try? runBlocking {
                let result = await LicenceStore.deactivate(stored, transport: stub)
                LicenceStore.remove(in: vault)
                return result
            }
            return (outcome, vault.read() == nil)
        }
        let sent = SentBodies()
        let online = remove(.http(status: 204, contentType: nil, body: Data()), sent: sent)
        c.expect(online.0, .deactivated, "204: the activation is freed")
        c.expect(online.1, true, "and the licence is gone from this Mac")
        c.expect(sent.fields("deactivate"), ["activation_id", "key", "organization_id"],
                 "sending the key, the organisation and this Mac's activation, nothing else")
        c.expect(remove(SelfTest.r6json(404, ["error": "ResourceNotFound", "detail": "Not found"])).0, .deactivated,
                 "Polar's 404: nothing left to free, which is what was asked for")
        let offline = remove(nil)
        c.expect(offline.0, .unreachable("no stub for deactivate"), "offline: not freed")
        c.expect(offline.1, true, "and removed from this Mac anyway")
        c.expect(remove(.html(404)).0, .unreachable(PolarClient.notFromPolar(404)),
                 "a proxy's 404 is not Polar's, so the slot may still be held")
        c.expect(remove(SelfTest.r6json(403, ["error": "NotPermitted", "detail": "No"])).0,
                 .unreachable("Polar answered 403"), "a 403 frees nothing")
        c.expect(remove(.json(500, Data())).0, .unreachable("Polar answered 500"), "nor does an outage")
        c.expect(LicenceMessage.removed(.deactivated).contains("ready for another Mac"), true,
                 "freed: the pane says the key can move")
        c.expect(LicenceMessage.removed(.unreachable("offline")).contains("may still count against the key's limit"),
                 true, "not freed: it says the slot may still be in use")
    }

    private func liveProFlip(_ c: Checks) {
        print("\nAn activation turns Pro on for this run, and the next take has it")
        let was: Bool? = MainActor.assumeIsolated { Relaunch.launchedWithPro }
        defer { MainActor.assumeIsolated { Relaunch.launchedWithPro = was } }
        MainActor.assumeIsolated { Relaunch.launchedWithPro = false }
        let before = MainActor.assumeIsolated { TakeSession.takesPro(launchedWith: false) }
        c.expect(before, false, "a run started without Pro: the take is free")

        let vault = StubVault()
        let stub = LicenceStub(answers: [
            "activate": SelfTest.r6json(200, ["id": "ACT-9"]),
            "validate": SelfTest.r6json(200, [
                "status": "granted", "benefit_id": PolarConfig.holdfnBenefitID,
                "created_at": "2026-11-07T10:00:00Z", "customer": ["name": "Ada", "email": "ada@example.com"],
            ]),
        ])
        let key = "HOLDFN-\(SelfTest.r6uuid)"
        let now = Date()
        let result = try? runBlocking {
            await LicenceStore.activate(
                key: key, label: "Ada's MacBook", version: "0.0.0", transport: stub, vault: vault,
                configured: true, now: now)
        }
        guard case .success(let stored) = result else { return c.expect("\(String(describing: result))", "success", "the stub activation") }
        c.expect(vault.read()?.activationID, "ACT-9", "activated into the stand-in vault")
        // The defaults stood in for: the real ones are never written.
        var remembered: [Bool] = []
        let after: [Bool] = MainActor.assumeIsolated {
            LicenceStore.turnOnProForThisRun(stored.grantsPro(now: now)) { remembered.append($0) }
            return [Relaunch.runsPro, TakeSession.takesPro(launchedWith: false)]
        }
        c.expect(after, [true, true], "the run's Pro is on, and TakeSession's gate sees it on the next take")

        typealias Live = TakeSession.Live
        let freeAtLaunch = Live(preview: false, keepFillers: true, stopPhrase: nil, clipboard: false, overlay: true)
        let fileWithPro = Live(preview: true, keepFillers: false, stopPhrase: "over and out", clipboard: false, overlay: true)
        c.expect(Live.resolve(launch: freeAtLaunch, fileAtLaunch: freeAtLaunch, fileNow: fileWithPro), fileWithPro,
                 "and that take's preview, fillers and stop phrase follow the file, not the free launch")

        let kept: Bool = MainActor.assumeIsolated {
            LicenceStore.turnOnProForThisRun(false) { remembered.append($0) }
            return Relaunch.runsPro
        }
        c.expect(kept, true, "Pro ending mid-run is left to the next launch")
        let notDaemon: Bool? = MainActor.assumeIsolated {
            Relaunch.launchedWithPro = nil
            LicenceStore.turnOnProForThisRun(true) { remembered.append($0) }
            return Relaunch.launchedWithPro
        }
        c.expect(notDaemon, nil, "a process that is not the daemon has no run to turn on")
        c.expect(remembered, [true],
                 "turned on, the run is remembered as one with Pro, so a next launch without it says so; otherwise nothing is kept")
    }

    private func noUpdateCutoff(_ c: Checks) {
        print("\nNo update cut-off")
        let t0 = SelfTest.r6t0, day = SelfTest.r6day
        for (age, label) in [(400.0, "more than a year"), (1_100.0, "three years")] {
            var old = SelfTest.r6record(created: t0 - age * day)
            old.apply(.granted(PolarValidation(
                benefitID: PolarConfig.holdfnBenefitID, customerName: "", customerEmail: "",
                licenceCreated: t0 - age * day, expiresAt: nil)), now: t0)
            c.expect(Entitlement.resolve(record: old, trialStarted: nil, now: t0), .pro,
                     "a licence bought \(label) ago is Pro, with nothing about updates ending")
            c.expect(LicenceStore.diagnostics(for: old, now: t0), [], "and has nothing to report")
        }
        var said: [String] = [
            LicenceMessage.revoked, LicenceMessage.notActivated, LicenceMessage.refusalUnconfirmed,
            LicenceMessage.activationRefused, LicenceMessage.keyNotFound, LicenceMessage.couldNotSave,
            LicenceMessage.unrecognisedBenefit, LicenceMessage.graceExpired(lastGood: t0),
            LicenceMessage.offline(lastGood: t0, daysLeft: 3),
        ]
        for state in SelfTest.r6states {
            said += LicenceStore.diagnostics(for: state.record, now: state.now)
            if let row = LicenceStore.licenceProblem(for: state.record, now: state.now, runsPro: false) {
                said += [row.title, row.detail]
            }
            if let notice = ProEnded.atLaunch(
                hadPro: true, runsPro: false, record: state.record, trialStarted: t0, now: state.now)
            {
                said += [notice.title, notice.body]
            }
        }
        for days in [1.0, 28, 30.5, 45] {
            let now = t0 + days * day
            for runsPro in [true, false] {
                if let row = TrialReminder.menuRow(
                    Entitlement.resolve(record: nil, trialStarted: t0, now: now), trialStarted: t0,
                    hasLicence: false, now: now, runsPro: runsPro)
                {
                    said += [row.title, row.detail]
                }
            }
        }
        let cutoff = said.filter { $0.localizedCaseInsensitiveContains("update") || $0.localizedCaseInsensitiveContains("year") }
        c.expect(cutoff, [], "no licence or trial sentence mentions updates ending (\(said.count) checked)")
    }
}
