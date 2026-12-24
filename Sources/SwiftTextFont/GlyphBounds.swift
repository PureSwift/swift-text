/// A rectangle, by its edges.
public struct GlyphBounds: Hashable, Sendable {
    /// The edges, with y pointing up.
    public var left: Double, bottom: Double, right: Double, top: Double

    /// The rectangle between edges.
    public init(left: Double, bottom: Double, right: Double, top: Double) {
        (self.left, self.bottom, self.right, self.top) = (left, bottom, right, top)
    }
}

extension Sequence<GlyphOutline.Element> {
    /// The box the outline touches on every side; nil for one that draws nothing.
    public var bounds: GlyphBounds? {
        var box: GlyphBounds?
        func add(_ x: Double, _ y: Double) {
            guard let old = box else { return box = GlyphBounds(left: x, bottom: y, right: x, top: y) }
            box = GlyphBounds(left: Swift.min(old.left, x), bottom: Swift.min(old.bottom, y), right: Swift.max(old.right, x), top: Swift.max(old.top, y))
        }
        /// Adds a curve's end, and where it turns back in x or in y.
        func add(_ curve: Curve) {
            add(curve.end.x, curve.end.y)
            for t in curve.turns { add(curve.x(at: t), curve.y(at: t)) }
        }
        var current = GlyphOutline.Point(x: 0, y: 0), start = current
        for element in self {
            switch element {
            case .move(let point): (current, start) = (point, point); add(point.x, point.y)
            case .line(let point): current = point; add(point.x, point.y)
            case .quadCurve(let end, let control):
                // The cubic with the same shape has its controls two thirds of the way to the quadratic's.
                func toward(_ from: GlyphOutline.Point) -> GlyphOutline.Point { GlyphOutline.Point(x: from.x + (control.x - from.x) * 2 / 3, y: from.y + (control.y - from.y) * 2 / 3) }
                add(Curve(start: current, control1: toward(current), control2: toward(end), end: end)); current = end
            case .curve(let end, let first, let second):
                add(Curve(start: current, control1: first, control2: second, end: end)); current = end
            case .close: current = start
            }
        }
        return box
    }
}

private struct Curve {
    var start: GlyphOutline.Point, control1: GlyphOutline.Point, control2: GlyphOutline.Point, end: GlyphOutline.Point

    private static func value(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ t: Double) -> Double {
        let s = 1 - t
        return s * s * s * a + 3 * s * s * t * b + 3 * s * t * t * c + t * t * t * d
    }
    func x(at t: Double) -> Double { Curve.value(start.x, control1.x, control2.x, end.x, t) }
    func y(at t: Double) -> Double { Curve.value(start.y, control1.y, control2.y, end.y, t) }

    /// Where the derivative of either coordinate is 0, inside the curve.
    var turns: [Double] {
        Curve.turns(start.x, control1.x, control2.x, end.x) + Curve.turns(start.y, control1.y, control2.y, end.y)
    }
    private static func turns(_ p0: Double, _ p1: Double, _ p2: Double, _ p3: Double) -> [Double] {
        let a = p3 - 3 * p2 + 3 * p1 - p0, b = 2 * (p2 - 2 * p1 + p0), c = p1 - p0
        var roots: [Double] = []
        if abs(a) < 1e-9 {
            if b != 0 { roots = [-c / b] }
        } else if case let square = b * b - 4 * a * c, square >= 0 {
            roots = [(-b + square.squareRoot()) / (2 * a), (-b - square.squareRoot()) / (2 * a)]
        }
        return roots.filter { $0 > 0 && $0 < 1 }
    }
}
