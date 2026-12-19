#if Shaping
@testable import SwiftText

/// Texts set in frames both here and by Core Text.
struct FrameCase: Codable, Hashable, Sendable {

    enum Alignment: String, Codable, Sendable { case natural, left, right, center, justified }
    enum Breaking: String, Codable, Sendable { case words, characters, clipped, truncatedStart, truncatedMiddle, truncatedEnd }
    enum Progression: String, Codable, Sendable { case topToBottom, rightToLeft, leftToRight }

    /// A paragraph's settings; those that are `nil` are left out.
    struct Style: Codable, Hashable, Sendable {
        var alignment = Alignment.natural
        var breaking = Breaking.words
        var firstLineIndent: Double?
        var indent: Double?
        var tailIndent: Double?
        var multiple: Double?
        var minimumHeight: Double?
        var maximumHeight: Double?
        var lineSpacing: Double?
        var minimumSpacing: Double?
        var maximumSpacing: Double?
        var spacing: Double?
        var spacingBefore: Double?
    }

    struct Part: Codable, Hashable, Sendable {
        var text: String
        var font = Fixtures.inter
        var size = 20.0
        var style = Style()
    }

    struct Corner: Codable, Hashable, Sendable { var x: Double, y: Double }

    struct Outline: Codable, Hashable, Sendable {
        /// The corners of each of its parts.
        var parts: [[Corner]] = []
        /// The lower left and upper right corners of the bounds of an ellipse.
        var ellipse: [Corner]?
        /// The start, control points and end of one curve, closed with a line.
        var curve: [Corner]?
        var isWinding = false
        var width = 0.0

        static func rectangles(_ rectangles: (Double, Double, Double, Double)..., isWinding: Bool = false, width: Double = 0) -> Outline {
            Outline(parts: rectangles.map { x, y, width, height in
                [Corner(x: x, y: y), Corner(x: x + width, y: y), Corner(x: x + width, y: y + height), Corner(x: x, y: y + height)]
            }, isWinding: isWinding, width: width)
        }

        static func polygon(_ corners: (Double, Double)..., width: Double = 0) -> Outline {
            Outline(parts: [corners.map { Corner(x: $0.0, y: $0.1) }], width: width)
        }

        static func ellipse(_ width: Double, _ height: Double, x: Double = 0, y: Double = 0) -> Outline {
            Outline(ellipse: [Corner(x: x, y: y), Corner(x: x + width, y: y + height)])
        }

        static func curve(_ points: (Double, Double)...) -> Outline {
            Outline(curve: points.map { Corner(x: $0.0, y: $0.1) })
        }

        var elements: [PathElement] {
            if let ellipse {
                let low = ellipse[0], high = ellipse[1]
                let x = (low.x + high.x) / 2, y = (low.y + high.y) / 2
                let a = (high.x - low.x) / 2, b = (high.y - low.y) / 2, k = 0.5522847498307936
                func point(_ dx: Double, _ dy: Double) -> Point { Point(x: x + a * dx, y: y + b * dy) }
                return [
                    .move(to: point(1, 0)),
                    .curve(to: point(0, 1), control1: point(1, k), control2: point(k, 1)),
                    .curve(to: point(-1, 0), control1: point(-k, 1), control2: point(-1, k)),
                    .curve(to: point(0, -1), control1: point(-1, -k), control2: point(-k, -1)),
                    .curve(to: point(1, 0), control1: point(k, -1), control2: point(1, -k)),
                    .close,
                ]
            }
            if let curve {
                let points = curve.map { Point(x: $0.x, y: $0.y) }
                return [.move(to: points[0]), points.count == 3 ? .quadCurve(to: points[2], control: points[1])
                    : .curve(to: points[3], control1: points[1], control2: points[2]), .close]
            }
            return parts.flatMap { corners -> [PathElement] in
                let points = corners.map { Point(x: $0.x, y: $0.y) }
                return [.move(to: points[0])] + points.dropFirst().map { .line(to: $0) } + [.close]
            }
        }
    }

