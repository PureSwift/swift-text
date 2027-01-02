#if Shaping
import SwiftTextFont

/// A line of an ``AttributedText``, in points from where it is drawn: its left end on the baseline.
public final class TextLine: Sendable {

    public let text: AttributedText
    let line: Line

    /// How far from where tab stops are measured it starts.
    private let offset: Double

    /// The text of the token of a truncated line.
    private let token: AttributedText?

    /// How tall its paragraph's style makes it.
    private let styled: LineMetrics?

    /// Whether it is its range's line as the typesetter makes it, not one made wider, narrower or shorter.
    private let isWhole: Bool

    /// The part of the text it was made of; that of a truncated line is its original's.
    public let range: Range<Int>

    /// Its runs, from left to right. They are made when they are first asked for, as a line that is only measured, or made narrower
    /// again, has no use for them.
    public var runs: [TextRun] {
        if let known = Self.placesLock.withLock({ _ in knownRuns }) { return known }
        let made = makeRuns()
        return Self.placesLock.withLock { _ in
            if knownRuns == nil { knownRuns = made }
            return knownRuns ?? made
        }
    }

    /// The range it was made for, which may go past where its last caret is.
    private let asked: Range<Int>

    /// The runs, once they were asked for. They are only used with ``placesLock``.
    nonisolated(unsafe) private var knownRuns: [TextRun]?

    /// Where its carets are, once that was asked for. It is only used with ``placesLock``.
    nonisolated(unsafe) private var knownPlaces: Places?

    /// One for all lines, as it is only held for as long as it takes to read or set the places.
    private static let placesLock = Locked(())

    init(text: AttributedText, range: Range<Int>, offset: Double, line: Line, token: AttributedText? = nil, metrics: LineMetrics? = nil,
         isWhole: Bool = false) {
        self.isWhole = isWhole
        self.text = text
        self.range = range.lowerBound ..< min(range.upperBound, line.caretEnd)
        self.offset = offset
        self.line = line
        self.token = token
        styled = metrics
        asked = range
    }

    private func makeRuns() -> [TextRun] {
        let range = asked
        var runs = Self.runs(of: line, text, token: token ?? text)
        // Spaces that were left out at the line's end are of none.
        let units = text.typesetter.text.units, end = runs.lazy.map(\.range.upperBound).max() ?? range.upperBound
        let omitted = end < range.upperBound && units[end ..< range.upperBound].indices.allSatisfy(text.typesetter.isSpace) ? range.upperBound - end : 0
        if runs.reduce(omitted, { $0 + $1.range.count }) < range.count {
            // Without a token, what was left out is of the run before it.
            let hasToken = token != nil && token !== text
            for index in runs.indices where !runs[index].isRightToLeft && !(hasToken && runs[index].isToken) {
                let start = runs[index].range.lowerBound
                runs[index].range = start ..< (runs.map(\.range.lowerBound).filter { $0 > start }.min() ?? range.upperBound)
            }
        }
        Self.setRubies(in: &runs, of: range, text)
        return runs
    }

    private static func runs(of line: Line, _ text: AttributedText, token: AttributedText) -> [TextRun] {
        var runs: [TextRun] = [], reordered = ReorderedGlyphs(text)
        let shown = line.runs.contains { $0.run.glyphs.isEmpty } ? line.runs.filter { !$0.run.glyphs.isEmpty } : line.runs
        func add(_ placed: PlacedRun, _ piece: Int) {
            let owner = placed.isToken ? token : text, attributes = owner.pieces[piece].attributes
            // What a glyph stands for after its first character is the same run.
            if attributes.glyph != nil, placed.run.style.box?.width == 0, let last = runs.last, last.piece == piece,
               last.range.upperBound == placed.run.range.lowerBound {
                runs[runs.count - 1].range = last.range.lowerBound ..< placed.run.range.upperBound
                return
            }
            let run = TextRun(placed, piece: piece, attributes: attributes, units: owner.typesetter.text.units)
            if runs.isEmpty || !runs[runs.count - 1].append(run) { runs.append(run) }
        }
        for index in shown.indices {
            if reordered.isInOrder(shown[index]) { add(shown[index], shown[index].run.style.tag); continue }
            for (placed, piece) in reordered.split(shown[index], next: index + 1 < shown.count ? shown[index + 1] : nil) { add(placed, piece) }
        }
        // Characters that the glyphs of the piece before draw are still of their own piece's run, if that has one in the same font.
        for index in runs.indices where !runs[index].isToken {
            let end = text.range(ofPiece: runs[index].piece).upperBound
            guard runs[index].range.upperBound > end,
                  let next = runs.firstIndex(where: { !$0.isToken && $0.range.lowerBound == runs[index].range.upperBound }),
                  runs[index].isRightToLeft || next > index, runs[next].font == runs[index].font,
                  text.range(ofPiece: runs[next].piece).lowerBound == end else { continue }
            runs[index].range = runs[index].range.lowerBound ..< end
            runs[next].range = end ..< runs[next].range.upperBound
        }
        return runs
    }

