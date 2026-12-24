#if Shaping
import SwiftTextFont

/// The lines of an ``AttributedText`` set in a shape.
public struct TextFrame: Sendable {

    /// The part of the text that was to be set, and that the lines have.
    public let range: Range<Int>
    public let visibleRange: Range<Int>

    public let lines: [TextLine]

    /// Where each line's left end is on its baseline, from ``corner``. A vertical line is drawn turned a quarter
    /// clockwise about it.
    public let origins: [Point]

    /// The left and bottom of the box around the shape's points, control points included.
    public let corner: Point

    /// Whether its lines are to be turned, to run down.
    public let isVertical: Bool
}

extension AttributedText {

    /// Sets the text, or part of it, in a shape, as a ``Framesetter`` does.
    public func frame(_ range: Range<Int>? = nil, in shape: FrameShape, progression: Framesetter.Progression = .topToBottom) -> TextFrame {
        let range = range ?? 0 ..< count, frame = framesetter.frame(range, in: shape, progression: progression)
        return TextFrame(range: range, visibleRange: frame.visibleRange, lines: frame.lines.map(line), origins: frame.lines.map(\.origin),
                         corner: shape.outline.corner, isVertical: progression != .topToBottom)
    }

    /// The room text takes of a width and height, either of which may be infinite, and what of it fits.
    public func size(_ range: Range<Int>? = nil, width: Double = .infinity, height: Double = .infinity,
                     progression: Framesetter.Progression = .topToBottom) -> (width: Double, height: Double, range: Range<Int>) {
        framesetter.size(range, width: width, height: height, progression: progression)
    }

    private var framesetter: Framesetter {
        Framesetter(typesetter, metrics: { self.spacedMetrics(of: $0) }, style: { self.attributes(at: $0)?.paragraph ?? ParagraphStyle() })
    }

    /// How tall a line is among others.
    private func spacedMetrics(of line: Line) -> LineMetrics {
        TextLine(text: self, range: line.range, offset: 0, line: line, token: self).spacedMetrics
    }

    private func line(_ placed: Frame.PlacedLine) -> TextLine {
        let range = placed.line.range, paragraph = attributes(at: range.lowerBound)?.paragraph ?? ParagraphStyle()
        // A paragraph's line heights are its lines' own.
        let isStyled = placed.metrics != spacedMetrics(of: placed.line)
        return TextLine(text: self, range: range, offset: typesetter.startsParagraph(at: range.lowerBound) ? paragraph.firstLineIndent : paragraph.indent,
                        line: placed.line, token: self, metrics: isStyled ? placed.metrics : nil)
    }
}

extension FrameShape.Outline {

    /// The least of the coordinates of its points and its curves' control points.
    var corner: Point {
        let points = elements.flatMap { element -> [Point] in
            switch element {
            case .move(let to), .line(let to): [to]
            case .quadCurve(let to, let control): [control, to]
            case .curve(let to, let first, let second): [first, second, to]
            case .close: []
            }
        }
        return Point(x: points.map(\.x).min() ?? 0, y: points.map(\.y).min() ?? 0)
    }
}
#endif
