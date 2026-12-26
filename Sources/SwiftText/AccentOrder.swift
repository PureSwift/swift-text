#if Shaping
import Foundation

/// Accents that aren't written in Unicode's canonical order, or are after a letter that has one already, which HarfBuzz would put in that order.
///
/// QUIRK: Core Text makes one character of a letter and those of its accents that have one, also with others between them. Where that isn't
/// so, letters and accents are drawn as they are written. Observed on macOS 27.0.1 with 17 texts in 14 fonts; `AccentTests` has some of them.
struct AccentOrder {

    /// The text to shape, with characters that show nothing where HarfBuzz isn't to put what is around them in order.
    private(set) var units: [UInt16]
    /// Where the added ones are, by places in the original.
    private var added: [Int] = []
    /// The letters with accents that become one character with some of them, in the original.
    private var composed: [Range<Int>] = []

    private static let separator: UInt16 = 0x34F

    /// `nil` where the text is shaped as it is.
    init?(_ original: [UInt16], range: Range<Int>, face: FontFace) {
        units = original
        func order(_ index: Int) -> UInt8 { Unicode.Scalar(original[index])?.properties.canonicalCombiningClass.rawValue ?? 0 }
        var start = range.lowerBound
        while start < range.upperBound {
            var end = start + 1
            while end < range.upperBound, order(end) != 0 { end += 1 }
            defer { start = end }
            guard end > start + 1, let letter = Unicode.Scalar(original[start]), order(start) == 0 else { continue }
            let falls = (start + 1 ..< end - 1).filter { order($0) > order($0 + 1) }
            let isWhole = letter.value < 0xC0 || String(letter).decomposedStringWithCanonicalMapping.unicodeScalars.count == 1
            guard !falls.isEmpty || !isWhole || end > start + 2 else { continue }
            let text = String(decoding: original[start ..< end], as: UTF16.self).precomposedStringWithCanonicalMapping.unicodeScalars
            if let first = text.first, first != letter, isWhole || text.count == 1 {
                if face.glyph(for: first) != nil {
                    composed.append(start ..< end)
                } else {
                    // Without that one, each is drawn alone, but for what a font's own table makes of the first.
                    added += Array(start + (face.table("morx") == nil ? 1 : 2) ..< end)
                }
                continue
            }
            if !isWhole { added.append(start + 1) }
            added += falls.map { $0 + 1 }
        }
        guard !added.isEmpty || !composed.isEmpty else { return nil }
        for place in added.reversed() { units.insert(Self.separator, at: place) }
    }

    /// Where a place in the original is in ``units``.
    func place(_ index: Int) -> Int { index + added.count { $0 <= index } }

    func range(_ range: Range<Int>) -> Range<Int> { range.isEmpty ? place(range.lowerBound) ..< place(range.lowerBound) : place(range.lowerBound) ..< place(range.upperBound - 1) + 1 }

    /// Where a place in ``units`` is in the original; `nil` for what was added.
    func original(_ index: Int) -> Int? {
        var before = 0
        for place in added {
            if place + before == index { return nil }
            if place + before > index { break }
            before += 1
        }
        return index - before
    }

    /// Has the accents that are left beside a letter that became one with others be the last ones that are written, as Core Text does.
    func number(_ glyphs: inout [ShapedItem.Glyph]) {
        for range in composed {
            let own = glyphs.indices.filter { range.contains(glyphs[$0].cluster) }
            guard own.count > 1, own.count < range.count, own.last! - own[0] == own.count - 1 else { continue }
            for (position, index) in own.dropFirst().enumerated() { glyphs[index].cluster = range.upperBound - (own.count - 1) + position }
        }
    }
}

#endif
