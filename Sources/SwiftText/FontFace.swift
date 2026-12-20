#if Shaping
import Foundation
import FreeTypeSwift
import HarfBuzzSwift

/// A face of a font file, with a variable font's axes set: what text is shaped with, at any size.
///
/// A face doesn't change once made, and can be used from several threads at once. Faces are equal
/// only to themselves, so make each once and keep it.
public final class FontFace: Sendable {

    /// Shapes in font units, so one shaped text serves every size.
    let harfBuzz: HarfBuzzFont

    private let freeType: FreeTypeFace

    /// The size of the em square, which the metrics below are measured against.
    public let unitsPerEm: Int

    /// How far the font rises above the baseline, in font units.
    public let ascent: Int

    /// How far the font falls below the baseline, in font units; positive.
    public let descent: Int

    /// The gap the font asks for between lines, in font units.
    public let leading: Int

    /// The font's file and its place in it, for finding fonts like it; `nil` for one from memory.
    let file: (path: String, index: Int)?

    /// The axes set when it was opened.
    let variations: [String: Double]

    public let familyName: String
    public let styleName: String

    /// Opens a face of a font file.
    ///
    /// - Parameters:
    ///   - index: The face within a collection (`.ttc`).
    ///   - variations: Coordinates on a variable font's axes, such as `["wght": 700]`; axes left out
    ///     keep their defaults.
    public convenience init(path: String, index: Int = 0, variations: [String: Double] = [:]) throws {
        try self.init(harfBuzz: HarfBuzzFace(path: path, index: index),
                      freeType: FreeTypeFace(library: FreeTypeLibrary(), path: path, index: index),
                      file: (path, index), variations: variations)
    }

    /// Opens a face of in-memory font data, which is copied.
    public convenience init(data: Data, index: Int = 0, variations: [String: Double] = [:]) throws {
        try self.init(harfBuzz: HarfBuzzFace(data: data, index: index),
                      freeType: FreeTypeFace(library: FreeTypeLibrary(), data: data, index: index),
                      file: nil, variations: variations)
    }

    private init(harfBuzz face: HarfBuzzFace, freeType: consuming FreeTypeFace, file: (path: String, index: Int)?,
                 variations: [String: Double]) throws {
        harfBuzz = try HarfBuzzFont(face: face, variations: variations.mapValues { Float($0) })
        if !variations.isEmpty, freeType.isVariable {
            try freeType.setVariation(variations)
        }
        unitsPerEm = face.unitsPerEm
        ascent = freeType.designAscender
        descent = -freeType.designDescender
        leading = max(0, freeType.designLineHeight - freeType.designAscender + freeType.designDescender)
        self.file = file
        self.variations = variations
        familyName = freeType.familyName
        styleName = freeType.styleName
        self.freeType = freeType
    }

    /// The glyph the font has for a character, or `nil` if it has none.
    public func glyph(for scalar: Unicode.Scalar) -> UInt32? {
        harfBuzz.glyph(for: scalar)
    }

    /// Whether the font can draw a user-perceived character: it has a glyph for each scalar that
    /// shows, as they are written or in either of Unicode's normal forms, which shaping tries.
    public func covers(_ character: Character) -> Bool {
        func covers(_ scalars: some Sequence<Unicode.Scalar>) -> Bool {
            scalars.allSatisfy { !$0.needsGlyph || glyph(for: $0) != nil }
        }
        if covers(character.unicodeScalars) { return true }
        let string = String(character)
        return covers(string.precomposedStringWithCanonicalMapping.unicodeScalars)
            || covers(string.decomposedStringWithCanonicalMapping.unicodeScalars)
    }

    /// A glyph's outline in font units, y up, or `nil` for a glyph that has none, such as an image.
    func outline(of glyph: UInt32) -> GlyphOutline? {
        (try? freeType.glyph(at: glyph, flags: [.noScale, .noHinting]))?.outline
    }
}

extension FontFace: Hashable {

    public static func == (lhs: FontFace, rhs: FontFace) -> Bool {
        lhs === rhs
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }
}

extension Unicode.Scalar {

    /// A line end, tab or other control, which takes a place in the text but draws nothing.
    var isControl: Bool {
        // The first test is all that most text needs.
        if value >= 0x20, value < 0x7F { return false }
        return properties.generalCategory == .control || value == 0x2028 || value == 0x2029
    }

    /// Whether it shows nothing itself, as a joiner doesn't. The first such character is U+00AD.
    var isIgnorable: Bool {
        value >= 0xAD && properties.isDefaultIgnorableCodePoint
    }

    /// Whether a font must have a glyph for it to show: not a control, nor a character such as a
    /// joiner or a variation selector that only affects its neighbors.
    var needsGlyph: Bool {
        !isControl && !isIgnorable
    }
}
#endif
