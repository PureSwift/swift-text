/// The part of an affine transform that a font has: how its glyphs are stretched, turned and slanted.
public struct FontMatrix: Hashable, Sendable {
    /// x' = ax + cy and y' = bx + dy.
    public var a: Double, b: Double, c: Double, d: Double

    /// A matrix of those values.
    public init(a: Double = 1, b: Double = 0, c: Double = 0, d: Double = 1) { (self.a, self.b, self.c, self.d) = (a, b, c, d) }

    /// The matrix that changes nothing.
    public static let identity = FontMatrix()

    /// Where a point goes.
    public func callAsFunction(_ x: Double, _ y: Double) -> GlyphOutline.Point { GlyphOutline.Point(x: a * x + c * y, y: b * x + d * y) }
}

extension GlyphBounds {
    /// How wide it is.
    public var width: Double { right - left }
    /// How tall it is.
    public var height: Double { top - bottom }

    /// The box, larger by a factor.
    public func scaled(by scale: Double) -> GlyphBounds { GlyphBounds(left: left * scale, bottom: bottom * scale, right: right * scale, top: top * scale) }

    /// The box elsewhere.
    public func moved(x: Double, y: Double) -> GlyphBounds { GlyphBounds(left: left + x, bottom: bottom + y, right: right + x, top: top + y) }

    /// The box around its corners, once they are moved.
    public func applying(_ matrix: FontMatrix) -> GlyphBounds {
        let (a, b, c, d) = (matrix(left, bottom), matrix(right, bottom), matrix(left, top), matrix(right, top))
        return GlyphBounds(left: min(a.x, b.x, c.x, d.x), bottom: min(a.y, b.y, c.y, d.y), right: max(a.x, b.x, c.x, d.x), top: max(a.y, b.y, c.y, d.y))
    }

    /// The box around this one and another.
    public func union(_ other: GlyphBounds) -> GlyphBounds {
        GlyphBounds(left: min(left, other.left), bottom: min(bottom, other.bottom), right: max(right, other.right), top: max(top, other.top))
    }
}

extension GlyphOutline.Element {
    /// The piece with its points moved.
    public func applying(_ matrix: FontMatrix) -> GlyphOutline.Element {
        func moved(_ point: GlyphOutline.Point) -> GlyphOutline.Point { matrix(point.x, point.y) }
        return switch self {
        case .move(let to): .move(to: moved(to))
        case .line(let to): .line(to: moved(to))
        case .quadCurve(let to, let control): .quadCurve(to: moved(to), control: moved(control))
        case .curve(let to, let first, let second): .curve(to: moved(to), control1: moved(first), control2: moved(second))
        case .close: .close
        }
    }
}
