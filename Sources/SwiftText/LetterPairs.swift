#if Shaping
import SwiftTextFont

/// What a font's first letters look like before each other, learned from texts that were shaped.
///
/// Most short texts are of pairs that were seen before. In a font where shaping starts anew between two letters, they are put together
/// from those, which takes much less time than to shape them, or to look for them among those shaped lately.
struct LetterPairs: Sendable {

    /// A letter before another one or the end.
    private struct Pair {
        enum State: UInt8 { case unseen, steady, known, unsteady }

        var state = State.unseen
        /// Whether a line can't be broken between the two without shaping it again.
        var isUnsafeToBreak = false
        var glyph: UInt32 = 0
        var advance: Float = 0
    }

    private static let first: UInt16 = 0x20
    /// How many letters there are, and the place of the end of a text among what follows them.
    private static let count = 0x7F - 0x20

    private let shaping: PairedShaping
    /// The glyph of each letter, if the font has it.
    private let glyphs: [UInt32?]
    /// The pairs of each letter, none until it is seen.
    private var pairs = [[Pair]](repeating: [], count: count)

    /// - Returns: `nil` for a font whose texts aren't shaped as their pairs are.
    init?(_ face: FontFace) {
        let lookups = LookupsInUse(face.tables)
        guard let shaping = PairedShaping(face.tables, substitutions: lookups.substitutions, places: lookups.places) else { return nil }
        self.shaping = shaping
        glyphs = (0 ..< Self.count).map { Unicode.Scalar(Self.first + UInt16($0)).flatMap(face.glyph) }
    }

    /// The place of a letter; `nil` for other characters.
    private static func place(_ unit: UInt16) -> Int? {
        unit >= first && unit < 0x7F ? Int(unit - first) : nil
    }

    /// The glyphs of a part of a text; `nil` if it has pairs that aren't known.
    ///
    /// - Parameter start: Where the indexes of the glyphs' characters are counted from.
    func shaped(_ units: [UInt16], _ range: Range<Int>, from start: Int) -> ShapedItem? {
        guard !range.isEmpty, var place = Self.place(units[range.lowerBound]) else { return nil }
        var shaped: [ShapedItem.Glyph] = [], isUnsafe = false
        shaped.reserveCapacity(range.count)
        for index in range {
            var next = Self.count
            if index + 1 < range.upperBound {
                guard let letter = Self.place(units[index + 1]) else { return nil }
                next = letter
            }
            guard !pairs[place].isEmpty else { return nil }
            let pair = pairs[place][next]
            guard pair.state == .known else { return nil }
            shaped.append(ShapedItem.Glyph(glyph: pair.glyph, cluster: index - start, xAdvance: pair.advance, xOffset: 0, yOffset: 0, isUnsafeToBreak: isUnsafe))
            (place, isUnsafe) = (next, pair.isUnsafeToBreak)
        }
        return ShapedItem(glyphs: shaped)
    }

    /// Keeps the pairs of a part of a text that was shaped.
    mutating func learn(_ shaped: ShapedItem, _ units: [UInt16], _ range: Range<Int>, from start: Int) {
        guard shaped.glyphs.count == range.count, shaped.overhang == 0, shaped.glyphs.first?.isUnsafeToBreak == false else { return }
        for (index, glyph) in zip(range, shaped.glyphs) {
            guard Self.place(units[index]) != nil, glyph.cluster == index - start, glyph.xOffset == 0, glyph.yOffset == 0, glyph.xAdvance != 0 else { return }
        }
        var isSteadyBefore = true, isSteady = isSteady(at: range.lowerBound, units, range)
        for (index, glyph) in zip(range, shaped.glyphs) {
            let isLast = index + 1 == range.upperBound
            let isSteadyAfter = isLast || self.isSteady(at: index + 1, units, range)
            if isSteadyBefore, isSteady, isSteadyAfter {
                let isUnsafe = !isLast && shaped.glyphs[index + 1 - range.lowerBound].isUnsafeToBreak
                pairs[Int(units[index] - Self.first)][isLast ? Self.count : Int(units[index + 1] - Self.first)]
                    = Pair(state: .known, isUnsafeToBreak: isUnsafe, glyph: glyph.glyph, advance: glyph.xAdvance)
            }
            (isSteadyBefore, isSteady) = (isSteady, isSteadyAfter)
        }
    }

    /// Whether shaping starts anew after a letter, which is found out once for each pair.
    private mutating func isSteady(at index: Int, _ units: [UInt16], _ range: Range<Int>) -> Bool {
        let left = Int(units[index] - Self.first), isLast = index + 1 == range.upperBound, right = isLast ? Self.count : Int(units[index + 1] - Self.first)
        if pairs[left].isEmpty { pairs[left] = [Pair](repeating: Pair(), count: Self.count + 1) }
        if pairs[left][right].state == .unseen {
            let isSteady = glyphs[left].map { glyph in isLast ? shaping.isSteady(glyph, nil) : glyphs[right].map { shaping.isSteady(glyph, $0) } ?? false } ?? false
            pairs[left][right].state = isSteady ? .steady : .unsteady
        }
        return pairs[left][right].state != .unsteady
    }
}
#endif
