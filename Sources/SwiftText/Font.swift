#if Shaping
import FreeTypeSwift
import SwiftTextFont

/// A face at a size, in points. Measurements are in points with y up, and aren't rounded.
public struct Font: Hashable, Sendable {

    public var face: FontFace
    public var size: Double

    /// How the glyphs are stretched, turned and slanted.
    public var matrix = FontMatrix.identity

    /// How tall lines of the font are, if not as the font says.
    public var lineMetrics: LineMetrics?

    /// How much higher than its ascent lines of the font are among others in an ``AttributedText``.
    public var addedAscent = 0.0

    /// Points added after each letter of an ``AttributedText``, besides any kerning.
    public var tracking = 0.0

    /// Whether letters of an ``AttributedText`` that another font stands in for have the tracking of that
    /// one, though this font has none. Those drawn as pictures always do.
    public var tracksFallbacks = false

    /// How far every glyph of an ``AttributedText`` moves the pen, whatever the font says.
    public var fixedAdvance: Double?

    /// How the font's glyphs are laid out if they are pictures that aren't as large as the text.
    public var pictures: PictureLayout?

    /// The faces to look in first, in order, for a character its own hasn't, before what stands in for any font is asked.
    public var fallbacks: [FontFace] = []

    /// Fonts are mostly told apart by these, which are less work than all that they hold.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(face)
        hasher.combine(size)
    }

    public init(face: FontFace, size: Double, matrix: FontMatrix = .identity) {
        self.face = face
        self.size = size
        self.matrix = matrix
    }

    /// The size text is shaped in: with how much wider the matrix makes it. A font that is mirrored has one below 0, and
    /// text in it goes to the left; one on its side has 0, and its glyphs are on one another. So they are in Core Text.
    /// Observed on macOS 27.0.1 with 13 matrices.
    var layoutSize: Double { size * matrix.a }

    /// Points that a font unit of the font's own kerning is wider than one of an advance, along a line.
    ///
    /// Core Text moves a letter by kerning both across and up before the matrix, so that what the matrix slants counts too.
    /// Observed on macOS 27.0.1 in the widths of lines in five fonts with nine matrices.
    var kerningSlant: Double { size * matrix.c / Double(face.unitsPerEm) }

    /// Points in a font unit along a line.
    var scale: Double { layoutSize / Double(face.unitsPerEm) }

    private var heightScale: Double { size / Double(face.unitsPerEm) * matrix.d }

    /// How far the font rises above the baseline.
    public var ascent: Double { lineMetrics?.ascent ?? Double(face.ascent) * heightScale }

    /// How far the font falls below the baseline; positive.
    public var descent: Double { lineMetrics?.descent ?? Double(face.descent) * heightScale }

    /// The gap the font asks for between lines.
    public var leading: Double { lineMetrics?.leading ?? Double(face.leading) * heightScale }

    /// A glyph's advance before kerning or other adjustments.
    public func advance(of glyph: UInt32) -> Double {
        face.horizontalAdvance(of: glyph) * scale
    }

    /// A glyph's outline, from its origin, or `nil` for a glyph that has none, such as an image. A
    /// space's outline is empty.
    public func outline(of glyph: UInt32) -> [PathElement]? {
        // FreeType gives the outlines of an `hvgl` table 64 times as large as others.
        let scale = size / Double(face.unitsPerEm) / (face.hasShapeOutlines ? 64 : 1)
        guard let outline = face.outline(of: glyph) else { return nil }
        let elements = Self.elements(outline, scale: scale)
        return matrix == .identity ? elements : elements.map { $0.applying(matrix) }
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

/// How large a font's pictures are in text of its size, and where they go, in points.
public struct PictureLayout: Hashable, Sendable {

    /// The size they are drawn at.
    public var side: Double

    /// How far to the right of a glyph's place they are, and how far below it.
    public var left: Double
    public var bottom: Double

    /// The room at their sides.
    public var room: Double

    /// The size of the text whose lines are as tall as theirs.
    public var lineSize: Double

    /// - Parameter lineSize: If `nil`, `side`.
    public init(side: Double, left: Double = 0, bottom: Double = 0, room: Double = 0, lineSize: Double? = nil) {
        self.side = side
        self.left = left
        self.bottom = bottom
        self.room = room
        self.lineSize = lineSize ?? side
    }
}

/// A place, with y pointing up.
public typealias Point = SwiftTextFont.GlyphOutline.Point

/// A piece of an outline.
public typealias PathElement = SwiftTextFont.GlyphOutline.Element
#endif
