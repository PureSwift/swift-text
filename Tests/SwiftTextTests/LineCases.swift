#if Shaping
@testable import SwiftText

/// Texts laid out in lines both here and by Core Text.
struct LineCase: Codable, Hashable, Sendable {

    enum Direction: String, Codable, Sendable {
        case natural, leftToRight, rightToLeft

        var direction: WritingDirection {
            switch self {
            case .natural: .natural
            case .leftToRight: .leftToRight
            case .rightToLeft: .rightToLeft
            }
        }
    }

    var font = Fixtures.inter
    var text: String
    var direction = Direction.natural

    /// What isn't compared, where Core Text's answer isn't one to follow.
    var skipped: [Check] = []

    enum Check: String, Codable, Sendable {
        case carets, clicks, clusterBreaks

        /// Breaks at widths too narrow for some single characters.
        case narrowBreaks
    }

    /// Widths to break the text at, from less than a character to more than a word or two.
    static let widths = stride(from: 5.0, through: 805, by: 40).map { $0 }

    /// Whether breaks at a width are compared.
    func comparesBreaks(at width: Double) -> Bool {
        width > ShapingCase.size || !skipped.contains(.narrowBreaks)
    }

    /// Each line that breaks at any of the widths make, once. Breaks at each width are the lines' ends.
    func lineRanges(_ breaks: [[Int]]) -> [Range<Int>] {
        var ranges: Set<Range<Int>> = []
        for (width, ends) in zip(Self.widths, breaks) where comparesBreaks(at: width) {
            for (start, end) in zip([0] + ends, ends) { ranges.insert(start ..< end) }
        }
        return ranges.sorted { ($0.lowerBound, $0.upperBound) < ($1.lowerBound, $1.upperBound) }
    }

    /// How far apart the places clicked in a line are.
    static let step = 13.0

    static let all: [LineCase] = [
        LineCase(text: "The quick brown fox, jumps over (the) lazy dog."),
        LineCase(text: "well-known  AVATAR   To go  b "),
        // Core Text breaks inside an arrow at places that follow no one width for its halves.
        LineCase(text: "To go ->  b ", skipped: [.clusterBreaks]),
        // Where no letter fits, Core Text loses the empty line.
        LineCase(text: "one\ntwo\nthree four\n\nfive\n", skipped: [.narrowBreaks]),
        LineCase(text: "one\ntwo\nthree four\nfive\n"),
        LineCase(text: "a\u{A0}b aaaaaaaaaaaa  bb"),
        LineCase(text: "http://a.b/c/d?e=f 12/25/2026 $5.00 50%"),
        // Directions mixed, in paragraphs of each.
        LineCase(text: "ab שלום 12 cd"),
        LineCase(text: "ab שלום 12 cd", direction: .rightToLeft),
        LineCase(text: "ab (שלום) [cd] 1-2, 3"),
        LineCase(text: "שלום ab (עולם) 12.5% ok!"),
        LineCase(text: "שלום ab (עולם) 12.5% ok!", direction: .leftToRight),
        LineCase(text: "ab cd  ", direction: .rightToLeft),
        LineCase(text: "السلام عليكم ab 123 سلام"),
        LineCase(text: "ab السلام, عليكم 123 cd"),
        // As one line, which no paragraphs are: Core Text has the second's end and its "c" in one place.
        LineCase(text: "ab\nשלום cd\nef", skipped: [.carets, .clicks]),
        // Core Text's caret beside a mark of direction is at the far end of what it applies to.
        LineCase(text: "a \u{2067}b שלום c\u{2069} d e", skipped: [.carets, .clicks]),
        // Broken inside a word of joined letters, and a ligature.
        LineCase(font: Fixtures.arabic, text: "السلام عليكم"),
        LineCase(font: Fixtures.hebrew, text: "בְּרֵאשִׁית שָׁלוֹם"),
        // Core Text has a caret between joined consonants, which Unicode counts as one character, and
        // leaves the space after a letter that doesn't fit for the next line, as it does in no other script.
        LineCase(font: Fixtures.devanagari, text: "नमस्ते दुनिया हिन्दी", skipped: [.clicks, .narrowBreaks]),
    ]
}

/// What a text came to.
struct LaidOutText: Codable, Sendable {
    /// The whole text as one line.
    var line: ShapedLine
    var trailingWhitespaceWidth: Double
    /// Carets in that line at each UTF-16 index.
    var carets: [Double]
    var secondaryCarets: [Double]
    /// The indexes of places in that line, every ``LineCase/step`` points.
    var clicks: [Int]
    /// Where lines end at each of ``LineCase/widths``, and broken between any two characters.
    var breaks: [[Int]]
    var clusterBreaks: [[Int]]
    /// The lines of ``LineCase/lineRanges(_:)``.
    var lines: [ShapedLine]
}

/// Texts to compare where a line may break. One that isn't here is "a ... b": Core Text lets a line
/// start with the dots, as older versions of Unicode's rules do, and this doesn't.
struct BreakCase: Codable, Hashable, Sendable {

    var text: String

    static let all: [BreakCase] = [
        "well-known a-b", "http://a.b/c/d?e=f", "a/b/c", "(ab) [cd]", "1,234.56 $5 5%", "a\u{200B}b", "ab\u{AD}cd",
        "foo—bar", "foo–bar", "foo...bar", "ab!cd", "x=y", "a|b", "a\tb", "«ab» “cd” ef", "aa\u{2003}bb", "user@host.com",
        "foo_bar", "-ab -cd", "a\u{2060}b", "ab, cd; e:f", "#tag $x", "3-4 a-4 4-a", "A.B.C.", "a(b)c", "12/25/2026",
        "a+b", "a&b", "~/x/y", "c:\\d\\e", "50%-60%", "א-ב", "a\u{2010}b", "a\u{2011}b", "x {a} y", "a\u{3000}b", "-5 --x",
        "日本語、テスト。（これ）は", "ちょっとー", "漢字abc漢字", "「あ」い…う", "한국어 테스트", "5%の円￥100",
        "あ“い”う", "々〜・ー", "👍🏽👨‍👩‍👧🇫🇷🇩🇪", "ァィゥ", "don't can’t", "e.g., i.e.", "a—b – c", "(a)(b) (c)/d", "№5 §3 ©2026",
        "क्षत्रिय हिन्दी।अब", "سلام، عليكم؟", "a\u{301}b c\u{301}", "100°C 5€ €5", "x² y₂", "A/B-C D&E",
    ].map(BreakCase.init)
}
#endif
