#if Shaping
import SwiftTextFont

/// Where accents go in a font that doesn't say.
///
/// QUIRK: Core Text places them by the boxes of the letter and the accent, and by the heights of the font's letters. Observed on macOS 27.0.1
/// with 13 texts in each of the installed fonts; `AccentTests` has some of them.
struct AccentPlaces {

    let face: FontFace
    /// The text its glyphs' clusters are indexes of.
    let units: [UInt16]
    /// The glyphs that the font has for the text's accents.
    private let own: Set<UInt32>
    /// How far the last accent reaches past where the text ends.
    private(set) var overhang: Float = 0
    /// Whether the accents that reach so far are right after a tab.
    private(set) var isOverhangAfterTab = false

    /// The scripts whose accents are placed like this. Others have rules of their own.
    private static let scripts: Set<String> = ["Latn", "Grek", "Cyrl", "Armn", "Geor", "Copt", "Goth", "Cher", "Hebr", "Hani", "Hira", "Kana", "Hang", "Bopo", "Zyyy", "Zinh"]

    /// `nil` where the text has no accents, or the script or the font has other ways to place them.
    init?(_ face: FontFace, script: String, units: [UInt16], range: Range<Int>) {
        guard units[range].contains(where: { $0 >= 0x300 }), Self.scripts.contains(script) || range.contains(where: { Self.scalar(at: $0, in: units).flatMap(Side.init) == .around }),
              range.contains(where: { Self.isMark(at: $0, in: units) }), face.table("ankr") == nil else { return nil }
        (self.face, self.units) = (face, units)
        own = Set(range.filter { Self.isMark(at: $0, in: units) }.compactMap { Self.scalar(at: $0, in: units).flatMap(face.glyph) })
    }

    /// Which side of a letter an accent is at.
    private enum Side {
        case over, above, below, attachedBelow, aboveRight, attachedAboveRight, doubleAbove, doubleBelow, aboveLeft, belowLeft, belowRight, voicing, around

        /// By the combining class of a character; `nil` for one that isn't placed.
        init?(_ scalar: Unicode.Scalar) {
            switch scalar.properties.canonicalCombiningClass.rawValue {
            case 1: self = .over
            // Kana's marks for voiced sounds.
            case 8: self = .voicing
            case 202: self = .attachedBelow
            case 216: self = .attachedAboveRight
            // These are for the tones of ideographs.
            case 218: self = .belowLeft
            case 222: self = .belowRight
            case 228: self = .aboveLeft
            case 220, 240: self = .below
            case 230: self = .above
            case 232: self = .aboveRight
            case 233: self = .doubleBelow
            case 234: self = .doubleAbove
            default:
                // The circles, squares and others that go around a letter.
                guard scalar.properties.generalCategory == .enclosingMark else { return nil }
                self = .around
            }
        }
    }

    private static func scalar(at index: Int, in units: [UInt16]) -> Unicode.Scalar? { units.indices.contains(index) ? Unicode.Scalar(units[index]) : nil }

    private static func isMark(at index: Int, in units: [UInt16]) -> Bool {
        scalar(at: index, in: units).map { $0.properties.generalCategory == .nonspacingMark || Side($0) != nil } ?? false
    }

    private func side(of glyph: ShapedItem.Glyph) -> Side? { Self.scalar(at: glyph.cluster, in: units).flatMap(Side.init) }

    func isAccent(_ glyph: ShapedItem.Glyph) -> Bool { side(of: glyph) != nil }

    /// What the font has a glyph for an accent as.
    private enum Kind {
        /// One it has a place for.
        case anchored
        /// One that stands by itself: the font says it is a letter, or changed it to another.
        case spacing
        /// One it says nothing about.
        case free
    }

    /// Whether it is a Cyrillic sign for thousands or millions.
    private func isNumeralSign(_ glyph: ShapedItem.Glyph) -> Bool { [0x488, 0x489].contains(units[glyph.cluster]) }

