import Foundation
import Testing
@testable import SwiftText

@Suite struct TypesetterTests {

    static func typesetter(_ string: String, font: String = Fixtures.inter, direction: WritingDirection = .natural,
                           words: Typesetter.WordFinder? = nil) -> Typesetter {
        Typesetter(StyledText(string, style: TextStyle(font: Font(face: Fixtures.face(font), size: 10))),
                   direction: direction, shaper: Fixtures.shaper, words: words)
    }

    static func strings(_ lines: [Line], of string: String) -> [String] {
        lines.map { String(decoding: Array(string.utf16)[$0.range], as: UTF16.self) }
    }

    @Test func breaksIntoLines() {
        let string = "one two\nthree\n\nfour"
        let typesetter = Self.typesetter(string)
        #expect(Self.strings(typesetter.lines(width: 1000), of: string) == ["one two\n", "three\n", "\n", "four"])
        #expect(Self.strings(typesetter.lines(width: 25), of: string) == ["one ", "two\n", "three\n", "\n", "four"])
        // Even where nothing fits, each line has a character and the text ends.
        for width in [-1, 0, 0.001] {
            #expect(Self.strings(typesetter.lines(width: width), of: string).joined() == string)
        }
        #expect(typesetter.lineBreak(from: string.utf16.count, width: 10) == string.utf16.count)
    }

    @Test func linesCoverAnyText() {
        // Unpaired surrogates too, which a UTF-16 string can hold.
        let texts = LineCase.all.map { Array($0.text.utf16) } + ShapingCase.all.map { Array($0.text.utf16) }
            + [[], [0xD800], [0x61, 0xDC00, 0x5D0], [0x5D0, 0xD83D]]
        for units in texts {
            let text = StyledText(utf16: units, style: TextStyle(font: Font(face: Fixtures.face(Fixtures.inter), size: 10)))
            let typesetter = Typesetter(text, shaper: Fixtures.shaper)
            for width in [0.0, 7, 20, 60, 1000] {
                var end = 0
                for line in typesetter.lines(width: width) {
                    #expect(line.range.lowerBound == end && !line.range.isEmpty)
                    let covered: [Int] = line.runs.flatMap { Array($0.run.range) }
                    #expect(covered.sorted() == Array(line.range))
                    #expect(line.carets.first?.index == line.range.lowerBound && line.carets.last?.index == line.range.upperBound)
                    for x in [-5, 0, line.width / 2, line.width + 5] {
                        #expect(line.range.contains(line.index(at: x)) || line.index(at: x) == line.range.upperBound)
                    }
                    end = line.range.upperBound
                }
                #expect(end == units.count)
            }
        }
    }

    @Test func emptyLine() {
        let line = Self.typesetter("").line(0 ..< 0)
        #expect(line.runs.isEmpty && line.width == 0 && line.index(at: 3) == 0)
        #expect(line.carets == [Line.Caret(index: 0, primary: 0, secondary: 0)])
    }

    @Test func directionOfParagraphs() {
        // "1" stays right of the word in a right-to-left line, and left of it otherwise.
        #expect(Self.typesetter("1 שלום").line(0 ..< 6).isRightToLeft)
        #expect(!Self.typesetter("1 שלום", direction: .leftToRight).line(0 ..< 6).isRightToLeft)
        #expect(Self.typesetter("1 שלום").line(0 ..< 6).runs.last?.run.range == 0 ..< 1)
        let mixed = Self.typesetter("a\nש\nb")
        #expect(mixed.lines(width: 100).map(\.isRightToLeft) == [false, true, false])
    }

    @Test func wordsOfScriptsWithoutSpaces() {
        // Two words, the second at 6. Found by a dictionary elsewhere.
        let string = "สวัสดีครับ"
        let width = 35.0
        let without = Self.typesetter(string, font: Fixtures.thai)
        let with = Self.typesetter(string, font: Fixtures.thai, words: { units in
            #expect(units == Array(string.utf16))
            return [0, 6]
        })
        #expect(without.line(0 ..< 6).width < width && without.line(0 ..< 10).width > width)
        #expect(with.lineBreak(from: 0, width: width) == 6)
        #expect(without.lineBreak(from: 0, width: width) == without.clusterBreak(from: 0, width: width))
    }

    @Test func setsFromSeveralThreads() async {
        let typesetter = Self.typesetter("The quick שלום brown -> fox 12 jumps")
        func layOut() -> [[PlacedRun]] { [5, 30, 60].flatMap { typesetter.lines(width: $0).map(\.runs) } }
        let expected = layOut()
        let results = await withTaskGroup(of: Bool.self) { group in
            for _ in 0 ..< 16 { group.addTask { layOut() == expected } }
            return await group.reduce(into: []) { $0.append($1) }
        }
        #expect(results.count == 16 && results.allSatisfy { $0 })
    }

    /// Prints how long a long text takes, when `SWIFT_TEXT_MEASURE` is set.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SWIFT_TEXT_MEASURE"] != nil))
    func speed() {
        let sentence = "The quick brown fox, jumps over (the) lazy dog. שלום עולם 123 and on. "
        for count in [100, 1000] {
            for (name, end) in [("one paragraph", ""), ("paragraphs", "\n")] {
                let string = String(repeating: sentence + end, count: count)
                let clock = ContinuousClock()
                var typesetter: Typesetter?, lines = 0
                let made = clock.measure { typesetter = Self.typesetter(string) }
                let broken = clock.measure { lines = typesetter!.lines(width: 300).count }
                print("\(string.utf16.count) units, \(name): shaped in \(made), \(lines) lines in \(broken)")
            }
        }
    }
}
