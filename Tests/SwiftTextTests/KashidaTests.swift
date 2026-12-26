#if Shaping
import Testing
@testable import SwiftText

@Suite struct KashidaTests {

    @Test func lettersJoinAsUnicodeSays() {
        // Beh joins both sides, alef only the letter before it, and hamza none.
        #expect(ArabicJoining.joins("\u{628}", "\u{627}") && !ArabicJoining.joins("\u{627}", "\u{628}"))
        #expect(!ArabicJoining.joins("\u{628}", "\u{621}") && !ArabicJoining.joins("\u{621}", "\u{628}"))
        #expect(!ArabicJoining.joins("a", "\u{628}") && !ArabicJoining.joins("\u{628}", "a"))
        #expect(ArabicJoining.joins("\u{640}", "\u{200D}"))
    }

    private static func places(_ weights: [Double], priorities: [Int], rest: [Bool]) -> [Stretch] {
        weights.indices.map { Stretch(run: 0, glyph: $0, weight: weights[$0], takesRest: rest[$0], priority: priorities[$0]) }
    }

    @Test func roomIsShared() {
        let places = Self.places([2, 6, 4], priorities: [0, 0, 1], rest: [false, false, false])
        #expect(Stretch.share(4, among: places) == [1, 3, 0])
        #expect(Stretch.share(10, among: places) == [2, 6, 2])
        // What none has room for goes to the first.
        #expect(Stretch.share(20, among: places) == [4, 12, 4])
        #expect(Stretch.share(20, among: Self.places([2, 6, 4], priorities: [0, 0, 1], rest: [false, true, false])) == [2, 18, 0])
        #expect(Stretch.share(5, among: []) == [])
    }

    /// A joined word that is made wider is as wide as asked, and has no gaps between its letters.
    @Test func joinedLinesHaveNoGaps() throws {
        let face = Fixtures.face(Fixtures.arabic), tatweel = try #require(face.glyph(for: "\u{640}"))
        let text = StyledText("\u{633}\u{644}\u{627}\u{645}", style: TextStyle(font: Font(face: face, size: 100)))
        let line = Typesetter(text, shaper: Fixtures.shaper).justifiedLine(0 ..< 4, width: 600)
        #expect(abs(line.width - 600) < 1e-6)
        let glyphs = line.runs.flatMap(\.run.glyphs), fillers = glyphs.filter(\.isFiller)
        #expect(!fillers.isEmpty && fillers.allSatisfy { $0.id == tatweel && $0.advance <= Font(face: face, size: 100).advance(of: tatweel) + 1e-6 })
        #expect(glyphs.filter { !$0.isFiller }.allSatisfy { $0.addedRoom == 0 })
    }
}
#endif
