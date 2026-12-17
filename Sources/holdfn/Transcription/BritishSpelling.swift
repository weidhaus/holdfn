import Foundation
import NaturalLanguage

/// American spellings the model writes, typed the British way: colour,
/// organise, centre, travelled. A word list and two suffix rules, no model,
/// so the same word comes out the same way on every take.
///
/// -ize becomes -ise, the common British form rather than Oxford's -ize.
/// Words whose British spelling depends on what they mean are left alone
/// (program, check, tire, meter, draft, story, curb, dialog), except
/// "license" and "practice", which change only where the words around them
/// make the noun or the verb plain. A capitalised word inside a sentence is
/// taken for a name (Labor Day, Center Parcs) and left alone, and so is a
/// word joined to code or an address (`text-color` is not, `color.css` is).
enum BritishSpelling {
    /// For a take: `convert`, when the text reads as English. German has
    /// its own Labor, Theater and Humor, and Spanish its color.
    static func forTake(_ text: String, keeping: [String]) -> String {
        isEnglish(text) ? convert(text, keeping: keeping) : text
    }

    /// English, or too short to tell. A word or two is guessed with a lean
    /// to English, since "color" alone reads as Spanish and "Theater" as
    /// Dutch; a sentence is read as it is, or the lean would make Spanish
    /// English too.
    static func isEnglish(_ text: String) -> Bool {
        let recognizer = NLLanguageRecognizer()
        if wordPattern.numberOfMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) <= 2 {
            recognizer.languageHints = [.english: 0.7, .german: 0.15]
        }
        recognizer.processString(text)
        guard let found = recognizer.dominantLanguage, found != .undetermined else { return true }
        return found == .english
    }

    /// On unless switched off, for a Mac whose first language is a
    /// British-spelling English; off for every other Mac until switched on.
    static var defaultOn: Bool {
        guard let first = Locale.preferredLanguages.first else { return false }
        return ["en-GB", "en-IE", "en-AU", "en-NZ"].contains { first.hasPrefix($0) }
    }

    /// `text` respelled, except inside any of `keeping` — the Vocabulary's
    /// spellings and the snippets' text, matched ignoring case. Pure.
    static func convert(_ text: String, keeping: [String] = []) -> String {
        let ns = text as NSString
        let tokens = wordPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range)
        guard !tokens.isEmpty else { return text }
        let kept = protectedRanges(in: ns, keeping: keeping)
        var out = ""
        var cursor = 0
        for (index, range) in tokens.enumerated() {
            let word = ns.substring(with: range)
            guard
                !kept.contains(where: { NSIntersectionRange($0, range).length > 0 }),
                !joinedToCode(range, in: ns),
                let shape = Shape(word),
                shape != .capitalised || startsSentence(range, in: ns),
                let british = respell(
                    word.lowercased(),
                    before: index > 0 ? neighbour(tokens[index - 1], of: range, in: ns, before: true) : nil,
                    after: index + 1 < tokens.count ? neighbour(tokens[index + 1], of: range, in: ns, before: false) : nil)
            else { continue }
            out += ns.substring(with: NSRange(location: cursor, length: range.location - cursor))
            out += shape.apply(to: british)
            cursor = range.location + range.length
        }
        guard cursor > 0 else { return text }
        return out + ns.substring(from: cursor)
    }

    /// The British spelling of one lower-case word, or nil when it has none
    /// or keeps its own. `before`/`after`: the next words, lower-case, when
    /// only spaces separate them. Pure.
    static func respell(_ word: String, before: String? = nil, after: String? = nil) -> String? {
        if let fixed = table[word] { return fixed }
        switch word {
        case "license", "licenses":
            let noun = before.map(nounBefore.contains) ?? false || after.map(nounAfter.contains) ?? false
            return noun ? "licence" + word.dropFirst(7) : nil
        case "practice":
            return before.map(verbBefore.contains) ?? false ? "practise" : nil
        case "practices":
            return before.map(thirdPerson.contains) ?? false ? "practises" : nil
        default:
            return suffixed(word)
        }
    }

    /// -ize, -yze and their forms; never size, seize, prize and the like,
    /// where "ize" is no suffix.
    private static func suffixed(_ word: String) -> String? {
        for (us, uk) in [("iz", "is"), ("yz", "ys")] {
            for ending in suffixes where word.hasSuffix(us + ending) {
                let stem = word.dropLast(us.count + ending.count)
                guard stem.count >= 2 else { return nil }
                if us == "iz", notSuffix.contains(stem + "ize") { return nil }
                return stem + uk + ending
            }
        }
        return nil
    }

    private static let suffixes = [
        "e", "es", "ed", "ing", "er", "ers", "ation", "ations", "ational", "able", "ability",
    ]

    /// Words that end in "ize" without the suffix: British spells them so too.
    private static let notSuffix: Set<String> = [
        "size", "resize", "downsize", "upsize", "oversize", "undersize", "outsize", "supersize",
        "midsize", "lifesize", "seize", "prize", "capsize", "maize", "baize", "assize", "belize",
    ]

    // MARK: - Context

    private static let determiners: Set<String> = [
        "a", "an", "the", "my", "your", "our", "his", "her", "their", "its", "this", "that", "these",
        "those", "no", "any", "each", "every", "own", "one", "two", "s",
    ]
    /// Before "license": the noun.
    private static let nounBefore = determiners.union([
        "driving", "drivers", "pro", "software", "valid", "new", "free", "full", "commercial", "music",
        "liquor", "marriage", "poetic", "single", "team", "business", "user", "personal", "lifetime",
        "source", "mit", "gpl", "apache", "bsd", "paid", "trial", "fishing", "pilot", "export",
    ])
    /// After "license": the noun.
    private static let nounAfter: Set<String> = [
        "key", "keys", "plate", "plates", "fee", "fees", "file", "files", "number", "holder", "holders",
        "agreement", "agreements", "terms", "server",
    ]
    /// Before "practice": the verb.
    private static let verbBefore: Set<String> = [
        "to", "i", "we", "you", "they", "will", "would", "should", "must", "can", "could", "might", "may",
        "shall", "t", "never", "always", "often", "also", "still", "and", "let",
    ]
    /// Before "practices": the verb.
    private static let thirdPerson: Set<String> = [
        "he", "she", "it", "who", "never", "always", "often", "also", "still",
    ]

    // MARK: - The words

    /// US to British, lower-case, every form written out.
    static let table: [String: String] = {
        var table: [String: String] = [:]
        // -or to -our. Only these endings: humorous, vigorous, laborious,
        // honorary and glamorous are British spellings too.
        let our = [
            "color", "favor", "behavior", "honor", "labor", "neighbor", "humor", "flavor", "harbor",
            "rumor", "vapor", "odor", "valor", "vigor", "rigor", "armor", "endeavor", "fervor", "parlor",
            "tumor", "splendor", "candor", "clamor", "ardor", "savior", "demeanor", "savor", "arbor",
        ]
        let endings = [
            "", "s", "ed", "ing", "ful", "fully", "less", "able", "ably", "al", "ally", "er", "ers", "ite",
            "ites", "y", "hood", "hoods", "ly", "ist", "ists", "way", "ways",
        ]
        for base in our {
            let uk = base.dropLast(2) + "our"
            for ending in endings { table[base + ending] = uk + ending }
        }
        for (us, uk) in pairs { table[us] = uk }
        return table
    }()

    private static let pairs: [(String, String)] = [
        // -er to -re
        ("center", "centre"), ("centers", "centres"), ("centered", "centred"), ("centering", "centring"),
        ("centerpiece", "centrepiece"), ("centerpieces", "centrepieces"), ("centerline", "centreline"),
        ("epicenter", "epicentre"), ("epicenters", "epicentres"),
        ("theater", "theatre"), ("theaters", "theatres"), ("theatergoer", "theatregoer"),
        ("fiber", "fibre"), ("fibers", "fibres"), ("fiberglass", "fibreglass"),
        ("liter", "litre"), ("liters", "litres"), ("milliliter", "millilitre"), ("milliliters", "millilitres"),
        ("kilometer", "kilometre"), ("kilometers", "kilometres"), ("centimeter", "centimetre"),
        ("centimeters", "centimetres"), ("millimeter", "millimetre"), ("millimeters", "millimetres"),
        ("nanometer", "nanometre"), ("nanometers", "nanometres"),
        ("caliber", "calibre"), ("calibers", "calibres"), ("saber", "sabre"), ("sabers", "sabres"),
        ("somber", "sombre"), ("somberly", "sombrely"), ("specter", "spectre"), ("specters", "spectres"),
        ("luster", "lustre"), ("meager", "meagre"), ("ocher", "ochre"), ("sepulcher", "sepulchre"),
        ("maneuver", "manoeuvre"), ("maneuvers", "manoeuvres"), ("maneuvered", "manoeuvred"),
        ("maneuvering", "manoeuvring"), ("maneuverable", "manoeuvrable"),
        // -ense to -ence
        ("defense", "defence"), ("defenses", "defences"), ("defenseless", "defenceless"),
        ("offense", "offence"), ("offenses", "offences"), ("pretense", "pretence"), ("pretenses", "pretences"),
        // -og to -ogue (not dialog: British software writes it so too)
        ("catalog", "catalogue"), ("catalogs", "catalogues"), ("cataloged", "catalogued"),
        ("cataloging", "cataloguing"), ("analog", "analogue"), ("analogs", "analogues"),
        ("monolog", "monologue"), ("epilog", "epilogue"), ("prolog", "prologue"), ("travelog", "travelogue"),
        // one l to two
        ("traveled", "travelled"), ("traveling", "travelling"), ("traveler", "traveller"), ("travelers", "travellers"),
        ("canceled", "cancelled"), ("canceling", "cancelling"),
        ("labeled", "labelled"), ("labeling", "labelling"),
        ("modeled", "modelled"), ("modeling", "modelling"), ("modeler", "modeller"), ("modelers", "modellers"),
        ("fueled", "fuelled"), ("fueling", "fuelling"),
        ("leveled", "levelled"), ("leveling", "levelling"),
        ("signaled", "signalled"), ("signaling", "signalling"),
        ("totaled", "totalled"), ("totaling", "totalling"),
        ("marveled", "marvelled"), ("marveling", "marvelling"), ("marvelous", "marvellous"), ("marvelously", "marvellously"),
        ("counseled", "counselled"), ("counseling", "counselling"), ("counselor", "counsellor"), ("counselors", "counsellors"),
        ("quarreled", "quarrelled"), ("quarreling", "quarrelling"),
        ("jeweler", "jeweller"), ("jewelers", "jewellers"), ("jewelry", "jewellery"),
        ("woolen", "woollen"), ("woolens", "woollens"),
        ("dueled", "duelled"), ("dueling", "duelling"),
        ("equaled", "equalled"), ("equaling", "equalling"),
        ("tunneled", "tunnelled"), ("tunneling", "tunnelling"),
        ("channeled", "channelled"), ("channeling", "channelling"),
        ("paneled", "panelled"), ("paneling", "panelling"), ("panelist", "panellist"), ("panelists", "panellists"),
        ("dialed", "dialled"), ("dialing", "dialling"),
        ("shoveled", "shovelled"), ("shoveling", "shovelling"),
        ("swiveled", "swivelled"), ("swiveling", "swivelling"),
        ("groveled", "grovelled"), ("groveling", "grovelling"),
        ("rivaled", "rivalled"), ("rivaling", "rivalling"),
        ("spiraled", "spiralled"), ("spiraling", "spiralling"),
        ("pedaled", "pedalled"), ("pedaling", "pedalling"),
        ("initialed", "initialled"), ("initialing", "initialling"),
        ("snorkeling", "snorkelling"), ("enameled", "enamelled"), ("libeled", "libelled"),
        ("tranquility", "tranquillity"),
        ("worshiped", "worshipped"), ("worshiping", "worshipping"), ("worshiper", "worshipper"),
        // two l to one
        ("fulfill", "fulfil"), ("fulfills", "fulfils"), ("fulfillment", "fulfilment"),
        ("enroll", "enrol"), ("enrolls", "enrols"), ("enrollment", "enrolment"), ("enrollments", "enrolments"),
        ("installment", "instalment"), ("installments", "instalments"),
        ("skillful", "skilful"), ("skillfully", "skilfully"), ("willful", "wilful"), ("willfully", "wilfully"),
        ("distill", "distil"), ("distills", "distils"), ("instill", "instil"), ("instills", "instils"),
        ("appall", "appal"), ("appalls", "appals"),
        // ae and oe
        ("pediatric", "paediatric"), ("pediatrics", "paediatrics"), ("pediatrician", "paediatrician"),
        ("anemia", "anaemia"), ("anemic", "anaemic"), ("anesthesia", "anaesthesia"),
        ("anesthetic", "anaesthetic"), ("anesthetist", "anaesthetist"), ("hemorrhage", "haemorrhage"),
        ("leukemia", "leukaemia"), ("diarrhea", "diarrhoea"), ("estrogen", "oestrogen"),
        ("esophagus", "oesophagus"), ("fetus", "foetus"), ("orthopedic", "orthopaedic"),
        ("archeology", "archaeology"), ("archeologist", "archaeologist"),
        // and the rest
        ("practiced", "practised"), ("practicing", "practising"),
        ("gray", "grey"), ("grays", "greys"), ("grayish", "greyish"),
        ("aluminum", "aluminium"),
        ("mold", "mould"), ("molds", "moulds"), ("molded", "moulded"), ("molding", "moulding"), ("moldy", "mouldy"),
        ("smolder", "smoulder"), ("smoldering", "smouldering"), ("molt", "moult"),
        ("plow", "plough"), ("plows", "ploughs"), ("plowed", "ploughed"), ("plowing", "ploughing"),
        ("pajamas", "pyjamas"), ("mustache", "moustache"), ("mustaches", "moustaches"),
        ("cozy", "cosy"), ("cozier", "cosier"), ("coziest", "cosiest"), ("coziness", "cosiness"),
        ("aging", "ageing"), ("acknowledgment", "acknowledgement"), ("acknowledgments", "acknowledgements"),
        ("skeptic", "sceptic"), ("skeptics", "sceptics"), ("skeptical", "sceptical"),
        ("skeptically", "sceptically"), ("skepticism", "scepticism"),
        ("omelet", "omelette"), ("omelets", "omelettes"), ("behoove", "behove"), ("furor", "furore"),
    ]

    // MARK: - Reading the text

    private static let wordPattern = try! NSRegularExpression(pattern: "\\p{L}+")

    /// How a word is written, so its respelling is written the same way.
    private enum Shape {
        case lower, capitalised, upper

        /// nil for mixed case (iPhone, macOS): a name, left alone.
        init?(_ word: String) {
            if word == word.lowercased() {
                self = .lower
            } else if word.count > 1, word == word.uppercased() {
                self = .upper
            } else if word.first?.isUppercase == true, word.dropFirst() == word.dropFirst().lowercased() {
                self = .capitalised
            } else {
                return nil
            }
        }

        func apply(to word: String) -> String {
            switch self {
            case .lower: return word
            case .upper: return word.uppercased()
            case .capitalised: return word.prefix(1).uppercased() + word.dropFirst()
            }
        }
    }

    /// The first word of the text, or of a sentence, line or list item.
    private static func startsSentence(_ range: NSRange, in ns: NSString) -> Bool {
        var i = range.location - 1
        let skip = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'“‘([«„"))
        while i >= 0, let scalar = UnicodeScalar(ns.character(at: i)), skip.contains(scalar) { i -= 1 }
        guard i >= 0, let scalar = UnicodeScalar(ns.character(at: i)) else { return true }
        return CharacterSet(charactersIn: ".!?:;\n\r•–—-*").contains(scalar)
    }

    /// Part of a file name, address, identifier or code: `color.css`,
    /// `user@colorful.io`, `#center`, `my_color`, `color2`.
    private static func joinedToCode(_ range: NSRange, in ns: NSString) -> Bool {
        let glue = CharacterSet(charactersIn: "_/\\@#=`<>{}[]$%^&|~+")
        let dots = CharacterSet(charactersIn: ".:")
        func at(_ i: Int) -> UnicodeScalar? {
            i >= 0 && i < ns.length ? UnicodeScalar(ns.character(at: i)) : nil
        }
        func wordy(_ s: UnicodeScalar?) -> Bool { s.map(CharacterSet.alphanumerics.contains) ?? false }
        let before = at(range.location - 1), after = at(range.location + range.length)
        if let before, glue.contains(before) || CharacterSet.decimalDigits.contains(before) { return true }
        if let after, glue.contains(after) || CharacterSet.decimalDigits.contains(after) { return true }
        if let before, dots.contains(before), wordy(at(range.location - 2)) { return true }
        if let after, dots.contains(after), wordy(at(range.location + range.length + 1)) { return true }
        return false
    }

    /// The word next to `range`, lower-case, when only spaces lie between
    /// them. After an apostrophe that is its last letters: "s" in "driver's
    /// license", "t" in "don't practice".
    private static func neighbour(_ other: NSRange, of range: NSRange, in ns: NSString, before: Bool) -> String? {
        let gap = before
            ? NSRange(location: other.location + other.length, length: range.location - other.location - other.length)
            : NSRange(location: range.location + range.length, length: other.location - range.location - range.length)
        let between = ns.substring(with: gap)
        return !between.isEmpty && between.allSatisfy({ $0 == " " }) ? ns.substring(with: other).lowercased() : nil
    }

    /// Where `keeping` stands in the text, as whole words.
    private static func protectedRanges(in ns: NSString, keeping: [String]) -> [NSRange] {
        var ranges: [NSRange] = []
        for phrase in Set(keeping) {
            let phrase = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !phrase.isEmpty else { continue }
            var from = 0
            while from < ns.length {
                let found = ns.range(
                    of: phrase, options: .caseInsensitive, range: NSRange(location: from, length: ns.length - from))
                guard found.location != NSNotFound else { break }
                ranges.append(found)
                from = found.location + max(found.length, 1)
            }
        }
        return ranges
    }
}
