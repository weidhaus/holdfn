import AppKit
import ApplicationServices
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
        let marks: Set<NSPasteboard.PasteboardType> = [TranscriptRecall.transientType, TranscriptRecall.concealedType]
        let recovery = Set(TranscriptRecall.item("hi", recovery: true).types)
        let ordinary = Set(TranscriptRecall.item("hi", recovery: false).types)
        c.expect(recovery.isSuperset(of: marks), true, "a recovery copy is transient and concealed")
        c.expect(ordinary.isDisjoint(with: marks), true, "Copy Last Transcript is an ordinary copy")
        c.expect(TranscriptRecall.item("hi", recovery: false).string(forType: .string), "hi", "and carries the text")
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
            place(caret: middle), .init(origin: CGPoint(x: 401, y: 388), hangsFromTop: true),
            "mid-screen: centred on the caret, its top 6 pt under the line")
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
        c.expect(place(caret: onWide).origin.x, 3701, "centred on that caret")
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
        c.expect(State.recording(key: "Fn").spoken, "Listening", "VoiceOver hears only “Listening” while the mic is open")
        let handsFree = State.handsFree(key: "Right Option", stopPhrase: "over and out").spoken ?? ""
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
        c.expect(
            RecordingOverlay.stage.width >= 14 + 44 + 12 + 1 + 12 + 16 + limit + 18, true,
            "the widest pill — glyph, rule, lock and a full line — fits inside the stage")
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
        func insert(_ id: String?, electron: Bool = false, keep: Bool = false, silent: Bool = true) -> TextInjector.Insertion {
            TextInjector.insertion(bundleID: id, electron: electron, keepCopy: keep, readsSilently: silent)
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

        print("\nTranscriptRecall.Ledger")
        typealias Ledger = TranscriptRecall.Ledger
        let mine = TranscriptRecall.item("the person’s", recovery: false)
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

        // A person's concealed item, and a copy made during the wait.
        ledger = Ledger()
        ledger.pasted(.init(saved: [mine], restorable: Ledger.restorable(ours: false, concealed: true), ours: false, written: 31))
        c.expect(ledger.due(written: 31, now: 31) == nil, true, "a password a manager put there is never put back")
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