    /// Puts ruby beside its text, if the line has the whole of that or, once it was truncated, its start.
    private static func setRubies(in runs: inout [TextRun], of range: Range<Int>, _ text: AttributedText) {
        for (piece, rubied) in text.rubies {
            let own = text.range(ofPiece: piece), room = rubied.room
            guard range.lowerBound <= own.lowerBound, own.upperBound <= range.upperBound, let ruby = text.pieces[piece].attributes.ruby else { continue }
            let indices = runs.indices.filter { runs[$0].piece == piece && !runs[$0].isToken }
            guard let first = indices.first, let last = indices.last, let glyph = runs[first].glyphs.first,
                  indices.contains(where: { runs[$0].range.lowerBound == own.lowerBound }) else { continue }
            let metrics = indices.reduce(into: LineMetrics()) { $0.cover(runs[$1].metrics) }
            let isWhole = indices.reduce(0) { $0 + runs[$1].range.count } == own.count
            let width = isWhole ? indices.reduce(0) { $0 + runs[$1].width } : rubied.width + room.width(characters: rubied.characters)
            let placed = ruby.placed(from: glyph.position.x - glyph.offset.x, width: width, room, metrics, isVertical: runs[first].isVertical)
            for index in indices { runs[index].setRuby(placed, room, isFirst: index == first, isLast: index == last) }
        }
    }

    public var glyphCount: Int { runs.reduce(0) { $0 + $1.glyphs.count } }

    /// Its width, with any spaces at its end.
    public var width: Double { line.width }

    /// Whether its paragraph runs right to left.
    public var isRightToLeft: Bool { line.isRightToLeft }

    /// How much of its width is after what shows.
    ///
    /// The tracking after the last character that shows counts too, but not kerning, as in Core Text. Observed on
    /// macOS 27.0.1.
    public var trailingWhitespaceWidth: Double {
        let units = text.typesetter.text.units
        guard line.trailingWhitespaceWidth < line.width, let last = range.last(where: { !Self.isSpace(units[$0]) })
        else { return line.trailingWhitespaceWidth }
        return line.trailingWhitespaceWidth + (text.attributes(at: last)?.tracking ?? 0)
    }

    private static func isSpace(_ unit: UInt16) -> Bool { Unicode.Scalar(unit)?.properties.isWhitespace ?? false }

    /// The most its runs go above and below its baseline, or what its paragraph's style has it be; nothing for an
    /// empty line.
    public var metrics: LineMetrics { styled ?? metrics(isMoved: true, isSpaced: false) }

    /// How tall it is among other lines.
    var spacedMetrics: LineMetrics { metrics(isMoved: true, isSpaced: true) }

