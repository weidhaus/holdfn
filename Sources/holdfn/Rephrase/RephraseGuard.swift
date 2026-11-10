import Foundation

/// The facts a rewrite may not lose: every number, time and date in the take,
/// and every name, unless it asked for `.shorter`. Nor may it make up a number,
/// a date or a name, or say a number more or fewer times than the take did. Apple's ~3B model drops "auf halb drei" from a German ramble
/// about half the time, whatever the prompt says, and an email typed with its
/// time gone is worse than the take as spoken. Pure.
///
/// A fact the rewrite only reformatted is kept: "halb drei" as "14:30",
/// "3.200 Euro" as "3200 €", "twelve thousand" as "12,000". A form this does
/// not know counts as lost, so what goes is the polish, never a fact.
enum RephraseGuard {
    /// What kind of fact, for the log, which never sees the words.
    enum Kind: String { case number, numberWord = "number word", date, name }

    /// The facts of `original` that `rewrite` lost, in order, then any number,
    /// date or name it made up, as "+…". Empty: the rewrite may be typed.
    static func kept(original: String, rewrite: String, style: RephraseStyle) -> [String] {
        misses(original, rewrite, style).map { ($0.added ? "+" : "") + $0.fact.shown }
    }

    /// The pill's note, and a line for the log that names kinds and a count,
    /// never the words; nil when the rewrite may be typed.
    static func verdict(original: String, rewrite: String, style: RephraseStyle) -> (note: String, log: String)? {
        let found = misses(original, rewrite, style)
        guard let first = found.first else { return nil }
        let note = "the rewrite \(first.added ? "added" : "dropped") \(first.fact.shown)"
        let kinds = found.map { "\($0.added ? "added" : "dropped") \($0.fact.kind.rawValue)" }
        return (note, "\(found.count) fact\(found.count == 1 ? "" : "s"): " + kinds.joined(separator: ", "))
    }

    private static func misses(_ original: String, _ rewrite: String, _ style: RephraseStyle) -> [(fact: Fact, added: Bool)] {
        let german = isGerman(original)
        let before = read(original, german: german), after = read(rewrite, german: german)
        let dropped = before.facts.filter { (style != .shorter || $0.kind != .name) && !after.has($0, as: before) }
        // "by tomorrow" as "by Friday", "a few people" as "three people".
        let added = after.facts.filter { !before.has($0, as: after) }
        return dropped.map { ($0, false) } + added.map { ($0, true) }
    }

    /// One fact, and what keeps it: one of its `keys` — digit sequences
    /// ("1430") or a weekday or month ("d3") — or one of its `phrases`, the
    /// words in a row.
    private struct Fact: Equatable {
        let kind: Kind
        /// As the text wrote it, for the pill.
        let shown: String
        var keys: Set<String> = []
        var phrases: [String] = []
    }

    /// A text's facts, and everything that could keep another's.
    private struct Reading {
        var facts: [Fact] = []
        var keys: Set<String> = []
        /// How many times each number was said, every time (`said`), and
        /// with a speaker's restart once (`counts`): "3 apples and 3 pears"
        /// is two threes either way, "at 3, 3 pm" said two and counts one.
        var said: [String: Int] = [:]
        var counts: [String: Int] = [:]
        /// A time's readings, as many times as one was said: "drei Uhr" is
        /// 3 and 15, "halb drei" 230 and 1430. In neither tally above.
        var clock: [String: Int] = [:]
        /// Every word, folded, between single spaces.
        var line = " "

        /// This text keeps `fact` of `other`: its words, or a key — and a
        /// number with one reading, kept by its key, as many times as
        /// `other` counts it. So a rewrite may say a restart once, and never
        /// one of two threes said for two things. A time this says and
        /// `other` does not may be one of them restated: "um drei Uhr mit 3
        /// Kollegen" as "um 15:00 Uhr mit drei Kollegen".
        func has(_ fact: Fact, as other: Reading) -> Bool {
            let keyed = !fact.keys.isDisjoint(with: keys)
            guard keyed || fact.phrases.contains(where: { line.contains(" \($0) ") }) else { return false }
            guard keyed, fact.kind == .number || fact.kind == .numberWord, fact.keys.count == 1, let key = fact.keys.first else { return true }
            let restated = max(0, clock[key, default: 0] - other.clock[key, default: 0])
            return said[key, default: 0] + restated >= other.counts[key, default: 0]
        }
    }

