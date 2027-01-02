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
        // One style for all of a text is kept as it came.
        if runs.count == 1, runs[0].range == units.indices, !units.isEmpty {
            self.runs = runs
            return
        }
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
///
/// A style is kept with every part of a text, its glyphs and its lines, so a copy of one shares what it holds until one
/// of the two is changed.
public struct TextStyle: Hashable, Sendable {

    /// What a style holds, which copies of it share.
    private final class Storage: @unchecked Sendable {
        var values: Values
        init(_ values: Values) { self.values = values }
    }

    private struct Values: Hashable, Sendable {
        var font: Font
        var language: String?
        var features: [FontFeature]
        var kerning: Double?
        var stopsAtZero = true
        var box: Box?
        var tabs = TabStops()
        var tag = 0
        var group: Int? = 0
    }

    private var storage: Storage

    /// The values, to change; those of a style that shares them are copied first.
    private var values: Values {
        get { storage.values }
        _modify {
            if !isKnownUniquelyReferenced(&storage) { storage = Storage(storage.values) }
            yield &storage.values
        }
    }

    /// The font asked for; characters it lacks are drawn in another.
    public var font: Font {
        get { storage.values.font }
        _modify { yield &values.font }
    }

    /// The text's language, as a BCP 47 tag such as `tr`, where a font draws some letters
    /// differently for it.
    public var language: String? {
        get { storage.values.language }
        _modify { yield &values.language }
    }

    public var features: [FontFeature] {
        get { storage.values.features }
        _modify { yield &values.features }
    }

    /// Points added after each character. `0` turns the font's own kerning off, and `nil`, like any
    /// other amount, leaves it on.
    ///
    /// Kerning below 0 brings characters together until they take no room, as in Core Text, but doesn't put one before
    /// another. Observed on macOS 27.0.1 with kerning of -13 and -30 at 20 points.
    public var kerning: Double? {
        get { storage.values.kerning }
        _modify { yield &values.kerning }
    }

    /// Whether ``kerning`` leaves no character with less than no room. It isn't so where that is a font's own tracking,
    /// which is part of its advances.
    var stopsAtZero: Bool {
        get { storage.values.stopsAtZero }
        _modify { yield &values.stopsAtZero }
    }

    /// The room each character takes instead of being drawn, as for a picture set in text.
    public var box: Box? {
        get { storage.values.box }
        _modify { yield &values.box }
    }

    /// Where the tabs of a line that starts in this style go.
    public var tabs: TabStops {
        get { storage.values.tabs }
        _modify { yield &values.tabs }
    }

    /// A number of the caller's own. Parts of a text whose tags differ are in different runs, so that
    /// each run can be told by its tag.
    public var tag: Int {
        get { storage.values.tag }
        _modify { yield &values.tag }
    }

    /// Parts beside each other in one font are shaped as one text if they are of one group: letters are kerned and join over
    /// their ends. A part of no group is shaped on its own.
    public var group: Int? {
        get { storage.values.group }
        _modify { yield &values.group }
    }

    public init(font: Font, language: String? = nil, features: [FontFeature] = []) {
        storage = Storage(Values(font: font, language: language, features: features))
    }

    public static func == (lhs: TextStyle, rhs: TextStyle) -> Bool { lhs.storage === rhs.storage || lhs.storage.values == rhs.storage.values }

    public func hash(into hasher: inout Hasher) { hasher.combine(storage.values) }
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

    /// The stops, in the order a tab tries them: it goes to the first that is after it. With `nil`, Core Text's own: twelve, 28 points apart.
    ///
    /// QUIRK: Stops that aren't in order stay as they are given, so one that comes after a farther one is passed over by a tab before both, and
    /// the stops ``interval`` apart are counted from the last given, wherever that is. Observed on macOS 27.0.1 with five lists of stops and three
    /// texts; `TabTests` pins it.
    public var stops: [TabStop]?

    /// How far apart the stops after the last of ``stops`` are. With `0` there are none, and tabs past
    /// the last take no room.
    public var interval: Double

    private static let standard = (1 ... 12).map { TabStop(at: 28 * Double($0)) }

    public init(_ stops: [TabStop]? = nil, interval: Double = 0) {
        self.stops = stops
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

    /// Which part of the text after the tab is at the stop.
    public enum Alignment: Hashable, Sendable {
        /// Where the text starts.
        case start
        /// Its middle.
        case center
        /// Where the text ends.
        case end
        /// Its left end: where it starts in a paragraph that runs left to right, and where it ends in one that runs right to left.
        case left
        /// Its right end: where it ends in a paragraph that runs left to right, and where it starts in one that runs right to left.
        case right

        /// The alignment in a paragraph of a direction, as ``start``, ``center`` or ``end``.
        func resolved(isRightToLeft: Bool) -> Alignment {
            switch self {
            case .start, .center, .end: self
            case .left: isRightToLeft ? .end : .start
            case .right: isRightToLeft ? .start : .end
            }
        }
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