    var name: String
    var parts: [Part]
    var outline: Outline
    var exclusions: [Outline] = []
    var progression = Progression.topToBottom
    /// The part of the text to set.
    var range: Range<Int>?
    /// Widths aren't compared where an ellipsis is, which these fonts lack.
    var comparesWidths = true
    /// Whether the size the text needs is compared too, for a rectangle.
    var comparesSize = true

    var text: String { parts.map(\.text).joined() }

    // Core Text's answers to three things aren't here, as they are no use: an indent of a paragraph that
    // runs right to left, in a shape, takes off twice as much in some columns and more in triangles; a tail
    // indent there is from the wrong side; and vertical lines beside a hole have the part below it first.

    // MARK: Cases

    private static let latin = "The quick brown fox jumps over the lazy dog and runs\nA second paragraph here goes on\nThird"
    private static let hebrew = "שלום עולם שלום עולם שלום עולם שלום\nשלום עולם שלום"
    private static let long = String(repeating: "aaa bb cccc ", count: 60)
    private static let longHebrew = String(repeating: "שלום עולם ", count: 30)
    private static let box = Outline.rectangles((0, 0, 200, 400))

    private static func one(_ name: String, _ text: String = latin, font: String = Fixtures.inter, _ style: Style = Style(),
                            in outline: Outline = box, around exclusions: [Outline] = [],
                            progression: Progression = .topToBottom, range: Range<Int>? = nil,
                            comparesWidths: Bool = true, comparesSize: Bool = true) -> FrameCase {
        FrameCase(name: name, parts: [Part(text: text, font: font, style: style)], outline: outline, exclusions: exclusions,
                  progression: progression, range: range, comparesWidths: comparesWidths, comparesSize: comparesSize)
    }

    private static func one(_ name: String, _ style: Style, in outline: Outline = box, progression: Progression = .topToBottom,
                            range: Range<Int>? = nil, comparesWidths: Bool = true, comparesSize: Bool = true) -> FrameCase {
        one(name, latin, style, in: outline, progression: progression, range: range, comparesWidths: comparesWidths,
            comparesSize: comparesSize)
    }

    private static let alignments: [Alignment] = [.natural, .left, .right, .center, .justified]

    static let all: [FrameCase] = paragraphs + shapes + vertical

