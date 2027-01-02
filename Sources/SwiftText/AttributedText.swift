#if Shaping
import SwiftTextFont

/// A text with what each part of it is drawn like, shaped, from which lines and frames are made.
///
/// It is a ``Typesetter`` with what a font alone doesn't say: tracking, baselines moved up or down, vertical text,
/// ruby and glyphs of the caller's choice. Its lines and runs are measured as Core Text's are. It can be used from
/// several threads at once.
public final class AttributedText: Sendable {

    /// What a part of a text is drawn like.
    public struct Attributes: Hashable, Sendable {

        /// Which ligatures are used.
        public enum Ligatures: Hashable, Sendable {
            case none, standard, all
        }

        /// The way text runs apart from what is around it.
        public struct Direction: Hashable, Sendable {

            public var isRightToLeft: Bool

            /// Whether its characters all run that way, whatever their own.
            public var isOverride: Bool

            public init(isRightToLeft: Bool, isOverride: Bool = false) {
                self.isRightToLeft = isRightToLeft
                self.isOverride = isOverride
            }
        }

        /// The font asked for; characters it lacks are drawn in another.
        public var font: Font

        public var features: [FontFeature] = []

        /// Points added after each character. `0` turns the font's own kerning off.
        public var kerning: Double?

        /// Points added after each character in place of ``kerning``, which leave the font's own on.
        public var tracking: Double?

        /// `nil` for those the font uses by itself.
        public var ligatures: Ligatures?

        /// The text's language, as a BCP 47 tag.
        public var language: String?

        /// The way it runs; `nil` for that of its letters and paragraph.
        public var direction: Direction?

        /// The glyph of the font drawn in place of all of it.
        public var glyph: UInt32?

        /// The room each character takes instead of being drawn.
        public var box: Box?

        /// How far above the line's baseline its own is.
        public var baselineOffset = 0.0

        /// Whether its characters are set as those of vertical text, upright in a line that is turned a quarter
        /// clockwise when it is drawn.
        public var isVertical = false

        /// Whether its characters take as much room as those of vertical text, though they are neither upright nor
        /// changed to the glyphs for that.
        ///
        /// Core Text sets a font made for vertical text so where the text isn't said to be. Observed on macOS 27.0.1.
        public var hasVerticalAdvances = false

        /// Whether each character goes on by how high it is.
        var goesByHeight: Bool { isVertical || hasVerticalAdvances }

        /// Parts beside each other in one font whose groups differ are shaped each on its own.
        public var group = 0

        /// Small text beside all of it.
        public var ruby: Ruby?

        /// The style of its paragraph, where that has tabs go, and the way it runs. A text has the direction of its
        /// first part.
        public var paragraph = ParagraphStyle()
        public var tabs = TabStops()
        public var paragraphDirection = WritingDirection.natural

        public init(font: Font) {
            self.font = font
        }

        var metrics: LineMetrics {
            if let box { return LineMetrics(ascent: box.ascent, descent: box.descent) }
            return goesByHeight ? font.verticalMetrics : font.metrics
        }

        /// Whether it has ruby; what only takes room has none.
        var hasRuby: Bool { ruby.map { !$0.texts.isEmpty } == true && box == nil && glyph == nil }
    }

    /// A part of a text, by where it ends, and what it is drawn like.
    public struct Piece: Hashable, Sendable {

        /// The UTF-16 index of the end; it starts where the one before ends.
        public var end: Int
        public var attributes: Attributes

        public init(end: Int, attributes: Attributes) {
            self.end = end
            self.attributes = attributes
        }
    }

    /// The room that a piece's ruby has, and how wide and long the piece is without it.
    struct RubiedPiece: Sendable {
        var room: RubyRoom
        var width: Double
        var characters: Int
    }

    /// The text's parts, but for empty ones. A run's ``TextRun/piece`` is an index of these.
    public let pieces: [Piece]

    /// The text's length in UTF-16 units.
    public var count: Int { typesetter.text.units.count }

    let typesetter: Typesetter
    let rubies: [Int: RubiedPiece]

