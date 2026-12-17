import Foundation

/// British spelling: American spellings typed the British way.
extension SelfTest {
    func britishSpelling(_ c: Checks) throws {
        print("\nBritishSpelling.convert")
        func uk(_ text: String, keeping: [String] = []) -> String { BritishSpelling.convert(text, keeping: keeping) }
        c.expect(uk("It's very organized."), "It's very organised.", "the case he hit")
        c.expect(uk("We organized, color-coded and centered the favorite labels."),
                 "We organised, colour-coded and centred the favourite labels.", "-ize, -or, -er, inside hyphens")
        c.expect(uk("Analyze the behavioral data, then summarize."), "Analyse the behavioural data, then summarise.",
                 "-yze, a capitalised first word")
        c.expect(uk("COLOR and Color. Color it gray."), "COLOUR and Color. Colour it grey.",
                 "case kept; a capitalised word inside a sentence is a name")
        c.expect(uk("We traveled, canceled and labeled it."), "We travelled, cancelled and labelled it.", "one l to two")
        c.expect(uk("fulfillment and enrollment"), "fulfilment and enrolment", "two l to one")
        c.expect(uk("the defense catalog in kilometers"), "the defence catalogue in kilometres", "-ense, -og, units")
        c.expect(uk("organization, organizational, realizable, optimizer, prioritizing"),
                 "organisation, organisational, realisable, optimiser, prioritising", "every -ize form")
        c.expect(uk("size, resized, seize, prize, capsizing, oversized, citizen, maize"),
                 "size, resized, seize, prize, capsizing, oversized, citizen, maize", "ize that is no suffix")
        c.expect(uk("humorous, vigorous, laborious, honorary, glamorous"),
                 "humorous, vigorous, laborious, honorary, glamorous", "British spells these so too")
        c.expect(uk("Check the program, the tire and the meter."), "Check the program, the tire and the meter.",
                 "words that depend on meaning are left alone")
        c.expect(uk("Your license key, a driver's license, and we license it."),
                 "Your licence key, a driver's licence, and we license it.", "license: the noun only")
        c.expect(uk("Best practices: I practice daily, we practiced."), "Best practices: I practise daily, we practised.",
                 "practice: the verb only")
        c.expect(uk("Open color.css, set text_color, mail hi@colorful.io, tag #center, color2."),
                 "Open color.css, set text_color, mail hi@colorful.io, tag #center, color2.", "code and addresses")
        c.expect(uk("The Colorado iPhone macOS"), "The Colorado iPhone macOS", "names and mixed case")
        c.expect(uk("Color Labs organized it.", keeping: ["Color Labs"]), "Color Labs organised it.",
                 "a Vocabulary spelling stays")
        c.expect(uk("color labs organized it.", keeping: ["Color Labs"]), "color labs organised it.",
                 "matched ignoring case")
        c.expect(uk("Ship to 1 Center Street, Organize"), "Ship to 1 Center Street, Organize", "names again")
        c.expect(uk("ship to the center: organize it"), "ship to the centre: organise it", "after a colon")
        c.expect(uk(""), "", "empty")
        c.expect(uk("Nothing to do here."), "Nothing to do here.", "nothing changed")
        c.expect(uk("organised colour"), "organised colour", "British already stays")

        print("\nBritishSpelling.forTake")
        c.expect(BritishSpelling.forTake("I organized the meeting for Thursday.", keeping: []),
                 "I organised the meeting for Thursday.", "English")
        c.expect(BritishSpelling.forTake("Color", keeping: []), "Colour", "one word: English")
        c.expect(BritishSpelling.forTake("organized", keeping: []), "organised", "one lower-case word")
        c.expect(BritishSpelling.forTake("Das Labor ist im Theater neben dem Service-Center.", keeping: []),
                 "Das Labor ist im Theater neben dem Service-Center.", "German stays German")
        c.expect(BritishSpelling.forTake("El color del centro es bonito.", keeping: []),
                 "El color del centro es bonito.", "Spanish stays Spanish")
    }
}