    private static let paragraphs: [FrameCase] = [
        alignments.map { one("\($0)", Style(alignment: $0)) },
        alignments.map { one("Hebrew \($0)", hebrew, font: Fixtures.hebrew, Style(alignment: $0)) },
        [
            one("first indent", Style(firstLineIndent: 30)),
            one("indent", Style(indent: 30)),
            one("tail from the start", Style(tailIndent: 150)),
            one("tail from the end", Style(tailIndent: -30)),
            one("all indents, centered", Style(alignment: .center, firstLineIndent: 30, indent: 10, tailIndent: -30)),
            one("negative indents", Style(firstLineIndent: -20, indent: -10)),
            one("indents past the end", "Inc it", Style(firstLineIndent: 300, indent: 300)),
            one("Hebrew indents", hebrew, font: Fixtures.hebrew, Style(firstLineIndent: 30, indent: 10, tailIndent: -20)),
            one("Hebrew tail", hebrew, font: Fixtures.hebrew, Style(tailIndent: 150)),
            one("Hebrew left, indented", hebrew, font: Fixtures.hebrew, Style(alignment: .left, firstLineIndent: 30)),
            one("characters", Style(breaking: .characters), in: .rectangles((0, 0, 150, 400))),
            one("characters, justified", Style(alignment: .justified, breaking: .characters), in: .rectangles((0, 0, 150, 400))),
            one("characters and spaces", "one two    ", Style(breaking: .characters)),
            one("clipped", Style(breaking: .clipped)),
            one("clipped, centered", Style(alignment: .center, breaking: .clipped)),
            one("clipped Hebrew", hebrew, font: Fixtures.hebrew, Style(breaking: .clipped)),
            one("truncated", Style(breaking: .truncatedEnd, firstLineIndent: 30, tailIndent: -10), comparesWidths: false),
            one("truncated at the start", Style(breaking: .truncatedStart), comparesWidths: false),
            one("truncated in the middle", Style(breaking: .truncatedMiddle), comparesWidths: false),
            one("multiple", Style(multiple: 1.15)),
            one("small multiple", Style(multiple: 0.5)),
            one("minimum", Style(minimumHeight: 41)),
            one("fractional minimum", Style(minimumHeight: 25.5)),
            one("maximum", Style(maximumHeight: 15)),
            one("tiny maximum", Style(maximumHeight: 3)),
            one("minimum past maximum", Style(minimumHeight: 40, maximumHeight: 30)),
            one("multiple and maximum", Style(multiple: 1.5, maximumHeight: 30)),
            one("multiple and minimum", Style(multiple: 1.3, minimumHeight: 40)),
            one("tall text under a minimum past the maximum", Style(minimumHeight: 22, maximumHeight: 20)),
            one("justified, with a minimum", Style(alignment: .justified, minimumHeight: 40)),
            one("justified, a word too wide", "a incomprehensible it", Style(alignment: .justified, minimumHeight: 40), in: .rectangles((0, 0, 60, 400))),
            one("right, past the end", "Inc", Style(alignment: .right, indent: 39, tailIndent: -33), in: .rectangles((0, 0, 66, 400))),
            one("line spacing", Style(lineSpacing: 5)),
            one("negative line spacing", Style(lineSpacing: -5)),
            one("least spacing", Style(lineSpacing: 5, minimumSpacing: 9)),
            one("most spacing", Style(lineSpacing: 5, maximumSpacing: 2)),
            one("least spacing past the most", Style(minimumSpacing: 9, maximumSpacing: 4)),
            one("between paragraphs", Style(spacing: 7, spacingBefore: 3)),
            one("from inside a paragraph", Style(firstLineIndent: 30, indent: 10, spacingBefore: 7), range: 10 ..< 90),
            one("from a paragraph's start", Style(firstLineIndent: 30, spacingBefore: 7), range: 53 ..< 90),
            one("part of a paragraph, justified", Style(alignment: .justified), range: 4 ..< 16),
            one("line ends", "a\r\nb\u{2028}c\u{2029}d\u{0B}e\u{0C}f\u{85}g\n\nh\n", Style(firstLineIndent: 10, indent: 20, spacing: 5)),
            one("justified to a line end", "one two three four five six seven\u{2028}eight nine ten", Style(alignment: .justified)),
            one("clipped at a line end", "one two three four five six seven\u{2028}eight nine ten", Style(breaking: .clipped)),
            one("narrow", "Incomprehensible it", in: .rectangles((0, 0, 30, 400))),
            one("narrower than a character", "Inc it", in: .rectangles((0, 0, 3, 400))),
            one("only a line end", "\n"),
            one("tabs after an indent", "a\tb\tc", Style(firstLineIndent: 20)),
            one("a tab at a line's end, right", "aaa bb cccc aaaa\tbb cc", Style(alignment: .right)),
            one("a tab at a line's end, justified", "aaa bb cccc aaaa\tbb cc", Style(alignment: .justified)),
            one("clear of its edge", in: .rectangles((0, 0, 200, 100), width: 10), comparesSize: false),
            one("away from the origin", in: .rectangles((30.3, 50.7, 200, 60.4))),
            FrameCase(name: "styles of paragraphs", parts: [
                Part(text: "a\n", style: Style(lineSpacing: 5, spacing: 7)),
                Part(text: "b\n", style: Style(lineSpacing: 1, spacing: 2, spacingBefore: 3)),
                Part(text: "c", style: Style(spacingBefore: 10)),
            ], outline: box),
            FrameCase(name: "a style changed inside a paragraph", parts: [
                Part(text: "The quick brown ", style: Style(alignment: .right)),
                Part(text: "fox jumps over the lazy\n", style: Style(indent: 30)), Part(text: "c"),
            ], outline: box),
            FrameCase(name: "sizes", parts: [
                Part(text: "Aa ", size: 13), Part(text: "Bb", size: 23.3), Part(text: " cc\n", size: 40),
                Part(text: "dd\n", size: 17), Part(text: "ee dd ee dd", size: 31),
            ], outline: box),
        ],
        // Only lines that fit are there.
        [23.8, 23.9, 47.8, 47.9, 72].map { one("\($0) points tall", in: .rectangles((0, 0, 200, $0))) },
        [25, 27, 34, 42].map { one("\($0) points tall, with a maximum", Style(maximumHeight: 11), in: .rectangles((0, 0, 200, $0))) },
        [31, 31.5].map { one("\($0) points tall, with a minimum", Style(minimumHeight: 31.2), in: .rectangles((0, 0, 200, $0))) },
    ].flatMap { $0 }

