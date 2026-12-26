#if Shaping
/// Texts set with kerning, tab stops, boxes and so on, both here and by Core Text.
struct SettingCase: Codable, Hashable, Sendable {

    struct Stop: Codable, Hashable, Sendable {
        enum Alignment: String, Codable, Sendable { case start, center, end }
        var position: Double
        var alignment = Alignment.start
        var terminators = ""
    }

    struct Truncated: Codable, Hashable, Sendable {
        enum Place: String, Codable, Sendable { case start, middle, end }
        var at: Place
        var width: Double
    }

    struct Justified: Codable, Hashable, Sendable {
        var width: Double
        var factor = 1.0
    }

    var font = Fixtures.inter
    var text: String
    var kerning: Double?
    /// Tab stops, and how far apart those after them are. With `nil`, Core Text's own.
    var stops: [Stop]?
    var interval: Double?
    var offset = 0.0
    /// A level for all of the text.
    var level: Int?
    /// The part that a box takes the place of each character of.
    var boxed: Range<Int>?
    var comparesCarets = true
    var truncated: [Truncated] = []
    var justified: [Justified] = []

    /// What goes in the place of text that is cut; the fonts here have no ellipsis.
    static let token = "..."

    static let box = (width: 40.0, ascent: 130.0, descent: 45.0)
    static let widths = [100.0, 130, 145, 180, 230, 300, 450]

    /// Cut at each place to several widths, of which some have no room for the ellipsis.
    private static let cuts = [Truncated.Place.start, .middle, .end].flatMap { place in
        [20.0, 110, 300, 420, 600, 800, 2000].map { Truncated(at: place, width: $0) }
    }

    static let all: [SettingCase] = [
        // Kerning turned off, and room added or taken.
        SettingCase(text: "AVA fi ->", kerning: 0),
        SettingCase(text: "AVA fi ->", kerning: 5),
        SettingCase(text: "AVA fi ->", kerning: -3),
        SettingCase(text: "a b\tc\n", kerning: 5),
        SettingCase(font: Fixtures.hebrew, text: "שָׁלוֹם", kerning: 5),
        SettingCase(text: "ab שלום cd", kerning: 5),
        // Joined letters stay joined, over the room between them.
        SettingCase(font: Fixtures.arabic, text: "سلام", kerning: 100),
        SettingCase(font: Fixtures.arabic, text: "ببب با", kerning: 150),
        SettingCase(font: Fixtures.arabic, text: "ببب", kerning: -30),
        SettingCase(font: Fixtures.arabic, text: "بَبَب", kerning: 200),
        // Tab stops.
        SettingCase(text: "a\tb\t\tc"),
        SettingCase(text: "a\tb\tc", offset: 10),
        SettingCase(text: "a\tb\tc\td\te\tf\tg\th"),
        SettingCase(text: "a\tb\t\tc", stops: [], interval: 50),
        SettingCase(text: "a\tb\t\tc", stops: []),
        SettingCase(text: "a\tbb\tcc\tdd\te", stops: [Stop(position: 100), Stop(position: 300, alignment: .end),
                                                       Stop(position: 500, alignment: .center)]),
        SettingCase(text: "a\tbb\tcc", stops: [Stop(position: 100)], interval: 70),
        SettingCase(text: "a\t12.5", stops: [Stop(position: 300, alignment: .end, terminators: ".")]),
        SettingCase(text: "ש\tל", stops: [Stop(position: 100)], interval: 70),
        SettingCase(text: "a\tש\tל b"),
        SettingCase(text: "a\t"),
        // Boxes in the place of characters.
        SettingCase(text: "a\u{FFFC}b", boxed: 1 ..< 2),
        SettingCase(text: "a\u{FFFC}\u{FFFC} b", boxed: 1 ..< 3),
        SettingCase(text: "a\u{FFFC} b", kerning: 5, boxed: 1 ..< 2),
        // One direction for everything.
        SettingCase(text: "ab (12) c", level: 0),
        SettingCase(text: "12 34", level: 1),
        // Cut short.
        SettingCase(text: "The quick brown", truncated: cuts),
        SettingCase(text: "The quick brown  ", truncated: cuts),
        SettingCase(text: "AVAVAVAV -> ->", truncated: cuts),
        SettingCase(text: "AV שלום ab", truncated: cuts),
        SettingCase(text: "ab שלום עולם cd", truncated: cuts),
        SettingCase(text: "שלום עולם", truncated: cuts),
        SettingCase(text: "שלום abcd עולם", truncated: cuts),
        // Made wider, at spaces and then between letters too.
        SettingCase(text: "a b cd", justified: [300, 340, 400].map { Justified(width: $0) } + [Justified(width: 400, factor: 0.5)]),
        SettingCase(text: "a b cd ", justified: [Justified(width: 400)]),
        SettingCase(text: "abcd", justified: [150, 200, 400, 900].map { Justified(width: $0) }),
        SettingCase(text: "a b cd", justified: [200, 250, 270, 600].map { Justified(width: $0) }),
        SettingCase(text: "The quick brown", justified: [600, 700, 730, 810, 850, 1000, 1200, 1600].map { Justified(width: $0) }),
        SettingCase(text: "שלום עולם ab", justified: [700, 800].map { Justified(width: $0) }),
        SettingCase(text: "a\tb c", justified: [Justified(width: 400)]),
        // Letters give room too, and joined ones take it with a line between them.
        SettingCase(text: "The quick brown", justified: [530, 550, 560].map { Justified(width: $0) }),
        SettingCase(font: Fixtures.arabic, text: "سلام", justified: [300, 500, 900].map { Justified(width: $0) }),
        SettingCase(font: Fixtures.arabic, text: "سلام ببب", justified: [600, 800, 1200].map { Justified(width: $0) }),
        SettingCase(font: Fixtures.devanagari, text: "नमस्ते हिन्दी", comparesCarets: false, justified: [700, 900, 1300].map { Justified(width: $0) }),
        SettingCase(font: Fixtures.thai, text: "ไทย", justified: [500, 700].map { Justified(width: $0) }),
    ]
}

/// What a ``SettingCase`` came to.
struct SetText: Codable, Sendable {

    struct Caret: Codable, Sendable {
        var x: Double
        var index: Int
        var isLeading: Bool
    }

    var line: ShapedLine
    var ascent: Double
    var descent: Double
    var trailingWhitespaceWidth: Double
    var carets: [Caret]
    /// Where lines end at each of ``SettingCase/widths``.
    var breaks: [[Int]]
    var truncated: [ShapedLine?]
    var justified: [ShapedLine]
}

extension ShapedLine {

    /// With no telling which glyphs are in part of the text, as Core Text's choice for a box varies.
    func withoutGlyphs(in range: Range<Int>?) -> ShapedLine {
        guard let range else { return self }
        var line = self
        for index in glyphs.indices where range.contains(glyphs[index].stringIndex) { line.glyphs[index].id = 0 }
        return line
    }
}
#endif
