#if Shaping
private import CHarfBuzz
import HarfBuzzSwift

/// The glyphs of part of a text in one font, script and direction.
public struct GlyphRun: Hashable, Sendable {

    /// The part of the text it draws, in UTF-16 units.
    public let range: Range<Int>

    /// The style of the text it draws. ``font`` is the font it is drawn in, which isn't the style's
    /// where that lacks the characters.
    public let style: TextStyle
    public let font: Font

    /// An ISO 15924 code, such as `Latn`; `Zyyy` for text that has no letters.
    public let script: String

    /// How deeply directions are nested where it is: even for text that runs left to right, and odd for
    /// right to left. A line's runs are put in order by it.
    public let level: UInt8

    public var isRightToLeft: Bool { level % 2 == 1 }

    /// From left to right, whichever way the text reads.
    public internal(set) var glyphs: [Glyph]

    /// How much of its last glyph's advance is the font's kerning to the first of the run at its right.
    var kerningAtEnd = 0.0

    /// How far the font, or the style's box, goes above the baseline.
    public var ascent: Double { style.box?.ascent ?? font.ascent }

    /// How far it goes below the baseline; positive.
    public var descent: Double { style.box?.descent ?? font.descent }

    /// The gap the font asks for between lines.
    public var leading: Double { style.box == nil ? font.leading : 0 }

    /// The sum of the glyphs' advances.
    public var width: Double { glyphs.reduce(0) { $0 + $1.advance } }

    /// Where each glyph is drawn, from the run's left end on the baseline.
    public var positions: [Point] {
        var x = 0.0
        return glyphs.map { glyph in
            defer { x += glyph.advance }
            return Point(x: x + glyph.offset.x, y: glyph.offset.y)
        }
    }
}

/// A glyph of a run, in points with y up.
public struct Glyph: Hashable, Sendable {

    /// The glyph's index in the font.
    public let id: UInt32

    /// The UTF-16 index in the text of the first character it draws.
    public let stringIndex: Int

    /// From its place to the next glyph's.
    public internal(set) var advance: Double

    /// Where it is drawn from its place, as a mark is over its base.
    public let offset: Point

    /// Whether shaping the text on each side of a break here would give other glyphs or kerning.
    public let isUnsafeToBreak: Bool

    /// How much of its advance is its style's kerning.
    var addedRoom = 0.0
}

/// Turns text into glyphs.
///
/// Text is split where its style, script or font changes, each character the style's font lacks
/// going to a fallback font, and is shaped by HarfBuzz, parts beside each other in one font together. What was shaped is kept, so text
/// measured again and again is shaped once. A shaper can be used from several threads at once.
///
/// To break text into lines, and put text that mixes directions in order, use a ``Typesetter``.
public final class TextShaper: Sendable {

    private let fallback: any FontFallback
    private let cache: Locked<ShapingCache>
    /// The fonts that stand in for others, by what they were before ``fallback`` adjusted them.
    private let adjusted = Locked([Font: Font]())

    /// - Parameters:
    ///   - fallback: Finds fonts for characters a text's own font lacks.
    ///   - cacheLimit: About how many shaped parts of texts to keep.
    public init(fallback: any FontFallback = SystemFontFallback.shared, cacheLimit: Int = 4096) {
        self.fallback = fallback
        cache = Locked(ShapingCache(limit: cacheLimit))
    }

    /// Shapes a text. The runs are in the order of the text, not of a line, and together cover it.
    ///
    /// - Parameter direction: The direction of its paragraphs.
    public func shape(_ text: StyledText, direction: WritingDirection = .natural) -> [GlyphRun] {
        shape(items(in: text, directions: DirectionalText(text.units, direction: direction)), of: text).runs
    }

    // MARK: Splitting

    struct Item: Hashable {
        var range: Range<Int>
        var style: TextStyle
        var face: FontFace
        var script: String
        var level: UInt8
    }

