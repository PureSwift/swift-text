#if Shaping
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import FreeTypeSwift
import HarfBuzzSwift
import SwiftTextFont

/// A face of a font file, with a variable font's axes set: what text is shaped with, at any size.
///
/// A face doesn't change once made, and can be used from several threads at once. Faces are equal
/// only to themselves, so make each once and keep it.
public final class FontFace: Sendable {

    /// Shapes in font units, so one shaped text serves every size.
    let harfBuzz: HarfBuzzFont
    /// The same font for shaping, with parts of units where Core Text has them.
    let shaping: HarfBuzzFont
    /// What its place on its axes adds to advances, where Core Text has parts of units.
    private let changes: VariedAdvances?
    /// What its place on its axes adds to the advances and places of glyphs in vertical text.
    let verticalChanges: VariedAdvances?

    private let freeType: FreeTypeFace

    /// What the font's file says beside its glyphs: its names, axes and heights, for where this is on the axes.
    public let tables: FontTables

    /// How the font says its glyphs make a line wider, if it does.
    let justification: JustificationTable?

    /// The glyphs of the first characters, which most text is of; the greatest number for one it has none for.
    private let firstGlyphs: [UInt32]

    /// Whether it joins letters at places that go up and down.
    let joinsAtHeights: Bool

    /// Whether it has places for accents, on some letters at least.
    let placesMarks: Bool

    /// Whether it kerns with GPOS.
    let kernsByPlaces: Bool

    /// What HarfBuzz, which isn't told the size, adds to the advance of each character, in font units: what the `trak` table of a font with a `STAT`
    /// table has for 12 points. It is taken off again, as the tracking for the size is a font's ``Font/tracking``.
    let shapedTracking: Float

    /// The kerning by classes that HarfBuzz reads otherwise than the font means it, if any.
    let classKerning: ClassKerning?

    /// Whether the letters of each script are a run of their own.
    let splitsScripts: Bool

    /// Whether its glyphs are pictures or in colors, as those of emoji are.
    let hasPictures: Bool

    /// What takes work to find out about the glyphs.
    let known = Locked(KnownGlyphs())

