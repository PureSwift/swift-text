/// The kerning that a `kerx` table gives pairs of glyphs by the classes they are in, for text that goes across: its subtables of format 2,
/// with those of format 0, which list pairs.
///
/// A subtable of format 2 has a row for each class of left glyphs and a column for each class of right ones. The class of a left glyph is
/// where its row starts and that of a right one where its column is in a row, both in bytes; the two added are where the pair's value is,
/// from the start of the values.
public struct ClassKerning: Sendable {
    private struct Classes: Sendable {
        let bytes: TableBytes
        let left: Int, right: Int, values: Int
    }

    private let classes: [Classes]
    /// The subtables of pairs: each with how many it has.
    private let pairs: [(bytes: TableBytes, count: Int)]

    /// Reads a table; `nil` if it has no kerning by classes.
    public init?(_ kerx: TableBytes) {
        guard let version = kerx.u16(0), version >= 2, let count = kerx.u32(4) else { return nil }
        var classes: [Classes] = [], pairs: [(bytes: TableBytes, count: Int)] = [], start = 8
        for _ in 0 ..< count {
            guard let length = kerx.u32(start).map(Int.init), length >= 12, let coverage = kerx.u32(start + 4), let tuples = kerx.u32(start + 8),
                  let bytes = kerx.slice(start ..< start + length) else { break }
            start += length
            // Those for text that goes down, across the line, or along axes are not for this.
            guard coverage & 0xE000_0000 == 0, tuples == 0 else { continue }
            switch coverage & 0xFF {
            case 0:
                if let count = bytes.u32(12) { pairs.append((bytes, Int(count))) }
            case 2:
                guard let left = bytes.u32(16), let right = bytes.u32(20), let values = bytes.u32(24) else { continue }
                classes.append(Classes(bytes: bytes, left: Int(left), right: Int(right), values: Int(values)))
            default: break
            }
        }
        guard !classes.isEmpty else { return nil }
        (self.classes, self.pairs) = (classes, pairs)
    }

    /// What the subtables of classes give a pair, in font units, with the classes read as places in bytes, as the format says, and as
    /// numbers of values, which are twice as far.
    public func byClasses(left: Int, right: Int) -> (asBytes: Int, asValues: Int) {
        var result = (asBytes: 0, asValues: 0)
        for table in classes {
            let place = (Self.value(for: left, at: table.left, in: table.bytes) ?? 0) + (Self.value(for: right, at: table.right, in: table.bytes) ?? 0)
            result.asBytes += table.bytes.i16(table.values + place) ?? 0
            result.asValues += table.bytes.i16(table.values + place * 2) ?? 0
        }
        return result
    }

    /// What the subtables of pairs give a pair, in font units.
    public func byPairs(left: Int, right: Int) -> Int {
        let wanted = left << 16 | right
        return pairs.reduce(0) { sum, table in
            var low = 0, high = table.count
            while low < high {
                let middle = (low + high) / 2, at = 28 + middle * 6
                guard let first = table.bytes.u16(at), let second = table.bytes.u16(at + 2) else { return sum }
                let found = first << 16 | second
                if found == wanted { return sum + (table.bytes.i16(at + 4) ?? 0) }
                if found < wanted { low = middle + 1 } else { high = middle }
            }
            return sum
        }
    }

    /// The value a lookup table has for a glyph, `nil` if none: the formats of the `kerx` table's lookups, with values of two bytes.
    static func value(for glyph: Int, at start: Int, in bytes: TableBytes) -> Int? {
        guard let format = bytes.u16(start) else { return nil }
        switch format {
        case 0: return bytes.u16(start + 2 + glyph * 2)
        case 8:
            guard let first = bytes.u16(start + 2), let count = bytes.u16(start + 4), glyph >= first, glyph < first + count else { return nil }
            return bytes.u16(start + 6 + (glyph - first) * 2)
        case 2, 4, 6:
            guard let size = bytes.u16(start + 2), let count = bytes.u16(start + 4) else { return nil }
            for index in 0 ..< count {
                let at = start + 12 + index * size
                if format == 6 {
                    guard let own = bytes.u16(at) else { return nil }
                    if own == glyph { return bytes.u16(at + 2) }
                    continue
                }
                guard let last = bytes.u16(at), let first = bytes.u16(at + 2) else { return nil }
                guard glyph >= first, glyph <= last, let value = bytes.u16(at + 4) else { continue }
                // One value for the segment, or where each glyph's is, from the lookup's start.
                return format == 2 ? value : bytes.u16(start + value + (glyph - first) * 2)
            }
            return nil
        default: return nil
        }
    }
}
