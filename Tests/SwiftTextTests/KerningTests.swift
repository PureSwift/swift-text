#if Shaping && canImport(CoreText)
import CoreText
import Foundation
import Testing
@testable import SwiftText

@Suite struct KerningTests {

    /// Pairs that a `kerx` table kerns by the classes of their glyphs, as Core Text kerns them. The other fonts have such a table too,
    /// or kern otherwise, and stay as they are.
    @Test(arguments: ["Helvetica-Light", "Helvetica-LightOblique", "TamilMN", "Helvetica", "HelveticaNeue"],
          ["Yes.", "ffl", "AVATAR To fi ffl Yes. 1,234", "Wo Ye r. f, P.", "Ye"])
    func byClassesAsCoreText(name: String, text: String) throws {
        let font = CTFontCreateWithName(name as CFString, 100, nil)
        guard CTFontCopyPostScriptName(font) as String == name, let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL else { return }
        let face = try #require((0 ..< 40).lazy.compactMap { try? FontFace(path: url.path, index: $0) }.first { $0.tables.postScriptName == name })
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, [kCTFontAttributeName: font] as CFDictionary))
        let styled = StyledText(text, style: TextStyle(font: Font(face: face, size: 100)))
        let ours = Typesetter(styled, shaper: TextShaper(fallback: FallbackList([]))).line(styled.units.indices)
        let glyphs = ours.runs.flatMap { placed in
            zip(placed.run.glyphs, placed.run.positions).map { PlacedGlyph(font: name, id: $0.id, stringIndex: $0.stringIndex, x: placed.x + $1.x, y: $1.y) }
        }
        CoreTextTests.compare(ShapedLine(glyphs: glyphs, width: ours.width), CoreTextLine.describe(line), "\(name) \(text)")
    }

    /// Where kerning is turned off, nothing is added to what HarfBuzz gives.
    @Test func noneWhereTurnedOff() throws {
        let name = "Helvetica-Light", font = CTFontCreateWithName(name as CFString, 100, nil)
        guard CTFontCopyPostScriptName(font) as String == name, let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL else { return }
        let face = try #require((0 ..< 40).lazy.compactMap { try? FontFace(path: url.path, index: $0) }.first { $0.tables.postScriptName == name })
        func width(_ text: String, _ features: [FontFeature]) -> Double {
            let styled = StyledText(text, style: TextStyle(font: Font(face: face, size: 100), features: features))
            return Typesetter(styled, shaper: TextShaper(fallback: FallbackList([]))).line(styled.units.indices).width
        }
        let off = [FontFeature("kern", 0)]
        #expect(width("Ye", off) == width("Y", off) + width("e", off))
        #expect(width("Ye", []) < width("Y", []) + width("e", []))
    }
}
#endif
