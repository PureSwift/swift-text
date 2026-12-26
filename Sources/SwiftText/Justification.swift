#if Shaping
import SwiftTextFont

/// Where a line that is made wider or narrower has the difference, as in Core Text. Observed on macOS 27.0.1 with two letters of each of 58
/// scripts, and with lines of several scripts, fonts and sizes.
extension Typesetter {

    /// Makes a line's runs wider or narrower.
    ///
    /// Spaces take room first, to a part of their size; then each letter does on both of its sides; and when all are as far as they go, spaces
    /// again. Arabic letters have none, but for the line that joins them, and fonts with a `just` table have it where that says.
    ///
    /// - Parameters:
    ///   - room: How much wider, or less than 0 to make it narrower.
    ///   - range: The text whose glyphs may take room.
    func justify(_ runs: inout [GlyphRun], by room: Double, in range: Range<Int>) {
        let isGrowing = room > 0
        let tables = runs.map { $0.style.box == nil && !$0.font.face.joinsAtHeights ? $0.font.face.justification : nil }
        let hasArabic = runs.contains(where: \.isJoining)
        // The line's glyphs from left to right.
        let places = BidiAlgorithm.visualOrder(of: runs.map(\.level)).flatMap { number in runs[number].glyphs.indices.map { (run: number, glyph: $0) } }
        func index(_ place: (run: Int, glyph: Int)) -> Int { runs[place.run].glyphs[place.glyph].stringIndex }
        func isFree(_ place: (run: Int, glyph: Int)) -> Bool { runs[place.run].style.box == nil && range.contains(index(place)) }
        func size(_ place: (run: Int, glyph: Int)) -> Double { abs(runs[place.run].font.layoutSize) }
        /// Whether two glyphs beside each other are parts of one character.
        func isOneCharacter(_ left: (run: Int, glyph: Int), _ right: (run: Int, glyph: Int)) -> Bool {
            let first = min(index(left), index(right)), last = max(index(left), index(right))
            return first == last || left.run == right.run && !(first + 1 ... last).contains { startsCharacter[$0] }
        }
        /// How much a letter's side takes to how much others' do.
        func side(_ place: (run: Int, glyph: Int)) -> Double {
            guard tables[place.run] == nil, !runs[place.run].isJoining || runs[place.run].script == "Syrc", isGrowing || shrinks(at: place, in: runs) else { return 0 }
            return size(place) / 2
        }

        var stretches: [Stretch] = [], hasTatweels = false
        for number in runs.indices {
            if tables[number] == nil, isGrowing, let own = TextShaper.tatweels(of: runs, number: number, in: range, of: text), !own.isEmpty {
                stretches += own
                hasTatweels = true
            }
        }
        let most = isGrowing ? (space: 0.5, letter: 18.5 / 64) : (space: 2.75 / 64, letter: 5.5 / 64)
        let own = tables.enumerated().map { number, table in table.map { runs[number].ownPlaces($0, number: number, isGrowing: isGrowing) } ?? [] }
        for (position, place) in places.enumerated() where isFree(place) {
            let left = position > 0 && isFree(places[position - 1]) ? places[position - 1] : nil
            let hasRight = position + 1 < places.count && isFree(places[position + 1])
            if tables[place.run] != nil {
                for var stretch in own[place.run] where stretch.glyph == place.glyph {
                    // The room before a glyph is that after the one on its left.
                    if stretch.isBefore {
                        guard let left else { continue }
                        (stretch.run, stretch.glyph) = left
                    } else if !hasRight, stretch.filler == nil {
                        // Nor is there any at the line's end.
                        continue
                    }
                    stretches.append(stretch)
                }
            }
            // Tatweels take all there is.
            guard !hasTatweels else { continue }
            if isSpace(index(place)) {
                // QUIRK: A letter only has room before a space if it is drawn by several glyphs, in text from left to right. Observed on macOS 27.0.1 with letters and marks of
                // Arial, Kohinoor Devanagari and Noto Sans Devanagari.
                if let left, !runs[left.run].isRightToLeft, position > 1, isFree(places[position - 2]), !isSpace(index(left)), isOneCharacter(places[position - 2], left) {
                    let weight = most.letter * side(left)
                    if weight > 0 { stretches.append(Stretch(run: left.run, glyph: left.glyph, weight: weight, priority: 2)) }
                }
                guard tables[place.run] == nil else { continue }
                // A space of Arabic text has half of its room before it, at the glyph on its left.
                let isArabic = hasArabic && runs[place.run].isRightToLeft
                let stretch = Stretch(run: place.run, glyph: place.glyph, weight: (isArabic ? 0.5 : most.space) * size(place), takesRest: isArabic, priority: 1)
                stretches.append(stretch)
                if let left, isArabic || !isGrowing && !isSpace(index(left)) && !shrinks(at: left, in: runs) && tables[left.run] == nil {
                    // So does one after a letter that doesn't move toward others.
                    var before = stretch
                    (before.run, before.glyph) = left
                    stretches.append(before)
                }
            } else if let left {
                // Between the characters, or a space and a letter.
                guard !isOneCharacter(left, place) else { continue }
                let weight = most.letter * (side(place) + (isSpace(index(left)) ? 0 : side(left)))
                if weight > 0 { stretches.append(Stretch(run: left.run, glyph: left.glyph, weight: weight, priority: 2)) }
            }
        }
        Stretch.add(Stretch.share(abs(room), among: stretches), at: stretches, to: &runs, isGrowing: isGrowing)
    }

    /// Whether a letter goes nearer to others: not an ideograph or an emoji, nor a letter of a script that a line above joins.
    private func shrinks(at place: (run: Int, glyph: Int), in runs: [GlyphRun]) -> Bool {
        guard let scalar = TextShaper.scalar(at: runs[place.run].glyphs[place.glyph].stringIndex, in: text.units) else { return true }
        // Signs and digits beside such letters are in one run with them.
        // Tangut and Nushu are ideographs to Unicode, but do go nearer.
        let isTangutOrNushu = (0x16FE0 ... 0x18DFF).contains(scalar.value) || (0x1B170 ... 0x1B2FF).contains(scalar.value)
        if scalar.properties.isIdeographic && !isTangutOrNushu || (0x900 ... 0x9FF).contains(scalar.value) { return false }
        return !scalar.properties.isEmojiPresentation && !(0x3000 ... 0x303F).contains(scalar.value) && scalar != "\u{30FC}"
    }
}
#endif
