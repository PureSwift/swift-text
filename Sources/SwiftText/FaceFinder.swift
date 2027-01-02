#if Shaping
/// Finds what each character of a text is drawn in, one after the other: the style's own font if it has it, else one that stands in for it.
///
/// QUIRK: Up to the next character that the style's own font has, one that stood in for it before does so again for all it has, so that ideographs
/// after kana are in the font of those. Observed on macOS 27.0.1 with 90 texts in three fonts, and with 8 attributes that change in them.
struct FaceFinder {
    private let shaper: TextShaper
    private var style: TextStyle?
    /// The style's own face.
    private var own: FontFace?
    /// Where characters of one scalar went that a font lacks, as most text has few of them many times.
    private var others: [Unicode.Scalar: FontFace] = [:]
    /// The fonts that the characters since the last one of the style's own font went to.
    private var used: [FontFace] = []

    /// Where kana and ideographs next to one another were found to be drawn in one face, for a text that is gone through again in the same way.
    private(set) var stretches: [(range: Range<Int>, face: FontFace)] = []

    init(_ shaper: TextShaper) { self.shaper = shaper }

    /// Goes on with characters of a style. One that only differs in what is between them, as where some have tracking, is the same.
    mutating func start(_ style: TextStyle) {
        var style = style
        // Text set from top to bottom may have other fonts stand in.
        if style.kerning != nil { style.kerning = nil }
        if style.features.contains(where: { $0.tag != "vrt2" }) { style.features.removeAll { $0.tag != "vrt2" } }
        if !style.stopsAtZero { style.stopsAtZero = true }
        if style == self.style { return }
        used = []
        if style.font.face != self.style?.font.face || style.language != self.style?.language || style.features != self.style?.features
            || style.font.fallbacks != self.style?.font.fallbacks { others = [:] }
        (self.style, own) = (style, style.font.face)
    }

    /// Goes on after characters that are all the style's own font's, or with another part of a text.
    mutating func skipOwn() { used = [] }

    /// Keeps where a kana or an ideograph was found to be drawn.
    mutating func keep(_ face: FontFace, at index: Int) {
        if let last = stretches.indices.last, stretches[last].range.upperBound == index, stretches[last].face == face {
            stretches[last].range = stretches[last].range.lowerBound ..< index + 1
        } else {
            stretches.append((index ..< index + 1, face))
        }
    }

    /// Forgets those, where a text has parts that are found anew.
    mutating func forgetStretches() { stretches = [] }

    /// The face of the next character.
    ///
    /// - Parameter scalar: The only scalar of the character, if it has one.
    mutating func face(for scalar: Unicode.Scalar?, _ character: () -> Character) -> FontFace? {
        guard let own else { return nil }
        if let scalar, !scalar.needsGlyph || own.glyph(for: scalar) != nil {
            if !used.isEmpty { used = [] }
            return own
        }
        // Pictures are of none of these, so the one before is taken whatever else would be found.
        if let scalar, isWideAlone(scalar), scalar.value >= 0x3041, let first = used.first, first.glyph(for: scalar) != nil { return first }
        guard let style else { return nil }
        let found: FontFace
        if let scalar {
            if let known = others[scalar] {
                found = known
            } else {
                found = shaper.face(for: scalar, in: style)
                others[scalar] = found
            }
        } else {
            found = shaper.face(for: character(), in: style)
        }
        if found == own { used = [] }
        // Emoji are only drawn as pictures where they are found to be.
        guard found != own, found != used.first, !found.hasPictures else { return found }
        // One of a single scalar is made from it, which is less work than to read it from the text.
        let character = scalar.map { Character($0) } ?? character()
        let face = used.first { $0.covers(character) } ?? found
        // A font with a box for every character would keep all that follow.
        if !used.contains(face), !face.hasEveryCharacter { used.append(face) }
        // A joiner or a variation selector at its end is the style's own font's.
        if scalar == nil, character.unicodeScalars.last?.needsGlyph == false { used = [] }
        return face
    }
}
#endif
