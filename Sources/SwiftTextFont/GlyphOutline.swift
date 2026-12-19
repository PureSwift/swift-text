/// The outline of a glyph as a path, in font units with y pointing up.
public struct GlyphOutline: Equatable, Sendable {

    /// A point in font units.
    public struct Point: Equatable, Sendable {

        public var x: Double

        public var y: Double

        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    /// One step of the path.
    public enum Element: Equatable, Sendable {

        /// Starts a contour.
        case move(to: Point)

        /// A straight line from the current point.
        case line(to: Point)

        /// A quadratic curve from the current point (TrueType outlines).
        case quadCurve(to: Point, control: Point)

        /// A cubic curve from the current point (CFF outlines).
        case curve(to: Point, control1: Point, control2: Point)

        /// Ends a contour, joining its last point to its first.
        case close
    }

    /// The path's steps, in order.
    public var elements: [Element]

    public init(elements: [Element] = []) {
        self.elements = elements
    }

    /// Whether nothing is drawn, as for a space.
    public var isEmpty: Bool { elements.isEmpty }

    /// The outline moved and scaled.
    public func applying(scale: Double, xOffset: Double = 0, yOffset: Double = 0) -> GlyphOutline {
        func map(_ p: Point) -> Point { Point(x: p.x * scale + xOffset, y: p.y * scale + yOffset) }
        return GlyphOutline(elements: elements.map { element in
            switch element {
            case .move(let p): return .move(to: map(p))
            case .line(let p): return .line(to: map(p))
            case .quadCurve(let p, let c): return .quadCurve(to: map(p), control: map(c))
            case .curve(let p, let c1, let c2): return .curve(to: map(p), control1: map(c1), control2: map(c2))
            case .close: return .close
            }
        })
    }
}
