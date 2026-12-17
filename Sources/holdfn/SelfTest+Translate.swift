import Foundation

/// Translate: what the guard keeps, the prompt TranslateGemma is given, the
/// settings and tones as stored, and which takes are translated at all.
extension SelfTest {
    func translate(_ c: Checks) throws {
        translateGuard(c)
        translatePrompt(c)
        try translateSettings(c)
        try translateTones(c)
        translatePlan(c)
        translateKeys(c)
        recordFunctionKey(c)
        omlxChatModels(c)
        try translateRun(c)
    }

    private func translateGuard(_ c: Checks) {
        func verdict(_ source: String, _ translation: String, from: String = "en", to: String = "de", vocabulary: [String] = []) -> String? {
            TranslateGuard.verdict(source: source, translation: translation, from: from, to: to, vocabulary: vocabulary)
        }

        print("\nTranslateGuard — numbers")
        c.expect(TranslateGuard.numbers(in: "4.500, 4,500, 4'500 and 4 500 euros").map(\.digits), ["4500", "4500", "4500", "4500"],
                 "separators inside a number are ignored")
        c.expect(TranslateGuard.numbers(in: "It costs 12.").map(\.text), ["12"], "a sentence's full stop is not part of it")
        c.expect(verdict("The offer is 4,500 euros.", "Das Angebot liegt bei 4.500 Euro."), nil, "4,500 as 4.500 is kept")
        c.expect(verdict("The offer is 4500 euros.", "L'offre est de 4 500 euros.", to: "fr"), nil, "and as 4 500")
        c.expect(verdict("The offer is 4,500 euros.", "Das Angebot liegt bei viertausendfünfhundert Euro."),
                 "the translation dropped 4,500", "a number written out is a miss")
        c.expect(verdict("Meet on the 12th at 10.", "Treffen am 12. um 11."), "the translation dropped 10", "a changed number is a miss")
        c.expect(verdict("Thursday at 3 pm, not Friday.", "Donnerstag um 15 Uhr, nicht Freitag."), nil, "3 pm as 15 Uhr is kept")
        c.expect(verdict("Thursday at 3 p.m., not Friday.", "Jeudi à 15h, pas vendredi.", to: "fr"), nil, "and 3 p.m. as 15h")
        c.expect(verdict("Thursday at 3 pm, not Friday.", "Donnerstag um 16 Uhr, nicht Freitag."), "the translation dropped 3", "but not as 16")
        c.expect(verdict("Room 3 please.", "Raum 15 bitte."), "the translation dropped 3", "and not without pm")
        c.expect(verdict("Donnerstag um 15 Uhr.", "Thursday at 3:00 PM.", from: "de", to: "en"), nil, "and the other way, 15 Uhr as 3:00 PM")

        print("\nTranslateGuard — kept as written")
        c.expect(verdict("Ask Kowalczyk about it.", "Frag Kowalski danach.", vocabulary: ["Kowalczyk"]),
                 "the translation dropped Kowalczyk", "a vocabulary term must stay as spelled")
        c.expect(verdict("Ask Kowalczyk about it.", "Frag Kowalczyk danach.", vocabulary: ["Kowalczyk", "Meetfacts"]), nil,
                 "a term the take did not use is not asked for")
        c.expect(verdict("Write to anna@example.com today.", "Schreib heute an anna@beispiel.de."),
                 "the translation dropped anna@example.com", "an email address")
        c.expect(verdict("See www.example.org for it.", "Siehe www.example.org dafür."), nil, "a web address kept, its full stop aside")
        c.expect(TranslateGuard.marked(in: "The API on my iPhone talks to HoldFn. OK, I see."), ["API", "iPhone", "HoldFn", "OK"],
                 "capitals inside or throughout a word; not I, not a sentence's first word")
        c.expect(verdict("The API works on the iPhone.", "Die Schnittstelle funktioniert auf dem iPhone."),
                 "the translation dropped API", "a translated acronym is a miss")
        c.expect(verdict("Two APIs.", "Zwei APIs."), nil, "a plural keeps the word")
        c.expect(verdict("Tom said hi.", "Tomorrow hi.", vocabulary: ["Tom"]), "the translation dropped Tom", "not inside a longer word")

        print("\nTranslateGuard — not")
        c.expect(verdict("Do not merge this.", "Führe das zusammen."), "the translation lost a “not”", "a lost not")
        c.expect(verdict("Do not merge this.", "Führe das nicht zusammen."), nil, "nicht keeps it")
        c.expect(verdict("I don't have time.", "Je n'ai pas le temps.", to: "fr"), nil, "n't to n'… pas")
        c.expect(verdict("I never said that.", "Nunca dije eso.", to: "es"), nil, "never to nunca")
        c.expect(verdict("We have no budget.", "Wir haben kein Budget."), nil, "no to kein")
        c.expect(verdict("Ich habe keine Zeit.", "I have time.", from: "de", to: "en"), "the translation lost a “not”", "German to English")
        c.expect(verdict("Do not merge this.", "これをマージしてください。", to: "ja"), nil, "no list for the target: not checked")
        c.expect(verdict("Merge this.", "Führe das nicht zusammen."), nil, "a not added is not this check's")
    }

