#if Shaping
#if canImport(CoreText)
import CoreText
import Foundation
import Testing
@testable import SwiftText

/// Tabs, line ends and other controls between letters.
@Suite struct ControlTests {

    private static let fonts = ["Helvetica", "Times-Roman", "ArialMT", "TimesNewRomanPSMT", "HelveticaNeue", "Didot", "PingFangSC-Regular", "Futura-Medium"]

    /// Those that end lines and set tabs are drawn by the font's own glyphs or as spaces. Others are left out.
    @Test(arguments: fonts, ["\t", "\n", "\u{B}", "\u{C}", "\r", "\u{85}", "\u{2028}", "\u{2029}", "\u{1}", "\u{8}", "\u{1D}", "\u{7F}", "\u{86}", "\u{A0}"] as [Unicode.Scalar])
    func asCoreText(name: String, control: Unicode.Scalar) throws {
        let font = CTFontCreateWithName(name as CFString, 100, nil)
        guard CTFontCopyPostScriptName(font) as String == name, let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL else { return }
        guard let index = (0 ..< 100).first(where: { (try? FontFace(path: url.path, index: $0))?.tables.name(6)?.string == name }) else { return }
        let face = try FontFace(path: url.path, index: index), shaper = TextShaper(fallback: FallbackList([]))
        for letters in [("A", "V"), ("T", "T"), ("H", "o"), ("", "")] {
            let text = "\(letters.0)\(control)\(letters.1)"
            let theirs = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, [kCTFontAttributeName: font] as CFDictionary))
            let styled = StyledText(text, style: TextStyle(font: Font(face: face, size: 100)))
            let ours = Typesetter(styled, shaper: shaper).line(styled.units.indices)
            let glyphs = ours.runs.flatMap { placed in
                zip(placed.run.glyphs, placed.run.positions).map { PlacedGlyph(font: name, id: $0.id, stringIndex: $0.stringIndex, x: placed.x + $1.x, y: $1.y) }
            }
            CoreTextTests.compare(ShapedLine(glyphs: glyphs, width: ours.width), CoreTextLine.describe(theirs), "\(name) \(text.unicodeScalars.map(\.value))")
        }
    }
}
#endif
#endif