    /// The way everything runs, if not each paragraph its own.
    private let level: UInt8?
    private let shaper: TextShaper
    private let words: Typesetter.WordFinder?

    /// Keeps what was shaped for all texts that have no shaper of their own.
    private static let standardShaper = TextShaper()

    /// - Parameters:
    ///   - units: The text's UTF-16 units.
    ///   - pieces: Its parts, in order, which must cover it.
    ///   - level: If not `nil`, all of the text runs left to right (`0`) or right to left (`1`).
    ///   - shaper: Finds fonts for what a part's own lacks. If `nil`, one that all such texts share.
    ///   - words: Finds words in scripts that write no spaces between them.
    public convenience init(utf16 units: [UInt16], pieces: [Piece], level: UInt8? = nil, shaper: TextShaper? = nil,
                            words: Typesetter.WordFinder? = nil) {
        self.init(units, pieces: pieces, level: level, shaper: shaper ?? Self.standardShaper, words: words, line: units.indices)
    }

    /// A text that is drawn alike everywhere.
    public convenience init(_ string: String, attributes: Attributes, shaper: TextShaper? = nil) {
        let units = Array(string.utf16)
        self.init(utf16: units, pieces: [Piece(end: units.count, attributes: attributes)], shaper: shaper)
    }

    /// Shapes a text for one of its lines: ruby at its ends has other room there.
    private init(_ units: [UInt16], pieces: [Piece], level: UInt8?, shaper: TextShaper, words: Typesetter.WordFinder?, line: Range<Int>) {
        // Whether some part was taken to have no tracking before the fonts of its characters were found.
        var supposesNone = false
        var rubies: [Int: RubiedPiece] = [:], runs: [StyleRun] = [], embeddings: [EmbeddedDirection] = []
        var kept = pieces, start = 0
        // Most texts have no piece that is empty, and are kept as they came.
        if pieces.contains(where: { piece in defer { start = max(start, piece.end) }; return piece.end <= start }) {
            (kept, start) = ([], 0)
            for piece in pieces where piece.end > start {
                kept.append(piece)
                start = piece.end
            }
        }
        precondition(start == units.count, "The pieces must cover the text")

        start = 0
        var finder = FaceFinder(shaper)
        for (number, piece) in kept.enumerated() {
            let attributes = piece.attributes, range = start ..< piece.end
            start = piece.end
            if let direction = attributes.direction {
                // Pieces that differ only in something else are one.
                if number > 0, kept[number - 1].attributes.direction == direction, let last = embeddings.indices.last {
                    embeddings[last].range = embeddings[last].range.lowerBound ..< range.upperBound
                } else {
                    embeddings.append(EmbeddedDirection(range: range, isRightToLeft: direction.isRightToLeft, isOverride: direction.isOverride))
                }
            }
            var style = attributes.style
            style.tag = number
            style.group = attributes.goesByHeight ? nil : attributes.group
            if let glyph = attributes.glyph {
                runs += Self.runs(of: glyph, range, attributes, style, units)
                continue
            }
            let whole = StyleRun(range: range, style: style)
            var own: [StyleRun]
            if !attributes.hasRuby, Self.mayHaveNone(whole, attributes, units) {
                (own, supposesNone) = ([whole], true)
            } else {
                own = Self.tracked(whole, attributes, shaper, units, &finder)
            }
            if let ruby = attributes.ruby, attributes.hasRuby {
                let characters = Array(String(decoding: units[range], as: UTF16.self))
                let alone = StyledText(utf16: Array(units[range]), runs: own.map { run in
                    StyleRun(range: run.range.lowerBound - range.lowerBound ..< run.range.upperBound - range.lowerBound, style: run.style)
                })
                let width = Typesetter(alone, shaper: shaper).line(0 ..< range.count).width
                // A part of it alone has none.
                var room = RubyRoom()
                if line.lowerBound <= range.lowerBound, range.upperBound <= line.upperBound {
                    room = RubyRoom(ruby, width: width, characters: characters.count, size: attributes.font.size, isVertical: attributes.isVertical,
                                    hasPrevious: range.lowerBound > line.lowerBound && !(number > 0 && kept[number - 1].attributes.hasRuby),
                                    hasNext: range.upperBound < line.upperBound && !(number + 1 < kept.count && kept[number + 1].attributes.hasRuby))
                    own = Self.adding(room, to: own, last: range.upperBound - (characters.last?.utf16.count ?? 0))
                }
                rubies[number] = RubiedPiece(room: room, width: width, characters: characters.count)
            }
            if runs.isEmpty { runs = own } else { runs += own }
        }
        if kept.count > 1 { finder.forgetStretches() }
        self.pieces = kept
        self.rubies = rubies
        self.level = level
        self.shaper = shaper
        self.words = words
        let direction = kept.first?.attributes.paragraphDirection ?? .natural
        func typesetter(_ runs: [StyleRun], _ finder: FaceFinder?) -> Typesetter {
            Typesetter(StyledText(utf16: units, runs: runs), direction: direction, level: level, embeddings: embeddings, shaper: shaper, words: words, finder: finder)
        }
        let first = typesetter(runs, finder)
        guard supposesNone, first.items.contains(where: { item in
            item.face != item.style.font.face && kept[item.style.tag].attributes.glyph == nil && shaper.font(item.face, for: item.style.font).tracking != 0
        }) else {
            self.typesetter = first
            return
        }
        // Some have tracking after all.
        self.typesetter = typesetter(runs.flatMap { run in
            let attributes = kept[run.style.tag].attributes
            guard attributes.glyph == nil, !attributes.hasRuby, Self.mayHaveNone(run, attributes, units) else { return [run] }
            return Self.tracked(run, attributes, shaper, units, &finder)
        }, nil)
    }