    /// - Parameters:
    ///   - isMoved: Whether how far runs are above the baseline counts.
    ///   - isSpaced: Whether what fonts add to their ascent does.
    private func metrics(isMoved: Bool, isSpaced: Bool) -> LineMetrics {
        // The most that any of its fonts asks for between lines; nil for a line of nothing.
        var all = LineMetrics(), most: Double?
        func cover(_ metrics: LineMetrics, added: Double, offset: Double) {
            all.cover(LineMetrics(ascent: metrics.ascent + (isSpaced ? added : 0) + offset, descent: metrics.descent - offset, leading: metrics.leading))
            most = max(most ?? metrics.leading, metrics.leading)
        }
        // A line of a text with the same attributes all through is measured without its runs, which it may never be asked for.
        if text.pieces.count == 1, text.rubies.isEmpty, !line.runs.contains(where: \.isToken), Self.placesLock.withLock({ _ in knownRuns == nil }) {
            let attributes = text.pieces[0].attributes, isBox = attributes.box != nil, goesByHeight = attributes.goesByHeight && !isBox
            for placed in line.runs where !placed.run.glyphs.isEmpty {
                let font = !isBox && placed.run.font.face != attributes.font.face ? placed.run.font : attributes.font
                cover(isBox ? attributes.metrics : goesByHeight ? font.verticalMetrics : font.metrics, added: isBox || goesByHeight ? 0 : font.addedAscent,
                      offset: isMoved ? attributes.baselineOffset : 0)
            }
        } else {
            for run in runs { cover(run.metrics, added: run.addedAscent, offset: isMoved ? run.baselineOffset : 0) }
        }
        // QUIRK: A line whose fonts all ask for less than nothing between lines asks for the most of that, which is less than nothing too.
        // Observed on macOS 27.0.1 in the bounds of lines in Tamil Sangam MN and Myanmar Sangam MN, alone and with Helvetica;
        // `AttributedTextTests` pins it.
        if let most, most < 0 { all.leading = most }
        return all
    }

    // MARK: Bounds

    /// What a line's bounds are of. The numbers are Core Text's.
    public struct BoundsOptions: OptionSet, Sendable {

        public let rawValue: UInt

        public init(rawValue: UInt) {
            self.rawValue = rawValue
        }

        /// Without the room fonts ask for after it.
        public static let withoutLeading = BoundsOptions(rawValue: 1)

        /// Without punctuation at its ends that may be outside a column.
        public static let hangingPunctuation = BoundsOptions(rawValue: 4)

        /// What its glyphs cover.
        public static let glyphs = BoundsOptions(rawValue: 8)

        /// Without the spaces at its end.
        public static let optical = BoundsOptions(rawValue: 16)
    }

    // Every one of these at an end hangs in Core Text. Observed on macOS 27.0.1 with a line that starts and ends with
    // each mark of ASCII and 28 others.
    private static let hangingAtStart = Set("\"'\u{AB}\u{BB}\u{2018}\u{2019}\u{201A}\u{201B}\u{201C}\u{201E}\u{2039}\u{203A}".utf16)
    private static let hangingAtEnd = Set("\"',-.\u{AB}\u{BB}\u{2010}\u{2018}\u{2019}\u{201C}\u{201D}\u{2039}\u{203A}".utf16)

    /// The room it takes, or what its glyphs cover; `nil` for a line without any.
    ///
    /// This doesn't have the room of ruby below the text, nor then the ``Font/addedAscent`` of its fonts, as in Core
    /// Text. Observed on macOS 27.0.1 with seven fonts.
    public func bounds(_ options: BoundsOptions = []) -> GlyphBounds? {
        if options.contains(.glyphs) { return glyphBounds }
        guard !runs.isEmpty else { return nil }
        let below = runs.map(\.rubyDescent).max() ?? 0
        var metrics = metrics(isMoved: false, isSpaced: below == 0)
        metrics.descent -= below
        if options.contains(.withoutLeading) { metrics.leading = 0 }
        // QUIRK: Less than nothing between lines takes nothing from the bounds. Observed on macOS 27.0.1 in the bounds of lines in Tamil
        // Sangam MN and Myanmar Sangam MN; `AttributedTextTests` pins it.
        metrics.leading = max(0, metrics.leading)

        var left = isRightToLeft ? -line.hangingWidth : 0, right = left + width
        if options.contains(.optical) || options.contains(.hangingPunctuation) {
            if isRightToLeft { left += trailingWhitespaceWidth } else { right -= trailingWhitespaceWidth }
        }
        if options.contains(.hangingPunctuation) {
            let units = text.typesetter.text.units
            var shown = range
            while let last = shown.last, Self.isSpace(units[last]) { shown.removeLast() }
            let first = Set(shown.prefix { Self.hangingAtStart.contains(units[$0]) })
            let last = Set(shown.reversed().prefix { Self.hangingAtEnd.contains(units[$0]) })
            let start = width(of: first), end = width(of: last.subtracting(first))
            left += isRightToLeft ? end : start
            right -= isRightToLeft ? start : end
        }
        // A line that goes to the left, in a font that is mirrored, ends left of its start.
        return GlyphBounds(left: left, bottom: -metrics.descent - metrics.leading, right: width < 0 ? right : max(left, right), top: metrics.ascent)
    }

