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
}

/// What affects how text is shaped.
public struct TextStyle: Hashable, Sendable {

    /// The font asked for; characters it lacks are drawn in another.
    public var font: Font

    /// The text's language, as a BCP 47 tag such as `tr`, where a font draws some letters
    /// differently for it.
    public var language: String?

    public var features: [FontFeature]

    public init(font: Font, language: String? = nil, features: [FontFeature] = []) {
        self.font = font
        self.language = language
        self.features = features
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
