#if Shaping
import HarfBuzzSwift
import SwiftTextFont

/// How characters are set in vertical text.
enum VerticalText {

    /// A run of vertical text in the parts it is shaped in, with a font's glyphs for such text, and its letters
    /// left where they are.
    ///
    /// As in Core Text, Arabic letters aren't joined, though those of other scripts are, and what a `morx` table
    /// has for horizontal text alone isn't used. Observed on macOS 27.0.1 with nine fonts and four scripts whose
    /// letters join.
    ///
    /// - Parameter isUpright: Whether it has the glyphs for such text.
    static func parts(of run: StyleRun, _ units: [UInt16], isUpright: Bool = true) -> [StyleRun] {
        var style = run.style
        // QUIRK: a font's kerning for text that goes down is used unless there is to be none, that for text across never is. Observed on macOS 27.0.1
        // with seven texts in 16 fonts; `AttributedTextTests` has some.
        let isKerned = isUpright && style.kerning != 0 && !style.features.contains { $0.tag == "kern" && $0.value == 0 }
        let hasForms = isUpright && !style.features.contains { $0.tag == "vert" && $0.value == 0 }
        style.features.insert(FontFeature("vkrn", isKerned ? 1 : 0), at: 0)
        style.features += [FontFeature("vert", hasForms ? 1 : 0), FontFeature("vrt2", hasForms ? 1 : 0), FontFeature("kern", 0)]
        if style.font.face.tables.hasOnlyHorizontalLigatures { style.features.append(FontFeature("liga", 0)) }
        let apart = ["init", "medi", "fina", "rlig", "liga"].map { FontFeature($0, 0) }
        var parts: [StyleRun] = []
        var start = run.range.lowerBound, isAlone = false
        for character in String(decoding: units[run.range], as: UTF16.self) {
            let end = start + character.utf16.count
            if let first = character.unicodeScalars.first, isArabic(first) {
                // Two parts of one style would be shaped as one.
                var own = style
                own.features += isAlone ? apart + [apart[0]] : apart
                parts.append(StyleRun(range: start ..< end, style: own))
                isAlone.toggle()
            } else if let last = parts.last, last.style == style {
                parts[parts.count - 1].range = last.range.lowerBound ..< end
            } else {
                parts.append(StyleRun(range: start ..< end, style: style))
            }
            start = end
        }
        return parts
    }

    private static func isArabic(_ scalar: Unicode.Scalar) -> Bool {
        [0x600 ... 0x6FF, 0x750 ... 0x77F, 0x870 ... 0x8FF, 0xFB50 ... 0xFDFF, 0xFE70 ... 0xFEFC].contains { $0.contains(scalar.value) }
    }

    /// Whether features are those of a part that ``parts(of:_:isUpright:)`` made.
    static func isSet(by features: [FontFeature]) -> Bool { features.contains { $0.tag == "vrt2" } }

    /// What to leave out of a text in a direction, of what is asked for: room meant for the other one, and kerning of glyphs half as wide.
    ///
    /// QUIRK: `halt` and `vhal` leave out the kerning of their direction, which OpenType has beside them. Observed on macOS 27.0.1 in the widths of lines
    /// in Hiragino Sans, Hiragino Mincho and Apple SD Gothic Neo; `AttributedTextTests` pins it.
    static func omitted(from features: [FontFeature], isVertical: Bool, isDown: Bool) -> [Feature] {
        func isOn(_ tag: String) -> Bool { features.last { $0.tag == tag }.map { $0.value != 0 } ?? false }
        var tags = isDown ? ["palt", "halt"] : isVertical ? ["palt", "halt", "vpal", "vhal", "vkrn"] : ["vpal", "vhal", "vkrn"]
        tags = tags.filter(isOn)
        if isDown ? isOn("vhal") : isOn("halt") { tags.append(isDown ? "vkrn" : "kern") }
        return tags.compactMap { try? Feature(tag: $0, value: 0) }
    }

    /// Adds what the font's GPOS table changes of the way down, which shaping across leaves out.
    ///
    /// - Parameter shape: Shapes the text downwards with more features.
    static func setPlaces(_ glyphs: inout [ShapedItem.Glyph], _ shape: ([Feature]) -> [(cluster: Int, glyph: ShapedGlyph)]) {
        let placed = shape([]), plain = shape(["vkrn", "vpal", "vhal"].compactMap { try? Feature(tag: $0, value: 0) })
        guard placed.count == plain.count, placed.count == glyphs.count else { return }
        for index in glyphs.indices where placed[index].glyph.glyph == glyphs[index].glyph && plain[index].glyph.glyph == glyphs[index].glyph {
            glyphs[index].down = plain[index].glyph.yAdvance - placed[index].glyph.yAdvance
            glyphs[index].xOffset += plain[index].glyph.yOffset - placed[index].glyph.yOffset
        }
    }

    /// Gives the marks of vertical text the room they have.
    ///
    /// QUIRK: a mark isn't put at its letter but follows it, with room of its own unless it is a mark to the font's GPOS table. What goes around a
    /// letter is where that is, and has the room of the larger. Observed on macOS 27.0.1 with 14 texts in nine fonts; `AttributedTextTests` has some.
    static func setMarks(_ glyphs: inout [ShapedItem.Glyph], of units: [UInt16], _ face: FontFace) {
        for index in glyphs.indices {
            guard let category = Unicode.Scalar(units[glyphs[index].cluster])?.properties.generalCategory else { continue }
            let advance = Float(face.verticalPlace(of: glyphs[index].glyph).advance)
            if category == .enclosingMark, index > 0 {
                let letter = Float(face.verticalPlace(of: glyphs[index - 1].glyph).advance)
                glyphs[index - 1].xAdvance = 0
                (glyphs[index].xAdvance, glyphs[index].xOffset, glyphs[index].yOffset) = (max(letter, advance), 0, 0)
            } else if category == .nonspacingMark, face.table("GPOS") == nil || face.tables.glyphClass(of: Int(glyphs[index].glyph)).map({ $0 != 3 }) == true {
                (glyphs[index].xAdvance, glyphs[index].xOffset, glyphs[index].yOffset) = (advance, 0, 0)
            }
        }
    }

    /// How much further than across each character's glyphs go down, by the index the character starts at.
    static func rooms(_ parts: [StyleRun], of units: [UInt16], _ shaper: TextShaper) -> [Int: Double] {
        guard let first = parts.first?.range.lowerBound, let end = parts.last?.range.upperBound else { return [:] }
        let text = Array(units[first ..< end]), characters = CharacterStarts(text)
        let runs = parts.map { part in
            var style = part.style
            style.kerning = nil
            return StyleRun(range: part.range.lowerBound - first ..< part.range.upperBound - first, style: style)
        }
        var rooms: [Int: Double] = [:]
        for placed in Typesetter(StyledText(utf16: text, runs: runs), shaper: shaper).line(0 ..< text.count).runs {
            for glyph in placed.run.glyphs {
                // Marks have no room of their own.
                let room = glyph.advance == 0 ? 0 : placed.run.font.verticalForm(of: glyph.id).advance + glyph.down - glyph.advance
                rooms[first + characters[glyph.stringIndex], default: 0] += room
            }
        }
        return rooms
    }
}

/// Where the character that each unit of a text is in starts.
struct CharacterStarts {

    private var starts: [Int] = []

    init(_ units: some Collection<UInt16>) {
        for character in String(decoding: units, as: UTF16.self) {
            starts.append(contentsOf: repeatElement(starts.count, count: character.utf16.count))
        }
    }

    subscript(index: Int) -> Int { starts.indices.contains(index) ? starts[index] : index }
}
#endif