    /// The parts of a text that are shaped each on its own.
    func items(in text: StyledText, directions: DirectionalText) -> [Item] {
        var items: [Item] = []
        let scripts = ScriptItemizer.runs(in: text.units)
        var number = 0
        // Where characters of one scalar went that a font lacks, as most text has few of them many times. It is kept
        // while the font and the language stay.
        var own: FontFace?, language: String?, others: [Unicode.Scalar: FontFace] = [:]
        for run in text.runs {
            // Characters are found within a style, so one whose parts differ in style is split.
            var index = run.range.lowerBound
            // The item being put together; its face is nil before the first.
            var start = index, face: FontFace?, script = ScriptItemizer.common, level: UInt8 = 0
            if run.style.font.face != own || run.style.language != language {
                (own, language, others) = (run.style.font.face, run.style.language, [:])
            }
            func find(_ scalar: Unicode.Scalar?, _ character: () -> Character) -> FontFace {
                guard let scalar else { return self.face(for: character(), in: run.style) }
                if !scalar.needsGlyph || run.style.font.face.glyph(for: scalar) != nil { return run.style.font.face }
                if let known = others[scalar] { return known }
                let found = self.face(for: character(), in: run.style)
                others[scalar] = found
                return found
            }
            func finish() {
                guard let face else { return }
                items.append(Item(range: start ..< index, style: run.style, face: face, script: script, level: level))
            }
            forEachCharacter(in: text.units, run.range) { range, scalar, character in
                while number < scripts.count, scripts[number].range.upperBound <= index { number += 1 }
                let nextScript = number < scripts.count ? scripts[number].script : ScriptItemizer.common
                let nextFace = find(scalar, character)
                let nextLevel = directions.levels[index]
                if nextFace != face || nextScript != script || nextLevel != level {
                    finish()
                    (start, face, script, level) = (index, nextFace, nextScript, nextLevel)
                }
                index = range.upperBound
            }
            finish()
        }
        return items
    }

    /// The face a character is drawn in: the style's if it has it, else a fallback. If no font has
    /// all of it, as with a rare mark, the one that has its first scalar.
    private func face(for character: Character, in style: TextStyle) -> FontFace {
        let own = style.font.face
        if own.covers(character) { return own }
        if let face = fallback.face(for: character, insteadOf: own, language: style.language) { return face }
        guard let base = character.unicodeScalars.first, character.unicodeScalars.count > 1 else { return own }
        if own.covers(Character(base)) { return own }
        return fallback.face(for: Character(base), insteadOf: own, language: style.language) ?? own
    }

    /// The font of a face that text in a font is drawn in.
    private func font(_ face: FontFace, for font: Font) -> Font {
        if face == font.face { return font }
        let other = Font(face: face, size: font.size, matrix: font.matrix)
        if let known = adjusted.withLock({ $0[other] }) { return known }
        // Asked for outside the lock, as shaping is.
        let found = fallback.adjusted(other)
        adjusted.withLock { known in
            if known.count >= Self.adjustedLimit { known = [:] }
            known[other] = found
        }
        return found
    }

    /// How many fonts that stand in for others to keep.
    private static let adjustedLimit = 256

    /// The font that draws a character that another lacks; `nil` if there is none.
    func font(for character: Character, insteadOf font: Font, language: String?) -> Font? {
        fallback.face(for: character, insteadOf: font.face, language: language).map { self.font($0, for: font) }
    }

    // MARK: Shaping

    /// How many characters on each side of an item HarfBuzz looks at, which is no more than five.
    private static let contextLength = 10

    /// - Parameters:
    ///   - joins: Whether letters at the item's ends join those beside it in the text.
    ///   - bounds: Where the text is that they may join, if not all of it.
    func shape(_ item: Item, of text: StyledText, joins: Bool = true, within bounds: Range<Int>? = nil) -> GlyphRun {
        if let box = item.style.box { return boxes(item, box, of: text) }
        let context = joins ? context(of: item.range, in: text, within: bounds) : item.range
        return shape(item, of: text, as: shaped(item, context, of: text, features: item.shapedFeatures), in: context)
    }