    private func kind(of glyph: ShapedItem.Glyph) -> Kind {
        // One that the font had no place for on its letter is where the pen is.
        if face.placesMarks, glyph.xOffset != 0 || glyph.yOffset != 0 { return .anchored }
        if isNumeralSign(glyph) { return .free }
        if face.tables.glyphClass(of: Int(glyph.glyph)) == 1 {
            // HarfBuzz leaves out tables known to be wrong, as Courier New's, and then such an accent has no advance.
            return !face.placesMarks || glyph.xAdvance != 0 || face.horizontalAdvance(of: glyph.glyph) == 0 ? .spacing : .free
        }
        return face.placesMarks || own.isEmpty || own.contains(glyph.glyph) ? .free : .spacing
    }

    /// The letters after one with an accent that is placed here, or in a font without kerning in GPOS, with which that one isn't kerned.
    func lettersAfterAccents(in glyphs: [ShapedItem.Glyph]) -> [Range<Int>] {
        zip(glyphs, glyphs.dropFirst()).compactMap { mark, letter in
            isAccent(mark) && !isAccent(letter) && (!face.kernsByPlaces || kind(of: mark) == .free) ? letter.cluster ..< letter.cluster + 1 : nil
        }
    }

    /// Places the accents among glyphs that run from left to right.
    ///
    /// - Parameter startsText: Whether no letter is before the first glyph.
    mutating func place(_ glyphs: inout [ShapedItem.Glyph], startsText: Bool) {
        // A joiner of graphemes keeps an accent from being one glyph with its letter, not from its place on it.
        let joiners = glyphs.indices.filter { units[glyphs[$0].cluster] == 0x34F && glyphs[$0].xAdvance == 0 && $0 > 0 && $0 + 1 < glyphs.count && side(of: glyphs[$0 + 1]) != nil }
        guard joiners.isEmpty else {
            let kept = joiners.map { glyphs[$0] }
            for index in joiners.reversed() { glyphs.remove(at: index) }
            place(&glyphs, startsText: startsText)
            for (index, glyph) in zip(joiners, kept) { glyphs.insert(glyph, at: index) }
            return
        }
        var start = 0
        while start < glyphs.count {
            var end = start + 1
            while end < glyphs.count, side(of: glyphs[end]) != nil { end += 1 }
            var first = start
            let isAfterTab = end > first + 1 && units[glyphs[first].cluster] == 0x09
            if end > first + 1, Self.scalar(at: glyphs[first].cluster, in: units)?.isControl == true { first += 1 }
            let isLeading = side(of: glyphs[first]) != nil
            if !isLeading || first > start || startsText { place(&glyphs, first: first, end: end, isLeading: isLeading, isAfterTab: isAfterTab) }
            start = end
        }
    }

