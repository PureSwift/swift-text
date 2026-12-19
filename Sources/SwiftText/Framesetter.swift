#if Shaping
/// Sets a text's lines in frames: paragraph by paragraph, down a shape.
public struct Framesetter: Sendable {

    /// The way lines follow one another.
    public enum Progression: Hashable, Sendable {
        case topToBottom

        /// For vertical text: each line runs down, to be drawn turned a quarter clockwise.
        case rightToLeft, leftToRight
    }

    public let typesetter: Typesetter

    /// The style of the paragraph lines are in, by the UTF-16 index a line starts at.
    private let style: @Sendable (Int) -> ParagraphStyle
    private let metrics: @Sendable (Line) -> LineMetrics

    public init(_ typesetter: Typesetter, style: ParagraphStyle = ParagraphStyle()) {
        self.init(typesetter, metrics: { LineMetrics($0) }, style: { _ in style })
    }

    /// - Parameters:
    ///   - metrics: How tall a line is, if not as its fonts are.
    ///   - style: Gives the style for a line by the UTF-16 index it starts at. As in Core Text, a
    ///     paragraph's lines may differ.
    public init(_ typesetter: Typesetter, metrics: @escaping @Sendable (Line) -> LineMetrics = { LineMetrics($0) },
                style: @escaping @Sendable (Int) -> ParagraphStyle) {
        self.typesetter = typesetter
        self.metrics = metrics
        self.style = style
    }

    private var count: Int { typesetter.text.units.count }

    /// The lines that fit a shape, from its top, or from the side vertical text starts at.
    ///
    /// Every line is in the shape for all of its height. Where the shape has several stretches of room
    /// beside one another, a line goes in each. A stretch too narrow for a character has an empty line.
    ///
    /// - Parameter range: The part of the text to set, up to the end if not given. If it starts inside a
    ///   paragraph, that paragraph's first line isn't here.
    public func frame(_ range: Range<Int>? = nil, in shape: FrameShape, progression: Progression = .topToBottom) -> Frame {
        let range = range ?? 0 ..< count
        precondition(range.lowerBound >= 0 && range.upperBound <= count, "The range is outside the text")
        let flow = FlowShape(shape, progression: progression)
        let lines = flow.isRectangle ? linesInRectangle(range, flow, progression) : linesInShape(range, flow, progression)
        let end = lines.last?.line.range.upperBound ?? range.lowerBound
        return Frame(range: range, visibleRange: range.lowerBound ..< end, lines: lines.map { set in
            let origin: Point = switch progression {
            case .topToBottom: Point(x: set.along, y: flow.size.y - set.across - set.box.ascent)
            case .rightToLeft: Point(x: flow.size.x - set.across - set.box.ascent, y: flow.size.y - set.along)
            case .leftToRight: Point(x: set.across + set.box.descent, y: flow.size.y - set.along)
            }
            return Frame.PlacedLine(line: set.line, origin: origin, metrics: set.box.metrics)
        })
    }

    /// The room text takes of a width and height, either of which may be infinite, and what of it fits.
    /// The height is in whole points.
    public func size(_ range: Range<Int>? = nil, width: Double = .infinity, height: Double = .infinity,
                     progression: Progression = .topToBottom) -> (width: Double, height: Double, range: Range<Int>) {
        let range = range ?? 0 ..< count
        precondition(range.lowerBound >= 0 && range.upperBound <= count, "The range is outside the text")
        let flow = FlowShape(FrameShape(width: width, height: height), progression: progression)
        let lines = linesInRectangle(range, flow, progression)
        let length = lines.map(\.taken).max() ?? 0
        let depth = ((lines.last?.bottom ?? 0) - 1e-6).rounded(.up)
        let fits = range.lowerBound ..< (lines.last?.line.range.upperBound ?? range.lowerBound)
        return progression == .topToBottom ? (length, depth, fits) : (depth, length, fits)
    }

    // MARK: Lines

    private struct SetLine {
        var line: Line
        /// Where it starts along, and its top across.
        var along: Double
        var across: Double
        var box: ParagraphStyle.LineBox
        /// Where its descent ends across.
        var bottom = 0.0
        /// How much room along it needs, with its indents.
        var taken = 0.0
    }

    /// The paragraph a line is in, and where the line may be along.
    private struct Place {
        var style: ParagraphStyle
        var startsParagraph: Bool
        var isRightToLeft: Bool
        var indent: Double
        var low: Double
        var high: Double

        /// How much of the room a line leaves goes before it.
        var flush: Double {
            switch style.alignment {
            case .left: 0
            case .center: 0.5
            case .right: 1
            case .natural, .justified: isRightToLeft ? 1 : 0
            }
        }
    }