    private func translatePrompt(_ c: Checks) {
        print("\nTranslatePrompt")
        let en = TranslateLanguage.named("en"), de = TranslateLanguage.find("de")!
        let expected = "<bos><start_of_turn>user\nYou are a professional English (en) to German (de) translator. Your goal is to accurately convey the meaning and nuances of the original English text while adhering to German grammar, vocabulary, and cultural sensitivities.\nProduce only the German translation, without any additional explanations or commentary. Please translate the following English text into German:\n\n\nSee you at 3.<end_of_turn>\n<start_of_turn>model\n"
        c.expect(TranslatePrompt.gemma(" See you at 3. \n", from: en, to: de), expected, "TranslateGemma's chat template, by hand")
        let zh = TranslateLanguage.find("zh-Hans")!
        c.expect(TranslatePrompt.gemma("Hi", from: en, to: zh).contains("English (en) to Simplified Chinese (zh-Hans)"), true,
                 "Chinese is named with its script")
        let chat = TranslatePrompt.chat("Hi", from: en, to: de)
        c.expect(chat.message, "Hi", "oMLX: the take is the message")
        c.expect(chat.instructions.contains("from English to German"), true, "and the instructions name both languages")
        c.expect(TranslatePrompt.maxTokens(input: 20), 124, "room for three times the input, and some")
        c.expect(TranslateLanguage.named("ru").name, "Russian", "a source outside the list keeps its English name")
    }

    private func translateSettings(_ c: Checks) throws {
        print("\nTranslateSettings")
        c.expect(TranslateSettings.from([:]), TranslateSettings(), "nothing stored: off, German, HoldFn's model, 20 s")
        var set = TranslateSettings()
        set.on = true
        set.target = "fr"
        set.model = .omlx("qwen3-8b")
        set.timeout = 30
        set.modifier = "control"
        c.expect(TranslateSettings.from(set.file), set, "written and read back")
        c.expect(TranslateSettings.from(["translate_to": "xx"]).target, "de", "an unknown language falls back")
        c.expect(TranslateSettings.from(["translate_timeout": 900]).timeout, 120, "the wait is capped")
        c.expect(TranslateModel(stored: "holdfn"), .local, "HoldFn's model by name")
        c.expect(TranslateModel(stored: "omlx:gemma-3-12b").stored, "omlx:gemma-3-12b", "an oMLX model round-trips")

        // Through the file itself, as the page writes it.
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-translate-\(UUID().uuidString).json")
        let before = ProcessInfo.processInfo.environment["HOLDFN_CONFIG"]
        setenv("HOLDFN_CONFIG", scratch.path, 1)
        defer {
            if let before { setenv("HOLDFN_CONFIG", before, 1) } else { unsetenv("HOLDFN_CONFIG") }
            try? FileManager.default.removeItem(at: scratch)
        }
        for (key, value) in set.file { try Config.set(key, to: value) }
        c.expect(TranslateSettings.fromFile(), set, "through config.json")
        c.expect(TranslateModelDownload.State.failed("x").isFailure, true, "a failed download reads as one")
        c.expect(TranslatePane.status(.downloading(0.427)), "downloading, 42%", "the row's progress")
        c.expect(TranslatePane.status(.absent), "not downloaded", "and before")
    }

