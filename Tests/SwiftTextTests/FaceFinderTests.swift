#if Shaping
import Testing
@testable import SwiftText

/// Which fonts characters go to that a text's own font lacks.
@Suite struct FaceFinderTests {

    /// Has Arabic letters in the Arabic font, and all else in Inter, though the first has digits too.
    private struct Other: FontFallback {
        func face(for character: Character, insteadOf face: FontFace, language: String?) -> FontFace? {
            Fixtures.face(character.unicodeScalars.first!.value >= 0x600 ? Fixtures.arabic : Fixtures.inter)
        }
    }

    /// The font of each character of a text whose own font only has Thai letters and spaces.
    private func faces(_ string: String, changing second: (inout TextStyle) -> Void = { _ in }) -> String {
        var style = TextStyle(font: Font(face: Fixtures.face(Fixtures.thai), size: 10))
        var text = StyledText(string, style: style)
        second(&style)
        text.setStyle(style, in: 1 ..< text.units.count)
        let shaper = TextShaper(fallback: Other())
        let items = shaper.items(in: text, directions: DirectionalText(text.units, direction: .natural)).sorted { $0.range.lowerBound < $1.range.lowerBound }
        return items.map { item in
            let name = Fixtures.all.first { Fixtures.face($0) == item.face }!
            return String(repeating: name == Fixtures.arabic ? "A" : name == Fixtures.inter ? "I" : "T", count: item.range.count)
        }.joined()
    }

    @Test func fontsAreUsedAgain() {
        #expect(faces("12") == "II" && faces("\u{628}1") == "AA")
        // The one used first is asked first.
        #expect(faces("\u{628})1") == "AIA" && faces("1\u{628}2") == "IAI")
    }

    @Test func ownCharactersEndTheUse() {
        #expect(faces("\u{628} 1") == "ATI" && faces("\u{628}\u{E01}1") == "ATI")
    }

    @Test func stylesEndTheUse() {
        #expect(faces("\u{628}1") { $0.font.size = 12 } == "AI" && faces("\u{628}1") { $0.tag = 1 } == "AI")
        // Tracking is in the style of the characters that have it, but isn't a change of the text's.
        #expect(faces("\u{628}1") { $0.kerning = 2 } == "AA")
    }
}
#endif