    private static let hole = Outline.rectangles((0, 0, 300, 120), (110, 30, 60, 60))
    private static let triangle = Outline.polygon((0, 0), (300, 0), (150, 200))
    private static let wide = Outline.rectangles((0, 0, 300, 120))

    private static let shapes: [FrameCase] = [
        one("ellipse", long, in: .ellipse(240, 200)),
        one("small ellipse", long, in: .ellipse(130, 170)),
        one("bow", long, in: .curve((50, 20), (-30, 260), (330, 260), (250, 20))),
        one("quadratic bow", long, in: .curve((0, 0), (150, 400), (300, 0))),
        one("triangle", long, in: triangle),
        one("triangle on its corner", long, in: .polygon((0, 200), (300, 200), (150, 0))),
        one("triangle with indents", long, Style(firstLineIndent: 100, indent: 70, tailIndent: -60), in: triangle),
        one("triangle, right", long, Style(alignment: .right, tailIndent: 200), in: triangle),
        one("triangle, centered", long, Style(alignment: .center, firstLineIndent: 70, indent: 70, tailIndent: -60), in: triangle),
        one("Hebrew triangle", longHebrew, font: Fixtures.hebrew, in: triangle),
        one("two columns", long, in: .rectangles((0, 0, 100, 100), (150, 0, 100, 100))),
        one("hourglass", long, in: .polygon((0, 0), (200, 0), (104, 100), (200, 200), (0, 200), (96, 100))),
        one("hole", long, in: hole),
        one("hole, centered", long, Style(alignment: .center, firstLineIndent: 10), in: hole),
        one("hole, justified", long, Style(alignment: .justified), in: hole),
        one("hole, right, with a tail", long, Style(alignment: .right, tailIndent: -50), in: hole),
        one("hole inside an indent", long, Style(indent: 120), in: hole),
        one("hole, Hebrew", longHebrew, font: Fixtures.hebrew, in: hole),
        one("hole, paragraphs", "aaa\nbb\ncc\ndd\nee\nff\ngg\n", Style(spacing: 9), in: hole),
        one("hole, spacing", long, Style(minimumHeight: 30, lineSpacing: 4), in: hole),
        one("hole, tabs", "aa\tbb\tcc\tdd\tee\tff\tgg\thh\tii\tjj\tkk\tll\tmm\tnn\too\tpp", in: hole),
        one("ellipse, paragraphs", "aa bb cc dd ee\nff gg\nhh ii jj kk\nll mm\nnn oo pp qq", Style(spacing: 6, spacingBefore: 9),
            in: .ellipse(140, 220)),
        one("ellipse, justified with a minimum", long, Style(alignment: .justified, minimumHeight: 31), in: .ellipse(240, 200)),
        one("ellipse, clear of its edge and indented", long, Style(firstLineIndent: 40, indent: 30), in: Outline(
            ellipse: [Corner(x: 0, y: 0), Corner(x: 240, y: 200)], width: 12)),
        one("hole, least spacing past the most", long, Style(minimumSpacing: 9, maximumSpacing: 4), in: hole),
        one("hole, tabs and spaces", "aaaaaaaaaaaaaaaaaaaaa bbbbbbb bbb cc\tdd\tee\tff", in: hole),
        one("hole, a long word", "aaa bb cccc aaa bb cccc aaaa ccccccccccccccccc dd ee ff gg hh ii jj kk ll mm nn oo pp qq", in: hole),
        one("hole, clipped", long + "\n" + long + "\n" + long, Style(breaking: .clipped), in: hole),
        one("hole, truncated", long + "\n" + long + "\n" + long, Style(breaking: .truncatedEnd), in: hole, comparesWidths: false),
        one("hole, clear of its edges", long, in: .rectangles((0, 0, 300, 120), (110, 30, 60, 60), width: 10)),
        one("crossing", long, in: .rectangles((0, 0, 200, 100), (50, 50, 100, 100))),
        one("crossing, winding", long, in: .rectangles((0, 0, 200, 100), (50, 50, 100, 100), isWinding: true)),
        one("around a rectangle", long, in: wide, around: [.rectangles((110, 30, 60, 60))]),
        one("around two", long, in: wide, around: [.rectangles((110, 30, 60, 60)), .rectangles((200, 60, 40, 10))]),
        one("around an ellipse", long, in: .rectangles((0, 0, 300, 200)), around: [.ellipse(120, 100, x: 90, y: 50)]),
        one("clear of an exclusion", long, in: wide, around: [.rectangles((110, 30, 60, 60), width: 10)]),
        one("clear of an ellipse", long, in: .rectangles((50, 20, 300, 200)), around: [
            Outline(ellipse: [Corner(x: 90, y: 50), Corner(x: 210, y: 150)], width: 12),
        ]),
        one("under an exclusion", long, in: wide, around: [.rectangles((0, 100, 300, 20))]),
        one("beside a narrow gap", long, in: wide, around: [.rectangles((0, 100, 290, 20))]),
        FrameCase(name: "hole, a taller line at the right", parts: [
            Part(text: "aaa bb cccc aaa bb cccc aaaa bb cc "), Part(text: "BB cc aaa bbb ccc ddd eee fff", size: 30),
        ], outline: hole),
        FrameCase(name: "hole, a taller line at the left", parts: [
            Part(text: "aaa bb cccc aaa bb cccc aaaa "), Part(text: "bb", size: 30), Part(text: " cc aaa bbb ccc ddd eee fff"),
        ], outline: hole),
        FrameCase(name: "a taller line with less room", parts: [
            Part(text: "aaa bb cccc aaa bb ", size: 12), Part(text: "BB cc aaa bbb ccc ddd eee fff", size: 30),
        ], outline: wide, exclusions: [.rectangles((90, 60, 60, 40))]),
        FrameCase(name: "triangle, a taller line", parts: [
            Part(text: String(long.prefix(40))), Part(text: "bb cc BB cc", size: 30), Part(text: long),
        ], outline: .polygon((0, 200), (300, 200), (150, 0))),
    ]