    private func translateTones(_ c: Checks) throws {
        print("\nTone.writeIn")
        // A tones.json written by 1.2.38, with no writeIn.
        let old = """
            [{"address":"asSaid","dropFinalPeriod":true,"everyTake":false,"id":"6F1B3A64-0C55-4C33-9C0B-2C1E8B1D3B55","instructions":"","lowercaseStart":true,"style":"casual","target":{"category":{"_0":"personalChat"}}}]
            """
        let read = try JSONDecoder().decode([Tone].self, from: Data(old.utf8))
        c.expect(read.count, 1, "an old tones.json still reads")
        c.expect(read.first?.writeIn, nil, "as Default")
        c.expect(read.first?.lowercaseStart, true, "with everything else it said")
        var tone = Tone(target: .app(id: "com.apple.mail", name: "Mail"))
        tone.writeIn = "fr"
        let again = try JSONDecoder().decode(Tone.self, from: JSONEncoder().encode(tone))
        c.expect(again.writeIn, "fr", "a language round-trips")
        tone.writeIn = nil
        c.expect(String(decoding: try JSONEncoder().encode(tone), as: UTF8.self).contains("writeIn"), false,
                 "Default is not written: an older HoldFn reads the file as before")
    }

    private func translatePlan(_ c: Checks) {
        print("\nTranslatePlan")
        var on = TranslateSettings()
        on.on = true
        on.target = "es"
        let off = TranslateSettings()
        var french = Tone(target: .category(.email))
        french.writeIn = "fr"
        var never = Tone(target: .category(.code))
        never.writeIn = Tone.writeInOff
        let plain = Tone(target: .category(.workChat))
        c.expect(TranslatePlan.target(pro: false, settings: on, tone: french), nil, "not without Pro")
        c.expect(TranslatePlan.target(pro: true, settings: off, tone: nil), nil, "off and no tone: as spoken")
        c.expect(TranslatePlan.target(pro: true, settings: on, tone: nil), "es", "on: the page's language")
        c.expect(TranslatePlan.target(pro: true, settings: on, tone: plain), "es", "a tone on Default follows the page")
        c.expect(TranslatePlan.target(pro: true, settings: off, tone: french), "fr", "a tone's language wins, even with the page off")
        c.expect(TranslatePlan.target(pro: true, settings: on, tone: french), "fr", "and over the page's")
        c.expect(TranslatePlan.target(pro: true, settings: on, tone: never), nil, "Don't translate wins too")

        print("\nTranslatePlan.source — skipped when already there")
        c.expect(TranslatePlan.source(of: "Können wir das Meeting am Donnerstag auf halb drei verschieben?", target: "de", fallback: "en")?.code,
                 nil, "German already: not translated")
        c.expect(TranslatePlan.source(of: "Could we move Thursday's meeting to half past two?", target: "de", fallback: "de")?.code,
                 "en", "English to German: translated, from English")
        c.expect(TranslatePlan.source(of: "¿Podemos mover la reunión del jueves?", target: "en", fallback: "en")?.code, "es",
                 "Spanish read as Spanish")
        c.expect(TranslatePlan.source(of: "", target: "de", fallback: "en")?.code, "en", "nothing to read: the fallback")
    }