    /// An item's text and a little on each side.
    func context(of range: Range<Int>, in text: StyledText, within bounds: Range<Int>?) -> Range<Int> {
        let bounds = bounds ?? text.units.indices
        return max(bounds.lowerBound, range.lowerBound - Self.contextLength) ..< min(bounds.upperBound, range.upperBound + Self.contextLength)
    }

    /// An item's glyphs, whose clusters are indexes of its context.
    ///
    /// - Parameters:
    ///   - features: What to ask of the font for all of it.
    ///   - ranged: What to ask for parts of it.
    func shaped(_ item: Item, _ context: Range<Int>, of text: StyledText, features: [FontFeature], ranged: [RangedFeature] = []) -> ShapedItem {
        let key = ShapingCache.Key(
            face: item.face,
            units: Array(text.units[context]),
            range: item.range.lowerBound - context.lowerBound ..< item.range.upperBound - context.lowerBound,
            script: item.script,
            isRightToLeft: item.level % 2 == 1,
            language: item.style.language,
            features: features,
            ranged: ranged
        )
        // Shaped outside the lock: two threads may both shape a text new to them, to the same glyphs.
        if let known = cache.withLock({ $0[key] }) { return known }
        let shaped = Self.shape(key)
        cache.withLock { $0[key] = shaped }
        return shaped
    }

    /// An item drawn by glyphs whose clusters are indexes of a context.
    func shape(_ item: Item, of text: StyledText, as shaped: ShapedItem, in context: Range<Int>) -> GlyphRun {
        let font = font(item.face, for: item.style.font)
        let scale = font.scale, slant = font.kerningSlant
        // The shaper adds a font's tracking to advances too, which isn't kerning.
        let tracking = slant == 0 ? 0 : font.shapedTracking
        var glyphs = shaped.glyphs.map { glyph in
            var advance = Double(glyph.xAdvance) * scale, x = Double(glyph.xOffset) * scale
            // Marks take no room, and aren't kerned.
            if slant != 0, glyph.xAdvance != 0 {
                advance += (Double(glyph.xAdvance) - item.face.horizontalAdvance(of: glyph.glyph) - tracking) * slant
                // A letter that is moved only along the line has a part of the kerning before it.
                if glyph.yOffset == 0 { x += Double(glyph.xOffset) * slant }
            }
            return Glyph(id: glyph.glyph, stringIndex: context.lowerBound + glyph.cluster, advance: advance,
                         offset: Point(x: x, y: Double(glyph.yOffset) * scale), isUnsafeToBreak: glyph.isUnsafeToBreak)
        }
        if let kerning = item.style.kerning, kerning != 0 {
            Self.add(kerning, to: &glyphs, of: text.units, in: item.range, stopsAtZero: item.style.stopsAtZero)
        }
        return GlyphRun(range: item.range, style: item.style, font: font, script: item.script, level: item.level, glyphs: glyphs)
    }

    /// Adds room at the right of each user-perceived character, but for tabs, which go to their stops.
    ///
    /// - Parameter stopsAtZero: Whether none takes less than no room then.
    private static func add(_ kerning: Double, to glyphs: inout [Glyph], of units: [UInt16], in range: Range<Int>, stopsAtZero: Bool) {
        // The number of the character each unit is in.
        var characters: [Int] = []
        for (number, character) in String(decoding: units[range], as: UTF16.self).enumerated() {
            characters.append(contentsOf: repeatElement(number, count: character.utf16.count))
        }
        func character(_ position: Int) -> Int { characters[glyphs[position].stringIndex - range.lowerBound] }
        for position in glyphs.indices where units[glyphs[position].stringIndex] != 0x09 {
            guard position + 1 == glyphs.count || character(position) != character(position + 1) else { continue }
            let natural = glyphs[position].advance, advance = stopsAtZero ? max(0, natural + kerning) : natural + kerning
            glyphs[position].advance = advance
            glyphs[position].addedRoom = advance - natural
        }
    }

