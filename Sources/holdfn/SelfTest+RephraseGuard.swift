import Foundation

/// RephraseGuard: the facts it reads in either language, the reformatting
/// it lets through, and every way a rewrite loses or makes up a fact.
extension SelfTest {
    func rephraseGuard(_ c: Checks) {
        let becker = "Also, ich wollte nur kurz sagen, dass, äh, dass wir das Meeting am Donnerstag, also das mit dem Herrn Becker, dass wir das auf halb drei verschieben müssen, weil ich vorher noch einen Arzttermin habe. Und äh ja, das wäre es eigentlich."
        func kept(_ original: String, _ rewrite: String, _ style: RephraseStyle = .rephrase) -> [String] {
            RephraseGuard.kept(original: original, rewrite: rewrite, style: style)
        }

        print("\nRephraseGuard — the facts of a take")
        c.expect(kept(becker, ""), ["Donnerstag", "Becker", "halb drei"], "German: a weekday, a name after Herrn, a time in words, and no nouns")
        c.expect(kept("Hallo Frau Dr. Weber, passt der Termin am 12. März um zwei Uhr dreißig? Das Angebot liegt bei 3.200 Euro.", ""),
                 ["Weber", "12", "März", "zwei Uhr dreißig", "3.200"], "German: past a second title, a date, a time, an amount")
        c.expect(kept("Hi Sarah, Marco's price stays at 12,400 euros until May, and we meet at half past three on Thursday. I think one of us may join.", ""),
                 ["Sarah", "Marco", "12,400", "May", "half past three", "Thursday"],
                 "English: names mid-sentence, an amount, a month, a time; not I, a lone one, or may the verb")
        c.expect(kept("Okay, so the app crashed three times. Next week we fix it.", ""), ["three"], "English: no name at a sentence's start")

        print("\nRephraseGuard — reformatted is kept")
        let same: [(String, String, String)] = [
            ("Wir verschieben auf zwei Uhr dreißig.", "Wir verschieben auf 14:30 Uhr.", "zwei Uhr dreißig as 14:30"),
            ("Wir verschieben auf zwei Uhr dreißig.", "Wir verschieben auf 2:30.", "and as 2:30"),
            (becker, "Ich wollte sagen, dass wir das Meeting am Donnerstag mit Herrn Becker auf 14:30 Uhr verschieben müssen, weil ich vorher einen Arzttermin habe.",
             "halb drei as 14:30"),
            (becker, "Das Meeting am Donnerstag mit Herrn Becker müssen wir auf 2.30 Uhr verschieben.", "and as 2.30"),
            ("Das Paket für 3.200 Euro.", "Das Paket für 3200 €.", "3.200 Euro as 3200 €"),
            ("We pay €3,200 for it.", "We pay 3.200 euros for it.", "€3,200 as 3.200 euros"),
            ("It costs twelve thousand dollars.", "It costs $12,000.", "twelve thousand as 12,000"),
            ("Es kostet 12,000 Dollar.", "Es kostet zwölf tausend Dollar.", "and the other way"),
            ("I need about forty five minutes.", "I need about forty-five minutes.", "forty five as forty-five"),
            ("Das dauert fünfundzwanzig Minuten.", "Das dauert 25 Minuten.", "fünfundzwanzig as 25"),
            ("Bis Montag um 10 Uhr.", "Bis Montag um 10:00 Uhr.", "10 Uhr as 10:00"),
            ("We meet at three o'clock.", "We meet at 3 pm.", "three o'clock as 3"),
            ("Meet at a quarter to four on Thursday.", "Meet at 3:45 on Thu.", "quarter to four as 3:45, Thursday as Thu"),
            ("Treffen um viertel nach drei.", "Treffen um 15:15 Uhr.", "viertel nach drei as 15:15"),
            ("Wir sehen uns am Montagmorgen.", "Wir sehen uns am Montag.", "a weekday in a compound"),
            ("Ich treffe Herrn Becker.", "Ich treffe Herrn Beckers Team.", "a name with a genitive s"),
            ("Hi Tom, could you send me the figures for Q3 by Friday?", "Hi Tom,\n\nCould you send me the figures for Q3 by Friday?\n\nThanks,\n[Name]",
             "an email's placeholder and sign-off"),
            ("Hallo, danke für die Unterlagen.", "Hallo,\n\ndanke für die Unterlagen.\n\nViele Grüße\n[Ihr Name]", "a German one"),
        ]
        for (original, rewrite, label) in same {
            c.expect(kept(original, rewrite), [], label)
        }

        print("\nRephraseGuard — lost or made up is a miss")
        let noTime = "Ich wollte sagen, dass wir das Meeting am Donnerstag mit Herrn Becker verschieben müssen, weil ich vorher einen Arzttermin habe."
        c.expect(kept(becker, noTime), ["halb drei"], "a dropped time")
        c.expect(kept(becker, "Das Meeting am Donnerstag mit Herrn Becker verschieben wir auf drei."), ["halb drei"], "drei alone is not halb drei")
        c.expect(kept(becker, "Das Meeting am Donnerstag mit Herrn Becker verschieben wir auf 15:30."), ["halb drei", "+15:30"], "nor is 15:30")
        c.expect(kept("The price stays at 12,400 euros for the first year.", "The price stays the same for the first year."), ["12,400"],
                 "a dropped amount")
        let noName = "Das Meeting am Donnerstag verschieben wir auf halb drei."
        c.expect(kept(becker, noName), ["Becker"], "a dropped name")
        c.expect(kept(becker, noName, .email), ["Becker"], "from an email too")
        c.expect(kept(becker, noName, .shorter), [], "but shorter may drop a name")
        c.expect(kept(becker, "Das Meeting verschieben wir.", .shorter), ["Donnerstag", "halb drei"], "and never a date or a time")
        c.expect(kept("Let's meet on Thursday.", "Let's meet on Thursday at 10."), ["+10"], "an invented number")
        c.expect(kept("Thanks for the slides.", "Thanks for the slides, Tom."), ["+Tom"], "an invented name")
        c.expect(kept("Hallo, danke für die Unterlagen.", "Sehr geehrter Herr Müller,\n\ndanke für die Unterlagen.\n\n[Name]", .email), ["+Müller"],
                 "an email's made-up surname")
        c.expect(kept("Treffen um fünf nach halb drei.", "Treffen um 14:35.").isEmpty, false, "a form it does not know is a miss")

        print("\nRephraseGuard.verdict")
        let one = RephraseGuard.verdict(original: becker, rewrite: noTime, style: .rephrase)
        c.expect(one?.note, "kept as spoken: the rewrite dropped halb drei", "the note names the first fact lost")
        c.expect(one?.log, "1 fact: dropped number word", "the log, its kind")
        let two = RephraseGuard.verdict(original: becker, rewrite: "Das Meeting am Donnerstag verschieben wir.", style: .rephrase)
        c.expect(two?.log, "2 facts: dropped name, dropped number word", "and the count, never the words")
        c.expect(RephraseGuard.verdict(original: "Let's meet on Thursday.", rewrite: "Let's meet on Thursday at 10.", style: .email)?.note,
                 "kept as spoken: the rewrite added 10", "a made-up fact is named as added")
        c.expect(RephraseGuard.verdict(original: becker, rewrite: becker, style: .rephrase) == nil, true, "nothing lost: typed")
    }

