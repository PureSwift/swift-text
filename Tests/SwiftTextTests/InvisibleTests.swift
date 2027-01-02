#if Shaping
#if canImport(CoreText)
import CoreText
import Foundation
import Testing
@testable import SwiftText

/// Characters that show nothing, which text is shaped without, and those that some fonts have in two parts.
@Suite struct InvisibleTests {

    /// A run of a line, in points at 20.
    private struct Run: Equatable, CustomStringConvertible {
        var isRightToLeft: Bool, ids: [UInt32], indexes: [Int], places: [Int]
        var description: String { "\(isRightToLeft ? "<" : ">")\(zip(zip(ids, indexes), places).map { "\($0.0)@\($0.1) \(Double($1) / 50)" })" }
    }

    /// A face of an installed font, unless there is another font in its place.
    private static func face(_ name: String) throws -> (CTFont, FontFace)? {
        let font = CTFontCreateWithName(name as CFString, 20, nil)
        guard CTFontCopyPostScriptName(font) as String == name, let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL,
              let face = (0 ..< 40).lazy.compactMap({ try? FontFace(path: url.path, index: $0) }).first(where: { $0.tables.postScriptName == name }) else { return nil }
        return (font, face)
    }

    private static func ours(_ text: String, _ face: FontFace, _ others: [FontFace] = [], isRightToLeft: Bool = false) -> Line {
        let styled = StyledText(text, style: TextStyle(font: Font(face: face, size: 20)))
        return Typesetter(styled, direction: isRightToLeft ? .rightToLeft : .leftToRight, shaper: TextShaper(fallback: FallbackList(others))).line(styled.units.indices)
    }