    /// One number said, words `from` through `to`, and what it reads as.
    private struct Said {
        let from: Int, to: Int
        let keys: Set<String>
    }

    private static func read(_ text: String, german: Bool) -> Reading {
        let words = words(text)
        var out = Reading(line: " " + words.map(\.text).joined(separator: " ") + " ")
        var spoken: [Said] = []
        var i = 0
        while i < words.count {
            let word = words[i]
            let run = run(from: i, in: words)
            var fact: Fact?
            if run.count > 1 || (run.count == 1 && Int(run[0]) == nil) {
                // A run too big for a number is no fact (`cardinal`).
                let keys = readings(run)
                if let keys, !keys.isEmpty { spoken.append(Said(from: i, to: i + run.count - 1, keys: keys)) }
                // "one" alone is a pronoun as often as a number.
                if let keys, run != ["one"], run.contains(where: { value($0) != nil }) {
                    let shown = words[i..<i + run.count].map(\.shown).joined(separator: " ")
                    // "0176 12 34 56" is digits, as "0176123456" is.
                    let kind: Kind = run.allSatisfy { Int($0) != nil } ? .number : .numberWord
                    fact = Fact(kind: kind, shown: shown, keys: keys, phrases: [run.joined(separator: " ")])
                }
                i += run.count
            } else {
                if word.text.contains(where: isDigit) {
                    fact = Fact(kind: .number, shown: word.shown, keys: [key(word.text)])
                    spoken.append(Said(from: i, to: i, keys: [key(word.text)]))
                } else if let date = date(word) {
                    fact = Fact(kind: .date, shown: word.shown, keys: ["d\(date)"])
                    out.keys.insert("d\(date)")
                } else if isName(i, in: words, german: german) {
                    let name = word.text
                    fact = Fact(kind: .name, shown: word.shown, phrases: [name, name + "s"] + (name.hasSuffix("s") ? [String(name.dropLast())] : []))
                }
                i += 1
            }
            if let fact, !out.facts.contains(fact) { out.facts.append(fact) }
        }
        tally(spoken, in: words, into: &out)
        return out
    }

    /// Each number into `said`, and into `counts` unless it is a speaker
    /// starting over: the same number at once — "at 3, 3 pm", "um 3, 3
    /// Uhr" — unless the first is a label, "Zimmer 3, 3 Personen"; or a
    /// word or two on, after a pause, between the same words — "We have 3,
    /// we have 3 options", "3.200 Euro, also 3.200 Euro netto". A time with
    /// two readings goes into `clock`.
    private static func tally(_ spoken: [Said], in words: [Word], into out: inout Reading) {
        func text(_ i: Int) -> String? { words.indices.contains(i) ? words[i].text : nil }
        for (n, one) in spoken.enumerated() {
            out.keys.formUnion(one.keys)
            guard one.keys.count == 1, let key = one.keys.first else {
                for key in one.keys { out.clock[key, default: 0] += 1 }
                continue
            }
            out.said[key, default: 0] += 1
            let next = spoken.indices.contains(n + 1) ? spoken[n + 1] : nil
            let restarts = next.map { $0.from == one.to + 1 && lead($0, in: words) == key && !isLabel(one.from - 1, in: words) } ?? false
            let again = spoken[..<n].last(where: { $0.keys == one.keys }).map { last in
                (2...3).contains(one.from - last.to) && words[last.to..<one.from].contains(where: \.pause)
                    && (text(last.from - 1) == text(one.from - 1) || text(last.to + 1) == text(one.to + 1))
            } ?? false
            if !restarts && !again { out.counts[key, default: 0] += 1 }
        }
    }

    /// The number a said one starts with: its own, or its first word's.
    private static func lead(_ said: Said, in words: [Word]) -> String? {
        said.keys.count == 1 ? said.keys.first : value(words[said.from].text).map(String.init)
    }

