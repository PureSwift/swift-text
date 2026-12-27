#if Shaping
#if canImport(CoreText)
import CoreText
import Foundation
import Testing
@testable import SwiftText

/// Where lines end at spaces that don't fit, but for an accent or a joiner right after one.
@Suite struct BreakTests {

    private static let characters: [Unicode.Scalar] = ["a", " ", "\t", "\u{A0}", "\u{3000}", "\u{2003}", "\u{4E00}", "!", "(", "-", "\u{200B}", "\u{5D0}", "1", "\u{2060}", "\u{AD}"]

    @Test(arguments: characters, characters)
    func asCoreText(_ first: Unicode.Scalar, _ second: Unicode.Scalar) throws {
        let font = CTFontCreateWithName("Menlo-Regular" as CFString, 10, nil)
        guard CTFontCopyPostScriptName(font) as String == "Menlo-Regular", let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL,
              let face = (0 ..< 10).lazy.compactMap({ try? FontFace(path: url.path, index: $0) }).first(where: { $0.tables.postScriptName == "Menlo-Regular" }) else { return }
        // Others are of fonts that aren't given here, whose widths differ.
        for scalar in [first, second] where scalar.needsGlyph && !scalar.isControl && scalar != "\u{A0}" && face.glyph(for: scalar) == nil { return }
        for third in ["\u{200B}", "\u{2060}", "\u{AD}", "a", "!"] {
            let text = "xxxxxxxx yy\(first)\(second)\(third)zzzzz"
            let styled = StyledText(text, style: TextStyle(font: Font(face: face, size: 10)))
            let ours = Typesetter(styled, direction: .leftToRight, shaper: TextShaper(fallback: FallbackList([])))
            let theirs = CTTypesetterCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, [kCTFontAttributeName: font] as CFDictionary))
            for width in stride(from: 60.0, to: 112, by: 1) {
                #expect(ours.lineBreak(from: 0, width: width) == CTTypesetterSuggestLineBreak(theirs, 0, width), "\(text.unicodeScalars.map { String($0.value, radix: 16) }) \(width)")
            }
        }
    }
}
#endif
#endif