    /// What its first letters look like before each other, once it is asked for; `nil` in a font whose texts aren't shaped as their pairs are.
    let letterPairs = Locked<LetterPairs??>(nil)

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
        let harfBuzz = try HarfBuzzFace(path: path, index: index)
        guard let file = FontFile(path: path) else { throw SfntError.notAFont }
        try self.init(harfBuzz: harfBuzz, freeType: FreeTypeFace(library: FreeTypeLibrary(), path: path, index: index),
                      tables: file, file: (path, index), index: index, variations: variations)
    }

    /// Opens a face of in-memory font data, which is copied.
    public convenience init(data: Data, index: Int = 0, variations: [String: Double] = [:]) throws {
        let harfBuzz = try HarfBuzzFace(data: data, index: index)
        guard let file = FontFile(data: data) else { throw SfntError.notAFont }
        try self.init(harfBuzz: harfBuzz, freeType: FreeTypeFace(library: FreeTypeLibrary(), data: data, index: index),
                      tables: file, file: nil, index: index, variations: variations)
    }

    /// Opens a face of a file that was read before, as one with several faces is only read once.
    ///
    /// - Parameter path: Where the file is; `nil` for one from memory, whose bytes are copied.
    public convenience init(file: FontFile, path: String?, index: Int = 0, variations: [String: Double] = [:]) throws {
        if let path {
            try self.init(harfBuzz: HarfBuzzFace(path: path, index: index),
                          freeType: FreeTypeFace(library: FreeTypeLibrary(), path: path, index: index),
                          tables: file, file: (path, index), index: index, variations: variations)
        } else {
            let data = file.bytes.withUnsafeBytes { Data($0) }
            try self.init(harfBuzz: HarfBuzzFace(data: data, index: index),
                          freeType: FreeTypeFace(library: FreeTypeLibrary(), data: data, index: index),
                          tables: file, file: nil, index: index, variations: variations)
        }
    }

    /// Where on its axes FreeType is asked for outlines: just before the end of an axis for which `avar` has two values at its end.
    ///
    /// Core Text takes the first of the two, as the metrics of the font do, and FreeType the second, whose letters are far bolder.
    /// Observed on macOS 27.0.1 with each PingFang font at the end of its weights.
    static func outlinePlaces(_ places: [String: Double], axes: [FreeTypeSwift.VariationAxis], avar: TableBytes?) -> [String: Double] {
        guard let avar, avar.u16(0) == 1 else { return places }
        var places = places, record = 8
        for axis in axes {
            guard let count = avar.u16(record) else { break }
            let last = record + 2 + (count - 1) * 4
            if count > 1, avar.i16(last) == 0x4000, avar.i16(last - 4) == 0x4000, let place = places[axis.tag], place >= axis.maximum {
                places[axis.tag] = axis.maximum - (axis.maximum - axis.defaultValue) / 65536
            }
            record += 2 + count * 4
        }
        return places
    }

    private init(harfBuzz face: HarfBuzzFace, freeType: consuming FreeTypeFace, tables file: FontFile,
                 file location: (path: String, index: Int)?, index: Int, variations: [String: Double]) throws {
        let harfBuzz = try HarfBuzzFont(face: face, variations: variations.mapValues { Float($0) })
        if !variations.isEmpty, freeType.isVariable {
            try freeType.setVariation(Self.outlinePlaces(variations, axes: freeType.variationAxes, avar: file.table(FontFile.tag("avar"), face: index)))
        }
        let places = Dictionary(variations.map { (FontFile.tag($0.key), $0.value) }) { $1 }
        guard let tables = FontTables(file: file, face: index, variations: places, letterHeight: { letter in
            harfBuzz.glyph(for: letter).flatMap { Self.outline(of: $0, in: freeType) }.flatMap {
                Font.elements($0, scale: 1).bounds?.top
            } ?? 0
        }) else { throw SfntError.missingTable }
        self.tables = tables
        justification = tables.table("just").flatMap(JustificationTable.init)
        joinsAtHeights = tables.joinsAtHeights
        placesMarks = tables.placesMarks
        kernsByPlaces = tables.kernsByPlaces
        shapedTracking = tables.table("STAT") == nil ? 0 : Float(tables.tracking(at: 12))
        // QUIRK: These are one run whatever their tables say. Observed on macOS 27.0.1; `AttributedTextTests` pins it.
        splitsScripts = !tables.treatsScriptsAlike && !["Arial", "Times New Roman", "Courier New"].contains(freeType.familyName)
        hasPictures = ["sbix", "CBDT", "COLR"].contains { tables.table($0) != nil }
        // QUIRK: A face with a map of symbols and a Unicode map has only what the Unicode map gives the first characters, where HarfBuzz
        // gives them the symbols too. Observed on macOS 27.0.1 in the glyphs and the fonts of runs of Hoefler Text Ornaments, which other
        // fonts draw letters for; `FontFaceTests` pins it.
        let letters = tables.table("cmap").flatMap(SymbolLetters.init)
        firstGlyphs = (0 ..< 0x300).map { value in
            let scalar = Unicode.Scalar(value)!
            if let letters, value < 0x100, letters.glyph(for: scalar) == nil { return .max }
            return harfBuzz.glyph(for: scalar) ?? .max
        }
        // Core Text keeps the parts of units that an HVAR table gives, and rounds the advances of variable fonts without one
        // (observed on macOS 27.0.1).
        changes = tables.variations.isEmpty ? nil : VariedAdvances(tables)
        verticalChanges = tables.variations.isEmpty ? nil : VariedAdvances(tables, isVertical: true)
        // HarfBuzz leaves out what a kern table changes along the axes, so it gets one for this place.
        // It reads the advance of a glyph made of others otherwise than Core Text too, so the changes of those are as Core Text reads them.
        var shaped: HarfBuzzFace?
        let composites = tables.variedComposites
        var replaced = [FontFile.tag("kern"): tables.variedKerning, FontFile.tag("gvar"): composites].compactMapValues { $0.map(TableBytes.init) }
        if !replaced.isEmpty {
            let bytes = FontFile.bytes(of: file.tags(face: index).compactMap { tag in (replaced[tag] ?? file.table(tag, face: index)).map { (tag, $0) } })
            shaped = try bytes.map { try HarfBuzzFace(data: Data($0)) }
            replaced = [:]
        }
        let measuring = try composites != nil ? shaped.map { try HarfBuzzFont(face: $0, variations: variations.mapValues { Float($0) }) } : nil
        self.harfBuzz = measuring ?? harfBuzz
        shaping = changes != nil || shaped != nil ? try HarfBuzzFont(face: shaped ?? face, size: Float(face.unitsPerEm), variations: variations.mapValues { Float($0) }) : measuring ?? harfBuzz
        let shaping = shaping, firstGlyphs = firstGlyphs
        classKerning = tables.table("kerx").flatMap(ClassKerning.init).flatMap { Self.isMisread($0, by: shaping, firstGlyphs) ? $0 : nil }
        unitsPerEm = face.unitsPerEm
        ascent = freeType.designAscender
        descent = -freeType.designDescender
        leading = max(0, freeType.designLineHeight - freeType.designAscender + freeType.designDescender)
        self.file = location
        self.variations = variations
        familyName = freeType.familyName
        styleName = freeType.styleName
        self.freeType = freeType
    }

    /// Whether HarfBuzz reads a table's classes as numbers of values, where they are places in bytes: it then gives pairs the kerning of
    /// others. It is tried with the first two printing characters whose kerning the two ways differ for.
    private static func isMisread(_ kerning: ClassKerning, by font: HarfBuzzFont, _ glyphs: [UInt32]) -> Bool {
        func advances(_ units: [UInt16]) -> Float {
            font.shape(utf16: units, features: [], direction: .leftToRight, script: nil, language: Language("en"), clusters: .characters).glyphs.reduce(0) { $0 + $1.xAdvance }
        }
        for left in 0x21 ..< 0x7F where glyphs[left] != .max {
            for right in 0x21 ..< 0x7F where glyphs[right] != .max {
                let values = kerning.byClasses(left: Int(glyphs[left]), right: Int(glyphs[right]))
                guard values.asBytes != values.asValues else { continue }
                let found = advances([UInt16(left), UInt16(right)]) - advances([UInt16(left)]) - advances([UInt16(right)])
                let pairs = kerning.byPairs(left: Int(glyphs[left]), right: Int(glyphs[right]))
                return found == Float(pairs + values.asValues)
            }
        }
        return false
    }

    /// The glyph the font has for a character, or `nil` if it has none.
    public func glyph(for scalar: Unicode.Scalar) -> UInt32? {
        guard scalar.value < 0x300 else { return harfBuzz.glyph(for: scalar) }
        let glyph = firstGlyphs[Int(scalar.value)]
        return glyph == .max ? nil : glyph
    }

    /// Whether all of a text is of the first characters, and what shows of it has glyphs.
    func hasFirst(_ units: ArraySlice<UInt16>) -> Bool {
        units.allSatisfy { $0 < 0x300 && (firstGlyphs[Int($0)] != .max || Unicode.Scalar($0)?.needsGlyph == false) }
    }

    /// Whether it has a glyph for what isn't even a character, as a font of last resort does.
    var hasEveryCharacter: Bool { glyph(for: "\u{1FFFE}") != nil }

    /// Whether the font can draw a user-perceived character: it has a glyph for each scalar that
    /// shows, as they are written or in either of Unicode's normal forms, which shaping tries.
    public func covers(_ character: Character) -> Bool {
        // A space does for one that lines don't break at.
        func covers(_ scalar: Unicode.Scalar) -> Bool { glyph(for: scalar) != nil || !scalar.needsGlyph || scalar == "\u{A0}" && glyph(for: " ") != nil }
        let scalars = character.unicodeScalars
        func coversOther() -> Bool { Normalization.composed(scalars).allSatisfy(covers) || Normalization.decomposed(scalars).allSatisfy(covers) }
        // Most of those asked about again and again are one scalar.
        guard let scalar = scalars.first, scalars.index(after: scalars.startIndex) == scalars.endIndex else { return scalars.allSatisfy(covers) || coversOther() }
        if covers(scalar) { return true }
        if let covers = known.withLock({ $0.covered[scalar] }) { return covers }
        let covers = coversOther()
        known.withLock { $0.covered[scalar] = covers }
        return covers
    }

    /// The part of a unit that a glyph's advance has besides what HarfBuzz gives, which is rounded.
    func advanceRemainder(of glyph: UInt32) -> Double {
        guard changes != nil else { return 0 }
        return known.withLock { advanceRemainder(of: glyph, in: &$0) }
    }

    /// The same, for one that holds what is known of the glyphs already and so can't wait for it.
    func advanceRemainder(of glyph: UInt32, in known: inout KnownGlyphs) -> Double {
        guard let changes else { return 0 }
        func remainder() -> Double {
            let change = changes.change(of: glyph)
            return change - change.rounded()
        }
        // Found once for each glyph: text is shaped again and again, and the tables of a variable font take work to read.
        guard glyph < tables.glyphCount else { return remainder() }
        if known.remainders.isEmpty { known.remainders = [Double](repeating: .nan, count: tables.glyphCount) }
        let kept = known.remainders[Int(glyph)]
        if !kept.isNaN { return kept }
        let found = remainder()
        known.remainders[Int(glyph)] = found
        return found
    }

    /// A glyph's advance in font units, before kerning or other adjustments.
    func horizontalAdvance(of glyph: UInt32) -> Double { Double(harfBuzz.horizontalAdvance(of: glyph)) + advanceRemainder(of: glyph) }

    /// The same, for one that holds what is known of the glyphs already.
    func horizontalAdvance(of glyph: UInt32, in known: inout KnownGlyphs) -> Double {
        Double(harfBuzz.horizontalAdvance(of: glyph)) + advanceRemainder(of: glyph, in: &known)
    }

    /// A glyph's outline in font units, y up, or `nil` for a glyph that has none, such as an image.
    func outline(of glyph: UInt32) -> FreeTypeSwift.GlyphOutline? {
        Self.outline(of: glyph, in: freeType)
    }

    /// How far above its box a glyph's place in vertical text is where the face is on its axes, in units: as far
    /// as the points that its outline has for it are moved.
    func variedTop(of glyph: UInt32) -> Double? {
        (try? freeType.glyph(at: glyph, flags: [.noScale, .noHinting]))?.metrics.verticalBearingY
    }

    private static func outline(of glyph: UInt32, in freeType: borrowing FreeTypeFace) -> FreeTypeSwift.GlyphOutline? {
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
        if value >= 0x20, value < 0x7F || value >= 0xA0 && value < 0x2028 { return false }
        return properties.generalCategory == .control || value == 0x2028 || value == 0x2029
    }

    /// Whether it shows nothing itself, as a joiner doesn't. The first such character is U+00AD.
    var isIgnorable: Bool {
        value >= 0xAD && properties.isDefaultIgnorableCodePoint || 0xFFF9 ... 0xFFFB ~= value
    }

    /// Whether text is shaped as if it weren't there: letters on each side of it join, and are kerned.
    ///
    /// QUIRK: These are the controls that aren't spaces, a soft hyphen, a space of no width, and what sets directions, embeds notes or ends beams. Joiners
    /// and variation selectors aren't, and the fillers of Hangul only are where the font hasn't them. Observed on macOS 27.0.1 with each character
    /// between two letters in six fonts; `InvisibleTests` pins it.
    func isLeftOut(of face: FontFace) -> Bool {
        switch value {
        case 0x20 ..< 0x7F: false
        case ..<0x20, 0x7F ..< 0xA0: !properties.isWhitespace
        case 0xAD, 0x61C, 0x17B4, 0x17B5, 0x200B, 0x200E, 0x200F, 0x202A ... 0x202E, 0x2060 ... 0x2064, 0x2066 ... 0x206F, 0xFEFF, 0xFFF9 ... 0xFFFB,
             0x1BCA0 ... 0x1BCA3, 0x1D173 ... 0x1D17A: true
        case 0x115F, 0x1160, 0x3164, 0xFFA0: face.glyph(for: self) == nil
        default: false
        }
    }

    /// Whether a font must have a glyph for it to show: not a control, nor a character such as a
    /// joiner or a variation selector that only affects its neighbors.
    var needsGlyph: Bool {
        // Kana and ideographs all do.
        if value >= 0x3001, value < 0xFFFF, isAlone(UInt16(value)) { return true }
        return !isControl && !isIgnorable
    }
}
#endif
