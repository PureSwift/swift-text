/// A glyph drawn as a picture, in one of the sizes a font has it in.
public struct GlyphPicture: Hashable, Sendable {
    /// The picture's file.
    public var bytes: TableBytes
    /// How many of its pixels are as far as the font's size.
    public var pixelsPerEm: Int
    /// How far to the right of and above the left and bottom of its glyph's box it is, in its pixels.
    public var x: Int, y: Int
    /// Whether it is drawn with its left at the right.
    public var isMirrored: Bool
}

/// A glyph's outline drawn in a color, on those before it.
public struct GlyphLayer: Hashable, Sendable {
    /// A color of a palette, from 0 to 1.
    public struct Color: Hashable, Sendable {
        /// Its parts.
        public var red: Double, green: Double, blue: Double, alpha: Double

        public init(red: Double, green: Double, blue: Double, alpha: Double) { (self.red, self.green, self.blue, self.alpha) = (red, green, blue, alpha) }
    }

    /// Whose outline it is.
    public var glyph: UInt16
    /// Its color; nil for the text's own.
    public var color: Color?
}

/// What draws a face's glyphs in colors: the pictures of sbix, and the layers of COLR's first version with CPAL's colors.
public struct ColorGlyphs: Sendable {
    private let sbix: TableBytes?
    /// The sizes there are pictures in, from the smallest, with where each one's start.
    private let strikes: [(pixelsPerEm: Int, start: Int)]
    private let layers: [UInt16: [GlyphLayer]]
    private let glyphCount: Int
    /// Whether what has a picture is drawn as an outline first.
    public let drawsOutlines: Bool

    /// The colors of a face; nil for one that has none.
    public init?(glyphCount: Int, table: (String) -> TableBytes?) {
        self.glyphCount = glyphCount
        sbix = table("sbix")
        drawsOutlines = (sbix?.u16(2) ?? 0) & 2 != 0
        strikes = sbix.map { sbix in
            (0 ..< min(Int(sbix.u32(4) ?? 0), sbix.count / 4)).compactMap { index in
                sbix.u32(8 + index * 4).map(Int.init).flatMap { start in sbix.u16(start).map { (pixelsPerEm: $0, start: start) } }
            }.filter { $0.pixelsPerEm > 0 }.sorted { $0.pixelsPerEm < $1.pixelsPerEm }
        } ?? []
        layers = table("COLR").map { ColorGlyphs.layers($0, colors: table("CPAL").map(ColorGlyphs.palette) ?? []) } ?? [:]
        if strikes.isEmpty, layers.isEmpty { return nil }
    }

    /// A glyph's picture in the smallest size that isn't less than one asked for, else in the largest; nil for one without.
    public func picture(_ glyph: UInt16, pixelsPerEm: Double) -> GlyphPicture? {
        guard let last = strikes.last else { return nil }
        return picture(glyph, in: strikes.first { Double($0.pixelsPerEm) >= pixelsPerEm } ?? last, depth: 0)
    }

    private func picture(_ glyph: UInt16, in strike: (pixelsPerEm: Int, start: Int), depth: Int) -> GlyphPicture? {
        let place = strike.start + 4 + Int(glyph) * 4
        guard let sbix, Int(glyph) < glyphCount, let from = sbix.u32(place).map(Int.init), let to = sbix.u32(place + 4).map(Int.init), to >= from + 8,
              let x = sbix.i16(strike.start + from), let y = sbix.i16(strike.start + from + 2), let kind = sbix.tag(strike.start + from + 4),
              let bytes = sbix.slice(strike.start + from + 8 ..< strike.start + to) else { return nil }
        switch kind {
        case "dupe", "flip":
            // The number of a glyph whose picture it has, which may be another such, but not without end.
            guard depth < 4, let other = bytes.u16(0).map(UInt16.init), var picture = picture(other, in: strike, depth: depth + 1) else { return nil }
            // OpenType doesn't describe flip, which mirrors the picture, as Core Text shows (observed on macOS 27.0.1 with the emoji that face right).
            if kind == "flip" { picture.isMirrored.toggle() }
            return picture
        case "png ", "jpg ", "tiff": return GlyphPicture(bytes: bytes, pixelsPerEm: strike.pixelsPerEm, x: x, y: y, isMirrored: false)
        default: return nil
        }
    }

    /// The outlines a glyph is made of, from the first drawn; nil for one that is its own.
    public func layers(_ glyph: UInt16) -> [GlyphLayer]? { layers[glyph] }

    private static func layers(_ colr: TableBytes, colors: [GlyphLayer.Color]) -> [UInt16: [GlyphLayer]] {
        guard let count = colr.u16(2), let glyphs = colr.u32(4).map(Int.init), let layers = colr.u32(8).map(Int.init), let layerCount = colr.u16(12) else { return [:] }
        var found: [UInt16: [GlyphLayer]] = [:]
        for index in 0 ..< count {
            let record = glyphs + index * 6
            guard let glyph = colr.u16(record), let first = colr.u16(record + 2), let own = colr.u16(record + 4), first + own <= layerCount else { continue }
            found[UInt16(glyph)] = (first ..< first + own).compactMap { layer in
                guard let glyph = colr.u16(layers + layer * 4).map(UInt16.init), let color = colr.u16(layers + layer * 4 + 2) else { return nil }
                if color == 0xFFFF { return GlyphLayer(glyph: glyph, color: nil) }
                return colors.indices.contains(color) ? GlyphLayer(glyph: glyph, color: colors[color]) : nil
            }
        }
        return found
    }

    /// The colors of a face's first palette.
    private static func palette(_ cpal: TableBytes) -> [GlyphLayer.Color] {
        guard let count = cpal.u16(2), let colors = cpal.u32(8).map(Int.init), let first = cpal.u16(12) else { return [] }
        return (0 ..< count).compactMap { index in
            let parts = (0 ..< 4).compactMap { cpal.u8(colors + (first + index) * 4 + $0) }.map { Double($0) / 255 }
            return parts.count == 4 ? GlyphLayer.Color(red: parts[2], green: parts[1], blue: parts[0], alpha: parts[3]) : nil
        }
    }
}