    /// A box for each character. Its glyph is the font's, for callers that want one.
    private func boxes(_ item: Item, _ box: Box, of text: StyledText) -> GlyphRun {
        let space = item.face.glyph(for: " ") ?? 0
        var glyphs: [Glyph] = []
        var index = item.range.lowerBound
        for scalar in String(decoding: text.units[item.range], as: UTF16.self).unicodeScalars {
            let id = scalar.isControl || scalar == "\u{FFFC}" ? space : item.face.glyph(for: scalar) ?? space
            glyphs.append(Glyph(id: id, stringIndex: index, advance: box.width, offset: Point(x: 0, y: 0), isUnsafeToBreak: false))
            index += UTF16.width(scalar)
        }
        if item.level % 2 == 1 { glyphs.reverse() }
        return GlyphRun(range: item.range, style: item.style, font: font(item.face, for: item.style.font),
                        script: item.script, level: item.level, glyphs: glyphs)
    }

    private static func shape(_ key: ShapingCache.Key) -> ShapedItem {
        // Controls are shaped as spaces, as few fonts have glyphs for them, and take no room.
        let controls = Set(key.range.filter { index in
            Unicode.Scalar(key.units[index]).map(\.isControl) ?? false
        })
        var units = key.units
        for index in controls { units[index] = 0x20 }

        let script = Script(key.script) ?? .common
        // Letters made to run the other way are shaped as they are drawn, which is what HarfBuzz does, or as they are
        // written, and then turned around.
        let isTurned = key.isRightToLeft && !isRightToLeft(script: key.script) && key.face.tables.kernsAsWritten
        var features = key.features
        if isTurned {
            mirror(&units, in: key.range, face: key.face)
            // A morx table's ligatures are of letters as they are drawn, where few are beside each other that have one.
            if key.face.tables.table("morx") != nil { features.append(FontFeature("liga", 0)) }
        }
        let shaped = key.face.shaping.shape(
            utf16: units,
            range: key.range,
            features: features.compactMap { try? Feature(tag: $0.tag, value: UInt32(clamping: $0.value)) }
                + key.ranged.compactMap { try? Feature(tag: $0.feature.tag, value: UInt32(clamping: $0.feature.value), range: $0.range) },
            direction: key.isRightToLeft && !isTurned ? .rightToLeft : .leftToRight,
            script: script,
            // Without a language HarfBuzz would take the process's, and shape differently by locale.
            language: Language(key.language ?? "und"),
            clusters: .characters
        )
        var glyphs = shaped.glyphs.compactMap { glyph -> ShapedItem.Glyph? in
            // A character that shows nothing, such as a joiner, comes back as a space with no advance.
            // It is left out, as Core Text leaves it out, unless the font has a glyph for it.
            if glyph.xAdvance == 0, let scalar = scalar(at: glyph.cluster, in: key.units),
               scalar.isIgnorable, key.face.glyph(for: scalar) == nil {
                return nil
            }
            return ShapedItem.Glyph(glyph: glyph.glyph, cluster: glyph.cluster,
                             // A mark that takes no room still takes none.
                             xAdvance: glyph.xAdvance == 0 ? 0 : glyph.xAdvance + Float(key.face.advanceRemainder(of: glyph.glyph)),
                             xOffset: glyph.xOffset, yOffset: glyph.yOffset, isUnsafeToBreak: glyph.isUnsafeToBreak)
        }
        if isTurned { glyphs = turned(glyphs, of: key.units) }
        if !controls.isEmpty {
            for index in glyphs.indices where controls.contains(glyphs[index].cluster) {
                glyphs[index].xAdvance = 0
            }
        }
        if key.script == "Thai" || key.script == "Laoo", glyphs.count > 1 {
            // Sara am is drawn in two parts, and the first goes before a tone mark written ahead of
            // it. Core Text gives that part the mark's index, so that indexes never go backward.
            for index in glyphs.indices.dropLast().reversed() {
                glyphs[index].cluster = min(glyphs[index].cluster, glyphs[index + 1].cluster)
            }
        }
        return ShapedItem(glyphs: glyphs)
    }

