#if Shaping
/// How a paragraph's lines are set in a frame, in points.
///
/// Its direction and tab stops aren't here, as single lines have them too: they are the typesetter's and
/// its ``TextStyle``'s.
public struct ParagraphStyle: Hashable, Sendable {

    /// Where lines go in the room they have.
    public enum Alignment: Hashable, Sendable {

        /// Where the paragraph's direction starts.
        case natural
        case left, right, center

        /// From one side to the other, but for a paragraph's last line.
        case justified
    }

    /// What becomes of a paragraph too long for one line.
    public enum Breaking: Hashable, Sendable {

        /// It goes on in another line, from a new word or from any character.
        case words, characters

        /// It stays one line, which goes past the frame or has an ellipsis in place of what doesn't fit.
        case clipped
        case truncated(Typesetter.Truncation)
    }

    public var alignment = Alignment.natural
    public var breaking = Breaking.words

    /// How far the first line, and the others, start from the side the paragraph's direction starts at.
    public var firstLineIndent = 0.0
    public var indent = 0.0

    /// Where lines end: if positive, how far from the side they start at, and if not, from the other.
    public var tailIndent = 0.0

    /// If positive, what a line's height is multiplied by, before the limits below.
    public var lineHeightMultiple = 0.0

    /// The least and most a line's height may be, if positive. If the least is more
    /// than the most, lines lower than the least have that, and others the most.
    public var minimumLineHeight = 0.0
    public var maximumLineHeight = 0.0

    /// Points between lines, added to what their fonts ask for.
    public var lineSpacing = 0.0

    /// The least and most there may be between lines, with ``lineSpacing``. The most wins.
    public var minimumLineSpacing: Double?
    public var maximumLineSpacing: Double?

    /// Room after the paragraph's last line, and before its first one if there is a line above that.
    public var spacing = 0.0
    public var spacingBefore = 0.0

    public init() {}
}

/// How far a line reaches from its baseline, in points.
public struct LineMetrics: Hashable, Sendable {

    public var ascent: Double
    /// Positive below the baseline.
    public var descent: Double
    /// What its fonts ask for between it and the next line.
    public var leading: Double

    public init(ascent: Double = 0, descent: Double = 0, leading: Double = 0) {
        self.ascent = ascent
        self.descent = descent
        self.leading = leading
    }

    public init(_ line: Line) {
        self.init(ascent: line.ascent, descent: line.descent, leading: line.leading)
    }

    /// Makes it reach as far as another too.
    mutating func cover(_ other: LineMetrics) {
        ascent = max(ascent, other.ascent)
        descent = max(descent, other.descent)
        leading = max(leading, other.leading)
    }
}

extension ParagraphStyle {

    /// The room a line takes in a frame.
    struct LineBox {
        /// Above and below the baseline.
        var ascent: Double
        var descent: Double
        /// Before the next line.
        var gap: Double
        /// What the line then measures.
        var metrics: LineMetrics

        var height: Double { ascent + descent }
    }

    /// - Parameter rounds: Whether the line is on whole points, as Core Text has them.
    func box(for metrics: LineMetrics, rounds: Bool) -> LineBox {
        func rounded(_ value: Double) -> Double { rounds ? value.rounded() : value }
        var ascent = rounded(metrics.ascent)
        var descent = rounded(metrics.descent)
        if lineHeightMultiple > 0 { ascent = (ascent + descent) * lineHeightMultiple - descent }

        let height = ascent + descent
        var limited = height
        if minimumLineHeight > 0, height < minimumLineHeight {
            limited = minimumLineHeight
        } else if maximumLineHeight > 0 {
            limited = min(height, maximumLineHeight)
        }
        var changed = metrics
        if limited != height {
            // Half goes above, and any point left over below.
            let half = (limited - height) / 2
            let above = rounds ? (half - 0.5).rounded(.up) : half
            ascent += above
            descent += limited - height - above
            changed.ascent = ascent
            changed.descent = descent
        }

        // QUIRK: Less than nothing between lines is taken as it is, where more is a whole number of points. Observed on macOS 27.0.1 in the
        // origins of a frame's lines in Tamil Sangam MN and Myanmar Sangam MN, 11.77 and 16.56 points apart; `AttributedTextTests` pins it.
        var gap = (metrics.leading < 0 ? metrics.leading : rounded(metrics.leading)) + lineSpacing
        if let minimumLineSpacing { gap = max(gap, minimumLineSpacing) }
        if let maximumLineSpacing { gap = min(gap, maximumLineSpacing) }
        return LineBox(ascent: ascent, descent: descent, gap: gap, metrics: changed)
    }
}
#endif
