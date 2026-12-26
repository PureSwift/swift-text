#if Shaping
import SwiftTextFont

/// Room between joined Arabic letters, which a line that joins them fills, as Core Text does: the font's own glyphs for it where the font has
/// a `just` table, and tatweels where it hasn't. Observed on macOS 27.0.1 with 41 installed fonts.
struct Stretch {
    /// The glyph that the room is after: its run's number and its place in the run.
    var run: Int, glyph: Int
    /// Whether the room is before that glyph instead.
    var isBefore = false
    /// How much room there is to have before others get any, or how much to have of what is shared.
    var weight: Double
    /// Whether it has no more than its weight as long as others can have some.
    var isBounded = true
    /// Whether it takes what is left after all of its priority are at their bounds.
    var takesRest = false
    /// Those of a lower one have theirs first.
    var priority = 0
    /// What fills the room, and how wide it is.
    var filler: (glyph: UInt32, width: Double)?

    /// Shares room, which isn't less than none, among some places for it.
    static func share(_ room: Double, among places: [Stretch]) -> [Double] {
        var shares = [Double](repeating: 0, count: places.count), left = room
        func give(_ room: Double, to members: [Int]) {
            let sum = members.reduce(0) { $0 + places[$1].weight }
            for member in members where sum > 0 { shares[member] += room * places[member].weight / sum }
        }
        for priority in Set(places.map(\.priority)).sorted() {
            let members = places.indices.filter { places[$0].priority == priority }
            let sum = members.reduce(0) { $0 + places[$1].weight }
            if left <= sum || members.contains(where: { !places[$0].isBounded }) {
                give(left, to: members)
                return shares
            }
            give(sum, to: members)
            left -= sum
            let others = members.filter { places[$0].takesRest }
            if !others.isEmpty {
                give(left, to: others)
                return shares
            }
        }
        // More than all have room for goes to the lines between letters.
        let lines = places.indices.filter { places[$0].filler != nil }, all = lines.isEmpty ? Array(places.indices) : lines
        let first = all.map { places[$0].priority }.min()
        give(left, to: all.filter { places[$0].priority == first })
        return shares
    }

    /// Makes runs wider, or narrower where `isGrowing` isn't so, at some places.
    static func add(_ shares: [Double], at places: [Stretch], to runs: inout [GlyphRun], isGrowing: Bool) {
        // From the end, so that glyphs that are added don't move the places of others.
        for index in places.indices.sorted(by: { places[$0].glyph > places[$1].glyph }) where shares[index] > 0 {
            let place = places[index], room = shares[index]
            guard isGrowing, let filler = place.filler, filler.width > 0 else {
                runs[place.run].glyphs[place.glyph].advance += isGrowing ? room : -room
                runs[place.run].glyphs[place.glyph].addedRoom += isGrowing ? room : -room
                continue
            }
            let count = max(1, Int((room / filler.width - 1e-9).rounded(.up)))
            let glyph = Glyph(id: filler.glyph, stringIndex: runs[place.run].glyphs[place.glyph].stringIndex, advance: room / Double(count),
                              offset: Point(x: 0, y: 0), isUnsafeToBreak: true, isFiller: true)
            runs[place.run].glyphs.insert(contentsOf: repeatElement(glyph, count: count), at: place.glyph + 1)
        }
    }
}

/// A character of a run of Arabic letters, by the glyph at its right end.
private struct Letter {
    var run: Int, glyph: Int
    /// The letter itself, without marks.
    var scalar: Unicode.Scalar
    /// Whether it is joined to the letter before it.
    var isJoined = false
}

extension GlyphRun {

    /// Whether its letters may join, and room between them be filled.
    var isJoining: Bool { isRightToLeft && (script == "Arab" || script == "Syrc") && style.box == nil }

    /// What fills room between letters in a font that has no table for it.
    fileprivate var tatweel: (glyph: UInt32, width: Double)? {
        font.face.glyph(for: "\u{640}").map { ($0, font.advance(of: $0)) }.flatMap { $0.1 > 0 ? $0 : nil }
    }

    /// Where the font's own table has room before and after its glyphs.
    func ownPlaces(_ table: JustificationTable, number: Int, isGrowing: Bool) -> [Stretch] {
        let size = abs(font.layoutSize), behaviors = table.behaviors(of: glyphs.map { UInt16(truncatingIfNeeded: $0.id) })
        return behaviors.enumerated().flatMap { position, behavior -> [Stretch] in
            guard let behavior else { return [] }
            let filler = behavior.filler.map { (glyph: UInt32($0), width: font.advance(of: UInt32($0))) }
            func place(_ limit: Double, isBefore: Bool, filler: (glyph: UInt32, width: Double)?) -> Stretch? {
                guard limit != 0 else { return nil }
                // QUIRK: A glyph whose table has the wrong sign, as in Al Nile, Farah and Sana, which would shrink where others grow, has no bound.
                return Stretch(run: number, glyph: position, isBefore: isBefore, weight: abs(limit) * size, isBounded: isGrowing == (limit > 0),
                               takesRest: isGrowing ? behavior.growsWithoutLimit : behavior.shrinksWithoutLimit,
                               priority: isGrowing ? behavior.growthPriority : behavior.shrinkagePriority, filler: filler)
            }
            return [place(isGrowing ? behavior.growthBefore : behavior.shrinkageBefore, isBefore: true, filler: nil),
                    place(isGrowing ? behavior.growthAfter : behavior.shrinkageAfter, isBefore: false, filler: filler)].compactMap { $0 }
        }
    }
}

