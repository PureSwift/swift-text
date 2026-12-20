#if Shaping
/// What a frame's lines fill: a path, less any others. Points are in points, with y up.
public struct FrameShape: Hashable, Sendable {

    /// Which points are inside a path that crosses itself or has several parts.
    public enum FillRule: Hashable, Sendable {
        case evenOdd, winding
    }

    /// A path, with its fill rule and the width of a line drawn along it, which text stays clear of.
    public struct Outline: Hashable, Sendable {

        public var elements: [PathElement]
        public var fillRule: FillRule
        public var width: Double

        public init(_ elements: [PathElement], fillRule: FillRule = .evenOdd, width: Double = 0) {
            self.elements = elements
            self.fillRule = fillRule
            self.width = width
        }
    }

    public var outline: Outline

    /// What text goes around, in the same coordinates.
    public var exclusions: [Outline]

    public init(_ outline: Outline, excluding exclusions: [Outline] = []) {
        self.outline = outline
        self.exclusions = exclusions
    }

    /// A rectangle, from the origin. Either side may be infinite, if text is only measured.
    public init(width: Double, height: Double) {
        self.init(Outline([
            .move(to: Point(x: 0, y: 0)), .line(to: Point(x: width, y: 0)), .line(to: Point(x: width, y: height)),
            .line(to: Point(x: 0, y: height)), .close,
        ]))
    }
}

/// A shape as lines are laid out in it: places are along the lines, and across them from the first.
struct FlowShape: Sendable {

    /// A place along a line and across from where the first starts.
    struct Place { var along: Double, across: Double }

    /// The straight edges of an outline.
    private struct Edges {
        var edges: [(Place, Place)]
        var fillRule: FrameShape.FillRule
        /// How far text stays from the edges.
        var clearance: Double
    }

    /// How far lines can go, and how many there is room for.
    let length: Double
    let depth: Double

    /// How far the frame's own edges are kept clear.
    var clearance: Double { outline.clearance }

    /// Whether every line has all of the length.
    let isRectangle: Bool

    private let outline: Edges
    private let exclusions: [Edges]

    /// The corners of the shape's bounds.
    let origin: Point
    let size: Point

    init(_ shape: FrameShape, progression: Framesetter.Progression) {
        let paths = Self.flattened(shape.outline.elements)
        // As Core Text has it, the bounds are those of curves' control points too.
        let points = shape.outline.elements.flatMap(\.points)
        let left = points.map(\.x).min() ?? 0, right = points.map(\.x).max() ?? 0
        let bottom = points.map(\.y).min() ?? 0, top = points.map(\.y).max() ?? 0
        origin = Point(x: left, y: bottom)
        size = Point(x: right - left, y: top - bottom)
        (length, depth) = progression == .topToBottom ? (size.x, size.y) : (size.y, size.x)

        func place(_ point: Point) -> Place {
            switch progression {
            case .topToBottom: Place(along: point.x - left, across: top - point.y)
            case .rightToLeft: Place(along: top - point.y, across: right - point.x)
            case .leftToRight: Place(along: top - point.y, across: point.x - left)
            }
        }
        func edges(_ outline: FrameShape.Outline, _ paths: [[Point]]) -> Edges {
            let edges = paths.flatMap { path in
                path.indices.map { (place(path[$0]), place(path[$0 + 1 < path.count ? $0 + 1 : 0])) }
            }
            return Edges(edges: edges, fillRule: outline.fillRule, clearance: max(0, outline.width / 2))
        }
        isRectangle = shape.exclusions.isEmpty && paths.count == 1 && Self.isRectangle(paths[0])
        outline = edges(shape.outline, paths)
        exclusions = shape.exclusions.map { edges($0, Self.flattened($0.elements)) }
    }

    /// Where between two places across there is room all the way, in order along.
    func gaps(from start: Double, to end: Double) -> [Range<Double>] {
        var blocked: [(Double, Double)] = []
        for part in [outline] + exclusions {
            for edge in part.edges {
                if let range = Self.reach(of: edge, clearance: part.clearance, from: start, to: end) { blocked.append(range) }
            }
        }
        blocked.sort { $0.0 < $1.0 }
        var gaps: [Range<Double>] = []
        guard var edge = blocked.first?.1 else { return [] }
        // No edge is between two that are blocked, so all of a gap is inside, or none is.
        for (low, high) in blocked {
            if low > edge + 1e-6 {
                let middle = Place(along: (edge + low) / 2, across: (start + end) / 2)
                if Self.contains(middle, outline), !exclusions.contains(where: { Self.contains(middle, $0) }) {
                    gaps.append(edge ..< low)
                }
            }
            edge = max(edge, high)
        }
        return gaps
    }