    /// 1.2.40: a Translate key of its own, and a modifier held with the
    /// push-to-talk key, each translating one take.
    private func translateKeys(_ c: Checks) {
        print("\nTranslatePlan.asked — the Translate key's language")
        var off = TranslateSettings()
        off.target = "es"
        var french = Tone(target: .category(.email))
        french.writeIn = "fr"
        var never = Tone(target: .category(.code))
        never.writeIn = Tone.writeInOff
        c.expect(TranslatePlan.asked(pro: false, settings: off, tone: nil), nil, "not without Pro")
        c.expect(TranslatePlan.asked(pro: true, settings: off, tone: nil), "es", "Translate every take off: the page's language all the same")
        c.expect(TranslatePlan.asked(pro: true, settings: off, tone: french), "fr", "a tone's own language wins")
        c.expect(TranslatePlan.asked(pro: true, settings: off, tone: never), "es", "Don't translate does not block the key")

        print("\nTranslateSettings.resolve — Translate's modifier")
        let fn = Hotkey.default
        let shift = LatchKey.resolve("shift", for: fn)
        c.expect(TranslateSettings.resolve(nil, hotkey: fn, latch: nil, taken: [.shift, .control]), .option,
                 "beside Rephrase's ⇧ and Command's ⌃: ⌥")
        c.expect(TranslateSettings.resolve("control", hotkey: fn, latch: nil, taken: [.shift, .control]), .option,
                 "a stored one Command uses gives way")
        c.expect(TranslateSettings.resolve("shift", hotkey: fn, latch: nil, taken: []), .shift, "a stored one that fits is kept")
        c.expect(TranslateSettings.resolve(RephraseModifier.off, hotkey: fn, latch: nil, taken: []), nil, "off is off")
        c.expect(TranslateSettings.options(hotkey: fn, latch: shift, taken: [.option, .control]), [],
                 "none left once the latch, Rephrase and Command have one each")
        c.expect(TranslateSettings.resolve(nil, hotkey: fn, latch: shift, taken: [.option, .control]), nil, "so only the key")
        c.expect(TranslateSettings.options(hotkey: Hotkey.named("right-option")!, latch: nil, taken: [.shift]), [.control],
                 "never the push-to-talk key's own modifier")

        print("\nFunctionKeys — the Translate key")
        let rightOption = Hotkey.named("right-option")!, rightControl = Hotkey.named("right-control")!
        let rightCommand = Hotkey.named("right-command")!
        c.expect(FunctionKeys.resolve(rephrase: rightOption, command: rightControl, translate: rightCommand, hotkey: fn, latch: nil),
                 FunctionKeys.Keys(rephrase: rightOption, command: rightControl, translate: rightCommand), "three keys of their own")
        c.expect(FunctionKeys.resolve(rephrase: nil, command: rightControl, translate: Hotkey.named("left-control")!, hotkey: fn, latch: nil).translate,
                 nil, "one clashing with Command's is dropped")
        c.expect(FunctionKeys.resolve(rephrase: rightOption, command: nil, translate: Hotkey.named("left-option")!, hotkey: fn, latch: nil).translate,
                 nil, "and with Rephrase's")
        c.expect(FunctionKeys.conflict(rightCommand, hotkey: fn, latch: nil, other: nil, Hotkey.named("left-command")!) != nil, true,
                 "recording one checks every other key")
        c.expect(FunctionKeys.conflict(rightCommand, hotkey: fn, latch: nil, other: rightOption, rightControl), nil, "a free one is fine")
        c.expect(HotkeyMonitor.starter(keyCode: 54, flags: [.maskCommand], hotkey: fn, rephrase: rightOption, command: rightControl,
                                       translate: rightCommand).1, .translate, "held alone, it begins a Translate take")

        print("\nTranslator — the key, or the modifier, asks for one take")
        let (none, keyed, held, other): (String?, String?, String?, String?) = MainActor.assumeIsolated {
            let translator = Translator()
            translator.begin(pro: true, tone: never, settings: off, warm: false, hotkey: fn, latch: nil, taken: [.shift, .control])
            let none = translator.take()?.target.code
            translator.ask(.translate)
            let keyed = translator.take()?.target.code
            translator.begin(pro: true, tone: nil, settings: off, warm: false, hotkey: fn, latch: nil, taken: [.shift, .control])
            translator.flagsChanged([.maskSecondaryFn, .maskAlternate])
            let held = translator.take()?.target.code
            translator.begin(pro: true, tone: nil, settings: off, warm: false, hotkey: fn, latch: nil, taken: [.shift, .control])
            translator.ask(.rephrase)
            translator.flagsChanged([.maskSecondaryFn, .maskShift])
            return (none, keyed, held, translator.take()?.target.code)
        }
        c.expect(none, nil, "switched off, with a tone that doesn't translate: as spoken")
        c.expect(keyed, "es", "the Translate key translates it all the same")
        c.expect(held, "es", "so does ⌥ held with Fn")
        c.expect(other, nil, "the Rephrase key and ⇧ do not")
    }

