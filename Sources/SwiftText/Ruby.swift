#if Shaping
import SwiftTextFont

/// Small text that goes beside a part of another, to say how that is read.
public final class Ruby: Sendable {

    /// Where one of its texts goes.
    public enum Place: Int, CaseIterable, Sendable {
        /// Above what it is for, below it, as a column after it, and as text after it.
        case before, after, column, inline
    }

    /// How it and what it is for are lined up where one is wider than the other.
    public enum Alignment: Int, CaseIterable, Sendable {
        /// Spread, with half as much room at the ends as between characters.
        case automatic
        case start, center, end
        /// Spread to both ends.
        case justified
        /// As ``automatic``.
        case spaced
    }

    /// Which of the characters around what it is for it may go over.
    public enum Overhang: Int, CaseIterable, Sendable {
        case both, before, after, none
    }

    public let alignment: Alignment
    public let overhang: Overhang

    /// Its text for each place, as lines.
    public let texts: [Place: TextLine]

    public init(alignment: Alignment = .automatic, overhang: Overhang = .both, texts: [Place: TextLine]) {
        self.alignment = alignment
        self.overhang = overhang
        self.texts = texts
    }

    /// Its texts where they go for text that runs across, or down. In that a column is above, as other ruby is.
    func texts(isVertical: Bool) -> [Place: TextLine] {
        guard isVertical, let column = texts[.column] else { return texts }
        var texts = texts
        texts[.column] = nil
        if texts[.before] == nil { texts[.before] = column }
        return texts
    }
}

extension Ruby: Hashable {

    /// Whether they are one object.
    public static func == (first: Ruby, second: Ruby) -> Bool { first === second }

    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

/// The room that ruby adds to what it is for.
struct RubyRoom: Equatable, Sendable {

    /// Before its first character, between two, and after the last, without what is beside it.
    var leading = 0.0, gap = 0.0, trailing = 0.0

    /// After it, for a column and for text in the line.
    var column = 0.0, inline = 0.0

    /// How far it goes over the character before.
    var overhang = 0.0

    /// No room.
    init() {}

    var last: Double { leading + trailing + column + inline }

    /// The room for text of a width and a number of characters.
    ///
    /// Ruby goes over a neighbor by up to a quarter of the size of the text it is for. It doesn't go over other
    /// ruby or a line's end, to which its text is then moved unless its alignment says otherwise. Observed in
    /// Core Text on macOS 27.0.1 with seven sizes, six alignments and four overhangs.
    init(_ ruby: Ruby, width: Double, characters: Int, size: Double, isVertical: Bool, hasPrevious: Bool, hasNext: Bool) {
        let texts = ruby.texts(isVertical: isVertical)
        column = texts[.column].map { $0.metrics.ascent + $0.metrics.descent } ?? 0
        inline = texts[.inline]?.width ?? 0
        let excess = max(texts[.before]?.width ?? 0, texts[.after]?.width ?? 0) - width
        guard excess > 0, characters > 0 else { return }
        let isBefore = hasPrevious && (ruby.overhang == .both || ruby.overhang == .before)
        let isAfter = hasNext && (ruby.overhang == .both || ruby.overhang == .after)
        func overhang(_ isAllowed: Bool, _ most: Double) -> Double { isAllowed ? min(size / 4, most) : 0 }
        switch ruby.alignment {
        case .start:
            trailing = excess - overhang(isAfter, excess)
        case .end:
            self.overhang = overhang(isBefore, excess)
            leading = excess - self.overhang
        case .justified where characters > 1:
            self.overhang = overhang(isBefore, excess / 2)
            gap = (excess - self.overhang - overhang(isAfter, excess / 2)) / Double(characters - 1)
        case .center, .justified:
            self.overhang = overhang(isBefore, excess / 2)
            leading = excess / 2 - self.overhang
            trailing = excess / 2 - overhang(isAfter, excess / 2)
        case .automatic, .spaced:
            let most = isBefore && isAfter ? excess / 2 : excess
            self.overhang = overhang(isBefore, most)
            gap = (excess - self.overhang - overhang(isAfter, most)) / Double(characters)
            (leading, trailing) = isBefore ? isAfter ? (gap / 2, gap / 2) : (gap, 0) : (0, gap)
        }
    }

    /// How much wider the text is.
    func width(characters: Int) -> Double { last + gap * Double(max(characters - 1, 0)) }
}

/// A ruby text where it is drawn.
public struct PlacedRuby: Sendable {

    public let place: Ruby.Place

    /// The text, made as wide as it has to be.
    public let line: TextLine

    /// Where its baseline starts, from the start of the line it is beside.
    public let origin: Point

    /// Whether it goes down, turned a quarter clockwise about its origin.
    public let isColumn: Bool

    /// What it covers.
    var bounds: GlyphBounds? {
        guard let box = line.glyphBounds else { return nil }
        guard isColumn else { return box.moved(x: origin.x, y: origin.y) }
        return GlyphBounds(left: origin.x + box.bottom, bottom: origin.y - box.right, right: origin.x + box.top, top: origin.y - box.left)
    }
}

extension Ruby {

    /// Its texts for what goes from one place of a line to another, which has some height without them.
    func placed(from start: Double, width: Double, _ room: RubyRoom, _ metrics: LineMetrics, isVertical: Bool) -> [PlacedRuby] {
        var placed: [PlacedRuby] = []
        let texts = texts(isVertical: isVertical), content = width - room.column - room.inline
        let span = max(texts[.before]?.width ?? 0, texts[.after]?.width ?? 0, content), left = start - room.overhang
        for place in [Place.before, .after] {
            guard let line = texts[place] else { continue }
            let y = place == .before ? metrics.ascent + line.metrics.descent : -metrics.descent - line.metrics.ascent
            let (x, fitted) = spread(line, over: span)
            placed.append(PlacedRuby(place: place, line: fitted, origin: Point(x: left + x, y: y), isColumn: false))
        }
        if let line = texts[.column] {
            let origin = Point(x: start + content + line.metrics.descent, y: metrics.ascent)
            placed.append(PlacedRuby(place: .column, line: line, origin: origin, isColumn: true))
        }
        if let line = texts[.inline] {
            placed.append(PlacedRuby(place: .inline, line: line, origin: Point(x: start + content + room.column, y: 0), isColumn: false))
        }
        return placed
    }

    /// A text lined up with some width, and where it starts there.
    private func spread(_ line: TextLine, over width: Double) -> (Double, TextLine) {
        let left = width - line.width, count = Double(line.glyphCount)
        guard left > 0.001 else { return (0, line) }
        switch alignment {
        case .start: return (0, line)
        case .end: return (left, line)
        case .justified where count > 1: return (0, line.justified(width: width))
        case .center, .justified: return (left / 2, line)
        case .automatic, .spaced: return (left / count / 2, count > 1 ? line.justified(width: width - left / count) : line)
        }
    }
}
#endif