extension TextShaper {

    /// Adds the kerning of their styles to runs, in the order of their text: at the right of each user-perceived character, or between joined
    /// letters for all of a word's.
    static func kern(_ runs: inout [GlyphRun], of text: StyledText) {
        var start = 0
        while start < runs.count {
            var end = start + 1
            let first = runs[start]
            while end < runs.count, first.style.box == nil, runs[end].style.box == nil, runs[end].style.kerning == first.style.kerning,
                  runs[end].font.face == first.font.face, runs[end].script == first.script,
                  runs[end].level == first.level, runs[end].style.stopsAtZero == first.style.stopsAtZero { end += 1 }
            defer { start = end }
            guard let kerning = first.style.kerning, kerning != 0, first.style.box == nil else { continue }
            // QUIRK: Letters of a font that joins them at changing heights, such as Noto Nastaliq Urdu, stay as they are, but not spaces.
            if first.isJoining, first.font.face.joinsAtHeights {
                for number in start ..< end {
                    for position in runs[number].glyphs.indices where isSpace(runs[number].glyphs[position].stringIndex, in: text.units) {
                        runs[number].glyphs[position].advance += kerning
                        runs[number].glyphs[position].addedRoom = kerning
                    }
                }
                continue
            }
            var letters = start ..< end
            if first.isJoining, first.style.stopsAtZero { letters = kernJoined(&runs, letters, by: kerning, of: text) }
            // QUIRK: Arabic letters, and all of a font with a `just` table, may go before others. Observed on macOS 27.0.1 with kerning of -40
            // at 20 points in each installed font.
            let stopsAtZero = first.style.stopsAtZero && !first.isJoining && first.font.face.justification == nil
            for number in letters {
                add(kerning, to: &runs[number].glyphs, of: text.units, in: runs[number].range, stopsAtZero: stopsAtZero)
            }
        }
    }

    /// Kerns runs of Arabic letters.
    ///
    /// - Returns: The runs that are left to kern like any other.
    private static func kernJoined(_ runs: inout [GlyphRun], _ numbers: Range<Int>, by kerning: Double, of text: StyledText) -> Range<Int> {
        let done = numbers.upperBound ..< numbers.upperBound, font = runs[numbers.lowerBound].font, table = font.face.justification
        // A font's table is asked about each word for the kerning of all its letters.
        // QUIRK: There a letter after lam and alef in one glyph counts as joined to them, as after a lam alone.
        var letters = letters(of: runs, numbers, text, joinsByGlyph: table != nil)
        guard letters.contains(where: \.isJoined) else { return numbers }
        var places: [Stretch] = [], shares: [Double] = [], plain: [Letter] = []
        if let table {
            let own = numbers.flatMap { runs[$0].ownPlaces(table, number: $0, isGrowing: kerning > 0) }.filter { $0.priority < 2 }.map { place in
                guard place.isBefore, place.glyph > 0 else { return place }
                var place = place
                place.glyph -= 1
                return place
            }
            while !letters.isEmpty {
                let word = letters.prefix(1) + letters.dropFirst().prefix { $0.isJoined }
                letters.removeFirst(word.count)
                let ownPlaces = word.count < 2 && !word.contains(where: \.isJoined) ? [] : own.filter { place in word.contains { $0.run == place.run && $0.glyph == place.glyph } }
                if ownPlaces.isEmpty { plain += word; continue }
                places += ownPlaces
                shares += Stretch.share(abs(kerning) * Double(word.count), among: ownPlaces)
            }
        } else if kerning > 0, let tatweel = runs[numbers.lowerBound].tatweel {
            // QUIRK: A first letter has one too if a joined one is drawn by the same glyph, as in Arial.
            func glyph(_ letter: Letter) -> UInt32 { runs[letter.run].glyphs[letter.glyph].id }
            let joined = Set(letters.filter(\.isJoined).map(glyph))
            for letter in letters {
                // A tatweel of the text's own is made longer itself.
                guard joined.contains(glyph(letter)), letter.scalar != "\u{640}" || glyph(letter) != tatweel.glyph else { plain.append(letter); continue }
                places.append(Stretch(run: letter.run, glyph: letter.glyph, weight: 1, filler: tatweel))
                shares.append(kerning)
            }
        } else {
            return numbers
        }
        for letter in plain where runs[letter.run].glyphs[letter.glyph].addedRoom == 0 {
            runs[letter.run].glyphs[letter.glyph].advance += kerning
            runs[letter.run].glyphs[letter.glyph].addedRoom = kerning
        }
        Stretch.add(shares, at: places, to: &runs, isGrowing: kerning > 0)
        return done
    }