    /// Places the accents after one glyph.
    ///
    /// - Parameter isAfterTab: Whether the first of them is an accent right after a tab.
    private mutating func place(_ glyphs: inout [ShapedItem.Glyph], first: Int, end: Int, isLeading: Bool, isAfterTab: Bool = false) {
        // They stay in the order they are written in, wherever they are.
        var pen: Float = 0, places: [(glyph: ShapedItem.Glyph, place: Float, kind: Kind)] = []
        for glyph in glyphs[first ..< end] {
            places.append((glyph, pen + glyph.xOffset, kind(of: glyph)))
            pen += glyph.xAdvance
        }
        places[(isLeading ? 0 : 1)...].sort { $0.glyph.cluster < $1.glyph.cluster }
        pen = 0
        for (index, (glyph, place, _)) in zip(first ..< end, places) {
            glyphs[index] = glyph
            glyphs[index].xOffset = place - pen
            pen += glyph.xAdvance
        }
        if isLeading {
            // One without a letter is a letter itself, moved to start where the text does.
            // QUIRK: One right after a tab takes no room and starts where the tab ends, unless the font has it as a letter: what follows is
            // where the tab ends. Observed on macOS 27.0.1 with one and two accents after a tab in eight fonts; `AccentTests` pins it.
            let glyph = glyphs[first].glyph, isWide = kind(of: glyphs[first]) == .spacing || !isAfterTab && face.table("GPOS") == nil
            let advance = isWide ? face.horizontalAdvance(of: glyph) : 0
            let left = advance == 0 && !isAfterTab ? min(face.bounds(of: glyph)?.left ?? 0, 0) : 0
            (glyphs[first].xAdvance, glyphs[first].xOffset, glyphs[first].yOffset) = (Float(advance - left), Float(-left), 0)
        }
        // Where the font places one, it places them all.
        guard end > first + 1, !places.dropFirst().contains(where: { $0.kind == .anchored }) else { return }

        let metrics = face.tables.metrics, letter = glyphs[first]
        var origin = Double(letter.xOffset)
        let advance = isLeading ? Double(letter.xAdvance) : face.horizontalAdvance(of: letter.glyph)
        var middle = isLeading ? advance / 2 : origin + advance / 2
        var box = face.bounds(of: letter.glyph)
        if isLeading, advance == 0, let box { middle = (box.left + box.right) / 2 }
        // QUIRK: Those after the first one right after a tab are over the middle of what that one reaches from where the tab ends, not of what shows
        // of it. Observed on macOS 27.0.1 with two accents after a tab in Helvetica and Menlo; `AccentTests` pins it.
        if isLeading, isAfterTab, advance == 0, let box { middle = (min(box.left, 0) + max(box.right, 0)) / 2 }
        let next = end < glyphs.count ? face.bounds(of: glyphs[end].glyph) : nil
        /// Where the pen is, from the letter's place.
        pen = letter.xAdvance
        /// The farthest that one is placed.
        var farthest = 0.0
        /// How far marks for voiced sounds reach past the letter.
        var added = 0.0
        /// How far what is around the letter moves it.
        var moved = 0.0
        for index in first + 1 ..< end {
            guard let side = side(of: glyphs[index]) else { continue }
            let mark = face.bounds(of: glyphs[index].glyph) ?? GlyphBounds(left: 0, bottom: 0, right: 0, top: 0)
            var x = middle - (mark.left + mark.right) / 2, y = 0.0
            switch places[index - first].kind {
            case .anchored: continue
            case .spacing:
                let advance = glyphs[index].xAdvance == 0 && face.tables.glyphClass(of: Int(glyphs[index].glyph)) != 1 ? 0 : face.horizontalAdvance(of: glyphs[index].glyph)
                (glyphs[index].xAdvance, glyphs[index].xOffset, glyphs[index].yOffset) = (Float(advance), 0, 0)
                pen += Float(advance)
                middle += advance
            case .free where side == .around:
                guard let known = box, let own = face.bounds(of: letter.glyph) else { continue }
                // QUIRK: The Cyrillic signs for thousands and millions start where what shows of the letter does, at its lower left, though they go around that
                // place. Observed on macOS 27.0.1 with six letters in six fonts; `AccentTests` pins it.
                let isCorner = isNumeralSign(glyphs[index])
                // The letter is in the middle of any other, and starts later if it is narrower.
                let shift = max(0, (isCorner ? -mark.left - own.left : (mark.right - mark.left - own.left - own.right) / 2) - moved)
                moved += shift
                for index in first ..< index { glyphs[index].xOffset += Float(shift) }
                origin += shift
                (x, y) = (origin + (own.left + own.right - mark.left - mark.right) / 2, (known.bottom + known.top - mark.bottom - mark.top) / 2)
                if isCorner { (x, y) = (origin + own.left, known.bottom) }
                // It has room for itself and what is empty at the letter's right.
                let width = max(Double(pen) + (isCorner ? moved : 0), x + mark.right + max(0, advance - own.right))
                (glyphs[index].xAdvance, glyphs[index].xOffset, glyphs[index].yOffset) = (Float(width) - pen, Float(x) - pen, Float(y))
                pen = Float(width)
                middle = origin + width / 2
            case .free where side == .voicing:
                // QUIRK: It starts where what shows of the letter ends, at its lower right, and has as much room as it reaches from there. Observed on
                // macOS 27.0.1 with five letters in five fonts; `AccentTests` pins it.
                guard let own = face.bounds(of: letter.glyph) else { continue }
                x = origin + own.right + added
                let width = Double(pen) + mark.right
                (glyphs[index].xAdvance, glyphs[index].xOffset, glyphs[index].yOffset) = (Float(mark.right), Float(x) - pen, Float(own.bottom))
                pen = Float(width)
                added += mark.right
                y = own.bottom
                middle = origin + width / 2
            case .free:
                if let letter = box {
                    // It is as far from the letter as goes with its height.
                    let gap = letter.top >= metrics.capHeight ? metrics.capHeight / 8 : metrics.xHeight / 5
                    switch side {
                    case .over: y = (metrics.capHeight - mark.bottom - mark.top) / 2
                    case .above, .aboveRight, .aboveLeft: y = letter.top + gap - mark.bottom
                    case .attachedAboveRight: y = letter.top - mark.bottom
                    case .doubleAbove: y = max(letter.top, next?.top ?? letter.top) + gap - mark.bottom
                    case .below, .belowLeft, .belowRight: y = letter.bottom - gap - mark.top
                    case .attachedBelow: y = letter.bottom - mark.top
                    case .voicing, .around: break
                    case .doubleBelow: y = min(letter.bottom, next?.bottom ?? letter.bottom) - gap - mark.top
                    }
                }
                switch side {
                case .aboveRight, .attachedAboveRight, .belowRight: x = box.map { origin + $0.right - mark.right } ?? x
                case .aboveLeft, .belowLeft: x = box.map { origin + $0.left - mark.left } ?? x
                case .doubleAbove, .doubleBelow: x = origin + advance - (mark.left + mark.right) / 2
                default: break
                }
                (glyphs[index].xAdvance, glyphs[index].xOffset, glyphs[index].yOffset) = (0, Float(x) - pen, Float(y))
                if side == .aboveLeft || side == .belowLeft, let own = face.bounds(of: letter.glyph) {
                    // One that is wider than the letter leaves as much room at its right as the letter does.
                    let width = max(pen, Float(x + mark.right + advance - own.right))
                    glyphs[index].xAdvance = width - pen
                    pen = width
                }
                farthest = max(farthest, x)
            }
            // The next is beyond it.
            if let known = box {
                box = GlyphBounds(left: known.left, bottom: min(known.bottom, mark.bottom + y), right: known.right, top: max(known.top, mark.top + y))
            } else {
                box = GlyphBounds(left: x + mark.left - origin, bottom: mark.bottom, right: x + mark.right - origin, top: mark.top)
            }
        }
        overhang = end == glyphs.count && !places.dropFirst().contains(where: { $0.kind == .spacing }) ? max(0, Float(farthest) - pen) : 0
        isOverhangAfterTab = isAfterTab && overhang > 0
    }