    private func width(of characters: Set<Int>) -> Double {
        guard !characters.isEmpty else { return 0 }
        return runs.reduce(0) { sum, run in
            sum + run.glyphs.reduce(0) { $0 + (characters.contains($1.stringIndex) ? $1.advance : 0) }
        }
    }

    /// What its glyphs cover; `nil` if they show nothing.
    public var glyphBounds: GlyphBounds? {
        runs.compactMap { $0.bounds() }.reduce(nil) { $0?.union($1) ?? $1 }
    }

    // MARK: Carets

    /// The caret before a character, or at the line's end, as a ``Line`` has it.
    public func caret(at index: Int) -> Line.Caret {
        // Adding none still makes a place of -0 one of 0.
        let places = places, caret = line.caret(at: index, places.own)
        // Inside a character, with no caret after it, there is nothing that was moved.
        let isInside = line.isInsideCharacter(caret.index) && caret.primary == 0 && caret.secondary == 0
        let moved = isInside ? 0 : places.offsets[caret.index] ?? 0
        return Line.Caret(index: caret.index, primary: caret.primary + moved, secondary: caret.secondary + moved)
    }

    /// Both sides of each user-perceived character, from the line's left end to its right.
    public var caretEdges: [Line.CaretEdge] {
        let offsets = caretOffsets
        return line.caretEdges.map { edge in
            Line.CaretEdge(x: edge.x + (offsets[edge.isLeading ? edge.index : edge.index + 1] ?? 0), index: edge.index, isLeading: edge.isLeading)
        }
    }

    /// The index in the text of the caret closest to a place in the line; `nil` for an empty line.
    public func index(at x: Double) -> Int? { line.runs.isEmpty ? nil : line.index(at: x, places.own) }

    private final class Places: Sendable {
        let own: Line.Places
        let offsets: [Int: Double]

        init(_ own: Line.Places, offsets: [Int: Double]) { (self.own, self.offsets) = (own, offsets) }
    }

    /// The places of its carets, which are found once.
    private var places: Places {
        if let known = Self.placesLock.withLock({ _ in knownPlaces }) { return known }
        let places = Places(line.places, offsets: caretOffsets)
        Self.placesLock.withLock { _ in knownPlaces = places }
        return places
    }

