#if Shaping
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

    /// Embedded as with the characters that Unicode has for it, which these have beside the same text.
    @Test(arguments: ["abc def!", "ab (12) אב, cd", "12 34", "אב cd גד", "a, b.", "אב\ncd!\n12 גד"], [(false, false), (true, false), (false, true), (true, true)])
    func directionsOfParts(string: String, way: (isRightToLeft: Bool, isOverride: Bool)) {
        let units = Array(string.utf16), mark: UInt16 = way.isOverride ? way.isRightToLeft ? 0x202E : 0x202D : way.isRightToLeft ? 0x202B : 0x202A
        for range in [0 ..< units.count, 1 ..< units.count - 1, 2 ..< 4, 3 ..< 3] {
            let text = DirectionalText(units, direction: .natural, embeddings: [EmbeddedDirection(range: range, isRightToLeft: way.isRightToLeft, isOverride: way.isOverride)])
            var marked: [UInt16] = [], own: [Int] = []
            for index in units.indices {
                let isInside = range.contains(index) && units[index] != 0x0A
                if isInside, index == range.lowerBound || units[index - 1] == 0x0A { marked.append(mark) }
                own.append(marked.count)
                marked.append(units[index])
                if isInside, index + 1 == range.upperBound || units[index + 1] == 0x0A { marked.append(0x202C) }
            }
            let expected = DirectionalText(marked, direction: .natural)
            #expect(text.levels == own.map { expected.levels[$0] }, "\(range)")
            #expect(text.paragraphs.map(\.level) == DirectionalText(units, direction: .natural).paragraphs.map(\.level))
        }
    }

    @Test func directionsOfSeveralParts() {
        let units = Array("abcdef".utf16), text = DirectionalText(units, direction: .natural, embeddings: [
            EmbeddedDirection(range: 1 ..< 3, isRightToLeft: true, isOverride: true), EmbeddedDirection(range: 3 ..< 5, isRightToLeft: false, isOverride: true)])
        #expect(text.levels == [0, 1, 1, 2, 2, 0])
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

    @Test func cutsAndJustifiesAnyText() {
        let token = Self.typesetter("...").line(0 ..< 3)
        var texts = LineCase.all.map { ($0.font, Array($0.text.utf16)) } + ShapingCase.all.map { ($0.font, Array($0.text.utf16)) }
        texts += [[], [0xD800], [0x61, 0xDC00, 0x5D0], [0x5D0, 0xD83D], [0x09, 0x09, 0x0A]].map { (Fixtures.inter, $0) }
        for (font, units) in texts {
            var style = TextStyle(font: Font(face: Fixtures.face(font), size: 10))
            style.kerning = 1
            let typesetter = Typesetter(StyledText(utf16: units, style: style), shaper: Fixtures.shaper)
            let range = units.indices, whole = typesetter.line(range)
            for width in [-1.0, 0, 7, 20, 60, 1000] {
                for place in [Typesetter.Truncation.start, .middle, .end] {
                    guard let line = typesetter.truncatedLine(range, width: width, at: place, token: token) else {
                        #expect(width < token.width)
                        continue
                    }
                    // Cut in the middle, as in Core Text, spaces at the end count for neither half.
                    let spaces = whole.trailingWhitespaceWidth * (place == .middle ? 2 : 1)
                    #expect(line.range.upperBound <= range.upperBound && line.width <= max(width, 0) + spaces + 1e-3,
                            "\(String(decoding: units, as: UTF16.self).debugDescription) cut at the \(place) to \(width): \(line.width)")
                    #expect(line.runs.allSatisfy { placed in placed.run.glyphs.allSatisfy { placed.run.range.contains($0.stringIndex) } })
                    _ = (line.carets, line.caretEdges, line.index(at: 3))
                }
                #expect(typesetter.justifiedLine(range, width: width).runs.map(\.run.range) == whole.runs.map(\.run.range))
            }
        }
    }

    @Test func runsByTag() {
        let font = Font(face: Fixtures.face(Fixtures.inter), size: 10)
        let runs = [(0 ..< 2, 1), (2 ..< 2, 5), (2 ..< 3, 1), (3 ..< 4, 2)].map { range, tag in
            var style = TextStyle(font: font)
            style.tag = tag
            return StyleRun(range: range, style: style)
        }
        let line = Typesetter(StyledText(utf16: Array("abcd".utf16), runs: runs), shaper: Fixtures.shaper).line(0 ..< 4)
        #expect(line.runs.map(\.run.range) == [0 ..< 3, 3 ..< 4] && line.runs.map(\.run.style.tag) == [1, 2])
    }

    @Test func forcedLevel() {
        let text = StyledText("ab שלום", style: TextStyle(font: Font(face: Fixtures.face(Fixtures.inter), size: 10)))
        func order(_ level: UInt8) -> [Int] {
            Typesetter(text, level: level, shaper: Fixtures.shaper).line(0 ..< 7).runs.flatMap(\.run.glyphs).map(\.stringIndex)
        }
        #expect(order(0) == Array(0 ..< 7) && order(1) == (0 ..< 7).reversed())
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
        let labels = (0 ..< 10000).map { "Label number \($0)" }
        for pass in ["new", "again"] {
            var width = 0.0
            let time = ContinuousClock().measure {
                for label in labels { width += Self.typesetter(label).line(0 ..< label.utf16.count).width }
            }
            print("Labels of about 17 units, \(pass): \(time / labels.count) each")
        }
    }
}
#endif