    /// With `--model`: each ramble through Apple's model `runs` times, with
    /// the guard — how often the rewrite is typed, and every one it kept as
    /// spoken, to judge by eye whether it should have been.
    func rephraseGuardLive(_ c: Checks, _ rambles: [(RephraseStyle, String)], runs: Int = 10) {
        print("\nRephraseGuard on Apple's model, \(runs) runs a ramble")
        for (index, (style, ramble)) in rambles.enumerated() {
            var typed = 0, guarded = 0, failed = 0, timeless = 0
            for run in 1...runs {
                let out = (try? runBlocking {
                    await Rephrase.outcome(of: ramble, timeout: 30) { try await AppleRephrase.rewrite(ramble, style: style, warm: nil) }
                }) ?? (ramble, .failed("runBlocking"))
                let shown = out.text.replacingOccurrences(of: "\n", with: " ⏎ ")
                if let fallback = out.fallback {
                    failed += 1
                    print("  [\(index + 1)] \(run): \(fallback.line())")
                } else if let miss = RephraseGuard.verdict(original: ramble, rewrite: out.text, style: style) {
                    guarded += 1
                    print("  [\(index + 1)] \(run): ✋ \(miss.note) · \(miss.log)\n      \(shown)")
                } else {
                    typed += 1
                    print("  [\(index + 1)] \(run): typed · \(shown)")
                    if ramble.contains("halb drei"), out.text.range(of: #"halb drei|\b(14|2)[:.]30\b"#, options: .regularExpression) == nil {
                        timeless += 1
                    }
                }
            }
            print("  [\(index + 1) · \(style.rawValue)] typed \(typed), kept as spoken by the guard \(guarded), other fallbacks \(failed)")
            if ramble.contains("halb drei") {
                c.expect(timeless, 0, "no rewrite of the halb drei ramble was typed without its time")
            }
        }
    }
}
