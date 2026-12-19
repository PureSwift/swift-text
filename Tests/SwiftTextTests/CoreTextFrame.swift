#if Shaping
#if canImport(CoreText)
import CoreText
import Foundation

extension CoreTextLine {

    /// A frame as Core Text sets it.
    static func set(_ frameCase: FrameCase) -> SetFrame {
        let string = NSMutableAttributedString()
        for part in frameCase.parts {
            string.append(NSAttributedString(string: part.text, attributes: [
                kCTFontAttributeName as NSAttributedString.Key: font(part.font, size: part.size),
                kCTParagraphStyleAttributeName as NSAttributedString.Key: style(part.style),
            ]))
        }
        let framesetter = CTFramesetterCreateWithAttributedString(string)
        var attributes: [CFString: Any] = [:]
        switch frameCase.progression {
        case .topToBottom: break
        case .rightToLeft: attributes[kCTFrameProgressionAttributeName] = CTFrameProgression.rightToLeft.rawValue
        case .leftToRight: attributes[kCTFrameProgressionAttributeName] = CTFrameProgression.leftToRight.rawValue
        }
        func describe(_ outline: FrameCase.Outline) -> [CFString: Any] {
            var attributes: [CFString: Any] = [:]
            if outline.isWinding { attributes[kCTFramePathFillRuleAttributeName] = CTFramePathFillRule.windingNumber.rawValue }
            if outline.width > 0 { attributes[kCTFramePathWidthAttributeName] = outline.width }
            return attributes
        }
        attributes.merge(describe(frameCase.outline)) { $1 }
        if !frameCase.exclusions.isEmpty {
            attributes[kCTFrameClippingPathsAttributeName] = frameCase.exclusions.map { outline in
                describe(outline).merging([kCTFramePathClippingPathAttributeName: path(outline)]) { $1 }
            }
        }
        let range = frameCase.range.map { CFRange(location: $0.lowerBound, length: $0.count) } ?? CFRange(location: 0, length: 0)
        let frame = CTFramesetterCreateFrame(framesetter, range, path(frameCase.outline), attributes as CFDictionary)
        let lines = CTFrameGetLines(frame) as! [CTLine]
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

        var size: FrameCase.Corner?
        if frameCase.measuresSize {
            let corners = frameCase.outline.parts[0]
            let needed = CTFramesetterSuggestFrameSizeWithConstraints(
                framesetter, range, attributes as CFDictionary,
                CGSize(width: corners[2].x - corners[0].x, height: .greatestFiniteMagnitude), nil)
            size = FrameCase.Corner(x: needed.width, y: needed.height)
        }
        return SetFrame(
            range: Range(CTFrameGetStringRange(frame)), visibleRange: Range(CTFrameGetVisibleStringRange(frame)),
            lines: zip(lines, origins).map { line, origin in
                var ascent: CGFloat = 0, descent: CGFloat = 0
                let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
                return SetFrame.SetLine(range: Range(CTLineGetStringRange(line)), x: origin.x, y: origin.y, width: width,
                                        ascent: ascent, descent: descent)
            }, size: size)
    }

    private static func path(_ outline: FrameCase.Outline) -> CGPath {
        if let ellipse = outline.ellipse {
            return CGPath(ellipseIn: CGRect(x: ellipse[0].x, y: ellipse[0].y, width: ellipse[1].x - ellipse[0].x,
                                            height: ellipse[1].y - ellipse[0].y), transform: nil)
        }
        let path = CGMutablePath()
        if let curve = outline.curve {
            let points = curve.map { CGPoint(x: $0.x, y: $0.y) }
            path.move(to: points[0])
            if points.count == 3 { path.addQuadCurve(to: points[2], control: points[1]) }
            else { path.addCurve(to: points[3], control1: points[1], control2: points[2]) }
            path.closeSubpath()
        }
        for corners in outline.parts {
            if outline.isRectangle(corners) {
                // Core Text knows a rectangle only by how it was made.
                path.addRect(CGRect(x: corners[0].x, y: corners[0].y, width: corners[2].x - corners[0].x, height: corners[2].y - corners[0].y))
                continue
            }
            path.addLines(between: corners.map { CGPoint(x: $0.x, y: $0.y) })
            path.closeSubpath()
        }
        return path
    }

    private static func style(_ style: FrameCase.Style) -> CTParagraphStyle {
        var settings: [CTParagraphStyleSetting] = [], values: [UnsafeMutableRawPointer] = []
        defer { values.forEach { $0.deallocate() } }
        func add<Value>(_ specifier: CTParagraphStyleSpecifier, _ value: Value) {
            let pointer = UnsafeMutablePointer<Value>.allocate(capacity: 1)
            pointer.initialize(to: value)
            values.append(UnsafeMutableRawPointer(pointer))
            settings.append(CTParagraphStyleSetting(spec: specifier, valueSize: MemoryLayout<Value>.size, value: pointer))
        }
        let alignment: CTTextAlignment = switch style.alignment {
        case .natural: .natural
        case .left: .left
        case .right: .right
        case .center: .center
        case .justified: .justified
        }
        let breaking: CTLineBreakMode = switch style.breaking {
        case .words: .byWordWrapping
        case .characters: .byCharWrapping
        case .clipped: .byClipping
        case .truncatedStart: .byTruncatingHead
        case .truncatedMiddle: .byTruncatingMiddle
        case .truncatedEnd: .byTruncatingTail
        }
        add(.alignment, alignment)
        add(.lineBreakMode, breaking)
        for (specifier, value) in [
            (.firstLineHeadIndent, style.firstLineIndent), (.headIndent, style.indent), (.tailIndent, style.tailIndent),
            (.lineHeightMultiple, style.multiple), (.minimumLineHeight, style.minimumHeight), (.maximumLineHeight, style.maximumHeight),
            (.lineSpacingAdjustment, style.lineSpacing), (.minimumLineSpacing, style.minimumSpacing),
            (.maximumLineSpacing, style.maximumSpacing), (.paragraphSpacing, style.spacing), (.paragraphSpacingBefore, style.spacingBefore),
        ] as [(CTParagraphStyleSpecifier, Double?)] {
            if let value { add(specifier, CGFloat(value)) }
        }
        return CTParagraphStyleCreate(settings, settings.count)
    }
}

extension Range<Int> {
    init(_ range: CFRange) { self = range.location ..< range.location + range.length }
}
#endif
#endif