    /// 1.2.41: recording a Rephrase, Command or Translate key used to make
    /// it the push-to-talk key too.
    private func recordFunctionKey(_ c: Checks) {
        print("\nMenuBarController.recordHotkey(asHotkey:)")
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-record-\(UUID().uuidString).json")
        let before = ProcessInfo.processInfo.environment["HOLDFN_CONFIG"]
        setenv("HOLDFN_CONFIG", scratch.path, 1)
        defer {
            if let before { setenv("HOLDFN_CONFIG", before, 1) } else { unsetenv("HOLDFN_CONFIG") }
            try? FileManager.default.removeItem(at: scratch)
        }
        let rightCommand = Hotkey.named("right-command")!
        let (kept, heard, taken): (Hotkey, [String], Hotkey) = MainActor.assumeIsolated {
            let menu = MenuBarController(
                settings: .init(hotkey: .default, deviceUID: nil, idleSeconds: 30, alwaysOn: false, modelID: "parakeet-tdt-0.6b"),
                statusBar: nil, storedLicence: { (nil, nil) })
            menu.onRecordHotkey = { done in done(.key(rightCommand)) }
            var heard: [String] = []
            menu.recordHotkey(asHotkey: false) { if case .key(let key) = $0 { heard.append(key.label) } }
            let kept = menu.current.hotkey
            menu.recordHotkey { _ in }
            return (kept, heard, menu.current.hotkey)
        }
        c.expect(kept, Hotkey.default, "a function key recorded leaves the push-to-talk key alone")
        c.expect(heard, [rightCommand.label], "and is handed to the page that stores it")
        c.expect(taken, rightCommand, "recording the push-to-talk key itself still changes it")
    }

    private func omlxChatModels(_ c: Checks) {
        print("\nOMLX.chatModels")
        let status: [[String: Any]] = [
            ["id": "qwen3-8b", "model_type": "llm"], ["id": "Qwen-VL", "model_type": "vlm"], ["id": "GLM-OCR-bf16", "model_type": "vlm"],
            ["id": "parakeet", "model_type": "audio_stt"], ["id": "embed", "model_type": "embedding"], ["id": "odd"],
        ]
        c.expect(OMLX.chatModels(status), ["qwen3-8b", "Qwen-VL"], "text and vision-language models chat; OCR, speech and embeddings don't")
    }

    private func translateRun(_ c: Checks) throws {
        print("\nTranslator.run — with a stand-in model")
        var settings = TranslateSettings()
        settings.on = true
        settings.timeout = 2
        let request = TranslateRequest(target: TranslateLanguage.find("de")!, settings: settings)
        let take = "Please do not send the 4,500 euro invoice to Priya before Monday."
        func run(_ reply: @escaping @Sendable () async throws -> String) throws -> (String, String?) {
            try runBlocking {
                let out = await Translator.run(take, request: request, vocabulary: ["Priya"]) { _, _, _, _, _ in try await reply() }
                return (out.text, out.fallback.map { $0.line() })
            }
        }
        let good = "Bitte schick die Rechnung über 4.500 Euro nicht vor Montag an Priya."
        var out = try run { good }
        c.expect(out.0, good, "a translation that keeps everything is typed")
        c.expect(out.1, nil, "with no note")
        out = try run { "“Bitte schick die Rechnung über 4.500 Euro nicht vor Montag an Priya.”\n" }
        c.expect(out.0, good, "cleaned as Rephrase's replies are")
        out = try run { "Bitte schick die Rechnung über 4.500 Euro vor Montag an Priya." }
        c.expect(out.0, take, "a lost not: typed as spoken")
        c.expect(out.1, "Typed as spoken · the translation lost a “not”", "and the pill says why")
        out = try run { "Bitte schick die Rechnung nicht vor Montag an Priya." }
        c.expect(out.1, "Typed as spoken · the translation dropped 4,500", "a dropped number")
        out = try run {
            try await Task.sleep(for: .seconds(10))
            return good
        }
        c.expect(out.0, take, "too slow: as spoken")
        c.expect(out.1, "Typed as spoken · translating took too long", "said as Translate's, not Rephrase's")
        out = try run { throw RephraseFallback.unavailable("HoldFn’s translation model isn’t downloaded") }
        c.expect(out.1, "Typed as spoken · HoldFn’s translation model isn’t downloaded", "no model: says so")
        out = try run { "   " }
        c.expect(out.1, "Typed as spoken · the model sent nothing back", "an empty reply")
        let german = "Bitte schick die Rechnung nicht vor Montag."
        let same = try runBlocking {
            await Translator.run(german, request: request, vocabulary: []) { _, _, _, _, _ in "never asked" }.text
        }
        c.expect(same, german, "a take already in German is typed as it is, with no model asked")

        print("\nTranslation.reworded")
        c.expect(Translation.reworded(.cancelled).reason, "Translate cancelled", "Esc")
        c.expect(Translation.reworded(.failed("boom")).reason, "couldn’t translate: boom", "a failure")
        c.expect(Translation.reworded(.truncated).reason, "the translation was cut short", "cut short")
        c.expect(Translator.working(TranslateLanguage.find("fr")!), "Translating to French…", "the pill while it works")
    }
}
