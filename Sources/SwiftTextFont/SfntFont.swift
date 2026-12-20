import BinaryParsing

/// A face of a TrueType or OpenType font file, read from its bytes with no
/// other library: its metrics, its character map and its glyph outlines.
///
/// ```swift
/// let font = try SfntFont(bytes: [UInt8](fileData))
/// let glyph = font.glyph(for: "A")
/// let outline = try font.outline(of: glyph)
/// ```
public struct SfntFont: Sendable {

    struct Table: Sendable {
        let tag: UInt32
        let offset: Int
        let length: Int
    }

    let bytes: [UInt8]

    let tables: [Table]

    let cmap: CharacterMap?

    let cff: CompactFontFormat?

    /// Units per em square.
    public let unitsPerEm: Int

    /// How many glyphs the face has.
    public let glyphCount: Int

    /// The distance from the baseline up to the top of the face, in font units.
    public let ascent: Int

    /// The distance from the baseline down, in font units: negative.
    public let descent: Int

    /// The space between lines, in font units.
    public let lineGap: Int

    let longLocations: Bool

    let advanceCount: Int

    /// Whether the outlines are cubic curves in a `CFF ` or `CFF2` table
    /// (OpenType), not quadratic curves in `glyf` (TrueType).
    public var hasCubicOutlines: Bool {
        table(SfntTag.glyf) == nil && (table(SfntTag.cff) != nil || table(SfntTag.cff2) != nil)
    }

    /// Reads the face at `index` of a font file's bytes: a collection (`.ttc`)
    /// has several, a single font only the one at 0.
    public init(bytes: [UInt8], index: Int = 0) throws(SfntError) {
        guard bytes.count >= 12 else { throw .notAFont }
        guard index >= 0 else { throw .noSuchFace }
        var faceOffset = 0
        let first: UInt32 = try parse(bytes, at: 0) { (input) throws(ParsingError) in
            try UInt32(parsingBigEndian: &input)
        }
        if first == SfntTag.collection {
            let count: UInt32 = try parse(bytes, at: 8) { (input) throws(ParsingError) in
                try UInt32(parsingBigEndian: &input)
            }
            guard index < Int(count) else { throw .noSuchFace }
            let offset: UInt32 = try parse(bytes, at: 12 + 4 * index) { (input) throws(ParsingError) in
                try UInt32(parsingBigEndian: &input)
            }
            faceOffset = Int(offset)
        } else {
            guard index == 0 else { throw .noSuchFace }
        }
        let version: UInt32 = try parse(bytes, at: faceOffset) { (input) throws(ParsingError) in
            try UInt32(parsingBigEndian: &input)
        }
        guard version == SfntTag.trueTypeVersion || version == SfntTag.openType
            || version == SfntTag.trueTypeApple else { throw .notAFont }
        let count: Int = try parse(bytes, at: faceOffset + 4) { (input) throws(ParsingError) in
            Int(try UInt16(parsingBigEndian: &input))
        }
        var tables: [Table] = []
        tables.reserveCapacity(count)
        for i in 0 ..< count {
            let record: (UInt32, Int, Int) = try parse(bytes, at: faceOffset + 12 + 16 * i) { (input) throws(ParsingError) in
                let tag = try UInt32(parsingBigEndian: &input)
                _ = try UInt32(parsingBigEndian: &input)
                let offset = try UInt32(parsingBigEndian: &input)
                let length = try UInt32(parsingBigEndian: &input)
                return (tag, Int(offset), Int(length))
            }
            guard record.1 <= bytes.count, record.2 <= bytes.count - record.1 else { throw .truncated }
            tables.append(Table(tag: record.0, offset: record.1, length: record.2))
        }
        self.bytes = bytes
        self.tables = tables
        func find(_ tag: UInt32) -> Table? { tables.first { $0.tag == tag } }

        guard let head = find(SfntTag.head), head.length >= 54 else { throw .missingTable }
        let headValues: (Int, Int) = try parse(bytes, at: head.offset + 18) { (input) throws(ParsingError) in
            let units = Int(try UInt16(parsingBigEndian: &input))
            try input.seek(toRelativeOffset: 30)
            let format = Int(try Int16(parsingBigEndian: &input))
            return (units, format)
        }
        guard headValues.0 > 0 else { throw .notAFont }
        self.unitsPerEm = headValues.0
        self.longLocations = headValues.1 != 0

        guard let maxp = find(SfntTag.maxp), maxp.length >= 6 else { throw .missingTable }
        self.glyphCount = try parse(bytes, at: maxp.offset + 4) { (input) throws(ParsingError) in
            Int(try UInt16(parsingBigEndian: &input))
        }

        guard let hhea = find(SfntTag.hhea), hhea.length >= 36 else { throw .missingTable }
        let metrics: (Int, Int, Int, Int) = try parse(bytes, at: hhea.offset + 4) { (input) throws(ParsingError) in
            let ascent = Int(try Int16(parsingBigEndian: &input))
            let descent = Int(try Int16(parsingBigEndian: &input))
            let gap = Int(try Int16(parsingBigEndian: &input))
            try input.seek(toRelativeOffset: 24)
            let advances = Int(try UInt16(parsingBigEndian: &input))
            return (ascent, descent, gap, advances)
        }
        self.ascent = metrics.0
        self.descent = metrics.1
        self.lineGap = metrics.2
        self.advanceCount = metrics.3

        if find(SfntTag.glyf) == nil, let cff = find(SfntTag.cff) {
            self.cff = try CompactFontFormat(bytes: bytes, offset: cff.offset, length: cff.length)
        } else {
            self.cff = nil
        }

        if let cmap = find(SfntTag.cmap) {
            self.cmap = try? CharacterMap(bytes: bytes, offset: cmap.offset, length: cmap.length)
        } else {
            self.cmap = nil
        }
    }

    func table(_ tag: UInt32) -> Table? {
        tables.first { $0.tag == tag }
    }

    /// The glyph for a character, or 0 (the missing glyph) when the face has none.
    public func glyph(for scalar: Unicode.Scalar) -> UInt16 {
        cmap?.glyph(for: scalar.value, in: bytes) ?? 0
    }

    /// A glyph's horizontal advance in font units, or nil for a glyph the face doesn't have.
    public func advance(of glyph: UInt16) -> Int? {
        let glyph = Int(glyph)
        guard glyph < glyphCount, advanceCount > 0, let hmtx = table(SfntTag.hmtx) else { return nil }
        let index = min(glyph, advanceCount - 1)
        guard 4 * index + 2 <= hmtx.length else { return nil }
        return try? parse(bytes, at: hmtx.offset + 4 * index) { (input) throws(ParsingError) in
            Int(try UInt16(parsingBigEndian: &input))
        }
    }

    /// A glyph's outline in font units, empty for a glyph that draws nothing
    /// (a space), or nil for a glyph the face doesn't have.
    ///
    /// Throws `SfntError.unsupported` for `CFF2` outlines, which this reader
    /// can't decode yet.
    public func outline(of glyph: UInt16) throws(SfntError) -> GlyphOutline? {
        guard Int(glyph) < glyphCount else { return nil }
        if table(SfntTag.glyf) == nil {
            if let cff { return try cff.outline(of: Int(glyph)) }
            if hasCubicOutlines { throw .unsupported }
            return nil
        }
        return GlyphOutline(elements: try quadraticElements(of: glyph, depth: 0))
    }
}