    // MARK: Styles

    /// One glyph, where its string starts; the rest takes no room.
    private static func runs(of glyph: UInt32, _ range: Range<Int>, _ attributes: Attributes, _ style: TextStyle, _ units: [UInt16]) -> [StyleRun] {
        let metrics = attributes.metrics
        var style = style
        style.box = Box(width: attributes.font.trackedAdvance(of: glyph), ascent: metrics.ascent, descent: metrics.descent)
        let first = range.lowerBound + (UTF16.isLeadSurrogate(units[range.lowerBound]) && range.count > 1 ? 2 : 1)
        var runs = [StyleRun(range: range.lowerBound ..< first, style: style)]
        style.box?.width = 0
        if first < range.upperBound { runs.append(StyleRun(range: first ..< range.upperBound, style: style)) }
        return runs
    }

    /// Whether a run has no tracking unless one of the fonts that stand in for its own has: its own has none, and each of its characters is found
    /// the same font by itself as in its text. What joins others, or may be a picture, isn't.
    private static func mayHaveNone(_ run: StyleRun, _ attributes: Attributes, _ units: [UInt16]) -> Bool {
        let font = attributes.font
        guard run.style.box == nil, !attributes.goesByHeight, font.tracking == 0, !font.tracksFallbacks else { return false }
        return units[run.range].allSatisfy { unit in
            switch unit {
            case ..<0x2000, 0x2010 ... 0x2027, 0x3000 ... 0x3029, 0x3041 ... 0x3096, 0x309B ... 0x30FF, 0x4E00 ... 0x9FFF, 0xAC00 ... 0xD7A3, 0xFF01 ... 0xFF9D: true
            default: false
            }
        }
    }

