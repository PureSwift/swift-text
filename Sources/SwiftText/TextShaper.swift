#if Shaping
private import CHarfBuzz
import HarfBuzzSwift
import SwiftTextFont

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

    /// How much of its last glyph's advance is what the text's last accents, right after a tab, reach past the end.
    var overhangAfterTab = 0.0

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

    /// The glyph's index in the font, or ``none``.
    public let id: UInt32

    /// What a line has in place of a glyph for a character that shows nothing, if it starts with one.
    public static let none: UInt32 = 0xFFFF

    /// The UTF-16 index in the text of the first character it draws.
    public let stringIndex: Int

    /// From its place to the next glyph's.
    public internal(set) var advance: Double

    /// Where it is drawn from its place, as a mark is over its base.
    public internal(set) var offset: Point

    /// Whether shaping the text on each side of a break here would give other glyphs or kerning.
    public let isUnsafeToBreak: Bool

    /// How much of its advance is its style's kerning.
    var addedRoom = 0.0

    /// Whether it only fills room after a letter that is joined to the one before it.
    var isFiller = false

    /// How much further it goes down than its height, in vertical text.
    var down = 0.0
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
    /// Whether anything that is shaped is kept.
    private let keepsShapes: Bool
    /// The fonts that stand in for others, by what they were before ``fallback`` adjusted them.
    private let adjusted = Locked([Font: Font]())
    /// The faces that characters of one scalar are drawn in, as found while the fallback's change count was this.
    private let faces = Locked((changes: 0, found: [FaceRequest: FontFace]()))

    /// - Parameters:
    ///   - fallback: Finds fonts for characters a text's own font lacks.
    ///   - cacheLimit: About how many shaped parts of texts to keep. With none, a text is shaped each time, which is less work for
    ///     texts that don't come again, or that their owner keeps.
    public init(fallback: any FontFallback = SystemFontFallback.shared, cacheLimit: Int = 4096) {
        self.fallback = fallback
        cache = Locked(ShapingCache(limit: cacheLimit))
        keepsShapes = cacheLimit > 0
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
    ///
    /// - Parameter finder: One that found some of the characters' faces before, if any.
    func items(in text: StyledText, directions: DirectionalText, finder: FaceFinder? = nil) -> [Item] {
        var items: [Item] = []
        let scripts = ScriptItemizer.runs(in: text.units)
        var number = 0
        var finder = finder ?? FaceFinder(self)
        finder.skipOwn()
        // Where characters after the first of some are drawn as that one is.
        let stretches = finder.stretches
        var stretch = 0
        func isAsBefore(_ index: Int, _ face: FontFace) -> Bool {
            while stretch < stretches.count, stretches[stretch].range.upperBound <= index { stretch += 1 }
            return stretch < stretches.count && stretches[stretch].range.lowerBound < index && stretches[stretch].face == face
        }
        for run in text.runs {
            // Characters are found within a style, so one whose parts differ in style is split.
            var index = run.range.lowerBound
            // Text of the first characters is the style's own font's, and each of them a character.
            if directions.isPlain, run.style.font.face.hasFirst(text.units[run.range]) {
                finder.skipOwn()
                while index < run.range.upperBound {
                    while number < scripts.count, scripts[number].range.upperBound <= index { number += 1 }
                    var (end, script) = number < scripts.count ? (min(scripts[number].range.upperBound, run.range.upperBound), scripts[number].script)
                        : (run.range.upperBound, ScriptItemizer.common)
                    // What has no letters is not of the script of letters in another style beside it, as below.
                    if script != "Latn", script != ScriptItemizer.common, Self.hasNoLetters(text.units, index ..< end) { script = ScriptItemizer.common }
                    items.append(Item(range: index ..< end, style: run.style, face: run.style.font.face, script: script, level: 0))
                    index = end
                }
                continue
            }
            // The item being put together; its face is nil before the first.
            var start = index, face: FontFace?, script = ScriptItemizer.common, level: UInt8 = 0
            finder.start(run.style)
            func finish() {
                guard let face else { return }
                // QUIRK: What has no letters, in another font than the letters around it, is not of their script: a space between
                // Cyrillic words that another font draws is as narrow as that font makes it for Latin text. Observed on macOS 27.0.1 in
                // the advances of spaces in Euphemia UCAS between words of four scripts; `ShaperTests` pins it.
                if script != "Latn", script != ScriptItemizer.common, Self.hasNoLetters(text.units, start ..< index) { script = ScriptItemizer.common }
                items.append(Item(range: start ..< index, style: run.style, face: face, script: script, level: level))
            }
            /// - Parameter known: The face it is drawn in, if that was found with the character it is a part of.
            func add(_ range: Range<Int>, _ scalar: Unicode.Scalar?, _ character: () -> Character, _ known: FontFace? = nil) {
                while number < scripts.count, scripts[number].range.upperBound <= index { number += 1 }
                var nextScript = number < scripts.count ? scripts[number].script : ScriptItemizer.common
                let nextFace: FontFace, nextLevel = directions.levels[index]
                if let known {
                    nextFace = known
                } else if let face, isAsBefore(index, face) {
                    nextFace = face
                } else if scalar == nil, let (letter, accents) = facesApart(of: character(), in: run.style) {
                    let scalars = character().unicodeScalars, first = UTF16.width(scalars.first!)
                    add(range.lowerBound ..< range.lowerBound + first, scalars.first, { Character(scalars.first!) }, letter)
                    add(range.lowerBound + first ..< range.upperBound, nil, { Character(String(scalars.dropFirst())) }, accents)
                    return
                } else if let scalar, let face, scalar.isLeftOut(of: run.style.font.face) {
                    // What isn't there is of what is before it.
                    (nextFace, nextScript) = (face, script)
                } else {
                    nextFace = finder.face(for: scalar, character) ?? run.style.font.face
                    // Of a letter with marks that no font has all of, each is in a font that has it.
                    if scalar == nil, nextFace.hasEveryCharacter {
                        var start = range.lowerBound
                        for scalar in character().unicodeScalars {
                            add(start ..< start + UTF16.width(scalar), scalar) { Character(scalar) }
                            start = index
                        }
                        return
                    }
                }
                if nextFace != face || nextScript != script || nextLevel != level {
                    finish()
                    (start, face, script, level) = (index, nextFace, nextScript, nextLevel)
                }
                index = range.upperBound
            }
            forEachCharacter(in: text.units, run.range) { add($0, $1, $2) }
            finish()
        }
        return items
    }

    /// The faces of a letter and of the accents after it, where no one font is taken for both.
    ///
    /// QUIRK: A letter that its font hasn't is drawn in the font found for it alone. Accents that this one hasn't are drawn in the font found
    /// for them alone, and so is the letter if that font has it; else the two are of two fonts, though a later font may have both. Observed
    /// on macOS 27.0.1 with ideographs, kana and Hangul before six accents in five fonts; `AccentTests` pins it.
    ///
    /// QUIRK: An ideograph, a kana or a Hangul syllable that its font has, before accents that the font hasn't, is drawn so too: in the font
    /// found for it instead of its own. Observed on macOS 27.0.1 with three such letters before two accents in four fonts that have the
    /// letters; `AccentTests` pins it.
    func facesApart(of character: Character, in style: TextStyle) -> (letter: FontFace, accents: FontFace)? {
        let scalars = character.unicodeScalars, own = style.font.face
        guard let base = scalars.first, base.needsGlyph, !VerticalText.isSet(by: style.features) else { return nil }
        let marks = scalars.dropFirst()
        if own.glyph(for: base) != nil {
            let isWide = base.properties.isIdeographic || 0x3040 ... 0x30FF ~= base.value || 0xAC00 ... 0xD7A3 ~= base.value
            guard isWide, marks.contains(where: { own.glyph(for: $0) == nil }) else { return nil }
        }
        guard let mark = marks.first, marks.allSatisfy({ scalar in
            let category = scalar.properties.generalCategory
            return (category == .nonspacingMark || category == .enclosingMark) && !scalar.properties.isDefaultIgnorableCodePoint && !scalar.properties.isVariationSelector
        }) else { return nil }
        guard let letter = other(for: Character(base), in: style), !letter.hasEveryCharacter, !letter.hasPictures,
              !marks.allSatisfy({ letter.glyph(for: $0) != nil }) else { return nil }
        // A fallback that has none for an accent leaves it to the style's own font.
        let accents = other(for: Character(mark), in: style) ?? own
        guard accents != letter, !accents.hasEveryCharacter, marks.allSatisfy({ accents.glyph(for: $0) != nil }), accents.glyph(for: base) == nil else { return nil }
        return (letter, accents)
    }

    /// The face that a character the style's font hasn't is drawn in: the first of the font's own that has it, else what stands in for any font.
    private func other(for character: Character, in style: TextStyle) -> FontFace? {
        let font = style.font
        if !font.fallbacks.isEmpty, let listed = font.fallbacks.first(where: { $0.covers(character) }) { return listed }
        return fallback.face(for: character, insteadOf: font.face, language: style.language)
    }

    /// The face a character is drawn in: the style's if it has it, else a fallback. If no font has
    /// all of it, as with a rare mark, the one that has its first scalar.
    func face(for character: Character, in style: TextStyle) -> FontFace {
        let face = acrossFace(for: character, in: style), own = style.font.face
        return face != own && VerticalText.isSet(by: style.features) ? fallback.upright(face, insteadOf: own) : face
    }

    private func acrossFace(for character: Character, in style: TextStyle) -> FontFace {
        let own = style.font.face, hasAll = own.covers(character)
        // QUIRK: A letter before an accent that its font hasn't is drawn in another font that has the two, though its own has one glyph
        // for the letter with that accent. Observed on macOS 27.0.1 with four letters and accents in the 60 first fonts that are so, as
        // Arial Narrow and Andale Mono; `AccentTests` pins it.
        let lacksAccent = hasAll && character.unicodeScalars.dropFirst().contains { scalar in
            scalar.properties.generalCategory == .nonspacingMark && !scalar.properties.isDefaultIgnorableCodePoint && !scalar.properties.isVariationSelector
                && own.glyph(for: scalar) == nil
        }
        if lacksAccent, let face = fallback.face(for: character, insteadOf: own, language: style.language), !face.hasEveryCharacter { return face }
        let isCovered = hasAll
        guard let base = character.unicodeScalars.first, character.unicodeScalars.count > 1 else {
            // QUIRK: A letter with a mark that is one character is drawn in a font that has it, rather than in two parts in its own. Observed on
            // macOS 27.0.1 with each character in three fonts; `InvisibleTests` pins it.
            guard let scalar = character.unicodeScalars.first, scalar.needsGlyph, scalar != "\u{A0}" || !isCovered, own.glyph(for: scalar) == nil,
                  let face = other(for: character, in: style) else { return own }
            return !isCovered || face.glyph(for: scalar) != nil && !face.hasEveryCharacter ? face : own
        }
        // QUIRK: A character before a selector of pictures is drawn in the font of pictures if that has it, though its own font has it
        // too: a digit, a number sign, a space. Observed on macOS 27.0.1 with 17 texts in six fonts; `InvisibleTests` pins it.
        if isCovered, character.unicodeScalars.last == "\u{FE0F}", !own.hasPictures, let face = other(for: character, in: style),
           face.hasPictures, face.glyph(for: base) != nil { return face }
        // QUIRK: Otherwise it is drawn in the first of the other fonts that has it, if its own has no glyph for the selector: a letter of
        // Helvetica is Lucida Grande's. Observed there too.
        if isCovered, character.unicodeScalars.last == "\u{FE0F}", !own.hasPictures, own.glyph(for: "\u{FE0F}") == nil,
           let face = other(for: character, in: style), !face.hasEveryCharacter, face.glyph(for: base) != nil { return face }
        if isCovered { return own }
        if let face = other(for: character, in: style) { return face }
        if own.covers(Character(base)) { return own }
        return other(for: Character(base), in: style) ?? own
    }

    /// The face a character of one scalar is drawn in. Unlike ``face(for:in:)`` it keeps what it found, where the
    /// fallback says when that changes, so that a text new to the shaper costs a lookup for each such character.
    func face(for scalar: Unicode.Scalar, in style: TextStyle) -> FontFace {
        // What a font with faces of its own gets is kept apart from what any font gets.
        guard style.font.fallbacks.isEmpty, let changes = fallback.changeCount else { return face(for: Character(scalar), in: style) }
        let request = FaceRequest(scalar: scalar, face: style.font.face, language: style.language, isVertical: VerticalText.isSet(by: style.features))
        let known = faces.withLock { kept -> FontFace? in
            if kept.changes != changes { kept = (changes, [:]) }
            return kept.found[request]
        }
        if let known { return known }
        // Asked for outside the lock, as shaping is.
        let found = face(for: Character(scalar), in: style)
        faces.withLock { kept in
            guard kept.changes == changes else { return }
            if kept.found.count >= Self.facesLimit { kept.found = [:] }
            kept.found[request] = found
        }
        return found
    }

    /// A character of one scalar, and the style's face and language that decide what it is drawn in.
    private struct FaceRequest: Hashable {
        let scalar: Unicode.Scalar
        let face: FontFace
        let language: String?
        let isVertical: Bool
    }

    /// How many characters' faces to keep.
    private static let facesLimit = 8192

    /// The font of a face that text in a font is drawn in.
    func font(_ face: FontFace, for font: Font) -> Font {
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
        (font.fallbacks.first { $0.covers(character) } ?? fallback.face(for: character, insteadOf: font.face, language: language)).map { self.font($0, for: font) }
    }

    // MARK: Shaping

    /// How many characters on each side of an item HarfBuzz looks at, which is no more than five.
    private static let contextLength = 10

    /// - Parameters:
    ///   - joins: Whether letters at the item's ends join those beside it in the text.
    ///   - bounds: Where the text is that they may join, if not all of it.
    ///   - kerns: Whether to add its style's kerning.
    func shape(_ item: Item, of text: StyledText, joins: Bool = true, within bounds: Range<Int>? = nil, kerns: Bool = true) -> GlyphRun {
        if let box = item.style.box { return boxes(item, box, of: text) }
        // Kana and ideographs are the same beside anything, so they are only shaped once for all that they are beside.
        let joins = joins && !text.units[item.range].allSatisfy { $0 >= 0x3001 && isAlone($0) }
        let context = joins ? context(of: item.range, in: text, within: bounds) : item.range
        let run = shape(item, of: text, as: shaped(item, context, of: text, features: item.shapedFeatures), in: context)
        guard kerns else { return run }
        var runs = [run]
        Self.kern(&runs, of: text)
        return runs[0]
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
        let isPlain = features.isEmpty && ranged.isEmpty && item.level % 2 == 0 && item.style.language == nil && (item.script == "Latn" || item.script == ScriptItemizer.common)
        if isPlain, let known = item.face.letterPairs.withLock({ pairs in
            if pairs == nil { pairs = .some(LetterPairs(item.face)) }
            return pairs??.shaped(text.units, item.range, from: context.lowerBound)
        }) { return known }
        let key = ShapingCache.Key(
            face: item.face,
            units: text.units,
            range: item.range.lowerBound - context.lowerBound ..< item.range.upperBound - context.lowerBound,
            script: item.script,
            isRightToLeft: item.level % 2 == 1,
            language: item.style.language,
            features: features,
            ranged: ranged,
            context: context
        )
        /// The glyphs of a text that wasn't seen before, whose pairs of letters are kept for others.
        func new(_ key: ShapingCache.Key) -> ShapedItem {
            let shaped = Self.shape(key)
            if isPlain { item.face.letterPairs.withLock { $0??.learn(shaped, text.units, item.range, from: context.lowerBound) } }
            return shaped
        }
        guard keepsShapes else { return new(key.alone) }
        let hash = key.hashValue
        // Shaped outside the lock: two threads may both shape a text new to them, to the same glyphs.
        if let known = cache.withLock({ $0[ShapingCache.HashedKey(key, hash)] }) { return known }
        // Only what is new is kept, with its own copy of the part of the text it is in.
        let kept = key.alone
        let shaped = new(kept)
        cache.withLock { $0[ShapingCache.HashedKey(kept, hash)] = shaped }
        return shaped
    }

    /// An item drawn by glyphs whose clusters are indexes of a context, without its style's kerning.
    func shape(_ item: Item, of text: StyledText, as shaped: ShapedItem, in context: Range<Int>) -> GlyphRun {
        let font = font(item.face, for: item.style.font)
        let scale = font.scale, slant = font.kerningSlant
        var glyphs = shaped.glyphs.map { glyph in
            var advance = Double(glyph.xAdvance) * scale, x = Double(glyph.xOffset) * scale
            // Marks take no room, and aren't kerned.
            if slant != 0, glyph.xAdvance != 0 {
                advance += (Double(glyph.xAdvance) - item.face.horizontalAdvance(of: glyph.glyph)) * slant
                // A letter that is moved only along the line has a part of the kerning before it.
                if glyph.yOffset == 0 { x += Double(glyph.xOffset) * slant }
            }
            return Glyph(id: glyph.glyph, stringIndex: context.lowerBound + glyph.cluster, advance: advance,
                         offset: Point(x: x, y: Double(glyph.yOffset) * scale), isUnsafeToBreak: glyph.isUnsafeToBreak, down: Double(glyph.down) * scale)
        }
        // QUIRK: The text's last accent is in its width, where any other reaches over what follows. Observed on macOS 27.0.1 in the advances and
        // widths of lines; `AccentTests` pins it.
        let isAtEnd = shaped.overhang > 0 && item.range.upperBound == text.units.count
        if isAtEnd, let last = glyphs.indices.last { glyphs[last].advance += Double(shaped.overhang) * scale }
        var run = GlyphRun(range: item.range, style: item.style, font: font, script: item.script, level: item.level, glyphs: glyphs)
        if isAtEnd, shaped.isOverhangAfterTab { run.overhangAfterTab = Double(shaped.overhang) * scale }
        return run
    }

    /// Adds room at the right of each user-perceived character, but for tabs, which go to their stops.
    ///
    /// - Parameter stopsAtZero: Whether none takes less than no room then.
    static func add(_ kerning: Double, to glyphs: inout [Glyph], of units: [UInt16], in range: Range<Int>, stopsAtZero: Bool) {
        // Kana and ideographs are each a character.
        let characters = units[range].allSatisfy { $0 >= 0x3001 && isAlone($0) } ? nil : characterNumbers(of: units, in: range)
        func character(_ position: Int) -> Int {
            let index = glyphs[position].stringIndex - range.lowerBound
            return characters?[index] ?? index
        }
        for position in glyphs.indices where units[glyphs[position].stringIndex] != 0x09 {
            guard position + 1 == glyphs.count || character(position) != character(position + 1) else { continue }
            let natural = glyphs[position].advance, advance = stopsAtZero ? max(0, natural + kerning) : natural + kerning
            glyphs[position].advance = advance
            glyphs[position].addedRoom = advance - natural
        }
    }

    /// The number of the user-perceived character that each unit of a part of a text is in.
    static func characterNumbers(of units: [UInt16], in range: Range<Int>) -> [Int] {
        // Each of these is one, but for a carriage return and line feed.
        if units[range].allSatisfy({ $0 != 0x0D && isAlone($0) }) { return Array(0 ..< range.count) }
        var characters: [Int] = []
        characters.reserveCapacity(range.count)
        for (number, character) in String(decoding: units[range], as: UTF16.self).enumerated() {
            characters.append(contentsOf: repeatElement(number, count: character.utf16.count))
        }
        return characters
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

    /// Whether all of a part of a text is of characters that every script uses.
    private static func hasNoLetters(_ units: [UInt16], _ range: Range<Int>) -> Bool {
        var index = range.lowerBound
        while index < range.upperBound {
            guard let scalar = scalar(at: index, in: units) else { return false }
            guard ScriptItemizer.scripts(of: scalar).isEmpty else { return false }
            index += UTF16.width(scalar)
        }
        return true
    }

    /// The glyphs of an item by themselves, whether or not it was shaped before.
    static func shape(_ key: ShapingCache.Key) -> ShapedItem {
        // Text of the first characters without controls has none of what the rest is about.
        if !key.isRightToLeft, plainScripts.contains(key.script), isOfFirstLetters(key.units, key.range), !VerticalText.isSet(by: key.features) {
            return plain(key, key.features, key.script == "Latn" || key.script == ScriptItemizer.common ? latin : Script(key.script) ?? .common)
        }
        // QUIRK: Tabs and line ends are drawn by the font's glyphs for them, or as spaces if it has none, and take no room but for kerning. Letters are
        // shaped as if other controls, and others that show nothing, weren't there. Observed on macOS 27.0.1 with each control between two letters in
        // nine fonts; `ControlTests` pins it.
        var units = key.units
        func isControl(_ index: Int) -> Bool { Unicode.Scalar(units[index])?.isControl ?? false }
        let controls = key.range.contains(where: isControl) ? Set(key.range.filter(isControl)) : []
        if let (shown, held) = shown(in: units, key.face, keepsApart: !key.isRightToLeft) {
            func place(_ index: Int) -> Int { shown.partitioningIndex { $0 >= index } }
            var rest = key
            rest.units = shown.map { held.contains($0) ? joiner : units[$0] }
            rest.range = place(key.range.lowerBound) ..< place(key.range.upperBound)
            rest.ranged = key.ranged.map { RangedFeature(feature: $0.feature, range: place($0.range.lowerBound) ..< place($0.range.upperBound)) }
            guard !rest.range.isEmpty else { return ShapedItem(glyphs: [], overhang: 0) }
            let shaped = shape(rest)
            var glyphs = shaped.glyphs
            for index in glyphs.indices { glyphs[index].cluster = shown[glyphs[index].cluster] }
            // What stood in for a character goes again, and the room it took or gave goes to the glyph before it or after.
            for index in glyphs.indices.reversed() where held.contains(glyphs[index].cluster) {
                let room = glyphs.remove(at: index).xAdvance
                if room < 0, index > 0 { glyphs[index - 1].xAdvance += room } else if room > 0, index < glyphs.count { glyphs[index].xAdvance += room }
            }
            return ShapedItem(glyphs: glyphs, overhang: shaped.overhang, isOverhangAfterTab: shaped.isOverhangAfterTab)
        }
        for index in controls where Unicode.Scalar(units[index]).flatMap(key.face.glyph) == nil { units[index] = 0x20 }

        // A font with a box for every character has none for what a mark is missing.
        let hasNoMarks = !plainScripts.contains(key.script) && key.face.hasEveryCharacter
        // QUIRK: Text without letters is shaped as Latin text is, so a font that makes a space narrower between Latin letters makes it so
        // there too. Observed on macOS 27.0.1 in the advances of spaces, digits and punctuation alone in Euphemia UCAS; `ShaperTests` pins it.
        let script = key.script == "Latn" || key.script == ScriptItemizer.common ? latin : hasNoMarks ? .common : Script(key.script) ?? .common
        // Letters made to run the other way are shaped as they are drawn, which is what HarfBuzz does, or as they are
        // written, and then turned around.
        let isTurned = key.isRightToLeft && !isRightToLeft(script: key.script) && key.face.tables.kernsAsWritten
        var features = key.features
        if isTurned {
            mirror(&units, in: key.range, face: key.face)
            // A morx table's ligatures are of letters as they are drawn, where few are beside each other that have one.
            if key.face.tables.table("morx") != nil { features.append(FontFeature("liga", 0)) }
        }
        let isVertical = VerticalText.isSet(by: key.features)
        var accents = AccentPlaces(key.face, script: key.script, units: key.units, range: key.range)
        let order = accents == nil ? nil : AccentOrder(units, range: key.range, face: key.face)
        if isVertical { accents = nil }
        // Most text has nothing of all that follows.
        if order == nil, accents == nil, !isVertical, !key.isRightToLeft, controls.isEmpty, plainScripts.contains(key.script) {
            return plain(key, features, script)
        }
        let place = { (range: Range<Int>) in order?.range(range) ?? range }
        let shape = { (extra: [Feature], direction: Direction) -> [(cluster: Int, glyph: ShapedGlyph)] in key.face.shaping.shape(
            utf16: order?.units ?? units,
            range: place(key.range),
            features: features.compactMap { try? Feature(tag: $0.tag, value: UInt32(clamping: $0.value)) }
                + key.ranged.compactMap { try? Feature(tag: $0.feature.tag, value: UInt32(clamping: $0.feature.value), range: place($0.range)) }
                + VerticalText.omitted(from: features, isVertical: isVertical, isDown: direction == .topToBottom) + extra,
            direction: direction,
            script: script,
            // Without a language HarfBuzz would take the process's, and shape differently by locale.
            language: key.language.map { Language($0) } ?? noLanguage,
            clusters: .characters
        ).glyphs.compactMap { glyph in
            guard let order else { return (glyph.cluster, glyph) }
            return order.original(glyph.cluster).map { ($0, glyph) }
        } }
        let direction: Direction = key.isRightToLeft && !isTurned ? .rightToLeft : .leftToRight, shaped = shape([], direction)
        // A morx table's forms for text that goes down aren't used in text across.
        let forms = isVertical && direction == .leftToRight && key.face.tables.table("morx") != nil ? shape([], .topToBottom).map(\.glyph.glyph) : []
        let tracking = key.face.shapedTracking, characters = tracking == 0 ? [] : characterNumbers(of: key.units, in: key.range)
        var isFirst = true
        var glyphs = zip(shaped, forms.count == shaped.count ? forms : shaped.map(\.glyph.glyph)).compactMap { shaped, form -> ShapedItem.Glyph? in
            let (cluster, glyph) = shaped
            let added = tracking != 0 && isTracked(cluster, isFirst, characters, from: key.range.lowerBound) ? tracking : 0
            isFirst = false
            // A character that shows nothing, such as a joiner, comes back as a space with no advance.
            // It is left out, as Core Text leaves it out, unless the font has a glyph for it.
            if glyph.xAdvance == 0, let scalar = scalar(at: cluster, in: key.units),
               scalar.isIgnorable, key.face.glyph(for: scalar) == nil {
                return nil
            }
            if hasNoMarks { return ShapedItem.Glyph(glyph: form, cluster: cluster, xAdvance: Float(key.face.horizontalAdvance(of: form)), xOffset: 0, yOffset: 0, isUnsafeToBreak: false) }
            let advance = form == glyph.glyph ? glyph.xAdvance - added + Float(key.face.advanceRemainder(of: form)) : Float(key.face.horizontalAdvance(of: form))
            return ShapedItem.Glyph(glyph: form, cluster: cluster,
                             // A mark that takes no room still takes none.
                             xAdvance: glyph.xAdvance == 0 ? 0 : advance,
                             xOffset: glyph.xOffset, yOffset: glyph.yOffset, isUnsafeToBreak: glyph.isUnsafeToBreak)
        }
        order?.number(&glyphs)
        accents?.leaveOthers(&glyphs)
        if !key.isRightToLeft {
            if let letters = accents?.lettersAfterAccents(in: glyphs), !letters.isEmpty {
                // What is before the accent keeps its kerning with the letter before it, but has none with the one after.
                let others = Dictionary(shape(letters.compactMap { try? Feature(tag: "kern", value: 0, range: place($0)) }, direction).map { ($0.cluster, $0.glyph) }) { first, _ in first }
                let after = Set(letters.map(\.lowerBound))
                var letter: Int?
                for index in glyphs.indices {
                    if after.contains(glyphs[index].cluster), let letter, let other = others[glyphs[letter].cluster], let own = others[glyphs[index].cluster] {
                        let advance = other.xAdvance - tracking + Float(key.face.advanceRemainder(of: glyphs[letter].glyph))
                        // An accent that the font places stays where it is.
                        for accent in letter + 1 ..< index where glyphs[accent].xOffset != 0 { glyphs[accent].xOffset += glyphs[letter].xAdvance - advance }
                        glyphs[letter].xAdvance = advance
                        // Half of a pair's kerning is in the second one's place and advance.
                        let half = glyphs[index].xOffset - own.xOffset
                        glyphs[index].xOffset -= half
                        glyphs[index].xAdvance -= half
                    }
                    if accents?.isAccent(glyphs[index]) == false { letter = index }
                }
            }
            let start = key.range.lowerBound
            accents?.place(&glyphs, startsText: start == 0 || scalar(at: start - 1, in: key.units)?.isControl == true)
        }
        if isVertical, direction == .leftToRight, key.face.tables.placesDownwards { VerticalText.setPlaces(&glyphs) { shape($0, .topToBottom) } }
        if isVertical { VerticalText.setMarks(&glyphs, of: key.units, key.face) }
        if isTurned { glyphs = turned(glyphs, of: key.units) }
        if key.script == "Thai" || key.script == "Laoo", glyphs.count > 1 {
            // Sara am is drawn in two parts, and the first goes before a tone mark written ahead of
            // it. Core Text gives that part the mark's index, so that indexes never go backward.
            for index in glyphs.indices.dropLast().reversed() {
                glyphs[index].cluster = min(glyphs[index].cluster, glyphs[index + 1].cluster)
            }
        }
        if key.script == "Arab" || key.script == "Syrc" { separateLamAlef(&glyphs, of: key.units) }
        if let kerning = key.face.classKerning, !key.isRightToLeft, !Self.isUnkerned(features, key) { Self.kern(&glyphs, by: kerning) }
        if !key.face.kernsByPlaces { joinKerning(&glyphs) }
        if !controls.isEmpty {
            for index in glyphs.indices where controls.contains(glyphs[index].cluster) {
                glyphs[index].xAdvance -= Float(key.face.horizontalAdvance(of: glyphs[index].glyph))
            }
        }
        return ShapedItem(glyphs: glyphs, overhang: accents?.overhang ?? 0, isOverhangAfterTab: accents?.isOverhangAfterTab ?? false)
    }

    /// The character that keeps an accent from its letter and shows nothing.
    private static let joiner: UInt16 = 0x34F

    /// Where the units of a text are that it is shaped with, and which of those another character stands in for; `nil` if that is all
    /// of them as they are.
    ///
    /// QUIRK: An accent after a character that is left out, such as a soft hyphen or a space of no width, isn't put on the letter before
    /// that: the two are glyphs of their own, as they are with a joiner of graphemes between them. Observed on macOS 27.0.1 with seven
    /// such characters before three accents in six fonts; `InvisibleTests` pins it.
    private static func shown(in units: [UInt16], _ face: FontFace, keepsApart: Bool) -> (shown: [Int], held: Set<Int>)? {
        func isAccent(_ index: Int) -> Bool {
            guard index < units.count, units[index] >= 0x300, let category = scalar(at: index, in: units)?.properties.generalCategory else { return false }
            return category == .nonspacingMark || category == .spacingMark || category == .enclosingMark
        }
        /// Whether a character at an index may be left out, by its first unit.
        func mayBeLeftOut(_ unit: UInt16) -> Bool {
            switch unit {
            case 0x20 ..< 0x7F, 0xAE ..< 0x61C, 0x2070 ..< 0x3164, 0x3165 ..< 0xD82F: false
            default: true
            }
        }
        guard units.contains(where: mayBeLeftOut) else { return nil }
        var shown: [Int] = [], held: Set<Int> = [], index = 0
        while index < units.count {
            let scalar = mayBeLeftOut(units[index]) ? scalar(at: index, in: units) : nil, end = min(index + (scalar.map(UTF16.width) ?? 1), units.count)
            if scalar?.isLeftOut(of: face) != true {
                shown += index ..< end
            } else if keepsApart, end == index + 1, !shown.isEmpty, isAccent(end) {
                shown.append(index)
                held.insert(index)
            }
            index = end
        }
        return shown.count < units.count || !held.isEmpty ? (shown, held) : nil
    }

    /// Whether part of a text has only characters below U+0300, none of them a control or a soft hyphen.
    private static func isOfFirstLetters(_ units: [UInt16], _ range: Range<Int>) -> Bool {
        units.withUnsafeBufferPointer { units in
            for index in range where units[index] < 0x20 || units[index] >= 0x7F && units[index] < 0xA0 || units[index] == 0xAD || units[index] >= 0x300 { return false }
            return true
        }
    }

    /// The scripts whose letters are shaped with nothing of their own to do.
    private static let plainScripts = ["Latn", ScriptItemizer.common, "Hani", "Hira", "Kana"]
    private static let latin = Script("Latn") ?? .common
    private static let noLanguage = Language("und")

    /// Whether HarfBuzz has added a font's tracking to a glyph: to the first, and to all others but those of what follows a letter in its character.
    private static func isTracked(_ cluster: Int, _ isFirst: Bool, _ characters: [Int], from start: Int) -> Bool {
        let place = cluster - start
        return isFirst || place == 0 || !characters.indices.contains(place) || characters[place] != characters[place - 1]
    }

    /// The glyphs of text across that has no accents to place, controls or letters that go another way.
    private static func plain(_ key: ShapingCache.Key, _ features: [FontFeature], _ script: Script) -> ShapedItem {
        let omitted = VerticalText.omitted(from: features, isVertical: false, isDown: false)
        var settings: [Feature] = []
        settings.reserveCapacity(features.count + key.ranged.count + omitted.count)
        for feature in features {
            if let own = try? Feature(tag: feature.tag, value: UInt32(clamping: feature.value)) { settings.append(own) }
        }
        for ranged in key.ranged {
            if let own = try? Feature(tag: ranged.feature.tag, value: UInt32(clamping: ranged.feature.value), range: ranged.range) { settings.append(own) }
        }
        settings += omitted
        let shaped = key.face.shaping.shape(utf16: key.units, range: key.range, features: settings, direction: .leftToRight, script: script,
                                            language: key.language.map { Language($0) } ?? noLanguage, clusters: .characters).glyphs
        var glyphs: [ShapedItem.Glyph] = []
        glyphs.reserveCapacity(shaped.count)
        let tracking = key.face.shapedTracking, characters = tracking == 0 ? [] : characterNumbers(of: key.units, in: key.range)
        for glyph in shaped {
            if glyph.xAdvance == 0, let scalar = scalar(at: glyph.cluster, in: key.units), scalar.isIgnorable, key.face.glyph(for: scalar) == nil { continue }
            let added = tracking != 0 && isTracked(glyph.cluster, glyphs.isEmpty, characters, from: key.range.lowerBound) ? tracking : 0
            glyphs.append(ShapedItem.Glyph(glyph: glyph.glyph, cluster: glyph.cluster,
                                           xAdvance: glyph.xAdvance == 0 ? 0 : glyph.xAdvance - added + Float(key.face.advanceRemainder(of: glyph.glyph)),
                                           xOffset: glyph.xOffset, yOffset: glyph.yOffset, isUnsafeToBreak: glyph.isUnsafeToBreak))
        }
        if let kerning = key.face.classKerning, !key.isRightToLeft, !Self.isUnkerned(features, key) { Self.kern(&glyphs, by: kerning) }
        if !key.face.kernsByPlaces { joinKerning(&glyphs) }
        return ShapedItem(glyphs: glyphs, overhang: 0)
    }

    /// Whether kerning is turned off for some of a text.
    private static func isUnkerned(_ features: [FontFeature], _ key: ShapingCache.Key) -> Bool {
        features.contains { $0.tag == "kern" && $0.value == 0 } || key.ranged.contains { $0.feature.tag == "kern" && $0.feature.value == 0 }
    }

    /// Gives pairs of glyphs the kerning that a `kerx` table has for their classes, in place of what HarfBuzz read there.
    ///
    /// QUIRK: Core Text reads the classes as the format says, so Helvetica Light's `Y` and `e` are closer by 92 units, which HarfBuzz
    /// leaves as they are. Observed on macOS 27.0.1 in the advances of 27 characters in Helvetica Light; `KerningTests` pins it.
    private static func kern(_ glyphs: inout [ShapedItem.Glyph], by kerning: ClassKerning) {
        var left: Int?
        for index in glyphs.indices where glyphs[index].xAdvance != 0 {
            if let left {
                let values = kerning.byClasses(left: Int(glyphs[left].glyph), right: Int(glyphs[index].glyph))
                glyphs[left].xAdvance += Float(values.asBytes - values.asValues)
            }
            left = index
        }
    }

    /// Has the first letter of each pair take all of its kerning, which HarfBuzz shares between the two for a `kern` table.
    ///
    /// QUIRK: A line cut between them keeps all of it at its end, and has none at the start of the next. Observed on macOS 27.0.1 in the widths and
    /// advances of lines of five letters in three fonts; `AttributedTextTests` pins it.
    private static func joinKerning(_ glyphs: inout [ShapedItem.Glyph]) {
        for index in glyphs.indices.dropFirst() where glyphs[index].xOffset != 0 {
            guard glyphs[index].yOffset == 0, glyphs[index].xAdvance != 0, glyphs[index - 1].xAdvance != 0, glyphs[index - 1].yOffset == 0 else { continue }
            glyphs[index - 1].xAdvance += glyphs[index].xOffset
            glyphs[index].xAdvance -= glyphs[index].xOffset
            glyphs[index].xOffset = 0
        }
    }

    /// Has the letter after a lam and an alef that are one glyph start at itself.
    ///
    /// A `morx` table deletes the alef's glyph, whose place in the text HarfBuzz then gives to the next letter's. Core Text gives that its own.
    private static func separateLamAlef(_ glyphs: inout [ShapedItem.Glyph], of units: [UInt16]) {
        let clusters = Set(glyphs.map(\.cluster))
        for index in glyphs.indices {
            let cluster = glyphs[index].cluster
            guard cluster + 1 < units.count, [0x622, 0x623, 0x625, 0x627].contains(units[cluster]), !clusters.contains(cluster + 1),
                  base(before: cluster, in: units) == "\u{644}", let next = Unicode.Scalar(units[cluster + 1]),
                  ArabicJoining(next) != .none, next != "\u{200D}" else { continue }
            glyphs[index].cluster = cluster + 1
        }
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
        var yOffset: Float
        let isUnsafeToBreak: Bool
        /// How much further it goes down than its height, in vertical text.
        var down: Float = 0
    }

    let glyphs: [Glyph]
    /// How far the last accent reaches past the end, in a font that doesn't say where they go.
    var overhang: Float = 0
    /// Whether those accents are right after a tab.
    var isOverhangAfterTab = false
}

/// The items shaped lately. It holds two generations: when the new one is half the limit the old one
/// is dropped, and an item used from the old one moves to the new.
struct ShapingCache: Sendable {

    struct Key: Hashable, Sendable {
        let face: FontFace
        /// The item's text and a little on each side, and the item's range in it.
        var units: [UInt16]
        var range: Range<Int>
        let script: String
        let isRightToLeft: Bool
        let language: String?
        let features: [FontFeature]
        /// The features asked of parts of the units.
        var ranged: [RangedFeature] = []
        /// The part of ``units`` that counts, which ``range`` is in, if not all of them: a key to look for is made of a
        /// whole text without a copy of it.
        var context: Range<Int>?

        /// The key with only the units that count.
        var alone: Key {
            guard let context, context != units.indices else { return self }
            var key = self
            key.units = Array(units[context])
            key.context = nil
            return key
        }

        static func == (lhs: Key, rhs: Key) -> Bool {
            lhs.face == rhs.face && lhs.range == rhs.range && lhs.isRightToLeft == rhs.isRightToLeft && lhs.script == rhs.script
                && lhs.language == rhs.language && lhs.features == rhs.features && lhs.ranged == rhs.ranged
                && lhs.units[lhs.context ?? lhs.units.indices] == rhs.units[rhs.context ?? rhs.units.indices]
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(face)
            units.withUnsafeBytes { bytes in
                let context = context ?? units.indices
                hasher.combine(bytes: UnsafeRawBufferPointer(rebasing: bytes[context.lowerBound * 2 ..< context.upperBound * 2]))
            }
            hasher.combine(range)
        }
    }

    /// A key with its hash, which is found once for the times it is looked for, kept and moved as the cache grows.
    struct HashedKey: Hashable, Sendable {
        let key: Key
        private let hash: Int

        /// - Parameter hash: The key's hash value, if it is known.
        init(_ key: Key, _ hash: Int? = nil) {
            self.key = key
            self.hash = hash ?? key.hashValue
        }

        static func == (lhs: HashedKey, rhs: HashedKey) -> Bool { lhs.hash == rhs.hash && lhs.key == rhs.key }

        func hash(into hasher: inout Hasher) { hasher.combine(hash) }
    }

    private let limit: Int
    private var new: [HashedKey: ShapedItem] = [:]
    private var old: [HashedKey: ShapedItem] = [:]

    init(limit: Int) {
        self.limit = limit
    }

    var count: Int { new.count + old.count }

    subscript(key: Key) -> ShapedItem? {
        mutating get { self[HashedKey(key)] }
        set { self[HashedKey(key)] = newValue }
    }

    subscript(key: HashedKey) -> ShapedItem? {
        mutating get {
            if let item = new[key] { return item }
            guard !old.isEmpty, let item = old.removeValue(forKey: key) else { return nil }
            insert(item, for: key)
            return item
        }
        set {
            guard let newValue, limit > 0 else { return }
            insert(newValue, for: key)
        }
    }

    private mutating func insert(_ item: ShapedItem, for key: HashedKey) {
        if new.count >= max(1, limit / 2) {
            old = new
            // With room for as many as the last had, so that it doesn't grow to that step by step again.
            new = Dictionary(minimumCapacity: old.count)
        }
        new[key] = item
    }
}
#endif
