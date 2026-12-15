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
        return describe(CTLineCreateWithAttributedString(string), shapingCase.text)
    }

    static func describe(_ line: CTLine, _ text: String) -> ShapedLine {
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
            // Core Text marks the place of some characters that show nothing with a glyph of no font.
            for index in 0 ..< count where ids[index] != 0xFFFF {
                glyphs.append(PlacedGlyph(font: names[name] ?? name, id: UInt32(ids[index]), stringIndex: indices[index],
                                          x: positions[index].x - tabs, y: positions[index].y))
                // Core Text widens a tab to its stop here, which layout does later.
                if Array(text.utf16)[indices[index]] == 0x09 { tabs += advances[index].width }
            }
        }
        return ShapedLine(glyphs: glyphs, width: CTLineGetTypographicBounds(line, nil, nil, nil) - tabs)
    }

    // MARK: Lines

    private static func typesetter(_ text: String, font: CTFont, direction: CTWritingDirection) -> CTTypesetter {
        var direction = direction
        let style = withUnsafePointer(to: &direction) { pointer in
            CTParagraphStyleCreate([CTParagraphStyleSetting(spec: .baseWritingDirection,
                                                            valueSize: MemoryLayout<CTWritingDirection>.size, value: pointer)], 1)
        }
        let attributes = [kCTFontAttributeName: font, kCTParagraphStyleAttributeName: style] as CFDictionary
        return CTTypesetterCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes)!)
    }

    static func layOut(_ lineCase: LineCase) -> LaidOutText {
        let direction: CTWritingDirection = switch lineCase.direction {
        case .natural: .natural
        case .leftToRight: .leftToRight
        case .rightToLeft: .rightToLeft
        }
        let text = lineCase.text, count = text.utf16.count
        let typesetter = typesetter(text, font: font(lineCase.font), direction: direction)
        func breaks(_ width: Double, _ next: (CTTypesetter, CFIndex, Double) -> CFIndex) -> [Int] {
            var ends: [Int] = []
            while (ends.last ?? 0) < count { ends.append((ends.last ?? 0) + next(typesetter, ends.last ?? 0, width)) }
            return ends
        }
        let line = CTTypesetterCreateLine(typesetter, CFRange(location: 0, length: 0))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        let carets = (0 ... count).map { index in
            var secondary: CGFloat = 0
            let primary = CTLineGetOffsetForStringIndex(line, index, &secondary)
            return (primary, secondary)
        }
        let lineBreaks = LineCase.widths.map { breaks($0, CTTypesetterSuggestLineBreak) }
        return LaidOutText(
            line: describe(line, text),
            trailingWhitespaceWidth: CTLineGetTrailingWhitespaceWidth(line),
            carets: carets.map { Double($0.0) },
            secondaryCarets: carets.map { Double($0.1) },
            clicks: stride(from: 1, to: width, by: LineCase.step).map { CTLineGetStringIndexForPosition(line, CGPoint(x: $0, y: 0)) },
            breaks: lineBreaks,
            clusterBreaks: LineCase.widths.map { breaks($0, CTTypesetterSuggestClusterBreak) },
            lines: lineCase.lineRanges(lineBreaks).map { range in
                describe(CTTypesetterCreateLine(typesetter, CFRange(location: range.lowerBound, length: range.count)), text)
            }
        )
    }

    /// Where a line may break in a text. With "x " before it, there is always an earlier place to break,
    /// so that Core Text breaks at a given place only where it may.
    static func breaks(_ text: String) -> [Int] {
        let full = "x " + text, units = Array(full.utf16)
        let typesetter = typesetter(full, font: font(Fixtures.inter), direction: .natural)
        var breaks: [Int] = []
        var end = 0
        for character in full {
            end += character.utf16.count
            guard end > 2, end < units.count else { continue }
            var content = end
            while content > 2, Unicode.Scalar(units[content - 1])?.properties.isWhitespace == true { content -= 1 }
            let line = CTTypesetterCreateLine(typesetter, CFRange(location: 0, length: content))
            let width = CTLineGetTypographicBounds(line, nil, nil, nil)
            if CTTypesetterSuggestLineBreak(typesetter, 0, width + 0.5) == end { breaks.append(end - 2) }
        }
        return breaks
    }
}
#endif
