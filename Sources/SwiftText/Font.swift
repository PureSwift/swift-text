#if Shaping
import FreeTypeSwift
import SwiftTextFont

/// A face at a size, in points. Measurements are in points with y up, and aren't rounded.
public struct Font: Hashable, Sendable {

    public var face: FontFace
    public var size: Double

    public init(face: FontFace, size: Double) {
        self.face = face
        self.size = size
    }

    /// Points in a font unit.
    var scale: Double { size / Double(face.unitsPerEm) }

    /// How far the font rises above the baseline.
    public var ascent: Double { Double(face.ascent) * scale }

    /// How far the font falls below the baseline; positive.
    public var descent: Double { Double(face.descent) * scale }

    /// The gap the font asks for between lines.
    public var leading: Double { Double(face.leading) * scale }

    /// A glyph's advance before kerning or other adjustments.
    public func advance(of glyph: UInt32) -> Double {
        Double(face.harfBuzz.horizontalAdvance(of: glyph)) * scale
    }

    /// A glyph's outline, from its origin, or `nil` for a glyph that has none, such as an image. A
    /// space's outline is empty.
    public func outline(of glyph: UInt32) -> [PathElement]? {
        // FreeType gives the outlines of an `hvgl` table 64 times as large as others.
        face.outline(of: glyph).map { Self.elements($0, scale: face.hasShapeOutlines ? scale / 64 : scale) }
    }

    static func elements(_ outline: FreeTypeSwift.GlyphOutline, scale: Double) -> [PathElement] {
        func point(_ point: OutlinePoint) -> Point { Point(x: point.x * scale, y: point.y * scale) }
        return outline.elements.map { element in
            switch element {
            case .moveTo(let to): .move(to: point(to))
            case .lineTo(let to): .line(to: point(to))
            case .quadCurveTo(let control, let to): .quadCurve(to: point(to), control: point(control))
            case .curveTo(let control1, let control2, let to):
                .curve(to: point(to), control1: point(control1), control2: point(control2))
            case .close: .close
            }
        }
    }
}

/// A place, with y pointing up.
public typealias Point = SwiftTextFont.GlyphOutline.Point

/// A piece of an outline.
public typealias PathElement = SwiftTextFont.GlyphOutline.Element
#endif