    private static func theirs(_ text: String, _ font: CTFont, isRightToLeft: Bool = false) -> CTLine {
        var direction: CTWritingDirection = isRightToLeft ? .rightToLeft : .leftToRight
        let style = withUnsafePointer(to: &direction) {
            CTParagraphStyleCreate([CTParagraphStyleSetting(spec: .baseWritingDirection, valueSize: MemoryLayout<CTWritingDirection>.size, value: $0)], 1)
        }
        let attributes = [kCTFontAttributeName: font, kCTParagraphStyleAttributeName: style] as CFDictionary
        return CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes))
    }

    private static func runs(_ line: Line) -> [Run] {
        line.runs.map { placed in
            Run(isRightToLeft: placed.run.isRightToLeft, ids: placed.run.glyphs.map(\.id), indexes: placed.run.glyphs.map(\.stringIndex),
                places: placed.run.positions.map { Int(((placed.x + $0.x) * 50).rounded()) })
        }.filter { !$0.ids.isEmpty }
    }

    private static func runs(_ line: CTLine) -> [Run] {
        (CTLineGetGlyphRuns(line) as! [CTRun]).map { run in
            let count = CTRunGetGlyphCount(run), all = CFRange(location: 0, length: 0)
            var ids = [CGGlyph](repeating: 0, count: count), indexes = [CFIndex](repeating: 0, count: count), places = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, all, &ids)
            CTRunGetStringIndices(run, all, &indexes)
            CTRunGetPositions(run, all, &places)
            return Run(isRightToLeft: CTRunGetStatus(run).contains(.rightToLeft), ids: ids.map(UInt32.init), indexes: indexes, places: places.map { Int(($0.x * 50).rounded()) })
        }
    }

    private static let texts = [
        "\u{200B}", "\u{AD}", "\u{1}", "\u{7F}", "\u{81}\u{82}", "\u{2066}", "\u{FEFF}", "\u{3164}", "\u{FFF9}", "\u{1D173}", "\u{200B}\u{200B}", "\u{200B} ",
        "\u{200B}a", "\u{200B}\u{200B}a", "\u{1}a", "\u{AD}a", "a\u{200B}", "a\u{AD}", "a\u{200B}\u{200B}", " \u{200B}", "a \u{200B}", "a \u{200B} ", "a \u{1}", "a \u{200B}b", "\u{200B} a",
        "a\u{200B}b", "a\u{AD}b", "a\u{1}b", "a\u{81}b", "a\u{61C}b", "a\u{2060}b", "a\u{2061}b", "a\u{206A}b", "a\u{FEFF}b", "a\u{3164}b", "a\u{115F}b", "a\u{FFA0}b",
        "a\u{FFF9}b", "a\u{1D173}b", "f\u{200B}i", "f\u{AD}i", "A\u{200B}V", "A\u{AD}V", "a\u{200B}\n", "\u{200B}\n", "a\u{200C}b", "a\u{200D}b", "a\u{200E}b", "a\u{200F}b",
        "a\u{2066}b\u{2069}c", "a\u{2067}b\u{2069}c", "a\u{2068}b\u{2069}c", "a\u{202A}b\u{202C}c", "a\u{202B}b\u{202C}c", "a\u{202D}b\u{202C}c", "a\u{202E}bc\u{202C}d",
        "a \u{2066}b\u{2069} c", "1\u{2066}2\u{2069}3", "a\u{202A}\u{202A}b\u{202C}\u{202C}c",
    ]

    @Test(arguments: ["Helvetica", "ArialMT", "TimesNewRomanPSMT"], texts)
    func asCoreText(_ name: String, _ text: String) throws {
        guard let (font, face) = try Self.face(name) else { return }
        // A filler of Hangul by itself, or a space after what shows nothing, is of another level in text that runs left.
        for isRightToLeft in ["\u{3164}", "\u{200B} ", "\u{200B}\n"].contains(text) ? [false] : [false, true] {
            let ours = Self.ours(text, face, isRightToLeft: isRightToLeft), theirs = Self.theirs(text, font, isRightToLeft: isRightToLeft)
            #expect(Self.runs(ours) == Self.runs(theirs), "\(name) \(text.unicodeScalars.map { String($0.value, radix: 16) }) \(isRightToLeft)")
            #expect(abs(ours.trailingWhitespaceWidth - CTLineGetTrailingWhitespaceWidth(theirs)) < 0.01, "\(name) \(text.unicodeScalars.map { String($0.value, radix: 16) })")
            var ascent: CGFloat = 0
            _ = CTLineGetTypographicBounds(theirs, &ascent, nil, nil)
            #expect(abs(ours.ascent - Double(ascent)) < 0.01, "\(name) \(text.unicodeScalars.map { String($0.value, radix: 16) })")
        }
    }

    /// An accent after a character that shows nothing isn't put on the letter before that: the two are glyphs of their own, where Core
    /// Text has them too. The accent is on the letter before what isn't there. In Menlo, Core Text has one glyph for the two.
    @Test(arguments: ["TimesNewRomanPSMT", "Georgia", "Helvetica", "HelveticaNeue"], ["a\u{AD}\u{301}b", "a\u{200B}\u{301}b", "a\u{2060}\u{301}b", "a\u{FEFF}\u{301}b", "a\u{AD}\u{323}b", "e\u{AD}\u{302}b",
                                                                   "a\u{AD}\u{301}\u{323}b", "ab\u{AD}\u{301}", "\u{AD}\u{301}b", "a\u{AD}b\u{301}"])
    func accentsAfter(_ name: String, _ text: String) throws {
        guard let (font, face) = try Self.face(name) else { return }
        let ours = Self.runs(Self.ours(text, face)), theirs = Self.runs(Self.theirs(text, font))
        #expect(ours == theirs, "\(name) \(text.unicodeScalars.map { String($0.value, radix: 16) }): \(ours) \(theirs)")
    }

    /// Those of Hebrew letters, which one font has.
    @Test(arguments: ["\u{5D0}\u{200B}\u{5D1}", "\u{200B}\u{5D0}", "\u{5D0}\u{200B}", "\u{5D0}\u{200F}a", "a\u{200F}\u{5D0}", "\u{200F}\u{5D0}", "a\u{200E}\u{5D0}", "a\u{202A}\u{5D0}b\u{202C}c",
                      "\u{5D0}\u{202A}b\u{202C}\u{5D1}", "\u{5D0}\u{2067}\u{5D1}\u{2069}\u{5D2}", "\u{5D0}b\u{2066}c\u{2069}d\u{5D1}", "a\u{5D0}\u{2066}b\u{2069}c", "\u{5D0}\u{200E}\u{5D1}",
                      "\u{5D0}\u{200F}\u{5D1}", "\u{5D0} \u{200B}", "\u{200E}\u{5D0}", "\u{200F}a"])
    func ofTwoDirections(_ text: String) throws {
        guard let (font, face) = try Self.face("ArialMT") else { return }
        for isRightToLeft in [false, true] {
            #expect(Self.runs(Self.ours(text, face, isRightToLeft: isRightToLeft)) == Self.runs(Self.theirs(text, font, isRightToLeft: isRightToLeft)),
                    "\(text.unicodeScalars.map { String($0.value, radix: 16) }) \(isRightToLeft)")
        }
    }

    /// A click between two letters is after what isn't there.
    @Test(arguments: ["a\u{200B}b", "a\u{AD}\u{AD}b", "a\u{200E}b", "a\u{2066}b\u{2069}c", "a\u{2067}b\u{2069}c", "a\u{202A}b\u{202C}c", "a\u{202A}\u{202A}b\u{202C}\u{202C}c",
                      "a \u{2066}b\u{2069} c", "1\u{2066}2\u{2069}3", "\u{5D0}\u{200F}\u{5D1}", "a\u{200B}", "\u{200B}a"])
    func clicks(_ text: String) throws {
        guard let (font, face) = try Self.face("ArialMT") else { return }
        let ours = Self.ours(text, face), theirs = Self.theirs(text, font)
        for x in stride(from: 1.0, to: 45, by: 2) {
            #expect(ours.index(at: x) == CTLineGetStringIndexForPosition(theirs, CGPoint(x: x, y: 0)), "\(text.unicodeScalars.map { String($0.value, radix: 16) }) \(x)")
        }
    }

    /// A caret before a character that shows nothing is after the letter before it, not inside that, and at the line's start if no more shows after it.
    @Test(arguments: ["ab\u{1}cd", "ab\u{7F}cd", "ab\u{1F}cd", "ab\u{80}cd", "ab\u{200B}cd", "ab\u{AD}cd", "ab\u{FEFF}cd", "ab\u{1}\u{1}cd", "ab\u{1}", "\u{1}ab",
                      "ab\u{200B}", "ab\u{AD}", "ab\u{1}\u{1}", "ab\u{7F}", "ab\u{301}", "ab \u{1}", "ab\u{1} ", "\u{1}"])
    func carets(_ text: String) throws {
        guard let (font, face) = try Self.face("ArialMT") else { return }
        let ours = Self.ours(text, face), theirs = Self.theirs(text, font)
        for index in 0 ... text.utf16.count {
            #expect(abs(ours.caret(at: index).primary - CTLineGetOffsetForStringIndex(theirs, index, nil)) < 0.01, "\(text.unicodeScalars.map { String($0.value, radix: 16) }) \(index)")
        }
    }

    /// What isn't there is of the font of what is before it, and doesn't keep letters of another font apart.
    @Test(arguments: ["\u{628}\u{200B}\u{628}", "\u{628}\u{AD}\u{628}", "\u{200B}\u{628}", "\u{628}\u{200B}", "a\u{200B}\u{628}", "\u{628}\u{200B}a", "\u{628}\u{200C}\u{628}"])
    func betweenLettersOfAnotherFont(_ text: String) throws {
        guard let (font, face) = try Self.face("Helvetica"), let (_, other) = try Self.face("GeezaPro") else { return }
        #expect(Self.runs(Self.ours(text, face, [other])) == Self.runs(Self.theirs(text, font)), "\(text.unicodeScalars.map { String($0.value, radix: 16) })")
    }

    /// A character before a selector of pictures is drawn in another font, though its own has it: in that of pictures if that has it, and
    /// else in the first of the others. Before a selector of text it stays.
    @Test(arguments: ["1\u{FE0F}", "#\u{FE0F}x", "\u{A9}\u{FE0F}", " \u{FE0F}", "a\u{FE0F}b", "\u{3A9}\u{FE0F}", "-\u{FE0F}", "\u{E9}\u{FE0F}", "1\u{FE0E}", "a\u{FE0E}b", "a\u{FE00}b"])
    func beforeSelectors(_ text: String) throws {
        guard let (font, face) = try Self.face("Helvetica"), let pictures = try Self.face("AppleColorEmoji")?.1, let other = try Self.face("LucidaGrande")?.1 else { return }
        let ours = Self.runs(Self.ours(text, face, [pictures, other])), theirs = Self.runs(Self.theirs(text, font))
        #expect(ours.map(\.ids) == theirs.map(\.ids) && ours.map(\.indexes) == theirs.map(\.indexes), "\(text.unicodeScalars.map { String($0.value, radix: 16) }): \(ours) \(theirs)")
        // Pictures are as large as whoever sets them says.
        if text.unicodeScalars.first?.properties.isAlphabetic == true { #expect(ours == theirs, "\(text.unicodeScalars.map { String($0.value, radix: 16) }): \(ours) \(theirs)") }
    }

    /// One character that a font only has in two parts is another font's that has it, and a mark that no font has is by itself.
    @Test func charactersOfOtherFonts() throws {
        guard let (font, face) = try Self.face("Helvetica"), let (_, symbols) = try Self.face("AppleSymbols"), let (_, last) = try Self.face("LastResort") else { return }
        for text in ["\u{226E}", "a\u{226E}b", "<\u{338}", "a\u{9FE}", "\u{9FE}", "\u{1CD1}", "a\u{9FE}b"] {
            // On macOS 26 the mark is 0.14 points from where macOS 27 has it.
            if text.unicodeScalars.elementsEqual(["<", "\u{338}"]), ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 27 { continue }
            #expect(Self.runs(Self.ours(text, face, [symbols, last])) == Self.runs(Self.theirs(text, font)), "\(text.unicodeScalars.map { String($0.value, radix: 16) })")
        }
        // In its own two parts if no font has it.
        #expect(Self.ours("\u{226E}", face, [last]).runs.first?.run.glyphs.count == 2)
    }
}
#endif
#endif
