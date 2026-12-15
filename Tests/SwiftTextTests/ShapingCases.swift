/// Texts shaped both here and by Core Text. Each is in one direction, as text that mixes them isn't
/// put in order yet.
struct ShapingCase: Codable, Hashable, Sendable {
    var font: String
    var text: String
    /// Features by tag, such as `liga` at 0.
    var features: [String: Int] = [:]

    static let size = 100.0

    static let all: [ShapingCase] = [
        // Latin: kerning, marks, Inter's contextual arrow, and features.
        ShapingCase(font: Fixtures.inter, text: "AV"),
        ShapingCase(font: Fixtures.inter, text: "ab ->"),
        ShapingCase(font: Fixtures.inter, text: "a\tb\nc"),
        ShapingCase(font: Fixtures.inter, text: "a\u{200B}b\u{AD}c\u{200D}"),
        ShapingCase(font: Fixtures.inter, text: "Type AVATAR, To. fi ffl"),
        ShapingCase(font: Fixtures.inter, text: "AV ->", features: ["calt": 0]),
        ShapingCase(font: Fixtures.inter, text: "1234567890", features: ["tnum": 1]),
        ShapingCase(font: Fixtures.inter, text: ""),
        // Arabic: joining, the lam-alef ligature, marks and digits' neighbors.
        ShapingCase(font: Fixtures.arabic, text: "سلام"),
        ShapingCase(font: Fixtures.arabic, text: "السلام عليكم"),
        ShapingCase(font: Fixtures.arabic, text: "سَلامٌ بِكُمْ"),
        ShapingCase(font: Fixtures.arabic, text: "مُحَمَّد"),
        ShapingCase(font: Fixtures.arabic, text: "ب\u{200D} ب\u{200C}ب"),
        ShapingCase(font: Fixtures.arabic, text: "ما هذا؟"),
        // Hebrew: points.
        ShapingCase(font: Fixtures.hebrew, text: "שלום עולם"),
        ShapingCase(font: Fixtures.hebrew, text: "שָׁלוֹם"),
        ShapingCase(font: Fixtures.hebrew, text: "בְּרֵאשִׁית"),
        // Devanagari: conjuncts, reph and vowel signs that move.
        ShapingCase(font: Fixtures.devanagari, text: "हिन्दी"),
        ShapingCase(font: Fixtures.devanagari, text: "क्षत्रिय"),
        ShapingCase(font: Fixtures.devanagari, text: "नमस्ते दुनिया"),
        ShapingCase(font: Fixtures.devanagari, text: "कर्म धर्मी"),
        ShapingCase(font: Fixtures.devanagari, text: "ज्ञान विद्यार्थियों"),
        ShapingCase(font: Fixtures.devanagari, text: "१२३ क्‍ष क्‌ष"),
        // Thai: stacked marks and sara am.
        ShapingCase(font: Fixtures.thai, text: "สวัสดี"),
        ShapingCase(font: Fixtures.thai, text: "นี้ น้ำ"),
        ShapingCase(font: Fixtures.thai, text: "ที่นี่ ผู้ใหญ่"),
        // Fallback: a font's missing characters in another, and spaces in the font itself.
        ShapingCase(font: Fixtures.inter, text: "ab สวัสดี ab"),
        ShapingCase(font: Fixtures.inter, text: "ab हिन्दी"),
        ShapingCase(font: Fixtures.inter, text: "שלום עולם"),
    ]
}

/// A glyph as Core Text and the shaper both give it: placed from the line's left end.
struct PlacedGlyph: Codable, Hashable, Sendable {
    var font: String
    var id: UInt32
    var stringIndex: Int
    var x: Double
    var y: Double
}

/// What a line of one case came to.
struct ShapedLine: Codable, Sendable {
    var glyphs: [PlacedGlyph]
    var width: Double
}
