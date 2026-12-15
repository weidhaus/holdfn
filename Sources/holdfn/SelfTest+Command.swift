import Foundation

/// Command Mode and Tones: saved commands, the check before a result
/// replaces a selection, the modifier against Rephrase's, a command run
/// against a stub model, which tone wins where, the formatting with no
/// model, and the words the model is told.
extension SelfTest {
    func commandMode(_ c: Checks) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-selftest-command-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        setenv("HOLDFN_CONFIG", folder.appendingPathComponent("config.json").path, 1)
        defer {
            unsetenv("HOLDFN_CONFIG")
            try? FileManager.default.removeItem(at: folder)
        }
        savedCommands(c, folder: folder)
        commandCheck(c)
        commandModifier(c)
        commandRun(c)
        tones(c, folder: folder)
        tonePrompt(c)
    }

    private func savedCommands(_ c: Checks, folder: URL) {
        print("\nSavedCommands.expand")
        let saved = [
            SavedCommand(phrase: "bullets", instruction: "Make a list."),
            SavedCommand(phrase: "more formal", instruction: "Be formal."),
            SavedCommand(phrase: "empty", instruction: " "),
        ]
        c.expect(SavedCommands.expand("Bullets.", with: saved), "Make a list.", "said alone, any case and punctuation")
        c.expect(SavedCommands.expand("bullets, and put the dates first", with: saved), "Make a list. Also: and put the dates first",
                 "said first, the rest is added")
        c.expect(SavedCommands.expand("More formal!", with: saved), "Be formal.", "two words")
        c.expect(SavedCommands.expand("make it bullets", with: saved), "make it bullets", "only at the start")
        c.expect(SavedCommands.expand("empty", with: saved), "empty", "one with no instruction is no command")
        c.expect(SavedCommands.expand("  translate to German ", with: saved), "translate to German", "anything else, as said")

        print("\nSavedCommands file")
        let url = folder.appendingPathComponent("commands.json")
        c.expect(SavedCommands.read(url), SavedCommand.starters, "no file: the starters")
        try? SavedCommands.write([saved[0]], to: url)
        c.expect(SavedCommands.read(url), [saved[0]], "written and read back")
        let mode = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int
        c.expect(mode, 0o600, "owner-only")
        try? SavedCommands.write([], to: url)
        c.expect(SavedCommands.read(url), [], "all removed stays removed, not the starters again")
    }

    private func commandCheck(_ c: Checks) {
        print("\nCommandCheck")
        func problem(_ selection: String, _ result: String, _ instruction: String = "make it shorter") -> String {
            CommandCheck.problem(selection: selection, result: result, instruction: instruction) ?? "ok"
        }
        c.expect(problem("Never merge a change like this.", "Merge a change like this."), "the result lost a “not”",
                 "a dropped never")
        c.expect(problem("Ich kann am Freitag nicht.", "Ich kann am Freitag."), "the result lost a “not”", "a dropped nicht")
        c.expect(problem("We can't ship on Friday.", "We cannot ship Friday."), "ok", "can't as cannot")
        c.expect(problem("Don't send it.", "No es necesario enviarlo, no lo envíes.", "translate to Spanish"), "ok",
                 "a translation keeps its negation in the other language")
        c.expect(problem("Don't send it.", "Send it.", "make it positive, not negative"), "ok",
                 "an instruction about negation may change it")
        c.expect(problem("The offer is 4500 euros, due Friday.", "The offer is due Friday.").hasPrefix("the result dropped “4"), true,
                 "a dropped amount")
        c.expect(problem("The offer is 4500 euros, due Friday.", "The offer is 4500 euros."), "the result dropped “Friday”",
                 "a dropped weekday")
        c.expect(problem("Meet on Friday at 3.", "Meet on Monday at 3.", "change Friday to Monday"), "ok",
                 "a fact the instruction names may change")
        c.expect(problem("Meet at 3.", "Meet at 4.", "make it 4"), "ok", "a number the instruction names")
        c.expect(problem("Meet soon.", "Meet on Monday at 10.", "make it friendlier"), "the result added “Monday”",
                 "a made-up date")
        c.expect(problem("Anna and Tom agreed to ship.", "Both agreed to ship."), "ok", "a summary may drop names")
        c.expect(problem("Thanks for the slides.", "Thanks a lot for the slides!", "make it friendlier"), "ok", "a plain edit")
        c.expect(CommandCheck.negationCount("I don’t know and won't say, nothing at all."), 3, "curly and straight n't, nothing")
        c.expect(CommandCheck.negationCount("A knot in the notebook."), 0, "whole words only")
    }

    private func commandModifier(_ c: Checks) {
        print("\nCommandSettings.resolve")
        func resolve(_ stored: String?, _ hotkey: Hotkey, rephrase: RephraseModifier?) -> String {
            CommandSettings.resolve(stored, hotkey: hotkey, latch: nil, rephrase: rephrase)?.rawValue ?? "none"
        }
        c.expect(resolve(nil, .default, rephrase: .shift), "control", "⌃ by default")
        c.expect(resolve("option", .default, rephrase: .shift), "option", "the stored one while it fits")
        c.expect(resolve("shift", .default, rephrase: .shift), "control", "never Rephrase's own")
        c.expect(resolve(RephraseModifier.off, .default, rephrase: .shift), "none", "off")
        c.expect(resolve(nil, Hotkey.named("right-control")!, rephrase: .shift), "option", "not the push-to-talk key's")
    }

    private func commandRun(_ c: Checks) {
        print("\nRephraser.run, against a stub model")
        final class Box: @unchecked Sendable {
            var tasks: [RewriteTask] = []
            var outcome: CommandOutcome?
        }
        func run(
            _ said: String, source: CommandSource, reply: String, check: Bool = true, rephraser: Rephraser? = nil
        ) -> (outcome: CommandOutcome?, task: RewriteTask?) {
            let box = Box()
            MainActor.assumeIsolated {
                let rephraser = rephraser ?? Rephraser()
                rephraser.savedCommands = { [] }
                rephraser.engine = { task, _, _, _ in
                    box.tasks.append(task)
                    return reply
                }
                var commands = CommandSettings()
                commands.check = check
                let request = RephraseRequest(settings: RephraseSettings(), modifierHeld: false)
                let command = CommandRequest(settings: commands, source: source, app: "Notes")
                Task { @MainActor in box.outcome = await rephraser.run(said, request: request, command: command) }
                let end = Date().addingTimeInterval(5)
                while box.outcome == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            }
            return (box.outcome, box.tasks.last)
        }
        let edit = run("make it shorter", source: .selection("So, um, we ship on Friday, I think."), reply: "We ship on Friday.")
        c.expect(edit.outcome, .done("We ship on Friday.", said: "make it shorter"), "an edit replaces the selection")
        c.expect(edit.task?.message, "Instruction: make it shorter\n\nText:\nSo, um, we ship on Friday, I think.",
                 "the model gets the instruction and the selection")
        c.expect(edit.task?.instructions, CommandPrompt.instructions(editing: true), "told it edits")
        c.expect(edit.task?.tokens, OMLX.commandTokens, "with room for a long selection")

        let write = run("write that Thursday works", source: .nothing, reply: "Thursday works for me.")
        c.expect(write.outcome, .done("Thursday works for me.", said: "write that Thursday works"), "nothing selected: it writes")
        c.expect(write.task?.message, "Instruction: write that Thursday works", "the instruction alone")
        c.expect(write.task?.instructions, CommandPrompt.instructions(editing: false), "told it writes")

        let held = run("tidy it", source: .selection("Never merge this."), reply: "Merge this.")
        c.expect(held.outcome, .held("Merge this.", why: "the result lost a “not”"), "the check holds a lost not back")
        let unchecked = run("tidy it", source: .selection("Never merge this."), reply: "Merge this.", check: false)
        c.expect(unchecked.outcome, .done("Merge this.", said: "tidy it"), "unless the check is off")
        let declined = run("tidy it", source: .selection("x"), reply: "I'm sorry, but I can't help with that.")
        c.expect(declined.outcome, .fellBack(.refused), "a refusal in prose is no result")
        let long = run("tidy it", source: .selection(String(repeating: "a", count: 4_001)), reply: "a")
        c.expect(long.outcome, .failed("the selection is too long for this model"), "too long for Apple's model")

        let again = MainActor.assumeIsolated { Rephraser() }
        _ = run("bullets please", source: .selection("one two"), reply: "- one\n- two", rephraser: again)
        let repeated = run("", source: .selection("three four"), reply: "- three\n- four", rephraser: again)
        c.expect(repeated.outcome, .done("- three\n- four", said: "bullets please"), "nothing said runs the last command again")
        c.expect(repeated.task?.message.hasPrefix("Instruction: bullets please"), true, "with its words")
        c.expect(run("", source: .selection("x"), reply: "y").outcome, .nothingSaid, "and with none before, there is nothing to do")

        c.expect(TakeSession.commandWorking("make it shorter.", again: false), "“make it shorter”…", "the pill names the command")
        c.expect(TakeSession.commandWorking("bullets", again: true), "Again: “bullets”…", "and says when it runs again")
        c.expect(TakeSession.commandWorking(String(repeating: "x", count: 50), again: false).count, 43, "cut to fit")
    }

    private func tones(_ c: Checks, folder: URL) {
        print("\nTones.resolve")
        let mail = Tone(target: .category(.email), style: .formal)
        let chat = Tone(target: .category(.personalChat), style: .casual)
        let whatsapp = Tone(target: .app(id: "net.whatsapp.WhatsApp", name: "WhatsApp"), address: .informal)
        let gmail = Tone(target: .title("Gmail"), address: .formal)
        let all = [mail, chat, whatsapp, gmail]
        func resolve(_ id: String?, _ title: String?) -> UUID? { Tones.resolve(bundleID: id, title: title, in: all)?.id }
        c.expect(resolve("com.apple.mail", "Inbox"), mail.id, "an app of a kind gets the kind's")
        c.expect(resolve("net.whatsapp.WhatsApp", "Anna"), whatsapp.id, "the app's own wins over its kind's")
        c.expect(resolve("com.apple.MobileSMS", nil), chat.id, "bundle ids compare without case")
        c.expect(resolve("com.google.Chrome", "Inbox (3) - me@example.com - Gmail"), gmail.id, "a window title wins")
        c.expect(resolve("com.apple.Safari", "Slack | general"), nil, "a kind with no tone set")
        c.expect(Tones.resolve(bundleID: "com.apple.Safari", title: "Outlook – Mail", in: [mail])?.id, mail.id,
                 "webmail in a browser counts as email")
        c.expect(Tones.resolve(bundleID: "com.apple.TextEdit", title: "Gmail notes", in: [mail])?.id, nil,
                 "but a title puts only a browser in a kind")
        c.expect(resolve("com.apple.TextEdit", "Untitled"), nil, "nothing set for an app: as before")
        c.expect(Tones.resolve(bundleID: "x", title: "y", in: [Tone(target: .title(" "))]), nil, "a blank title rule matches nothing")

        print("\nTone.format, with no model")
        var casual = Tone(target: .category(.personalChat))
        casual.lowercaseStart = true
        casual.dropFinalPeriod = true
        c.expect(casual.format("Sounds good, see you then."), "sounds good, see you then", "lowercase start, no full stop")
        c.expect(casual.format("See you then?"), "see you then?", "a question mark stays")
        c.expect(casual.format("I can do it."), "I can do it", "I keeps its capital")
        c.expect(casual.format("OK, done."), "OK, done", "so does a word in capitals")
        c.expect(casual.format("Wait..."), "wait...", "three dots stay")
        c.expect(casual.format("Bring the cables etc."), "bring the cables etc.", "an abbreviation keeps its full stop")
        c.expect(casual.format("Done.\nThanks."), "done.\nThanks", "only the very last full stop")
        c.expect(Tone(target: .category(.email)).format("Hello."), "Hello.", "nothing set, nothing changed")

        print("\nTones file")
        let url = folder.appendingPathComponent("tones.json")
        c.expect(Tones.read(url), [], "no file: no tones")
        try? Tones.write(all, to: url)
        c.expect(Tones.read(url), all, "every kind of target written and read back")
        var file = ToneFile()
        c.expect([file.refresh(url: url), file.tones.count == 4], [true, true], "read as the file appears")
        c.expect(file.refresh(url: url), false, "and not again until it changes")

        print("\nTakeSession.prepare, with a tone")
        var every = Tone(target: .category(.email), style: .formal)
        every.everyTake = true
        let request = RephraseRequest(settings: RephraseSettings(), modifierHeld: false, tone: every)
        c.expect(TakeSession.prepare("hi there", stopPhrase: nil, rephrase: request) { $0 }.style, .rephrase,
                 "a tone set for every take asks for the rewrite")
        c.expect(TakeSession.prepare("hi there, as email", stopPhrase: nil, rephrase: request) { $0 }.style, .email,
                 "a trigger still picks the style")
        var formatOnly = Tone(target: .category(.email))
        formatOnly.everyTake = true
        formatOnly.dropFinalPeriod = true
        c.expect(TakeSession.prepare("hi there", stopPhrase: nil, rephrase: RephraseRequest(settings: RephraseSettings(), modifierHeld: false, tone: formatOnly)) { $0 }.style, nil,
                 "a tone with nothing for the model asks for no rewrite")
    }

    private func tonePrompt(_ c: Checks) {
        print("\nRephrasePrompt with a tone")
        var tone = Tone(target: .category(.workChat), style: .casual, address: .formal)
        tone.instructions = "  Sign off with – C  "
        let prompt = RephrasePrompt.instructions(.rephrase, tone: tone)
        c.expect(prompt.contains("Tone: casual and friendly"), true, "the tone")
        c.expect(prompt.contains("German Sie"), true, "Sie")
        c.expect(prompt.contains("follow them unless they would change a fact:\nSign off with – C\n"), true, "the writer's rules, trimmed")
        c.expect(prompt.range(of: "Always:")!.lowerBound < prompt.range(of: "Tone:")!.lowerBound, true,
                 "after the rules every rewrite keeps")
        c.expect(prompt.range(of: "Tone:")!.lowerBound < prompt.range(of: "Example 1")!.lowerBound, true, "before the examples")
        c.expect(RephrasePrompt.instructions(.rephrase, tone: Tone(target: .title("x"))), RephrasePrompt.instructions(.rephrase),
                 "a tone with nothing for the model changes nothing")
        c.expect(RewriteTask.rephrase("hi", style: .email).message, RephrasePrompt.message("hi"), "a take's message as before")
    }
}
