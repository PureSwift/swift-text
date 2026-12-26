#if Shaping
/// Text with the fonts and settings it is shaped with, indexed by UTF-16 units as Core Text's is.
public struct StyledText: Hashable, Sendable {

    public let units: [UInt16]

    /// The styles, in order, covering the whole text; neighbors differ.
    public private(set) var runs: [StyleRun]

    public init(_ string: String, style: TextStyle) {
        self.init(utf16: Array(string.utf16), style: style)
    }

    public init(utf16 units: [UInt16], style: TextStyle) {
        self.units = units
        runs = units.isEmpty ? [] : [StyleRun(range: units.indices, style: style)]
    }

    /// - Parameter runs: The styles of the text's parts, in order, which must cover it with no gaps.
    public init(utf16 units: [UInt16], runs: [StyleRun]) {
        self.units = units
        self.runs = []
        var end = 0
        for run in runs where !run.range.isEmpty {
            precondition(run.range.lowerBound == end, "The styles must follow one another")
            if let last = self.runs.last, last.style == run.style {
                self.runs[self.runs.count - 1].range = last.range.lowerBound ..< run.range.upperBound
            } else {
                self.runs.append(run)
            }
            end = run.range.upperBound
        }
        precondition(end == units.count, "The styles must cover the text")
    }

    /// Changes the style of part of the text, which must lie within it.
    public mutating func setStyle(_ style: TextStyle, in range: Range<Int>) {
        precondition(range.lowerBound >= 0 && range.upperBound <= units.count, "The range is outside the text")
        guard !range.isEmpty else { return }
        var result: [StyleRun] = []
        func add(_ range: Range<Int>, _ style: TextStyle) {
            guard !range.isEmpty else { return }
            if let last = result.last, last.style == style {
                result[result.count - 1].range = last.range.lowerBound ..< range.upperBound
            } else {
                result.append(StyleRun(range: range, style: style))
            }
        }
        for run in runs {
            add(run.range.lowerBound ..< max(run.range.lowerBound, min(run.range.upperBound, range.lowerBound)), run.style)
            if run.range.contains(range.lowerBound) {
                add(range, style)
            }
            add(min(run.range.upperBound, max(run.range.lowerBound, range.upperBound)) ..< run.range.upperBound, run.style)
        }
        runs = result
    }
}

/// A part of a text in one style.
public struct StyleRun: Hashable, Sendable {
    public internal(set) var range: Range<Int>
    public let style: TextStyle

    public init(range: Range<Int>, style: TextStyle) {
        self.range = range
        self.style = style
    }
}

/// What affects how text is shaped and set in lines.
public struct TextStyle: Hashable, Sendable {

    /// The font asked for; characters it lacks are drawn in another.
    public var font: Font

    /// The text's language, as a BCP 47 tag such as `tr`, where a font draws some letters
    /// differently for it.
    public var language: String?

    public var features: [FontFeature]

    /// Points added after each character. `0` turns the font's own kerning off, and `nil`, like any
    /// other amount, leaves it on.
    ///
    /// Kerning below 0 brings characters together until they take no room, as in Core Text, but doesn't put one before
    /// another. Observed on macOS 27.0.1 with kerning of -13 and -30 at 20 points.
    public var kerning: Double?

    /// Whether ``kerning`` leaves no character with less than no room. It isn't so where that is a font's own tracking,
    /// which is part of its advances.
    var stopsAtZero = true

    /// The room each character takes instead of being drawn, as for a picture set in text.
    public var box: Box?

    /// Where the tabs of a line that starts in this style go.
    public var tabs = TabStops()

    /// A number of the caller's own. Parts of a text whose tags differ are in different runs, so that
    /// each run can be told by its tag.
    public var tag = 0

    /// Parts beside each other in one font are shaped as one text if they are of one group: letters are kerned and join over
    /// their ends. A part of no group is shaped on its own.
    public var group: Int? = 0

    public init(font: Font, language: String? = nil, features: [FontFeature] = []) {
        self.font = font
        self.language = language
        self.features = features
    }
}

/// Room in a line, in points.
public struct Box: Hashable, Sendable {

    public var width: Double

    /// How far it goes above and below the baseline.
    public var ascent: Double
    public var descent: Double

    public init(width: Double, ascent: Double = 0, descent: Double = 0) {
        self.width = width
        self.ascent = ascent
        self.descent = descent
    }
}

/// Where tabs go in a line, in points from its start: its left end, or its right end if it runs right
/// to left.
public struct TabStops: Hashable, Sendable {

    /// The stops, from the first on. With `nil`, Core Text's own: twelve, 28 points apart.
    public var stops: [TabStop]?

    /// How far apart the stops after the last of ``stops`` are. With `0` there are none, and tabs past
    /// the last take no room.
    public var interval: Double

    private static let standard = (1 ... 12).map { TabStop(at: 28 * Double($0)) }

    public init(_ stops: [TabStop]? = nil, interval: Double = 0) {
        self.stops = stops?.sorted { $0.position < $1.position }
        self.interval = interval
    }

    /// The stop after a place in the line.
    func stop(after place: Double) -> TabStop? {
        // A place that is a stop's, but for rounding, is at it.
        let place = place + 1e-6
        let stops = stops ?? Self.standard
        if let stop = stops.first(where: { $0.position > place }) { return stop }
        guard interval > 0 else { return nil }
        let last = stops.last?.position ?? 0
        return TabStop(at: last + (((place - last) / interval).rounded(.down) + 1) * interval)
    }
}

/// A place in a line that the text after a tab starts at, ends at or is around.
public struct TabStop: Hashable, Sendable {

    public enum Alignment: Hashable, Sendable {
        case start, center, end
    }

    public var position: Double
    public var alignment: Alignment

    /// Characters of which the first after the tab goes at the stop, as a decimal point does in a
    /// column of numbers.
    public var terminators: Set<Unicode.Scalar>

    public init(at position: Double, alignment: Alignment = .start, terminators: Set<Unicode.Scalar> = []) {
        self.position = position
        self.alignment = alignment
        self.terminators = terminators
    }
}

/// An OpenType feature turned on or off, such as `liga` or `kern`.
public struct FontFeature: Hashable, Sendable {

    public var tag: String

    /// `0` turns the feature off and `1` on; a feature with alternates takes the alternate's number.
    public var value: Int

    public init(_ tag: String, _ value: Int = 1) {
        self.tag = tag
        self.value = value
    }
}
#endif
