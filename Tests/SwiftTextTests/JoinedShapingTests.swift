#if Shaping
import Foundation
import Testing
@testable import SwiftText
#if canImport(CoreText)
import CoreText
#endif

/// Text in parts that are drawn apart, such as in two colors, but shaped as one.
@Suite struct JoinedShapingTests {

    /// A text whose parts end at the cuts, each with a tag of its own.
    private static func text(_ string: String, _ font: String, cuts: [Int], _ change: (Int, inout TextStyle) -> Void = { _, _ in }) -> StyledText {
        var runs: [StyleRun] = [], start = 0
        for (number, end) in (cuts + [string.utf16.count]).enumerated() {
            var style = TextStyle(font: Font(face: Fixtures.face(font), size: 20))
            style.tag = number
            change(number, &style)
            runs.append(StyleRun(range: start ..< end, style: style))
            start = end
        }
        return StyledText(utf16: Array(string.utf16), runs: runs)
    }

    private static func line(_ text: StyledText) -> Line {
        Typesetter(text, shaper: Fixtures.shaper).line(text.units.indices)
    }

    private static func ids(_ line: Line) -> [UInt32] { line.runs.flatMap { $0.run.glyphs.map(\.id) } }

    static let texts = [
        ("AVATo f, xV", Fixtures.inter), ("a-->b->c", Fixtures.inter), ("سلام بلا محمد", Fixtures.arabic), ("हिन्दी क्षि र्क", Fixtures.devanagari),
    ]

    @Test(arguments: texts) func partsAreShapedAsOne(_ string: String, _ font: String) {
        let whole = Self.line(Self.text(string, font, cuts: [])), count = string.utf16.count
        for cut in 1 ..< count {
            let line = Self.line(Self.text(string, font, cuts: [cut]))
            #expect(Self.ids(line) == Self.ids(whole) && abs(line.width - whole.width) < 1e-6, "cut at \(cut)")
            // The parts still cover the text, each in one style.
            let ranges = line.runs.map(\.run.range).sorted { $0.lowerBound < $1.lowerBound }
            #expect(ranges.first?.lowerBound == 0 && ranges.last?.upperBound == count && zip(ranges, ranges.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound })
            #expect(line.runs.allSatisfy { $0.run.style.tag == ($0.run.range.lowerBound < cut ? 0 : 1) })
        }
    }

    @Test func featuresAreOfTheirPart() {
        func width(_ kerned: [Bool]) -> Double {
            Self.line(Self.text("AVAV", Fixtures.inter, cuts: [2]) { number, style in if !kerned[number] { style.kerning = 0 } }).width
        }
        let all = width([true, true]), none = width([false, false])
        // Of three pairs one is of each part, and the one between them is kerned only if both are.
        #expect(all < none - 3 && abs(width([true, false]) - (none - (none - all) / 3)) < 0.1 && abs(width([false, true]) - width([true, false])) < 0.1)
    }

    @Test func groupsAreShapedApart() {
        func width(_ groups: [Int?]) -> Double { Self.line(Self.text("AV", Fixtures.inter, cuts: [1]) { $1.group = groups[$0] }).width }
        #expect(width([0, 0]) == width([5, 5]) && width([0, 0]) < width([0, 1]) - 1 && width([nil, nil]) == width([0, 1]))
    }

    @Test func caretsBetweenPartsAsWithinOne() {
        for (string, font) in Self.texts.prefix(1) {
            let whole = Self.line(Self.text(string, font, cuts: []))
            for cut in 1 ..< string.utf16.count {
                let line = Self.line(Self.text(string, font, cuts: [cut]))
                #expect(zip(line.carets, whole.carets).allSatisfy { $0.index == $1.index && abs($0.primary - $1.primary) < 1e-6 }, "cut at \(cut)")
            }
        }
    }