    /// A run with the tracking of the font that each character is drawn in added after it, which is all of it if
    /// there is none.
    private static func tracked(_ run: StyleRun, _ attributes: Attributes, _ shaper: TextShaper, _ units: [UInt16],
                                _ finder: inout FaceFinder) -> [StyleRun] {
        guard run.style.box == nil else { return [run] }
        if attributes.goesByHeight { return vertical(run, shaper, units, isUpright: attributes.isVertical) }
        let font = attributes.font, own = font.tracking
        guard own != 0 || font.tracksFallbacks || units[run.range].contains(where: mayBePicture) else { return [run] }
        // Each of these is a character that shows, and its own font's.
        if font.face.hasFirst(units[run.range]), units[run.range].allSatisfy({ 0x20 ..< 0x7F ~= $0 || $0 >= 0xA0 && $0 != 0xAD }) {
            return [StyleRun(range: run.range, style: adding(own, to: run.style))]
        }
        var runs: [StyleRun] = []
        var start = run.range.lowerBound, end = start, last = 0.0
        // The last face that wasn't the font's own, and its tracking.
        var other: (face: FontFace, tracking: Double)?
        finder.skipOwn()
        finder.start(run.style)
        /// - Parameter scalar: The only scalar of the character, if it has one.
        func tracking(_ scalar: Unicode.Scalar?, _ character: () -> Character) -> Double {
            // What isn't there doesn't end a run.
            let isWide = scalar.map(isWideAlone) ?? false
            if !isWide, let scalar, scalar.isLeftOut(of: font.face) { return last }
            // QUIRK: An accent that is a character by itself, at the start of a text or after what isn't there, has none. Observed on macOS 27.0.1
            // in the widths of lines of three accents before a letter in the font of user interfaces; `AttributedTextTests` pins it.
            func isAccent(_ scalar: Unicode.Scalar) -> Bool {
                scalar.value >= 0x300 && (scalar.properties.generalCategory == .nonspacingMark || scalar.properties.generalCategory == .enclosingMark)
            }
            // So have accents that are one together, with no letter.
            if !isWide, scalar.map(isAccent) ?? character().unicodeScalars.allSatisfy(isAccent) { return 0 }
            // A letter whose accents are another font's has the room of its own.
            let face = (scalar == nil ? shaper.facesApart(of: character(), in: run.style)?.letter : nil) ?? finder.face(for: scalar, character) ?? font.face
            if isWide { finder.keep(face, at: end) }
            guard isWide || scalar.map(shows) ?? character().unicodeScalars.contains(where: shows) else { return 0 }
            if face == font.face { return font.face.covers(character()) ? own : 0 }
            guard font.tracksFallbacks || scalar.map({ $0.value >= 0x2000 }) ?? character().utf16.contains(where: mayBePicture) else { return 0 }
            if let other, other.face == face { return other.tracking }
            let added = shaper.font(face, for: font).tracking
            other = (face, added)
            return added
        }
        func add(_ length: Int, _ next: Double) {
            if next != last, end > start {
                runs.append(StyleRun(range: start ..< end, style: adding(last, to: run.style)))
                start = end
            }
            last = next
            end += length
        }
        forEachCharacter(in: units, run.range) { range, scalar, character in
            if let scalar { return add(range.count, tracking(scalar, character)) }
            for part in withoutJoiners(character()) {
                let scalars = part.unicodeScalars
                add(part.utf16.count, tracking(scalars.index(after: scalars.startIndex) == scalars.endIndex ? scalars.first : nil) { part })
            }
        }
        if end > start { runs.append(StyleRun(range: start ..< end, style: adding(last, to: run.style))) }
        return runs
    }

    /// A style with room after each character besides its kerning.
    private static func adding(_ room: Double, to style: TextStyle) -> TextStyle {
        guard room != 0 else { return style }
        var style = style
        // Kerning of 0 stands for none of the font's own.
        if style.kerning == 0 { style.features.append(FontFeature("kern", 0)) }
        let sum = (style.kerning ?? 0) + room
        style.kerning = sum == 0 ? nil : sum
        return style
    }

    /// Runs with the room for ruby: between their characters, and after the last also what is before the first.
    private static func adding(_ room: RubyRoom, to runs: [StyleRun], last: Int) -> [StyleRun] {
        runs.flatMap { run -> [StyleRun] in
            let split = min(max(last, run.range.lowerBound), run.range.upperBound)
            return [
                StyleRun(range: run.range.lowerBound ..< split, style: adding(room.gap, to: run.style)),
                StyleRun(range: split ..< run.range.upperBound, style: adding(room.last, to: run.style)),
            ].filter { !$0.range.isEmpty }
        }
    }

