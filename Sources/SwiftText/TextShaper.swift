import HarfBuzzSwift
import Synchronization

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
    public let glyphs: [Glyph]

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
    public let advance: Double

    /// Where it is drawn from its place, as a mark is over its base.
    public let offset: Point

    /// Whether shaping the text on each side of a break here would give other glyphs or kerning.
    public let isUnsafeToBreak: Bool
}

/// Turns text into glyphs.
///
/// Text is split where its style, script or font changes, each character the style's font lacks
/// going to a fallback font, and each part is shaped by HarfBuzz. What was shaped is kept, so text
/// measured again and again is shaped once. A shaper can be used from several threads at once.
///
/// To break text into lines, and put text that mixes directions in order, use a ``Typesetter``.
public final class TextShaper: Sendable {

    private let fallback: any FontFallback
    private let cache: Mutex<ShapingCache>

    /// - Parameters:
    ///   - fallback: Finds fonts for characters a text's own font lacks.
    ///   - cacheLimit: About how many shaped parts of texts to keep.
    public init(fallback: any FontFallback = SystemFontFallback.shared, cacheLimit: Int = 4096) {
        self.fallback = fallback
        cache = Mutex(ShapingCache(limit: cacheLimit))
    }

    /// Shapes a text. The runs are in the order of the text, not of a line, and together cover it.
    ///
    /// - Parameter direction: The direction of its paragraphs.
    public func shape(_ text: StyledText, direction: WritingDirection = .natural) -> [GlyphRun] {
        items(in: text, directions: DirectionalText(text.units, direction: direction)).map { shape($0, of: text) }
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
        var scripts = ScriptItemizer.runs(in: text.units)[...]
        for run in text.runs {
            // Characters are found within a style, so one whose parts differ in style is split.
            var index = run.range.lowerBound
            for character in String(decoding: text.units[run.range], as: UTF16.self) {
                let end = index + character.utf16.count
                while let script = scripts.first, script.range.upperBound <= index { scripts.removeFirst() }
                let script = scripts.first?.script ?? ScriptItemizer.common
                let face = face(for: character, in: run.style)
                let level = directions.levels[index]
                if let last = items.last, last.range.upperBound == index, last.range.lowerBound >= run.range.lowerBound,
                   last.face == face, last.script == script, last.level == level {
                    items[items.count - 1].range = last.range.lowerBound ..< end
                } else {
                    items.append(Item(range: index ..< end, style: run.style, face: face, script: script, level: level))
                }
                index = end
            }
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

    // MARK: Shaping

    /// How many characters on each side of an item HarfBuzz looks at, which is no more than five.
    private static let contextLength = 10

    /// - Parameter joins: Whether letters at the item's ends join those beside it in the text.
    func shape(_ item: Item, of text: StyledText, joins: Bool = true) -> GlyphRun {
        let contextLength = joins ? Self.contextLength : 0
        let context = max(0, item.range.lowerBound - contextLength)
            ..< min(text.units.count, item.range.upperBound + contextLength)
        let key = ShapingCache.Key(
            face: item.face,
            units: Array(text.units[context]),
            range: item.range.lowerBound - context.lowerBound ..< item.range.upperBound - context.lowerBound,
            script: item.script,
            isRightToLeft: item.level % 2 == 1,
            language: item.style.language,
            features: item.style.features
        )
        // Shaped outside the lock: two threads may both shape a text new to them, to the same glyphs.
        let shaped: ShapedItem
        if let known = cache.withLock({ $0[key] }) {
            shaped = known
        } else {
            shaped = Self.shape(key)
            cache.withLock { $0[key] = shaped }
        }
        let font = Font(face: item.face, size: item.style.font.size)
        let scale = font.scale
        return GlyphRun(
            range: item.range,
            style: item.style,
            font: font,
            script: item.script,
            level: item.level,
            glyphs: shaped.glyphs.map { glyph in
                Glyph(id: glyph.glyph,
                      stringIndex: context.lowerBound + glyph.cluster,
                      advance: Double(glyph.xAdvance) * scale,
                      offset: Point(x: Double(glyph.xOffset) * scale, y: Double(glyph.yOffset) * scale),
                      isUnsafeToBreak: glyph.isUnsafeToBreak)
            }
        )
    }

    private static func shape(_ key: ShapingCache.Key) -> ShapedItem {
        // Controls are shaped as spaces, as few fonts have glyphs for them, and take no room.
        let controls = Set(key.range.filter { index in
            Unicode.Scalar(key.units[index]).map(\.isControl) ?? false
        })
        var units = key.units
        for index in controls { units[index] = 0x20 }

        let script = Script(key.script) ?? .common
        let shaped = key.face.harfBuzz.shape(
            utf16: units,
            range: key.range,
            features: key.features.compactMap { try? Feature(tag: $0.tag, value: UInt32(clamping: $0.value)) },
            direction: key.isRightToLeft ? .rightToLeft : .leftToRight,
            script: script,
            // Without a language HarfBuzz would take the process's, and shape differently by locale.
            language: Language(key.language ?? "und"),
            clusters: .characters
        )
        var glyphs = shaped.glyphs.compactMap { glyph -> ShapedItem.Glyph? in
            // A character that shows nothing, such as a joiner, comes back as a space with no advance.
            // It is left out, as Core Text leaves it out, unless the font has a glyph for it.
            if glyph.xAdvance == 0, let scalar = scalar(at: glyph.cluster, in: key.units),
               scalar.properties.isDefaultIgnorableCodePoint, key.face.glyph(for: scalar) == nil {
                return nil
            }
            return ShapedItem.Glyph(glyph: glyph.glyph, cluster: glyph.cluster, xAdvance: glyph.xAdvance,
                             xOffset: glyph.xOffset, yOffset: glyph.yOffset, isUnsafeToBreak: glyph.isUnsafeToBreak)
        }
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

    private static func scalar(at index: Int, in units: [UInt16]) -> Unicode.Scalar? {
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
        let xOffset: Float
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