    /// Places the accents that a run begins with on the letter that the run before it ends with, which is another font's.
    ///
    /// QUIRK: Core Text places them as it does those of one font, by the boxes of the letter and of each accent, and by the heights of the
    /// letters of the accents' font. Observed on macOS 27.0.1 with ideographs and Hangul before six accents in five fonts; `AccentTests` pins it.
    static func place(_ marks: inout GlyphRun, after letters: inout GlyphRun, units: [UInt16]) {
        let face = marks.font.face, scale = marks.font.scale, other = letters.font
        guard marks.level % 2 == 0, letters.level % 2 == 0, letters.range.upperBound == marks.range.lowerBound, face != other.face,
              !VerticalText.isSet(by: marks.style.features), let last = letters.glyphs.indices.last, face.table("ankr") == nil, !face.hasEveryCharacter else { return }
        func side(_ glyph: Glyph) -> Side? { scalar(at: glyph.stringIndex, in: units).flatMap(Side.init) }
        func box(_ glyph: Glyph, _ font: Font) -> GlyphBounds? {
            font.face.bounds(of: glyph.id).map { GlyphBounds(left: $0.left * font.scale, bottom: $0.bottom * font.scale, right: $0.right * font.scale, top: $0.top * font.scale) }
        }
        let letter = letters.glyphs[last]
        guard side(letter) == nil, let own = box(letter, other) else { return }
        let capHeight = face.tables.metrics.capHeight * scale, xHeight = face.tables.metrics.xHeight * scale, advance = letter.advance
        // They stay in the order they are written in, wherever they are.
        let count = marks.glyphs.prefix { side($0) != nil }.count
        // The room after the character is after its letter, which has it too.
        for index in 0 ..< count where marks.glyphs[index].addedRoom != 0 && letter.addedRoom != 0 {
            marks.glyphs[index].advance -= marks.glyphs[index].addedRoom
            marks.glyphs[index].addedRoom = 0
        }
        marks.glyphs[..<count].sort { $0.stringIndex < $1.stringIndex }
        var all = own, origin = 0.0, middle = advance / 2, width = advance, moved = 0.0
        /// Where each is, from the letter's place.
        var places: [Point] = []
        defer {
            // The letter has the room of all of them, and they are before where it ends.
            letters.glyphs[last].advance = width
            // One that its font has as a letter takes no room here either.
            for (index, place) in places.enumerated() { (marks.glyphs[index].advance, marks.glyphs[index].offset) = (0, Point(x: place.x - width, y: place.y)) }
        }
        for index in 0 ..< count {
            let glyph = marks.glyphs[index]
            guard let side = side(glyph), let mark = box(glyph, marks.font) else { return }
            var x = middle - (mark.left + mark.right) / 2, y = 0.0
            let gap = all.top >= capHeight ? capHeight / 8 : xHeight / 5
            switch side {
            case .around:
                // The letter is in the middle of it, and starts later if it is narrower.
                let shift = max(0, (mark.right - mark.left - own.left - own.right) / 2 - moved)
                moved += shift
                letters.glyphs[last].offset.x += shift
                for before in places.indices { places[before].x += shift }
                origin += shift
                (x, y) = (origin + (own.left + own.right - mark.left - mark.right) / 2, (all.bottom + all.top - mark.bottom - mark.top) / 2)
                // It has room for itself and what is empty at the letter's right.
                width = max(width, x + mark.right + max(0, advance - own.right))
                middle = origin + width / 2
            case .over: y = (capHeight - mark.bottom - mark.top) / 2
            case .above: y = all.top + gap - mark.bottom
            case .below: y = all.bottom - gap - mark.top
            case .attachedBelow: y = all.bottom - mark.top
            case .voicing:
                // Kana's marks start at the lower right corner of the letter's box, each of them.
                places.append(Point(x: origin + own.right, y: own.bottom))
                continue
            // Those at a corner and over two letters have places of their own.
            default: return
            }
            places.append(Point(x: x, y: y))
            all = GlyphBounds(left: all.left, bottom: min(all.bottom, mark.bottom + y), right: all.right, top: max(all.top, mark.top + y))
        }
    }

    /// Leaves the marks that aren't placed, as Hebrew's points, where the pen is.
    func leaveOthers(_ glyphs: inout [ShapedItem.Glyph]) {
        guard !face.placesMarks else { return }
        for index in glyphs.indices where Self.isMark(at: glyphs[index].cluster, in: units) && side(of: glyphs[index]) == nil && glyphs[index].xAdvance == 0 {
            (glyphs[index].xOffset, glyphs[index].yOffset) = (0, 0)
        }
    }
}
#endif