    /// "Zimmer 3", "Room 3": a number after a capitalised word mid-sentence
    /// is its label, and the same number right after it a second fact.
    private static func isLabel(_ i: Int, in words: [Word]) -> Bool {
        guard words.indices.contains(i) else { return false }
        let word = words[i]
        return !word.initial && !word.pause && word.shown.first?.isUppercase == true && value(word.text) == nil && date(word) == nil
    }

    // MARK: - Words

    /// One word: folded (`text`), as written less the punctuation at its
    /// edges and any possessive 's (`shown`), whether it starts a sentence or
    /// a line, whether punctuation follows it, and whether it is a number
    /// word that says none (`idioms`).
    private struct Word {
        let text: String
        let shown: String
        let initial: Bool
        let pause: Bool
        var plain = false
    }

    private static let edges = CharacterSet.punctuationCharacters.union(.symbols)

    private static func words(_ text: String) -> [Word] {
        var out: [Word] = []
        var placeholder = false
        for line in text.split(whereSeparator: \.isNewline) {
            var initial = true
            for raw in line.split(whereSeparator: \.isWhitespace) {
                // "[Name]", "[Ihr Name]": the email's placeholder, no word of the speaker's.
                if raw.contains("[") { placeholder = true }
                defer { if raw.contains("]") { placeholder = false } }
                guard !placeholder else { continue }
                var shown = raw.replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: edges)
                if shown.lowercased().hasSuffix("'s") { shown.removeLast(2) }
                guard !shown.isEmpty else { continue }
                let text = shown.lowercased()
                out.append(Word(text: text, shown: shown, initial: initial, pause: raw.last?.isPunctuation ?? false))
                initial = ".!?:…".contains(raw.last ?? " ") && !titles.contains(text)
            }
        }
        for i in out.indices {
            // The noun, attention: "in Acht nehmen", "gib Acht". The number is "acht".
            if out[i].shown == "Acht", !out[i].initial { out[i].plain = true }
            for idiom in idioms where out[i...].prefix(idiom.count).map(\.text) == idiom {
                for j in i..<i + idiom.count where numbers[out[j].text] != nil { out[j].plain = true }
            }
        }
        return out
    }

    /// Number words that say no number. ponytail: a list; add an idiom
    /// when one trips the guard.
    private static let idioms: [[String]] = [
        ["außer", "acht"], ["unter", "vier", "augen"], ["vier", "wänden"], ["tausend", "dank"], ["fünf", "gerade", "sein"],
        ["um", "drei", "ecken"], ["keine", "zehn", "pferde"],
    ]

    private static func isDigit(_ c: Character) -> Bool { c.isASCII && c.isNumber }

    /// A number's digits, so "12.400", "12,400" and "€12400" are one, and
    /// "10:00" or "3.200,00" lose the zeros that say nothing: "10", "3200".
    private static func key(_ word: String) -> String {
        let core = word.replacingOccurrences(of: #"[.,:]00(?!\d)"#, with: "", options: .regularExpression)
        let digits = core.filter(isDigit).drop { $0 == "0" }
        return digits.isEmpty ? "0" : String(digits)
    }

    /// Mostly English that would be read as German: the take's language, for names.
    private static func isGerman(_ text: String) -> Bool {
        let words = text.lowercased().split { !$0.isLetter }
        return words.filter(germanMarks.contains).count > words.filter(englishMarks.contains).count
    }

    private static let germanMarks: Set<Substring> = [
        "der", "die", "das", "und", "ich", "wir", "nicht", "ist", "dass", "mit", "sie", "ein", "eine", "zu", "auf",
        "für", "den", "dem", "noch", "auch", "aber", "bitte", "ja",
    ]
    private static let englishMarks: Set<Substring> = [
        "the", "and", "i", "we", "not", "is", "that", "with", "you", "it", "a", "to", "on", "for", "of", "but",
        "please", "just",
    ]

    // MARK: - Numbers and times

    private static let numbers: [String: Int] = {
        let german = ["null", "eins", "zwei", "drei", "vier", "fünf", "sechs", "sieben", "acht", "neun", "zehn", "elf", "zwölf",
                      "dreizehn", "vierzehn", "fünfzehn", "sechzehn", "siebzehn", "achtzehn", "neunzehn"]
        let english = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
                       "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
        var map = [
            "zwo": 2, "zwanzig": 20, "dreißig": 30, "vierzig": 40, "fünfzig": 50, "sechzig": 60, "siebzig": 70, "achtzig": 80,
            "neunzig": 90, "hundert": 100, "tausend": 1_000, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60,
            "seventy": 70, "eighty": 80, "ninety": 90, "hundred": 100, "thousand": 1_000,
        ]
        for (n, word) in german.enumerated() { map[word] = n }
        for (n, word) in english.enumerated() { map[word] = n }
        return map
    }()

    /// Words that make a number a time, and are nothing without one.
    private static let modifiers: Set<String> = ["halb", "viertel", "dreiviertel", "uhr", "half", "quarter", "o'clock"]
    /// "viertel nach drei", "quarter to four".
    private static let links: Set<String> = ["nach", "vor", "past", "to"]

    private static func value(_ word: String) -> Int? {
        if let value = numbers[word] ?? Int(word) { return value }
        // "forty-five", "fünfundzwanzig".
        for mark in ["-", "und"] {
            let parts = word.components(separatedBy: mark).map { numbers[$0 == "ein" ? "eins" : $0] }
            if parts.count == 2, let one = parts[0], let other = parts[1] { return one + other }
        }
        return nil
    }

    /// The folded words of a run of number and time words from `start` — "halb
    /// drei", "zwei Uhr dreißig", "twelve thousand", "3 Uhr" — up to a comma or
    /// a sentence's end; empty when `start` begins none. A link joins only
    /// after a word, so "10 to 12" stays two numbers.
    private static func run(from start: Int, in words: [Word]) -> [String] {
        var run: [String] = []
        func number(_ i: Int) -> Bool { words.indices.contains(i) && !words[i].plain && value(words[i].text) != nil }
        for i in start..<words.count {
            let word = words[i].text
            let joins = number(i) || modifiers.contains(word)
                || (links.contains(word) && run.last.map { Int($0) == nil } == true && number(i + 1))
            guard joins, i == start || !words[i].initial else { break }
            run.append(word)
            if words[i].pause { break }
        }
        return run
    }

    /// The digit forms a run may come back as: "halb drei" is 2:30 or 14:30,
    /// "twelve thousand" 12000, digits alone their digits in a row — "0176
    /// 12 34 56" is 176123456, never their sum. A few common forms, no more.
    /// nil when words add up past what a number holds.
    private static func readings(_ run: [String]) -> Set<String>? {
        let values = run.compactMap(value)
        guard let first = values.first, let last = values.last else { return [] }
        if let link = run.firstIndex(where: links.contains) {
            guard let minutes = ["viertel": 15, "quarter": 15, "half": 30][run[0]] ?? cardinal(run[..<link].compactMap(value))
            else { return nil }
            return ["nach", "past"].contains(run[link]) ? clock(last, minutes) : clock(last - 1, 60 - minutes)
        }
        switch run[0] {
        case "halb": return clock(last - 1, 30)
        case "viertel": return clock(last - 1, 15)  // "viertel drei", as said in the east
        case "dreiviertel": return clock(last - 1, 45)
        case "half": return clock(last, 30)  // "half three", British
        default: break
        }
        if let mark = run.firstIndex(where: { $0 == "uhr" || $0 == "o'clock" }) {
            return cardinal(run[(mark + 1)...].compactMap(value)).map { clock(first, $0) }
        }
        guard let whole = run.allSatisfy({ Int($0) != nil }) ? key(run.joined()) : cardinal(values).map(String.init) else { return nil }
        var forms: Set = [whole]
        if values.count == 2, first <= 12, (10..<60).contains(last) { forms.formUnion(clock(first, last)) }  // "two thirty"
        return forms
    }

    /// "zwölf tausend" 12000, "twenty two" 22. nil past Int's range: ten
    /// "hundred"s in a row, a speech model repeating itself, or two
    /// nineteen-digit numbers side by side, used to trap.
    private static func cardinal(_ values: [Int]) -> Int? {
        var total = 0, current = 0, over = false
        for value in values {
            switch value {
            case 100: (current, over) = max(current, 1).multipliedReportingOverflow(by: 100)
            case 1_000:
                let (thousands, past) = max(current, 1).multipliedReportingOverflow(by: 1_000)
                (total, over) = total.addingReportingOverflow(thousands)
                over = over || past
                current = 0
            default: (current, over) = current.addingReportingOverflow(value)
            }
            if over { return nil }
        }
        let (sum, past) = total.addingReportingOverflow(current)
        return past ? nil : sum
    }

    /// An hour and minute as `key` reads a time, twelve-hour and
    /// twenty-four-hour: 14:30 is "230" and "1430", 3:00 "3" and "15".
    private static func clock(_ hour: Int, _ minute: Int) -> Set<String> {
        guard (0..<24).contains(hour), (0..<60).contains(minute) else { return [] }
        let tail = minute == 0 ? "" : String(format: "%02d", minute)
        let twelve = (hour + 11) % 12 + 1
        return Set([twelve, twelve + 12].filter { $0 < 24 }.map { "\($0)\(tail)" })
    }

    // MARK: - Dates and names

    /// Weekdays then months, German and English, with abbreviations; the
    /// index is the key. Not "Mo", "Di", "Do", "So": those are words too.
    private static let dates: [String: Int] = {
        let all = [
            ["monday", "mon", "montag"], ["tuesday", "tue", "tues", "dienstag"], ["wednesday", "wed", "mittwoch"],
            ["thursday", "thu", "thur", "thurs", "donnerstag"], ["friday", "fri", "freitag"],
            ["saturday", "sat", "samstag", "sonnabend"], ["sunday", "sun", "sonntag"],
            ["january", "jan", "januar", "jänner"], ["february", "feb", "februar"], ["march", "mar", "märz", "mär"],
            ["april", "apr"], ["may", "mai"], ["june", "jun", "juni"], ["july", "jul", "juli"], ["august", "aug"],
            ["september", "sep", "sept"], ["october", "oct", "oktober", "okt"], ["november", "nov"],
            ["december", "dec", "dezember", "dez"],
        ]
        var map: [String: Int] = [:]
        for (id, names) in all.enumerated() { for name in names { map[name] = id } }
        return map
    }()

    /// Words that start as a date does and say none.
    private static let notDates = [
        "montage", "montagsmaler", "sonntagsbraten", "sonntagsfahrer", "sonntagsfrage", "sonntagskind", "sonntagskleid",
        "sonntagsrede", "oktoberfest", "augusta", "augustin", "augustus",
    ]

    /// Dates that are ordinary words too: only capitalised, mid-sentence.
    private static let ambiguous: Set<String> = ["may", "march", "mar", "sat", "sun", "wed", "jan"]

    private static func date(_ word: Word) -> Int? {
        if ambiguous.contains(word.text), word.initial || word.shown.first?.isUppercase != true { return nil }
        if let id = dates[word.text] { return id }
        // "Donnerstagsmeeting", "Montagmorgen", "Fridays"; not "Montage".
        guard !notDates.contains(where: { word.text.hasPrefix($0) }) else { return nil }
        return dates.first { $0.key.count >= 6 && word.text.hasPrefix($0.key) }?.value
    }

    private static let titles: Set<String> = ["herr", "herrn", "frau", "mr", "mrs", "ms", "dr"]
    /// Capitalised mid-sentence in English, and no name.
    private static let notNames: Set<String> = ["ok", "okay", "regards", "wishes", "thanks", "cheers"]

    /// A capitalised word after a title — "Herrn Becker", "Frau Dr. Weber" —
    /// and in English any capitalised word mid-sentence but "I". Not in
    /// German otherwise, where every noun is capitalised.
    private static func isName(_ i: Int, in words: [Word], german: Bool) -> Bool {
        let word = words[i]
        guard word.shown.first?.isUppercase == true, !titles.contains(word.text) else { return false }
        if i > 0, titles.contains(words[i - 1].text) { return true }
        return !german && !word.initial && word.text != "i" && !word.text.hasPrefix("i'") && !notNames.contains(word.text)
    }
}
