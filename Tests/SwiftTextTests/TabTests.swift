#if Shaping
#if canImport(CoreText)
import CoreText
import Foundation
import Testing
@testable import SwiftText

/// Tabs before stops that aren't in order, stops at a side of the line, and tabs in paragraphs that run right to left, against Core Text's.
@Suite struct TabTests {

    /// A stop as Core Text numbers its alignment: left, right, center, justified, natural.
    typealias Stop = (position: Double, alignment: Int)

    /// Compares the lines of a text at two widths, and the whole text as one line.
    private func compare(_ text: String, _ stops: [Stop], isRightToLeft: Bool, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let name = "Menlo-Regular", font = CTFontCreateWithName(name as CFString, 10, nil)
        guard CTFontCopyPostScriptName(font) as String == name, let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL,
              let face = (0 ..< 10).lazy.compactMap({ try? FontFace(path: url.path, index: $0) }).first(where: { $0.tables.postScriptName == name }) else { return }

        var style = TextStyle(font: Font(face: face, size: 10))
        style.tabs = TabStops(stops.map { TabStop(at: $0.position, alignment: [.left, .right, .center][safe: $0.alignment] ?? .start) }, interval: 28)
        let ours = Typesetter(StyledText(text, style: style), direction: isRightToLeft ? .rightToLeft : .leftToRight, shaper: TextShaper(fallback: FallbackList([])))

        let tabs = stops.map { CTTextTabCreate(CTTextAlignment(rawValue: UInt8($0.alignment))!, $0.position, nil) } as CFArray
        var direction = isRightToLeft ? CTWritingDirection.rightToLeft : .leftToRight, interval: CGFloat = 28
        let paragraph = withUnsafePointer(to: tabs) { tabs in
            withUnsafePointer(to: &direction) { direction in
                withUnsafePointer(to: &interval) { interval in
                    CTParagraphStyleCreate([
                        CTParagraphStyleSetting(spec: .tabStops, valueSize: MemoryLayout<CFArray>.size, value: tabs),
                        CTParagraphStyleSetting(spec: .baseWritingDirection, valueSize: MemoryLayout<CTWritingDirection>.size, value: direction),
                        CTParagraphStyleSetting(spec: .defaultTabInterval, valueSize: MemoryLayout<CGFloat>.size, value: interval),
                    ], 3)
                }
            }
        }
        let string = CFAttributedStringCreate(nil, text as CFString, [kCTFontAttributeName: font, kCTParagraphStyleAttributeName: paragraph] as CFDictionary)
        let theirs = CTTypesetterCreateWithAttributedString(string!), count = text.utf16.count
        let about = "\(text.debugDescription) \(stops) \(isRightToLeft ? "right to left" : "left to right")"

        func same(_ range: Range<Int>) {
            let line = ours.line(range)
            let glyphs = line.runs.flatMap { placed in
                zip(placed.run.glyphs, placed.run.positions).map { PlacedGlyph(font: name, id: $0.id, stringIndex: $0.stringIndex, x: placed.x + $1.x, y: $1.y) }
            }
            let their = CTTypesetterCreateLine(theirs, CFRange(location: range.lowerBound, length: range.count))
            CoreTextTests.compare(ShapedLine(glyphs: glyphs, width: line.width), CoreTextLine.describe(their), "\(about) \(range)")
            #expect(abs(line.trailingWhitespaceWidth - CTLineGetTrailingWhitespaceWidth(their)) < 0.01, "\(about) \(range)", sourceLocation: sourceLocation)
        }
        same(0 ..< count)
        for width in [60.0, 100] {
            var start = 0
            while start < count {
                let end = ours.lineBreak(from: start, width: width), their = start + CTTypesetterSuggestLineBreak(theirs, start, width)
                #expect(end == their, "\(about) from \(start) at \(width)", sourceLocation: sourceLocation)
                guard end == their else { break }
                same(start ..< end)
                start = end
            }
        }
    }

    /// Stops are tried in the order they are given, and those further apart are counted from the last.
    @Test(arguments: ["aa\tbb\tcc\tdd", "aaaaaa\tbb\tcc", "a\tb\tc\td\te\tf", "aaaa\tb\tc\td"])
    func stopsOutOfOrder(text: String) throws {
        for positions in [[60.0, 40], [40, 60], [60, 40, 80], [80, 20, 50], [50, 50], [90, 80, 20, 50, 40], [20, 90, 50, 40, 70], [50, 20], [20, 50, 30, 60, 45, 95]] {
            try compare(text, positions.map { ($0, 0) }, isRightToLeft: false)
        }
        try compare(text, [(60, 0), (40, 1)], isRightToLeft: false)
    }

    /// Left and right stops are at sides of the line whichever way the paragraph runs; natural and justified ones are where the text starts.
    @Test(arguments: [false, true], 0 ..< 5)
    func sides(isRightToLeft: Bool, alignment: Int) throws {
        for text in ["aa\tbbb\tcc", "\taa\tbb"] { try compare(text, [(50, alignment)], isRightToLeft: isRightToLeft) }
    }

    /// Of what is at the end of a line that runs right to left, only the spaces after the last tab are left of where it is drawn from.
    @Test(arguments: ["aa\t", "aa \t", "aa\t ", "aa  ", "aa\t\t", "aa\tb\t", "aa\t \t", "a \t\t "])
    func endsOfLinesToTheLeft(text: String) throws {
        for stops in [[(50.0, 1)], [(50.0, 0)], [(30.0, 0), (70.0, 0)]] { try compare(text, stops, isRightToLeft: true) }
    }

    /// Text too long to end at a left stop starts there in a paragraph that runs right to left.
    @Test func tooLongToEndAtAStop() throws {
        try compare("aa bb\tccccc", [(55, 0)], isRightToLeft: true)
        try compare("aa bb\tccccc", [(55, 1)], isRightToLeft: false)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
#endif
#endif