    /// Whether a script's letters run from right to left on their own.
    private static func isRightToLeft(script: String) -> Bool {
        hb_script_get_horizontal_direction(hb_script_from_string(script, Int32(script.utf8.count))) == HB_DIRECTION_RTL
    }

    /// Puts the other of each pair, such as of brackets, in its place where a face has it.
    private static func mirror(_ units: inout [UInt16], in range: Range<Int>, face: FontFace) {
        for index in range {
            guard let scalar = Unicode.Scalar(units[index]), scalar.properties.isBidiMirrored,
                  let other = Unicode.Scalar(hb_unicode_mirroring(hb_unicode_funcs_get_default(), scalar.value)),
                  other.value <= 0xFFFF, face.glyph(for: other) != nil else { continue }
            units[index] = UInt16(other.value)
        }
    }

    /// Glyphs from left to right in the order of their text, from right to left. Those of one user-perceived
    /// character stay where they are to each other.
    private static func turned(_ glyphs: [ShapedItem.Glyph], of units: [UInt16]) -> [ShapedItem.Glyph] {
        var starts: [Int] = []
        for character in String(decoding: units, as: UTF16.self) {
            starts.append(contentsOf: repeatElement(starts.count, count: character.utf16.count))
        }
        var turned: [ShapedItem.Glyph] = [], end = glyphs.count
        while end > 0 {
            var start = end - 1
            while start > 0, starts[glyphs[start - 1].cluster] == starts[glyphs[end - 1].cluster] { start -= 1 }
            // Where the pen is before each, in the order of the text and then in the other.
            var before: Float = 0, places: [Float] = []
            for glyph in glyphs[start ..< end] {
                places.append(before)
                before += glyph.xAdvance
            }
            var pen: Float = 0
            for index in (start ..< end).reversed() {
                var glyph = glyphs[index]
                glyph.xOffset += places[index - start] - pen
                pen += glyph.xAdvance
                turned.append(glyph)
            }
            end = start
        }
        return turned
    }

    static func scalar(at index: Int, in units: [UInt16]) -> Unicode.Scalar? {
        if UTF16.isLeadSurrogate(units[index]), index + 1 < units.count, UTF16.isTrailSurrogate(units[index + 1]) {
            return UTF16.decode(UTF16.EncodedScalar([units[index], units[index + 1]]))
        }
        return Unicode.Scalar(units[index])
    }
}

/// An item's glyphs in font units, with indexes into its key's units, so that they serve the same
/// text at any size and place.
struct ShapedItem: Sendable {

    struct Glyph: Sendable {
        let glyph: UInt32
        var cluster: Int
        var xAdvance: Float
        var xOffset: Float
        let yOffset: Float
        let isUnsafeToBreak: Bool
    }

    let glyphs: [Glyph]
}

/// The items shaped lately. It holds two generations: when the new one is half the limit the old one
/// is dropped, and an item used from the old one moves to the new.
struct ShapingCache: Sendable {

    struct Key: Hashable, Sendable {
        let face: FontFace
        /// The item's text and a little on each side, and the item's range in it.
        let units: [UInt16]
        let range: Range<Int>
        let script: String
        let isRightToLeft: Bool
        let language: String?
        let features: [FontFeature]
        /// The features asked of parts of the units.
        var ranged: [RangedFeature] = []
    }

    private let limit: Int
    private var new: [Key: ShapedItem] = [:]
    private var old: [Key: ShapedItem] = [:]

    init(limit: Int) {
        self.limit = limit
    }

    var count: Int { new.count + old.count }

    subscript(key: Key) -> ShapedItem? {
        mutating get {
            if let item = new[key] { return item }
            guard let item = old.removeValue(forKey: key) else { return nil }
            insert(item, for: key)
            return item
        }
        set {
            guard let newValue, limit > 0 else { return }
            insert(newValue, for: key)
        }
    }

    private mutating func insert(_ item: ShapedItem, for key: Key) {
        if new.count >= max(1, limit / 2) {
            old = new
            new = [:]
        }
        new[key] = item
    }
}
#endif