    /// The characters of runs in the order of their text, by their glyphs.
    ///
    /// - Parameter joinsByGlyph: Whether a glyph joins the next like the first letter it draws, not like the last.
    private static func letters(of runs: [GlyphRun], _ numbers: Range<Int>, _ text: StyledText, joinsByGlyph: Bool) -> [Letter] {
        var letters: [Letter] = []
        for number in numbers {
            let glyphs = runs[number].glyphs, range = runs[number].range
            let characters = characterNumbers(of: text.units, in: range)
            for position in glyphs.indices.reversed() {
                let index = glyphs[position].stringIndex, character = characters[index - range.lowerBound]
                guard position + 1 == glyphs.count || characters[glyphs[position + 1].stringIndex - range.lowerBound] != character,
                      let scalar = scalar(at: index, in: text.units) else { continue }
                var letter = Letter(run: number, glyph: position, scalar: scalar)
                // The first may be joined to a letter that isn't kerned like it.
                if let before = joinsByGlyph ? letters.last?.scalar ?? base(before: index, in: text.units) : letters.isEmpty ? nil : base(before: index, in: text.units) {
                    letter.isJoined = ArabicJoining.joins(before, scalar)
                }
                letters.append(letter)
            }
        }
        return letters
    }

    private static func isSpace(_ index: Int, in units: [UInt16]) -> Bool {
        Unicode.Scalar(units[index])?.properties.isWhitespace ?? false
    }

    /// The letter before a place in a text, past marks.
    static func base(before index: Int, in units: [UInt16]) -> Unicode.Scalar? {
        var index = index
        while index > 0 {
            index -= 1
            if UTF16.isTrailSurrogate(units[index]), index > 0 { index -= 1 }
            guard let scalar = scalar(at: index, in: units) else { return nil }
            let category = scalar.properties.generalCategory
            if category != .nonspacingMark, category != .enclosingMark { return scalar }
        }
        return nil
    }

    /// The joints of a run of Arabic letters whose font has no table for them, where tatweels fill room; `nil` for any other run.
    static func tatweels(of runs: [GlyphRun], number: Int, in range: Range<Int>, of text: StyledText) -> [Stretch]? {
        let run = runs[number]
        guard run.isJoining, !run.font.face.joinsAtHeights, let tatweel = run.tatweel else { return nil }
        let letters = letters(of: runs, number ..< number + 1, text, joinsByGlyph: false).filter { range.contains(run.glyphs[$0.glyph].stringIndex) }
        let size = abs(run.font.layoutSize), first = firstJoints(of: letters)
        return letters.enumerated().compactMap { position, letter in
            guard letter.isJoined else { return nil }
            return first.contains(position)
                ? Stretch(run: number, glyph: letter.glyph, weight: 0.8 * size, filler: tatweel)
                : Stretch(run: number, glyph: letter.glyph, weight: 0.5 * size, takesRest: true, priority: 1, filler: tatweel)
        }
    }

    /// The joint of each word that is the first to have room, by its second letter's position.
    ///
    /// Observed on macOS 27.0.1 with Arial and the system's font: it is the word's first, but for a later one that is after a seen or a heh and
    /// before a letter such as beh, reh or lam, or after a hah and before one such as reh, lam or meem.
    private static func firstJoints(of letters: [Letter]) -> Set<Int> {
        var joints: Set<Int> = [], position = 0
        while position < letters.count {
            var end = position + 1
            while end < letters.count, letters[end].isJoined { end += 1 }
            let word = position + 1 ..< end
            if let joint = word.first(where: { isPreferred(letters[$0 - 1].scalar, letters[$0].scalar) }) ?? word.first { joints.insert(joint) }
            position = end
        }
        return joints
    }

    private static func isPreferred(_ letter: Unicode.Scalar, _ next: Unicode.Scalar) -> Bool {
        switch letter {
        case "\u{633}", "\u{634}", "\u{647}", "\u{6C1}":
            switch next {
            case "\u{628}", "\u{62A}", "\u{62B}", "\u{679}", "\u{67E}", "\u{649}", "\u{64A}",
                 "\u{62F}" ... "\u{632}", "\u{688}", "\u{691}", "\u{637}", "\u{638}", "\u{644}": true
            default: false
            }
        case "\u{62C}" ... "\u{62E}", "\u{686}":
            switch next {
            case "\u{62F}" ... "\u{632}", "\u{688}", "\u{691}", "\u{637}", "\u{638}", "\u{644}", "\u{645}": true
            default: false
            }
        default: false
        }
    }
}
#endif