    private static let sideways: [Progression] = [.rightToLeft, .leftToRight]
    private static let tall = Outline.rectangles((40, 60, 150, 200))

    private static let vertical: [FrameCase] = sideways.flatMap { progression in
        // Core Text's own sizes for vertical text are larger than its frames need.
        [
            one("\(progression)", long, in: tall, progression: progression, comparesSize: false),
            one("\(progression), styled", Style(alignment: .right, firstLineIndent: 20, lineSpacing: 3, spacing: 5), in: tall,
                progression: progression, comparesSize: false),
            one("\(progression), centered", Style(alignment: .center, firstLineIndent: 20, indent: 10, tailIndent: -15), in: tall,
                progression: progression, comparesSize: false),
            one("\(progression), minimum", Style(minimumHeight: 40), in: tall, progression: progression, comparesSize: false),
            one("\(progression), Hebrew", hebrew, font: Fixtures.hebrew, Style(tailIndent: -20), in: tall, progression: progression,
                comparesSize: false),
            one("\(progression), triangle", long, in: .polygon((0, 0), (200, 0), (0, 200)), progression: progression),
            one("\(progression), triangle, styled", "aa bb\ncc dd ee\nff gg hh ii jj", Style(firstLineIndent: 7, minimumHeight: 40, spacing: 5),
                in: triangle, progression: progression),
            one("\(progression), clear of its edge", long, in: .rectangles((0, 0, 150, 200), width: 4), progression: progression,
                comparesSize: false),
        ]
    }
}

/// What a ``FrameCase`` came to.
struct SetFrame: Codable, Sendable {

    struct SetLine: Codable, Sendable {
        var range: Range<Int>
        var x: Double
        var y: Double
        var width: Double
        var ascent: Double
        var descent: Double
    }

    var range: Range<Int>
    var visibleRange: Range<Int>
    var lines: [SetLine]
    /// The size the text needs at the frame's width, if the frame is a rectangle.
    var size: FrameCase.Corner?
}
#endif
