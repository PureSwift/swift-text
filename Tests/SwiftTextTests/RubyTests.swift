#if Shaping
import Testing
@testable import SwiftText

@Suite struct RubyTests {

    private static func line(_ text: String, size: Double = 10) -> TextLine {
        AttributedText(text, attributes: .init(font: Font(face: Fixtures.face(Fixtures.inter), size: size)), shaper: Fixtures.shaper).line()
    }

    /// The room for ruby 40 wider than two characters of 20 points that have others on both sides, which it goes 5 over.
    private static func room(_ alignment: Ruby.Alignment, _ overhang: Ruby.Overhang = .both, hasPrevious: Bool = true, hasNext: Bool = true) -> RubyRoom {
        let line = line("abcdefgh")
        return RubyRoom(Ruby(alignment: alignment, overhang: overhang, texts: [.before: line]), width: line.width - 40, characters: 2, size: 20,
                        isVertical: false, hasPrevious: hasPrevious, hasNext: hasNext)
    }

    private static func isNear(_ room: RubyRoom, _ expected: [Double]) -> Bool {
        zip([room.leading, room.gap, room.trailing, room.overhang], expected).allSatisfy { abs($0 - $1) < 1e-9 }
    }

    @Test(arguments: [
        (.automatic, [7.5, 15, 7.5, 5]), (.start, [0, 0, 35, 0]), (.center, [15, 0, 15, 5]), (.end, [35, 0, 0, 5]),
        (.justified, [0, 30, 0, 5]), (.spaced, [7.5, 15, 7.5, 5]),
    ] as [(Ruby.Alignment, [Double])])
    func roomByAlignment(alignment: Ruby.Alignment, expected: [Double]) {
        let room = Self.room(alignment)
        #expect(Self.isNear(room, expected), "\(room)")
    }

    @Test func roomWithoutNeighbors() {
        let last = Self.room(.automatic, hasNext: false)
        #expect(Self.isNear(Self.room(.center, .none), [20, 0, 20, 0]))
        #expect(Self.isNear(Self.room(.center, hasPrevious: false), [20, 0, 15, 0]))
        #expect(Self.isNear(last, [17.5, 17.5, 0, 5]))
        #expect(abs(last.width(characters: 2) + last.overhang - 40) < 1e-9)
    }

    @Test func narrowRubyNeedsNoRoom() {
        let line = Self.line("ab")
        let ruby = Ruby(alignment: .center, texts: [.before: line]), column = Ruby(alignment: .center, texts: [.column: line])
        func room(_ ruby: Ruby, _ width: Double, isVertical: Bool) -> RubyRoom {
            RubyRoom(ruby, width: width, characters: 2, size: 20, isVertical: isVertical, hasPrevious: true, hasNext: true)
        }
        #expect(room(ruby, line.width + 1, isVertical: false) == RubyRoom())
        // A column is beside text that runs across, and above text that runs down.
        let across = room(column, 100, isVertical: false)
        #expect(across.column == line.metrics.ascent + line.metrics.descent && across.last == across.column)
        #expect(room(column, 100, isVertical: true) == RubyRoom())
    }

    @Test func charactersOfUnits() {
        let starts = CharacterStarts(Array("a😀e\u{301}b".utf16))
        #expect((0 ..< 7).map { starts[$0] } == [0, 1, 1, 3, 3, 5, 6])
    }
}
#endif
