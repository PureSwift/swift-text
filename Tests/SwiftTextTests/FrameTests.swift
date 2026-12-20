#if Shaping
import Foundation
import Testing
@testable import SwiftText

@Suite struct FrameTests {

    static func typesetter(_ parts: [FrameCase.Part]) -> Typesetter {
        var runs: [StyleRun] = [], units: [UInt16] = []
        for (number, part) in parts.enumerated() {
            var style = TextStyle(font: Font(face: Fixtures.face(part.font), size: part.size))
            style.tag = number
            let start = units.count
            units += Array(part.text.utf16)
            runs.append(StyleRun(range: start ..< units.count, style: style))
        }
        return Typesetter(StyledText(utf16: units, runs: runs), shaper: Fixtures.shaper)
    }

    static func framesetter(_ parts: [FrameCase.Part]) -> Framesetter {
        let typesetter = typesetter(parts), styles = parts.map(\.style.paragraph)
        let runs = typesetter.text.runs
        return Framesetter(typesetter) { index in styles[runs.first { $0.range.contains(index) }!.style.tag] }
    }

    static func set(_ frameCase: FrameCase) -> SetFrame {
        let framesetter = framesetter(frameCase.parts)
        let progression: Framesetter.Progression = switch frameCase.progression {
        case .topToBottom: .topToBottom
        case .rightToLeft: .rightToLeft
        case .leftToRight: .leftToRight
        }
        let shape = FrameShape(frameCase.outline.outline, excluding: frameCase.exclusions.map(\.outline))
        let frame = framesetter.frame(frameCase.range, in: shape, progression: progression)
        var size: FrameCase.Corner?
        if frameCase.measuresSize {
            let corners = frameCase.outline.parts[0]
            let needed = framesetter.size(frameCase.range, width: corners[2].x - corners[0].x, progression: progression)
            size = FrameCase.Corner(x: needed.width, y: needed.height)
        }
        return SetFrame(range: frame.range, visibleRange: frame.visibleRange, lines: frame.lines.map {
            SetFrame.SetLine(range: $0.line.range, x: $0.origin.x, y: $0.origin.y, width: $0.line.width,
                             ascent: $0.metrics.ascent, descent: $0.metrics.descent)
        }, size: size)
    }

    static func compare(_ ours: SetFrame, _ theirs: SetFrame, _ frameCase: FrameCase) {
        let tolerance = 0.01
        func describe(_ frame: SetFrame) -> String {
            (["visible \(frame.visibleRange) of \(frame.range), size \(frame.size.map { "\($0.x) x \($0.y)" } ?? "-")"] + frame.lines.map {
                "\($0.range) at \($0.x), \($0.y), width \($0.width), \($0.ascent) above, \($0.descent) below"
            }).joined(separator: "\n")
        }
        let same = ours.range == theirs.range && ours.visibleRange == theirs.visibleRange && ours.lines.count == theirs.lines.count
            && zip(ours.lines, theirs.lines).allSatisfy {
                $0.range == $1.range && abs($0.x - $1.x) <= tolerance && abs($0.y - $1.y) <= tolerance
                    && (abs($0.width - $1.width) <= tolerance || !frameCase.comparesWidths)
                    && abs($0.ascent - $1.ascent) <= tolerance && abs($0.descent - $1.descent) <= tolerance
            }
            && abs((ours.size?.x ?? 0) - (theirs.size?.x ?? 0)) <= (frameCase.comparesWidths ? tolerance : .infinity)
            && abs((ours.size?.y ?? 0) - (theirs.size?.y ?? 0)) <= tolerance
        #expect(same, "\(frameCase.name)\nours: \(describe(ours))\nCore Text's: \(describe(theirs))")
    }

    @Test(arguments: FrameCase.all)
    func matchesSavedFrame(_ frameCase: FrameCase) throws {
        let answer = try #require(CoreTextTests.answers.frames.first { $0.frameCase == frameCase }, "No saved answer: save them again")
        Self.compare(Self.set(frameCase), answer.frame, frameCase)
    }

    #if canImport(CoreText)
    @Test(arguments: FrameCase.all)
    func matchesCoreTextFrame(_ frameCase: FrameCase) {
        Self.compare(Self.set(frameCase), CoreTextLine.set(frameCase), frameCase)
    }
    #endif

    @Test func truncatesWithAnEllipsis() throws {
        let text = "The quick brown fox jumps over the lazy dog"
        var style = ParagraphStyle()
        style.breaking = .truncated(.end)
        let framesetter = Framesetter(Self.typesetter([FrameCase.Part(text: text)]), style: style)
        let line = try #require(framesetter.frame(in: FrameShape(width: 150, height: 100)).lines.first?.line)
        #expect(line.range == 0 ..< text.utf16.count)
        #expect(line.runs.last?.isToken == true)
        #expect(line.width <= 150)
        // With all the room it needs, it isn't cut.
        #expect(framesetter.size().width > 300)
        #expect(framesetter.frame(in: FrameShape(width: 1000, height: 100)).lines[0].line.runs.allSatisfy { !$0.isToken })
    }