    /// - Parameter inset: How far from the sides indents are measured from.
    private func place(at start: Int, in flow: FlowShape, inset: Double = 0) -> Place {
        let style = style(start), startsParagraph = typesetter.startsParagraph(at: start)
        let isRightToLeft = typesetter.isRightToLeft(at: start)
        let indent = startsParagraph ? style.firstLineIndent : style.indent
        let left = inset, right = flow.length - inset
        // How far the lines' end is from where they start, and from the other side.
        let tail = style.tailIndent
        return isRightToLeft
            ? Place(style: style, startsParagraph: startsParagraph, isRightToLeft: true, indent: indent,
                    low: tail > 0 ? right - tail : left - tail, high: right - indent)
            : Place(style: style, startsParagraph: startsParagraph, isRightToLeft: false, indent: indent,
                    low: left + indent, high: tail > 0 ? left + tail : right + tail)
    }

    /// How wide a line is without the spaces at its end, which go past where lines end. A tab doesn't.
    private func contentWidth(_ line: Line) -> Double {
        endsInTab(line) ? line.width : line.width - line.trailingWhitespaceWidth
    }

    private func endsInTab(_ line: Line) -> Bool {
        line.range.last.map { typesetter.text.units[$0] == 0x09 } ?? false
    }

    /// Where in a line its text first needs a box taller than a height.
    private func firstTaller(than height: Double, in line: Line, rounds: Bool) -> Int {
        let style = style(line.range.lowerBound)
        return typesetter.text.runs.lazy.map { $0.range.clamped(to: line.range) }.first {
            !$0.isEmpty && style.box(for: metrics(typesetter.line($0)), rounds: rounds).height > height + 1e-6
        }?.lowerBound ?? line.range.lowerBound
    }

    /// A line of as much text as fits a width, and whether it was made as wide as that.
    private func line(from start: Int, limit: Int, width: Double, offset: Double, _ place: Place) -> (line: Line, isJustified: Bool) {
        switch place.style.breaking {
        case .words, .characters:
            let end = min(limit, width.isFinite
                ? place.style.breaking == .words ? typesetter.lineBreak(from: start, width: width, offset: offset)
                    : typesetter.clusterBreak(from: start, width: width, offset: offset)
                : typesetter.lineEnd(from: start))
            if place.style.alignment == .justified, width.isFinite, end < count, !typesetter.startsParagraph(at: end) {
                let line = typesetter.line(start ..< end, offset: offset)
                let content = contentWidth(line)
                guard !endsInTab(line), content > 0, content <= width + 1e-6 else { return (line, false) }
                return (typesetter.justifiedLine(start ..< end, width: width, offset: offset), true)
            }
            return (typesetter.line(start ..< end, offset: offset), false)
        case .clipped:
            return (typesetter.line(start ..< min(limit, typesetter.lineEnd(from: start)), offset: offset), false)
        case .truncated(let truncation):
            let range = start ..< min(limit, typesetter.lineEnd(from: start))
            guard width.isFinite else { return (typesetter.line(range, offset: offset), false) }
            return (typesetter.truncatedLine(range, width: width, at: truncation, offset: offset), false)
        }
    }

    private func linesInRectangle(_ range: Range<Int>, _ flow: FlowShape, _ progression: Progression) -> [SetLine] {
        var lines: [SetLine] = []
        var start = range.lowerBound, top = flow.clearance, spacing = 0.0
        while start < range.upperBound {
            let place = place(at: start, in: flow, inset: flow.clearance)
            if place.startsParagraph, !lines.isEmpty { top += spacing + place.style.spacingBefore }
            let width = place.high - place.low
            let (line, isJustified) = line(from: start, limit: range.upperBound, width: width, offset: place.indent, place)
            let natural = metrics(line)
            var box = place.style.box(for: natural, rounds: true)
            // The descent isn't rounded here, unless the line's height was changed.
            let descent = box.metrics == natural ? natural.descent : box.descent
            // Core Text's justified lines don't have the height their style gives them, though they take it.
            if isJustified { box.metrics = natural }
            guard top + box.ascent + max(0, descent) <= flow.depth - flow.clearance + 1e-6 else { break }

            let content = line.width - line.trailingWhitespaceWidth
            var along = width.isFinite && width > 0 ? (width - contentWidth(line)) * place.flush : 0
            // Core Text moves lines that run right to left by their tail indent whatever its sign, and
            // leaves the indents of vertical lines out.
            if progression == .topToBottom { along += place.isRightToLeft ? place.style.tailIndent : place.indent }
            let taken = (place.style.breaking == .characters ? line.width : content) + place.indent + max(0, -place.style.tailIndent)
            lines.append(SetLine(line: line, along: along + flow.clearance, across: top, box: box, bottom: top + box.ascent + descent, taken: taken))
            top += box.height + box.gap
            spacing = place.style.spacing
            start = line.range.upperBound
        }
        return lines
    }

