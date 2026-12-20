#if Shaping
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
        return describe(CTLineCreateWithAttributedString(string))
    }

    static func describe(_ line: CTLine) -> ShapedLine {
        let names = Dictionary(uniqueKeysWithValues: Fixtures.all.map { (CTFontCopyPostScriptName(font($0)) as String, $0) })
        var glyphs: [PlacedGlyph] = []
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let count = CTRunGetGlyphCount(run)
            let all = CFRange(location: 0, length: 0)
            var ids = [CGGlyph](repeating: 0, count: count)
            var indices = [CFIndex](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, all, &ids)
            CTRunGetStringIndices(run, all, &indices)
            CTRunGetPositions(run, all, &positions)
            let runFont = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            let name = CTFontCopyPostScriptName(runFont) as String
            // Core Text marks the place of some characters that show nothing with a glyph of no font.
            for index in 0 ..< count where ids[index] != 0xFFFF {
                glyphs.append(PlacedGlyph(font: names[name] ?? name, id: UInt32(ids[index]), stringIndex: indices[index],
                                          x: positions[index].x, y: positions[index].y))
            }
        }
        return ShapedLine(glyphs: glyphs, width: CTLineGetTypographicBounds(line, nil, nil, nil))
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
            line: describe(line),
            trailingWhitespaceWidth: CTLineGetTrailingWhitespaceWidth(line),
            carets: carets.map { Double($0.0) },
            secondaryCarets: carets.map { Double($0.1) },
            clicks: stride(from: 1, to: width, by: LineCase.step).map { CTLineGetStringIndexForPosition(line, CGPoint(x: $0, y: 0)) },
            breaks: lineBreaks,
            clusterBreaks: LineCase.widths.map { breaks($0, CTTypesetterSuggestClusterBreak) },
            lines: lineCase.lineRanges(lineBreaks).map { range in
                describe(CTTypesetterCreateLine(typesetter, CFRange(location: range.lowerBound, length: range.count)))
            }
        )
    }

    // MARK: Settings

    static func set(_ settingCase: SettingCase) -> SetText {
        let font = font(settingCase.font), text = settingCase.text
        var attributes: [CFString: Any] = [kCTFontAttributeName: font]
        if let kerning = settingCase.kerning { attributes[kCTKernAttributeName] = kerning as CFNumber }
        if let stops = settingCase.stops {
            let tabs = stops.map { stop in
                let alignment: CTTextAlignment = switch stop.alignment {
                case .start: .left
                case .center: .center
                case .end: .right
                }
                let options = stop.terminators.isEmpty ? nil : [
                    kCTTabColumnTerminatorsAttributeName: CFCharacterSetCreateWithCharactersInString(nil, stop.terminators as CFString)!
                ] as CFDictionary
                return CTTextTabCreate(alignment, stop.position, options)
            } as CFArray
            let interval = CGFloat(settingCase.interval ?? 0)
            attributes[kCTParagraphStyleAttributeName] = withUnsafePointer(to: tabs) { tabs in
                withUnsafePointer(to: interval) { interval in
                    CTParagraphStyleCreate([
                        CTParagraphStyleSetting(spec: .tabStops, valueSize: MemoryLayout<CFArray>.size, value: tabs),
                        CTParagraphStyleSetting(spec: .defaultTabInterval, valueSize: MemoryLayout<CGFloat>.size, value: interval),
                    ], 2)
                }
            }
        }
        let string = NSMutableAttributedString(string: text, attributes: attributes as! [NSAttributedString.Key: Any])
        if let boxed = settingCase.boxed {
            var callbacks = CTRunDelegateCallbacks(version: kCTRunDelegateVersion1, dealloc: { _ in },
                                                   getAscent: { _ in CGFloat(SettingCase.box.ascent) },
                                                   getDescent: { _ in CGFloat(SettingCase.box.descent) },
                                                   getWidth: { _ in CGFloat(SettingCase.box.width) })
            string.addAttribute(kCTRunDelegateAttributeName as NSAttributedString.Key, value: CTRunDelegateCreate(&callbacks, nil)!,
                                range: NSRange(boxed))
        }
        let options = settingCase.level.map { [kCTTypesetterOptionForcedEmbeddingLevel: $0 as CFNumber] as CFDictionary }
        let typesetter = CTTypesetterCreateWithAttributedStringAndOptions(string, options)!
        let all = CFRange(location: 0, length: 0), offset = settingCase.offset
        let line = CTTypesetterCreateLineWithOffset(typesetter, all, offset)
        let token = CTLineCreateWithAttributedString(NSAttributedString(
            string: SettingCase.token, attributes: [kCTFontAttributeName as NSAttributedString.Key: font]))
        var ascent: CGFloat = 0, descent: CGFloat = 0
        _ = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        var carets: [SetText.Caret] = []
        CTLineEnumerateCaretOffsets(line) { x, index, isLeading, _ in
            carets.append(SetText.Caret(x: x, index: index, isLeading: isLeading))
        }
        return SetText(
            line: describe(line).withoutGlyphs(in: settingCase.boxed),
            ascent: ascent, descent: descent, trailingWhitespaceWidth: CTLineGetTrailingWhitespaceWidth(line),
            carets: carets,
            breaks: SettingCase.widths.map { width in
                var ends: [Int] = []
                while (ends.last ?? 0) < text.utf16.count {
                    let start = ends.last ?? 0
                    ends.append(start + CTTypesetterSuggestLineBreakWithOffset(typesetter, start, width, offset))
                }
                return ends
            },
            truncated: settingCase.truncated.map { truncated in
                let type: CTLineTruncationType = switch truncated.at {
                case .start: .start
                case .middle: .middle
                case .end: .end
                }
                return CTLineCreateTruncatedLine(line, truncated.width, type, token).map(describe)
            },
            justified: settingCase.justified.map { describe(CTLineCreateJustifiedLine(line, $0.factor, $0.width)!) }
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
#endif