    /// How far along an edge, and what is kept clear around it, reach between two places across.
    private static func reach(of edge: (Place, Place), clearance: Double, from start: Double, to end: Double) -> (Double, Double)? {
        let (a, b) = edge.0.along <= edge.1.along ? edge : (edge.1, edge.0)
        // One that only touches a side isn't in the way.
        guard max(a.across, b.across) + clearance > start + 1e-9, min(a.across, b.across) - clearance < end - 1e-9 else { return nil }
        if clearance == 0 {
            func along(_ across: Double) -> Double {
                a.across == b.across ? a.along : a.along + (b.along - a.along) * (across - a.across) / (b.across - a.across)
            }
            if a.across == b.across { return (a.along, b.along) }
            let one = along(min(max(a.across, start), end)), other = along(min(max(b.across, start), end))
            return (min(one, other), max(one, other))
        }
        /// The furthest the kept room goes at a place across, to the left or the right.
        func furthest(_ side: Double, at across: Double) -> Double {
            var most = -Double.infinity
            for end in [a, b] where abs(across - end.across) <= clearance {
                let square = clearance * clearance - (across - end.across) * (across - end.across)
                most = max(most, side * end.along + square.squareRoot())
            }
            // The line beside the edge, at the same distance all along.
            let run = b.along - a.along, rise = b.across - a.across
            let length = (run * run + rise * rise).squareRoot()
            if rise != 0 {
                let sign = side * (rise > 0 ? 1 : -1)
                let shift = Place(along: sign * rise / length * clearance, across: -sign * run / length * clearance)
                let part = (across - shift.across - a.across) / rise
                if (0 ... 1).contains(part) { most = max(most, side * (a.along + shift.along + part * run)) }
            }
            return side * most
        }
        return (furthest(-1, at: min(max(a.across, start), end)), furthest(1, at: min(max(b.across, start), end)))
    }

    private static func contains(_ place: Place, _ outline: Edges) -> Bool {
        var crossings = 0, winding = 0
        for (a, b) in outline.edges where (a.across <= place.across) != (b.across <= place.across) {
            let along = a.along + (b.along - a.along) * (place.across - a.across) / (b.across - a.across)
            if along > place.along {
                crossings += 1
                winding += b.across > a.across ? 1 : -1
            }
        }
        return outline.fillRule == .evenOdd ? crossings % 2 == 1 : winding != 0
    }

    /// Each closed part of a path as corners. As in Core Text, a curve's steps double until it is within
    /// half a point of them.
    private static func flattened(_ elements: [PathElement]) -> [[Point]] {
        var paths: [[Point]] = [], path: [Point] = []
        /// How far a curve's middle control point of three is from being halfway between the others.
        func bend(_ a: Point, _ b: Point, _ c: Point) -> Double {
            let x = a.x - 2 * b.x + c.x, y = a.y - 2 * b.y + c.y
            return (x * x + y * y).squareRoot()
        }
        func finish() {
            if let first = path.first, path.count > 1, path[path.count - 1] == first { path.removeLast() }
            if path.count > 1 { paths.append(path) }
        }
        func curve(_ error: Double, _ point: (Double) -> Point) {
            var steps = 1
            while error > 0.5 * Double(steps * steps), steps < 1024 { steps *= 2 }
            for step in 1 ... steps { path.append(point(Double(step) / Double(steps))) }
        }
        for element in elements {
            let from = path.last ?? Point(x: 0, y: 0)
            switch element {
            case .move(let to):
                finish()
                path = [to]
            case .line(let to):
                path.append(to)
            case .quadCurve(let to, let control):
                curve(bend(from, control, to) / 4) { t in
                    let s = 1 - t
                    return Point(x: s * s * from.x + 2 * s * t * control.x + t * t * to.x,
                                 y: s * s * from.y + 2 * s * t * control.y + t * t * to.y)
                }
            case .curve(let to, let one, let two):
                curve(max(bend(from, one, two), bend(one, two, to)) * 3 / 4) { t in
                    let s = 1 - t
                    return Point(x: s * s * s * from.x + 3 * s * s * t * one.x + 3 * s * t * t * two.x + t * t * t * to.x,
                                 y: s * s * s * from.y + 3 * s * s * t * one.y + 3 * s * t * t * two.y + t * t * t * to.y)
                }
            case .close:
                let start = path.first
                finish()
                path = start.map { [$0] } ?? []
            }
        }
        finish()
        return paths
    }

    private static func isRectangle(_ path: [Point]) -> Bool {
        guard path.count == 4 else { return false }
        let (a, b, c, d) = (path[0], path[1], path[2], path[3])
        return a.x == b.x && b.y == c.y && c.x == d.x && d.y == a.y || a.y == b.y && b.x == c.x && c.y == d.y && d.x == a.x
    }
}

private extension PathElement {

    /// Its end and control points.
    var points: [Point] {
        switch self {
        case .move(let to), .line(let to): [to]
        case .quadCurve(let to, let control): [to, control]
        case .curve(let to, let one, let two): [to, one, two]
        case .close: []
        }
    }
}
#endif
