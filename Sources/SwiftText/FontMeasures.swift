#if Shaping
import SwiftTextFont

// What glyphs take and cover in a font, with its matrix, its pictures' size and its tracking.
extension Font {

    /// Points in one of the units glyphs are drawn in.
    private var glyphScale: Double { (pictures?.side ?? size) / Double(face.unitsPerEm) }

    /// How far a glyph moves the pen in an ``AttributedText``, without kerning.
    public func trackedAdvance(of glyph: UInt32) -> Double {
        if let fixedAdvance { return fixedAdvance }
        let own = face.advance(of: glyph)
        guard own != 0 else { return 0 }
        if let pictures { return ((own * glyphScale + pictures.room) * matrix.a).rounded() }
        return own * size / Double(face.unitsPerEm) * matrix.a + tracking
    }

    /// The box around what a glyph draws, from its origin; `nil` for one that draws nothing.
    public func bounds(of glyph: UInt32) -> GlyphBounds? {
        let box = face.bounds(of: glyph)?.scaled(by: glyphScale).applying(matrix)
        return pictures.map { box?.moved(x: $0.left, y: -$0.bottom) } ?? box
    }

    /// How far a glyph's origin is from its place in vertical text, which is in the middle of its top.
    public func verticalOrigin(of glyph: UInt32) -> Point {
        let origin = face.verticalPlace(of: glyph).origin
        return matrix(origin.x * glyphScale, origin.y * glyphScale)
    }

    // Characters of vertical text are upright in a line that is turned a quarter clockwise when it is drawn. In
    // the line, as it is measured, they are turned the other way: a character's top is to the left, and it goes
    // as far along the line as it does down.

    /// How far a line of vertical text goes at each side of its middle.
    public var verticalMetrics: LineMetrics {
        let unit = (pictures?.lineSize ?? size) / Double(face.unitsPerEm) * matrix.d, heights = face.verticalHeights
        return LineMetrics(ascent: heights.half * unit, descent: heights.half * unit, leading: heights.gap * unit)
    }

    /// How far down a glyph goes in a line of vertical text, which has no tracking, and where it is drawn from
    /// its place.
    func verticalForm(of glyph: UInt32) -> (advance: Double, origin: Point) {
        // A picture has only the room it takes, as an emoji has in Core Text. Observed on macOS 27.0.1.
        if let pictures { return (pictures.side.rounded(), Point(x: -pictures.side / 2, y: -pictures.side)) }
        return (face.verticalPlace(of: glyph).advance * size / Double(face.unitsPerEm) * matrix.a, verticalOrigin(of: glyph))
    }

    /// What a glyph of vertical text covers in its line.
    func verticalFormBounds(of glyph: UInt32) -> GlyphBounds? {
        if let pictures, face.bounds(of: glyph) != nil {
            return GlyphBounds(left: 0, bottom: -pictures.side / 2, right: pictures.side, top: pictures.side / 2)
        }
        guard let box = bounds(of: glyph), box.width > 0 || box.height > 0 else { return nil }
        let origin = verticalForm(of: glyph).origin
        return GlyphBounds(left: -box.top - origin.y, bottom: box.left + origin.x,
                           right: -box.bottom - origin.y, top: box.right + origin.x)
    }

    /// The tracking to add to text that was shaped.
    var addedTracking: Double {
        // The shaper, which isn't told the size, adds what a font has for 12 points, but not to those with
        // Apple's own tables for shaping.
        tracking - shapedTracking * scale
    }

    /// What the shaper adds to each advance, in font units.
    var shapedTracking: Double { face.shapedTracking }
}

extension FontFace {

    /// What the shaper adds to each advance, in font units.
    var shapedTracking: Double { table("morx") == nil ? tables.tracking(at: 12) : 0 }
}
#endif
