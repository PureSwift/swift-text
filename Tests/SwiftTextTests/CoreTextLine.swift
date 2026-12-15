#if canImport(CoreText)
import CoreText
import Foundation
import SwiftText

/// Core Text's answers, from the same font files.
enum CoreTextLine {

    private static func descriptor(_ name: String) -> CTFontDescriptor {
        let url = URL(fileURLWithPath: Fixtures.path(name)) as CFURL
        return (CTFontManagerCreateFontDescriptorsFromURL(url) as! [CTFontDescriptor])[0]
    }

    static func font(_ name: String, features: [String: Int] = [:], size: Double = ShapingCase.size) -> CTFont {
        var attributes: [CFString: Any] = [kCTFontCascadeListAttribute: Fixtures.all.map(descriptor)]
        if !features.isEmpty {
            attributes[kCTFontFeatureSettingsAttribute] = features.map { tag, value in
                [kCTFontOpenTypeFeatureTag: tag, kCTFontOpenTypeFeatureValue: value] as [CFString: Any]
            }
        }
        let copy = CTFontDescriptorCreateCopyWithAttributes(descriptor(name), attributes as CFDictionary)
        return CTFontCreateWithFontDescriptor(copy, size, nil)
    }

    static func shape(_ shapingCase: ShapingCase) -> ShapedLine {
        let attributes = [kCTFontAttributeName: font(shapingCase.font, features: shapingCase.features)] as CFDictionary
        let string = CFAttributedStringCreate(nil, shapingCase.text as CFString, attributes)!
        let line = CTLineCreateWithAttributedString(string)
        let names = Dictionary(uniqueKeysWithValues: Fixtures.all.map { (CTFontCopyPostScriptName(font($0)) as String, $0) })
        var glyphs: [PlacedGlyph] = []
        var tabs = 0.0
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let count = CTRunGetGlyphCount(run)
            let all = CFRange(location: 0, length: 0)
            var ids = [CGGlyph](repeating: 0, count: count)
            var indices = [CFIndex](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var advances = [CGSize](repeating: .zero, count: count)
            CTRunGetGlyphs(run, all, &ids)
            CTRunGetStringIndices(run, all, &indices)
            CTRunGetPositions(run, all, &positions)
            CTRunGetAdvances(run, all, &advances)
            let runFont = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            let name = CTFontCopyPostScriptName(runFont) as String
            for index in 0 ..< count {
                glyphs.append(PlacedGlyph(font: names[name] ?? name, id: UInt32(ids[index]), stringIndex: indices[index],
                                          x: positions[index].x - tabs, y: positions[index].y))
                // Core Text widens a tab to its stop here, which layout does later.
                if Array(shapingCase.text.utf16)[indices[index]] == 0x09 { tabs += advances[index].width }
            }
        }
        return ShapedLine(glyphs: glyphs, width: CTLineGetTypographicBounds(line, nil, nil, nil) - tabs)
    }
}
#endif