    /// A run of vertical text, in which each character has the room that its glyphs take downward.
    private static func vertical(_ run: StyleRun, _ shaper: TextShaper, _ units: [UInt16], isUpright: Bool) -> [StyleRun] {
        let parts = VerticalText.parts(of: run, units, isUpright: isUpright)
        let rooms = VerticalText.rooms(parts, of: units, shaper)
        return parts.flatMap { part in
            var runs: [StyleRun] = []
            var start = part.range.lowerBound, last: Double?
            for index in part.range {
                // A ligature is of its first character.
                guard let room = rooms[index], room != last else { continue }
                if let last, index > start {
                    runs.append(StyleRun(range: start ..< index, style: adding(last, to: part.style)))
                    start = index
                }
                last = room
            }
            return runs + [StyleRun(range: start ..< part.range.upperBound, style: adding(last ?? 0, to: part.style))]
        }
    }

    /// Whether a unit may be of a character that is drawn as a picture.
    private static func mayBePicture(_ unit: UInt16) -> Bool { unit >= 0x2000 }

    /// A character, and what joins it to the next on its own, since that has no room to add to.
    private static func withoutJoiners(_ character: Character) -> [Character] {
        let scalars = character.unicodeScalars
        // One that chooses between a picture and an outline is part of what it is after.
        guard scalars.count > 1, let last = scalars.last, !shows(last), !last.properties.isVariationSelector,
              let shown = scalars.lastIndex(where: shows) else { return [character] }
        return [Character(String(scalars[...shown])), Character(String(scalars[scalars.index(after: shown)...]))]
    }