    /// Where Core Text's answers are no use, and these are its rules for other text the other way around.
    @Test func mirrorsIndentsInShapes() {
        let text = String(repeating: "שלום עולם ", count: 30)
        let columns = FrameCase.Outline.rectangles((0, 0, 150, 108), (200, 0, 200, 108)).outline
        func ends(indent: Double, tail: Double) -> [(left: Double, right: Double)] {
            var style = ParagraphStyle()
            style.indent = indent
            style.firstLineIndent = indent
            style.tailIndent = tail
            let typesetter = Self.typesetter([FrameCase.Part(text: text, font: Fixtures.hebrew)])
            return Framesetter(typesetter, style: style).frame(in: FrameShape(columns)).lines.prefix(2).map {
                ($0.origin.x, $0.origin.x + $0.line.width - $0.line.trailingWhitespaceWidth)
            }
        }
        let indented = ends(indent: 50, tail: 0)
        #expect(abs(indented[0].right - 350) < 0.01 && abs(indented[1].right - 150) < 0.01)
        let tailed = ends(indent: 0, tail: -40)
        #expect(tailed[1].left >= 40)
        let near = ends(indent: 0, tail: 190)
        #expect(near.allSatisfy { $0.left >= 210 })
    }

    @Test(arguments: [Framesetter.Progression.rightToLeft, .leftToRight])
    func fillsVerticalLinesFromTheTop(_ progression: Framesetter.Progression) {
        let columns = FrameCase.Outline.rectangles((0, 0, 100, 100), (0, 150, 100, 100)).outline
        let frame = Self.framesetter([FrameCase.Part(text: String(repeating: "aaa bb cccc ", count: 9))])
            .frame(in: FrameShape(columns), progression: progression)
        #expect(frame.lines.prefix(4).map(\.origin.y) == [250, 100, 250, 100])
    }

    /// Rows that go up, or aren't any height, still end.
    @Test(arguments: [(-100.0, 0.0), (0, 1e-9), (-24, 0)])
    func endsWhateverTheSpacing(_ spacing: Double, _ height: Double) {
        var style = ParagraphStyle()
        style.lineSpacing = spacing
        style.maximumLineHeight = height
        let framesetter = Framesetter(Self.typesetter([FrameCase.Part(text: "Incomprehensible")]), style: style)
        let slivers = FrameCase.Outline.rectangles((0, 0, 2, 100), (50, 0, 2, 100)).outline
        #expect(framesetter.frame(in: FrameShape(slivers)).visibleRange.isEmpty)
        #expect(framesetter.frame(in: FrameShape(width: 2, height: 100)).lines.count <= 16)
    }

    /// Nothing overlaps or leaves the shape, and no text is lost, whatever the shape.
    @Test func keepsLinesInsideAnyShape() {
        var random = SeededGenerator(seed: 5)
        let framesetter = Self.framesetter([FrameCase.Part(text: String(repeating: "aaa bb cccc d\n", count: 40))])
        for _ in 0 ..< 200 {
            let corners = (0 ..< Int.random(in: 3 ... 8, using: &random)).map { _ in
                Point(x: .random(in: 0 ... 400, using: &random), y: .random(in: 0 ... 300, using: &random))
            }
            let outline = FrameShape.Outline([.move(to: corners[0])] + corners.dropFirst().map { .line(to: $0) } + [.close],
                                             fillRule: Bool.random(using: &random) ? .evenOdd : .winding)
            let frame = framesetter.frame(in: FrameShape(outline))
            let left = corners.map(\.x).min()!, right = corners.map(\.x).max()!
            let height = corners.map(\.y).max()! - corners.map(\.y).min()!
            var end = 0
            for placed in frame.lines {
                #expect(placed.line.range.lowerBound == end)
                end = placed.line.range.upperBound
                #expect(placed.origin.x >= -0.001 && placed.origin.x + placed.line.width - placed.line.trailingWhitespaceWidth <= right - left + 0.001)
                #expect(placed.origin.y >= 0 && placed.origin.y <= height)
            }
            #expect(end == frame.visibleRange.upperBound)
        }
    }
}

struct SeededGenerator: RandomNumberGenerator {
    var seed: UInt64
    mutating func next() -> UInt64 {
        seed &+= 0x9E37_79B9_7F4A_7C15
        var value = seed
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

extension FrameCase {
    /// Core Text measures only rectangles.
    var measuresSize: Bool { comparesSize && exclusions.isEmpty && outline.parts.count == 1 && outline.isRectangle(outline.parts[0]) }
}

extension FrameCase.Outline {
    /// Whether corners are those of `rectangles(_:isWinding:width:)`.
    func isRectangle(_ corners: [FrameCase.Corner]) -> Bool {
        corners.count == 4 && corners[0].y == corners[1].y && corners[1].x == corners[2].x && corners[2].y == corners[3].y
            && corners[3].x == corners[0].x
    }

    var outline: FrameShape.Outline {
        FrameShape.Outline(elements, fillRule: isWinding ? .winding : .evenOdd, width: width)
    }
}

extension FrameCase.Style {
    var paragraph: ParagraphStyle {
        var style = ParagraphStyle()
        style.alignment = switch alignment {
        case .natural: .natural
        case .left: .left
        case .right: .right
        case .center: .center
        case .justified: .justified
        }
        style.breaking = switch breaking {
        case .words: .words
        case .characters: .characters
        case .clipped: .clipped
        case .truncatedStart: .truncated(.start)
        case .truncatedMiddle: .truncated(.middle)
        case .truncatedEnd: .truncated(.end)
        }
        style.firstLineIndent = firstLineIndent ?? 0
        style.indent = indent ?? 0
        style.tailIndent = tailIndent ?? 0
        style.lineHeightMultiple = multiple ?? 0
        style.minimumLineHeight = minimumHeight ?? 0
        style.maximumLineHeight = maximumHeight ?? 0
        style.lineSpacing = lineSpacing ?? 0
        style.minimumLineSpacing = minimumSpacing
        style.maximumLineSpacing = maximumSpacing
        style.spacing = spacing ?? 0
        style.spacingBefore = spacingBefore ?? 0
        return style
    }
}
#endif