    @Test func linesEndBetweenParts() {
        // A line that ends inside a ligature of two parts has a letter of each on its side.
        let typesetter = Typesetter(Self.text("لا", Fixtures.arabic, cuts: [1]), shaper: Fixtures.shaper)
        #expect(typesetter.line(0 ..< 2).runs.flatMap(\.run.glyphs).count == 1)
        #expect(typesetter.line(0 ..< 1).runs.map(\.run.range) == [0 ..< 1] && typesetter.line(1 ..< 2).runs.map(\.run.range) == [1 ..< 2])
        #expect(typesetter.line(0 ..< 1).width > 0 && typesetter.line(1 ..< 2).width > 0)
    }

#if canImport(CoreText)
    private static func native(_ string: String, _ font: CTFont, cuts: [Int], _ attributes: (Int) -> [CFString: Any] = { _ in [:] }) -> CTLine {
        let text = NSMutableAttributedString(string: string, attributes: [.init(kCTFontAttributeName as String): font])
        var start = 0
        for (number, end) in (cuts + [string.utf16.count]).enumerated() {
            var own: [NSAttributedString.Key: Any] = [.init("part"): number]
            for (key, value) in attributes(number) { own[.init(key as String)] = value }
            text.addAttributes(own, range: NSRange(location: start, length: end - start))
            start = end
        }
        return CTLineCreateWithAttributedString(text)
    }

    /// Cut before each letter and in three, in parts of one look, without kerning, with kerning added and in other languages.
    @Test(arguments: texts.prefix(3)) func sameAsCoreText(_ string: String, _ font: String) {
        let count = string.utf16.count, native = CoreTextLine.font(font, size: 20)
        for cuts in (1 ..< count).map({ [$0] }) + (1 ..< count - 1).map({ [$0, $0 + 1] }) {
            for look in 0 ..< 4 {
                let ours = Self.line(Self.text(string, font, cuts: cuts) { number, style in
                    guard number == 1 else { return }
                    switch look {
                    case 1: style.kerning = 0
                    case 2 where font == Fixtures.inter: style.kerning = 3
                    case 3: style.language = "tr"
                    default: break
                    }
                })
                let theirs = CoreTextLine.describe(Self.native(string, native, cuts: cuts) { number in
                    guard number == 1 else { return [:] }
                    switch look {
                    case 1: return [kCTKernAttributeName: 0]
                    case 2 where font == Fixtures.inter: return [kCTKernAttributeName: 3]
                    case 3: return [kCTLanguageAttributeName: "tr"]
                    default: return [:]
                    }
                })
                #expect(Self.ids(ours) == theirs.glyphs.map(\.id) && abs(ours.width - theirs.width) < 0.01, "cut at \(cuts), look \(look): \(ours.width) \(theirs.width)")
            }
        }
    }

    /// Ligatures that a font could do without end at a part's end, and the letters left are still ligatures if they can be.
    @Test(arguments: ["Baskerville", "HoeflerText-Regular", "Palatino-Roman", "Zapfino"], ["office", "fifi", "affine flow"])
    func ligaturesAsCoreText(_ name: String, _ string: String) throws {
        let native = CTFontCreateWithName(name as CFString, 20, nil)
        guard CTFontCopyPostScriptName(native) as String == name, let url = CTFontCopyAttribute(native, kCTFontURLAttribute) as? URL else { return }
        let face = try #require((0 ..< 16).lazy.compactMap { try? FontFace(path: url.path, index: $0) }.first { $0.tables.postScriptName == name })
        for cut in 0 ..< string.utf16.count {
            let ours = Self.line(Self.text(string, Fixtures.inter, cuts: cut == 0 ? [] : [cut]) { $1.font = Font(face: face, size: 20) })
            let theirs = CoreTextLine.describe(Self.native(string, native, cuts: cut == 0 ? [] : [cut]))
            #expect(Self.ids(ours) == theirs.glyphs.map(\.id) && abs(ours.width - theirs.width) < 0.02, "cut at \(cut)")
        }
    }
#endif
}
#endif