    /// Whether a character takes room, as a line's end or a joiner doesn't.
    private static func shows(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.value >= 0x20, scalar.value < 0x7F { return true }
        let properties = scalar.properties
        if properties.isDefaultIgnorableCodePoint { return false }
        switch properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator: return false
        default: return true
        }
    }

    // MARK: Pieces

    /// The number of the piece a character is in; the last one's at the end, and `nil` for an empty text.
    private func piece(at index: Int) -> Int? {
        guard !pieces.isEmpty else { return nil }
        return min(pieces.partitioningIndex { $0.end > index }, pieces.count - 1)
    }

    /// What the character at an index is drawn like; the last one at the end, and `nil` for an empty text.
    public func attributes(at index: Int) -> Attributes? { piece(at: index).map { pieces[$0].attributes } }

    /// The part of the text a piece is.
    public func range(ofPiece number: Int) -> Range<Int> { (number > 0 ? pieces[number - 1].end : 0) ..< pieces[number].end }

    private func hasNext(_ number: Int) -> Bool { pieces[number].end < count && rubies[number + 1] == nil }

    private func rubyRoom(of number: Int, hasPrevious: Bool, hasNext: Bool) -> RubyRoom? {
        let attributes = pieces[number].attributes
        guard let own = rubies[number], let ruby = attributes.ruby else { return nil }
        return RubyRoom(ruby, width: own.width, characters: own.characters, size: attributes.font.size, isVertical: attributes.isVertical,
                        hasPrevious: hasPrevious, hasNext: hasNext)
    }

    // MARK: Lines

    /// Where a line that starts at `start` ends to fit `width`: after a word, or between any two characters if
    /// `anywhere`, as in a ``Typesetter``.
    ///
    /// - Parameter offset: How far the line starts from where its tab stops are measured.
    public func lineBreak(from start: Int, width: Double, offset: Double = 0, anywhere: Bool = false) -> Int {
        lineBreak(from: start, width: width, offset: offset, anywhere: anywhere, isPlain: false)
    }

    /// - Parameter isPlain: Whether the text with ruby that the line starts inside of is as text without.
    private func lineBreak(from start: Int, width: Double, offset: Double, anywhere: Bool, isPlain: Bool) -> Int {
        guard start < count else { return start }
        func end(_ width: Double) -> Int {
            anywhere ? typesetter.clusterBreak(from: start, width: width, offset: offset)
                : typesetter.lineBreak(from: start, width: width, offset: offset)
        }
        guard !rubies.isEmpty, let first = piece(at: start) else { return end(width) }
        let firstRange = range(ofPiece: first)
        var width = width
        if !isPlain, let own = rubies[first] {
            let room = own.room.width(characters: own.characters)
            if firstRange.lowerBound < start {
                // The rest of a text with ruby has none. As in Core Text, it is broken as any text where the ruby was wider than the text,
                // and is else kept together, and as wide as all of it. Observed on macOS 27.0.1 with 14 texts, from each of their
                // characters, at widths half a point apart.
                if room != 0 {
                    return text(for: start ..< count).lineBreak(from: start, width: width, offset: offset, anywhere: anywhere, isPlain: true)
                }
                width -= typesetter.line(firstRange, offset: offset).width - typesetter.line(start ..< firstRange.upperBound, offset: offset).width
            } else if let other = rubyRoom(of: first, hasPrevious: false, hasNext: hasNext(first)) {
                // Ruby has other room at the line's start, but its end isn't known yet.
                width -= other.width(characters: own.characters) - room
            }
        }
        // Text with ruby isn't broken unless it is wider than the line, and then after its first character, or where a line may end before
        // what follows it can't start one. Observed in Core Text on macOS 27.0.1 with the same texts.
        let found = end(width)
        guard let cut = rubies.keys.first(where: { number in
            let range = range(ofPiece: number)
            return range.lowerBound < found && found < range.upperBound && !(isPlain && number == first)
        }) else { return found }
        let cutRange = range(ofPiece: cut)
        if !anywhere, typesetter.clusterBreak(from: start, width: width, offset: offset) >= cutRange.upperBound { return found }
        return cutRange.lowerBound > start ? cutRange.lowerBound : end(0)
    }

    /// The text as it is shaped for one of its lines.
    private func text(for line: Range<Int>) -> AttributedText {
        let isSame = rubies.allSatisfy { number, own in
            let range = range(ofPiece: number)
            guard range.overlaps(line) else { return true }
            guard line.lowerBound <= range.lowerBound, range.upperBound <= line.upperBound else { return own.room.width(characters: own.characters) == 0 }
            return own.room == rubyRoom(of: number, hasPrevious: range.lowerBound > line.lowerBound && rubies[number - 1] == nil,
                                        hasNext: range.upperBound < line.upperBound && hasNext(number))
        }
        return isSame ? self : AttributedText(typesetter.text.units, pieces: pieces, level: level, shaper: shaper, words: words, line: line)
    }

    /// A line of part of the text, or of all of it, which is drawn as a line wherever it ends.
    ///
    /// - Parameter offset: How far the line starts from where its tab stops are measured.
    public func line(_ range: Range<Int>? = nil, offset: Double = 0) -> TextLine {
        let range = range ?? 0 ..< count
        let text = text(for: range)
        return TextLine(text: text, range: range, offset: offset, line: text.typesetter.line(range, offset: offset), isWhole: true)
    }
}

extension AttributedText.Attributes {

    /// What the text is shaped with, without tracking and ruby.
    fileprivate var style: TextStyle {
        var style = TextStyle(font: font, language: language, features: features)
        style.tabs = tabs
        style.kerning = kerning
        // No tracking leaves the font's own kerning as it is.
        if let tracking {
            style.kerning = tracking == 0 ? nil : tracking
            // Kerning of 0 is still none of the font's own, as in Core Text. Observed on macOS 27.0.1 in the widths
            // of lines.
            if kerning == 0 { style.features.append(FontFeature("kern", 0)) }
        }
        style.stopsAtZero = (tracking ?? kerning ?? 0) != 0
        switch ligatures {
        case .some(.none): style.features += [FontFeature("liga", 0), FontFeature("clig", 0)]
        case .all: style.features += [FontFeature("dlig"), FontFeature("hlig")]
        case .standard, nil: break
        }
        style.box = box ?? font.fixedAdvance.map { Box(width: $0, ascent: font.ascent, descent: font.descent) }
        return style
    }
}
#endif
