#if Shaping
import Testing
@testable import SwiftText

@Suite struct ItemizingTests {

    func scripts(_ string: String) -> [String] {
        ScriptItemizer.runs(in: Array(string.utf16)).map { "\($0.script) \($0.range.lowerBound)..<\($0.range.upperBound)" }
    }

    @Test func looksUpScripts() {
        #expect(ScriptItemizer.scripts(of: "a") == ["Latn"])
        #expect(ScriptItemizer.scripts(of: "ب").first == "Arab")
        #expect(ScriptItemizer.scripts(of: " ").isEmpty && ScriptItemizer.scripts(of: "\u{301}") != ["Zinh"])
        #expect(ScriptItemizer.scripts(of: "\0").isEmpty && ScriptItemizer.scripts(of: "\u{10FFFF}").isEmpty)
        #expect(ScriptItemizer.scripts(of: "漢") == ["Hani"] && ScriptItemizer.scripts(of: "\u{20000}") == ["Hani"])
        // The danda is several scripts', Devanagari among them.
        #expect(ScriptItemizer.scripts(of: "।").contains("Deva") && ScriptItemizer.scripts(of: "।").count > 5)
    }

    @Test func tablesAreSorted() {
        let ranges = UnicodeTables.scriptRanges
        #expect(ranges.first.map { $0 >> 11 } == 0)
        #expect(zip(ranges, ranges.dropFirst()).allSatisfy { $0 >> 11 < $1 >> 11 })
        #expect(ranges.allSatisfy { Int($0 & 0x7FF) < UnicodeTables.scriptSets.count })
    }

    /// Corner brackets are of scripts' own, and each still pairs with its own: the round bracket here
    /// closes the one opened in Chinese text, not one the corner bracket ended.
    @Test func pairsBracketsOfScripts() {
        #expect(scripts("漢「(「a」)") == ["Hani 0..<4", "Latn 4..<5", "Hani 5..<7"])
    }

    @Test func splitsScripts() {
        #expect(scripts("") == [])
        #expect(scripts("123, 45") == ["Zyyy 0..<7"])
        // Punctuation goes with what is before it, or after it at the start.
        #expect(scripts("«abc» — где") == ["Latn 0..<8", "Cyrl 8..<11"])
        #expect(scripts("abc שלום") == ["Latn 0..<4", "Hebr 4..<8"])
        // A closing bracket goes with its opening one.
        #expect(scripts("abc (где) d") == ["Latn 0..<5", "Cyrl 5..<8", "Latn 8..<11"])
        // Beyond the basic plane, ranges count UTF-16 units.
        #expect(scripts("a𐍈b") == ["Latn 0..<1", "Goth 1..<3", "Latn 3..<4"])
        // The danda stays in the script it is used in.
        #expect(scripts("हिन्दी। ab") == ["Deva 0..<8", "Latn 8..<10"])
    }

    @Test func splitsFontsAndStyles() {
        let inter = Fixtures.face(Fixtures.inter), thai = Fixtures.face(Fixtures.thai)
        var text = StyledText("ab ดี ab", style: TextStyle(font: Font(face: inter, size: 10)))
        #expect(Fixtures.items(in: text).map(\.range) == [0 ..< 3, 3 ..< 5, 5 ..< 6, 6 ..< 8])
        #expect(Fixtures.items(in: text).map(\.face) == [inter, thai, inter, inter])
        text.setStyle(TextStyle(font: Font(face: inter, size: 20)), in: 1 ..< 2)
        let runs = Fixtures.shaper.shape(text)
        #expect(runs.map(\.range) == [0 ..< 1, 1 ..< 2, 2 ..< 3, 3 ..< 5, 5 ..< 6, 6 ..< 8])
        #expect(runs.map(\.font.size) == [10, 20, 10, 10, 10, 10])
    }

    @Test func keepsMarksWithTheirBases() {
        // Inter's fixture has no combining dot below; the base is drawn alone in its font.
        let inter = Fixtures.face(Fixtures.inter)
        let text = StyledText("a\u{323}b", style: TextStyle(font: Font(face: inter, size: 10)))
        #expect(Fixtures.items(in: text).map(\.face) == [inter])
        // No font has this character at all, so it is drawn as the missing glyph.
        let missing = Fixtures.shaper.shape(StyledText("\u{4E00}", style: TextStyle(font: Font(face: inter, size: 10))))
        #expect(missing.flatMap(\.glyphs).map(\.id) == [0])
    }

    @Test func setsStyles() {
        let font = Font(face: Fixtures.face(Fixtures.inter), size: 10)
        let plain = TextStyle(font: font), other = TextStyle(font: font, language: "tr")
        var text = StyledText("abcdef", style: plain)
        text.setStyle(other, in: 2 ..< 4)
        #expect(text.runs.map(\.range) == [0 ..< 2, 2 ..< 4, 4 ..< 6] && text.runs.map(\.style) == [plain, other, plain])
        text.setStyle(other, in: 0 ..< 3)
        #expect(text.runs.map(\.range) == [0 ..< 4, 4 ..< 6])
        text.setStyle(plain, in: 3 ..< 3)
        #expect(text.runs.count == 2)
        text.setStyle(plain, in: 0 ..< 6)
        #expect(text.runs.map(\.range) == [0 ..< 6] && text == StyledText("abcdef", style: plain))
    }
}
#endif