    private func linesInShape(_ range: Range<Int>, _ flow: FlowShape, _ progression: Progression) -> [SetLine] {
        // Core Text has vertical lines in a shape where they come to, not on whole points.
        let rounds = progression == .topToBottom
        func box(_ line: Line) -> ParagraphStyle.LineBox { style(line.range.lowerBound).box(for: metrics(line), rounds: rounds) }
        func firstBox(at start: Int) -> ParagraphStyle.LineBox {
            box(typesetter.line(start ..< typesetter.characterEnd(after: start)))
        }
        var lines: [SetLine] = []
        var start = range.lowerBound, top = flow.clearance, spacing = 0.0
        /// The last paragraph that has had the spacing before it.
        var spaced = start
        while start < range.upperBound {
            // Lines beside one another are placed by the style of the first, and as tall as their own has them.
            let place = place(at: start, in: flow)
            // The room before a paragraph counts as its first line's, which must be clear of the sides too.
            var before = 0.0
            if place.startsParagraph, start != spaced {
                before = place.style.spacingBefore
                top += spacing + before
                spaced = start
            }
            // As tall as its first character, until it is known what is in it.
            var height = firstBox(at: start)
            guard top + height.height <= flow.depth + 1e-6 else { break }

            let rowStart = start
            /// How tall the row is at least, once it has been made shorter for something taller.
            var band = 0.0
            var edge = place.isRightToLeft ? Double.infinity : -Double.infinity
            var next = top + height.height + height.gap
            /// The next stretch of room in this row for a line of some height.
            func gap(_ height: Double) -> Range<Double>? {
                guard top + height <= flow.depth + 1e-6 else { return nil }
                let gaps = flow.gaps(from: top - before, to: top + height)
                    .map { max($0.lowerBound, place.low) ..< max($0.lowerBound, place.low, min($0.upperBound, place.high)) }
                    .filter { $0.upperBound - $0.lowerBound > 1e-6 }
                return place.isRightToLeft ? gaps.last { $0.upperBound <= edge + 1e-6 } : gaps.first { $0.lowerBound >= edge - 1e-6 }
            }
            /// A line for a stretch of room, with nothing in it if not even a character fits.
            func fit(_ room: Range<Double>, limit: Int) -> (line: Line, isJustified: Bool) {
                let width = room.upperBound - room.lowerBound
                let offset = place.isRightToLeft ? flow.length - room.upperBound : room.lowerBound
                let (line, isJustified) = self.line(from: start, limit: limit, width: width, offset: offset, place)
                let wraps = place.style.breaking == .words || place.style.breaking == .characters
                return wraps && line.width - line.trailingWhitespaceWidth > width + 1e-6 ? (typesetter.line(start ..< start), false) : (line, isJustified)
            }
            while start < range.upperBound, var room = gap(max(band, height.height)) {
                let isFirst = !edge.isFinite
                var (line, isJustified) = fit(room, limit: range.upperBound)
                if !line.range.isEmpty {
                    var needed = box(line)
                    if needed.height > height.height + 1e-6 {
                        // A taller line may have less room. What makes it taller may then be in the next, or if
                        // this isn't the row's first, goes there.
                        var smaller: (Line, Bool)?
                        if let taller = gap(needed.height) {
                            let refit = taller == room ? (line, isJustified) : fit(taller, limit: range.upperBound)
                            if !refit.0.range.isEmpty, isFirst || box(refit.0).height >= needed.height - 1e-6 {
                                smaller = refit
                                if isFirst { band = needed.height }
                                room = taller
                            }
                        }
                        (line, isJustified) = smaller ?? fit(room, limit: firstTaller(than: height.height, in: line, rounds: rounds))
                        needed = box(line)
                    }
                    height = needed
                }
                // Where not even a character fits there is an empty line, but only as the first of a row.
                if line.range.isEmpty, !isFirst { break }
                edge = place.isRightToLeft ? room.lowerBound : room.upperBound
                let free = room.upperBound - room.lowerBound - contentWidth(line)
                var set = SetLine(line: line, along: room.lowerBound + free * place.flush, across: top, box: height)
                if isJustified { set.box.metrics = metrics(line) }
                if line.range.isEmpty { set.box.metrics = LineMetrics(ascent: 0, descent: 0, leading: 0) }
                lines.append(set)
                next = top + height.height + height.gap
                spacing = style(start).spacing
                start = line.range.upperBound
                guard start < range.upperBound else { break }
                // A paragraph has rows of its own, and nothing goes beside a line with tabs.
                if !line.range.isEmpty, typesetter.startsParagraph(at: start) || typesetter.text.units[line.range].contains(0x09) { break }
                height = firstBox(at: start)
            }
            // Negative spacing may take the next row above this one, but not forever.
            top = start == rowStart ? max(next, top + 1) : next
        }
        return lines
    }
}

/// Lines set in a shape.
public struct Frame: Sendable {

    public struct PlacedLine: Sendable {

        public let line: Line

        /// Where the line's left end is on its baseline, from the lower left corner of the bounds of the
        /// frame's shape. A vertical line is drawn turned a quarter clockwise about it.
        public let origin: Point

        /// The line's height as its paragraph's style has it.
        public let metrics: LineMetrics
    }

    /// The part of the text that was to be set, and that the lines have.
    public let range: Range<Int>
    public let visibleRange: Range<Int>

    public let lines: [PlacedLine]
}
#endif
