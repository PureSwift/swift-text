import BinaryParsing

/// A face's `cmap` subtable that maps Unicode to glyphs.
struct CharacterMap: Sendable {

    private enum Storage: Sendable {

        /// Format 4: segments of the Basic Multilingual Plane.
        case segments(starts: [UInt16], ends: [UInt16], deltas: [UInt16], offsets: [UInt16], glyphIDs: [UInt16])

        /// Format 12: groups of the whole of Unicode.
        case groups(starts: [UInt32], ends: [UInt32], firstGlyphs: [UInt32])

        /// Format 6: one run of characters.
        case trimmed(first: UInt32, glyphs: [UInt16])
    }

    private let storage: Storage

    /// Reads the best Unicode subtable of the `cmap` table at `offset`, or throws if there's none.
    init(bytes: [UInt8], offset: Int, length: Int) throws(SfntError) {
        let count: Int = try parse(bytes, at: offset + 2) { (input) throws(ParsingError) in
            Int(try UInt16(parsingBigEndian: &input))
        }
        var best: (rank: Int, offset: Int)?
        for i in 0 ..< count {
            let record: (Int, Int, Int) = try parse(bytes, at: offset + 4 + 8 * i) { (input) throws(ParsingError) in
                let platform = Int(try UInt16(parsingBigEndian: &input))
                let encoding = Int(try UInt16(parsingBigEndian: &input))
                let subtable = Int(try UInt32(parsingBigEndian: &input))
                return (platform, encoding, subtable)
            }
            guard record.2 < length else { continue }
            let at = offset + record.2
            let format: Int = try parse(bytes, at: at) { (input) throws(ParsingError) in
                Int(try UInt16(parsingBigEndian: &input))
            }
            // Unicode in full beats Unicode of the first plane only.
            var rank = 0
            switch (record.0, record.1, format) {
            case (3, 10, 12), (0, 4, 12), (0, 6, 12): rank = 5
            case (3, 1, 4), (0, _, 4): rank = 4
            case (3, 1, 6), (0, _, 6): rank = 3
            case (3, 1, 12), (0, _, 12): rank = 2
            default: continue
            }
            if best == nil || rank > best!.rank { best = (rank, at) }
        }
        guard let best else { throw .unsupported }
        self.storage = try CharacterMap.read(bytes, at: best.offset)
    }

    private static func read(_ bytes: [UInt8], at offset: Int) throws(SfntError) -> Storage {
        let format: Int = try parse(bytes, at: offset) { (input) throws(ParsingError) in
            Int(try UInt16(parsingBigEndian: &input))
        }
        switch format {
        case 4:
            let header: (Int, Int) = try parse(bytes, at: offset + 2) { (input) throws(ParsingError) in
                let length = Int(try UInt16(parsingBigEndian: &input))
                try input.seek(toRelativeOffset: 2)
                let doubled = Int(try UInt16(parsingBigEndian: &input))
                return (length, doubled / 2)
            }
            let segments = header.1
            var starts: [UInt16] = [], ends: [UInt16] = [], deltas: [UInt16] = [], offsets: [UInt16] = []
            var glyphIDs: [UInt16] = []
            let end = min(offset + header.0, bytes.count)
            let arrays = offset + 14
            let tail = arrays + 8 * segments + 2
            guard tail <= end else { throw .truncated }
            ends = try readWords(bytes, at: arrays, count: segments)
            starts = try readWords(bytes, at: arrays + 2 * segments + 2, count: segments)
            deltas = try readWords(bytes, at: arrays + 4 * segments + 2, count: segments)
            offsets = try readWords(bytes, at: arrays + 6 * segments + 2, count: segments)
            glyphIDs = try readWords(bytes, at: tail, count: (end - tail) / 2)
            return .segments(starts: starts, ends: ends, deltas: deltas, offsets: offsets, glyphIDs: glyphIDs)
        case 12:
            let count: Int = try parse(bytes, at: offset + 12) { (input) throws(ParsingError) in
                Int(try UInt32(parsingBigEndian: &input))
            }
            guard count <= (bytes.count - offset) / 12 else { throw .truncated }
            var starts: [UInt32] = [], ends: [UInt32] = [], firsts: [UInt32] = []
            starts.reserveCapacity(count)
            ends.reserveCapacity(count)
            firsts.reserveCapacity(count)
            try parse(bytes, at: offset + 16) { (input) throws(ParsingError) in
                for _ in 0 ..< count {
                    starts.append(try UInt32(parsingBigEndian: &input))
                    ends.append(try UInt32(parsingBigEndian: &input))
                    firsts.append(try UInt32(parsingBigEndian: &input))
                }
            }
            return .groups(starts: starts, ends: ends, firstGlyphs: firsts)
        case 6:
            let header: (UInt32, Int) = try parse(bytes, at: offset + 6) { (input) throws(ParsingError) in
                let first = UInt32(try UInt16(parsingBigEndian: &input))
                let count = Int(try UInt16(parsingBigEndian: &input))
                return (first, count)
            }
            return .trimmed(first: header.0, glyphs: try readWords(bytes, at: offset + 10, count: header.1))
        default:
            throw .unsupported
        }
    }

    private static func readWords(_ bytes: [UInt8], at offset: Int, count: Int) throws(SfntError) -> [UInt16] {
        guard count >= 0, count <= (bytes.count - offset) / 2 else { throw .truncated }
        var words: [UInt16] = []
        words.reserveCapacity(count)
        try parse(bytes, at: offset) { (input) throws(ParsingError) in
            for _ in 0 ..< count { words.append(try UInt16(parsingBigEndian: &input)) }
        }
        return words
    }

    /// The glyph for a character, or nil if the map has none.
    func glyph(for scalar: UInt32, in bytes: [UInt8]) -> UInt16? {
        switch storage {
        case .segments(let starts, let ends, let deltas, let offsets, let glyphIDs):
            guard scalar <= 0xFFFF else { return nil }
            let c = UInt16(scalar)
            // Segments are sorted by end code: the first that ends at or after c.
            var low = 0, high = ends.count
            while low < high {
                let mid = (low + high) / 2
                if ends[mid] < c { low = mid + 1 } else { high = mid }
            }
            guard low < ends.count, starts[low] <= c else { return nil }
            if offsets[low] == 0 {
                let glyph = c &+ deltas[low]
                return glyph == 0 ? nil : glyph
            }
            let index = Int(offsets[low]) / 2 + Int(c - starts[low]) - (ends.count - low)
            guard index >= 0, index < glyphIDs.count, glyphIDs[index] != 0 else { return nil }
            return glyphIDs[index] &+ deltas[low]
        case .groups(let starts, let ends, let firsts):
            var low = 0, high = ends.count
            while low < high {
                let mid = (low + high) / 2
                if ends[mid] < scalar { low = mid + 1 } else { high = mid }
            }
            guard low < ends.count, starts[low] <= scalar else { return nil }
            let glyph = firsts[low] + (scalar - starts[low])
            return glyph <= 0xFFFF && glyph != 0 ? UInt16(glyph) : nil
        case .trimmed(let first, let glyphs):
            guard scalar >= first, Int(scalar - first) < glyphs.count else { return nil }
            let glyph = glyphs[Int(scalar - first)]
            return glyph == 0 ? nil : glyph
        }
    }
}