    /// How far carets are from where the line has them.
    private var caretOffsets: [Int: Double] {
        // A caret is in the middle of the kerning between two letters, as in Core Text; observed on macOS 27.0.1 with
        // pairs of two fonts. The line has it there if all the kerning is in the first letter's advance, but a shaper
        // may split it between the two: then half of the second's part is too little there, and too much after the
        // second.
        var offsets: [Int: Double] = [:]
        // What goes to the left has its carets where its glyphs are.
        if line.goesLeft { return offsets }
        for run in runs where !run.isRightToLeft && !run.isToken {
            for (previous, glyph) in zip(run.glyphs, run.glyphs.dropFirst()) where previous.kerning + glyph.kerning != 0 {
                offsets[glyph.stringIndex] = (previous.kerning + glyph.kerning) / 2
            }
        }
        // The line has the room before text with ruby after it, and a caret is in the middle of that, too.
        for (place, run) in runs.enumerated() where run.leading != 0 {
            let piece = runs[place...].prefix { $0.piece == run.piece && !$0.isToken }
            for glyph in piece.flatMap(\.glyphs).dropFirst() { offsets[glyph.stringIndex, default: 0] += run.leading }
            if place > 0 { offsets[run.range.lowerBound, default: 0] += run.leading / 2 }
            // At the line's end it is after all of it.
            if let end = piece.last?.range.upperBound {
                offsets[end, default: 0] += place + piece.count < runs.count ? run.leading / 2 : run.leading
            }
        }
        // A font's own tracking isn't kerning, though the line was given it as that: carets are after all of it.
        var placed: Set<Int> = []
        var shown = runs.filter { !$0.isToken }.flatMap { run in
            run.glyphs.indices.map { place -> (glyph: TextRun.Glyph, left: Int, right: Int) in
                // The carets at the glyph's sides are before a character and after it, which is before the next.
                let own = run.glyphs[place].stringIndex, after = run.isRightToLeft ? place - 1 : place + 1
                let next = run.glyphs.indices.contains(after) ? run.glyphs[after].stringIndex : run.range.upperBound
                // Accents of a letter in the run before are placed on it.
                if !run.isRightToLeft, line.isInsideCharacter(run.range.lowerBound), (run.range.lowerBound ... own).allSatisfy(line.isInsideCharacter) { placed.insert(own) }
                return (run.glyphs[place], run.isRightToLeft ? next : own, run.isRightToLeft ? own : next)
            }
        }
        // The tracking of such a letter is after the last of them.
        for place in shown.indices.dropLast() where !placed.contains(shown[place].glyph.stringIndex) && placed.contains(shown[place + 1].glyph.stringIndex) {
            let last = shown[(place + 1)...].prefix { placed.contains($0.glyph.stringIndex) }.endIndex - 1
            (shown[last].glyph.tracking, shown[place].glyph.tracking) = (shown[place].glyph.tracking, 0)
        }
        for (place, item) in shown.enumerated() where item.glyph.tracking != 0 {
            guard place + 1 < shown.count else {
                // The line has half of it there after accents of another run.
                offsets[item.right, default: 0] += placed.contains(item.glyph.stringIndex) ? item.glyph.tracking / 2 : item.glyph.tracking
                continue
            }
            let next = shown[place + 1]
            // The line leaves a letter with marks as it is.
            if next.glyph.advance == 0, isMark(next.glyph.stringIndex) { continue }
            for index in Set([item.right, next.left]) { offsets[index, default: 0] += item.glyph.tracking / 2 }
        }
        return offsets
    }

    private func isMark(_ index: Int) -> Bool {
        let category = Unicode.Scalar(text.typesetter.text.units[index])?.properties.generalCategory
        return category == .nonspacingMark || category == .enclosingMark
    }

    /// How far from a column's left side it starts, to be as far to the right as a factor from `0` to `1` says.
    public func penOffset(factor: Double, width: Double) -> Double {
        (width - (self.width - trailingWhitespaceWidth)) * min(max(factor, 0), 1)
    }

    // MARK: Changing

    /// The line with what doesn't fit `width` left out, and a token in place of that: itself if it fits, or was
    /// truncated already, and `nil` if the token doesn't.
    public func truncated(width: Double, at truncation: Typesetter.Truncation = .end, token: TextLine? = nil) -> TextLine? {
        if self.width <= width || line.runs.contains(where: \.isToken) { return self }
        return text.typesetter.truncatedLine(range, width: width, at: truncation, token: token?.line, offset: offset, whole: isWhole ? line : nil).map {
            TextLine(text: text, range: range, offset: offset, line: $0, token: token?.text)
        }
    }

    /// The line made as wide as a factor from `0` to `1` says of what it lacks. One that was truncated stays as it is.
    public func justified(factor: Double = 1, width: Double) -> TextLine {
        guard !line.runs.contains(where: \.isToken) else { return self }
        return TextLine(text: text, range: range, offset: offset,
                        line: text.typesetter.justifiedLine(range, width: width, factor: factor, offset: offset))
    }
}
#endif
