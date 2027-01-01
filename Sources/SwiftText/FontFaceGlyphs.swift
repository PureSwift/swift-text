#if Shaping
import HarfBuzzSwift
import SwiftTextFont

/// What was found out about a face's glyphs.
struct KnownGlyphs: Sendable {
    var characters: [ClosedRange<UInt32>]?
    /// Whether characters without a glyph of their own can be drawn another way.
    var covered: [Unicode.Scalar: Bool] = [:]
    /// The first glyph of each name.
    var names: [String: UInt32]?
    var bounds: [UInt32: GlyphBounds?] = [:]
    /// How far glyphs move the pen, in units: those of 256 glyphs together, once one of them was asked for.
    var advances: [[Double]] = []
    /// The part of a unit that each glyph's advance has besides a whole number of them, in a variable font; not a number
    /// for one that wasn't asked for yet.
    var remainders: [Double] = []
    /// The first character each glyph is for.
    var firstCharacters: [UInt32: UInt32]?
    /// How its glyphs are drawn in colors, if it was looked for.
    var colors: ColorGlyphs??
}

extension FontFace {

    func table(_ tag: String) -> TableBytes? { tables.table(tag) }

    private func has(_ glyph: UInt32) -> Bool { glyph < tables.glyphCount }

    /// Whether its outlines are in an `hvgl` table alone.
    var hasShapeOutlines: Bool { table("hvgl") != nil && table("glyf") == nil }

    /// What draws its glyphs in colors; `nil` for a face without.
    public var colors: ColorGlyphs? {
        known.withLock { known in
            if let colors = known.colors { return colors }
            let colors = ColorGlyphs(glyphCount: tables.glyphCount) { tables.table($0) }
            known.colors = .some(colors)
            return colors
        }
    }

    /// The characters it has glyphs for, in order.
    public var characters: [ClosedRange<UInt32>] {
        known.withLock { known in
            if let characters = known.characters { return characters }
            var ranges: [ClosedRange<UInt32>] = [], start: UInt32?
            for value in 0 ... 0x110000 as ClosedRange<UInt32> {
                let isThere = Unicode.Scalar(value).flatMap(glyph) ?? 0 != 0
                if isThere {
                    start = start ?? value
                } else if let first = start {
                    ranges.append(first ... value - 1)
                    start = nil
                }
            }
            known.characters = ranges
            return ranges
        }
    }

    // MARK: Names

    /// A glyph's name; `nil` for a glyph the face hasn't.
    ///
    /// One the font gives no name has that of the character it draws or of its number, as Core Text makes
    /// them: `uni4E00.1200` or `cid8000` where glyphs are numbered by a character collection, and else `gid12`.
    public func name(of glyph: UInt32) -> String? {
        guard has(glyph) else { return nil }
        if let name = ownName(of: glyph) { return name }
        if glyph == 0 { return ".notdef" }
        // Observed on macOS 27.0.1 with Hiragino Sans and Heiti SC.
        guard isNumberedByCollection else { return "gid\(glyph)" }
        guard let character = firstCharacters[glyph] else { return "cid\(glyph)" }
        let digits = String(character, radix: 16, uppercase: true)
        return (character > 0xFFFF ? "u" : "uni") + String(repeating: "0", count: max(4 - digits.count, 0)) + digits + ".\(glyph)"
    }

    /// The glyph of a name, which may be one that ``name(of:)`` makes; `nil` if there is none.
    public func glyph(named name: String) -> UInt32? {
        let own = known.withLock { known -> UInt32? in
            if let names = known.names { return names[name] }
            var names: [String: UInt32] = [:]
            for glyph in 0 ..< UInt32(tables.glyphCount) {
                if let name = ownName(of: glyph), names[name] == nil { names[name] = glyph }
            }
            known.names = names
            return names[name]
        }
        if let own { return own }
        // The number at the end of a name made for a glyph without one.
        var digits: Substring?
        if name.hasPrefix("gid") {
            digits = name.dropFirst(3)
        } else if isNumberedByCollection {
            digits = name.hasPrefix("cid") ? name.dropFirst(3) : name.hasPrefix("u") ? name.split(separator: ".").dropFirst().last : nil
        }
        return digits.flatMap { UInt32($0) }.flatMap { has($0) ? $0 : nil }
    }

    /// Whether its glyphs have the numbers of a character collection in place of names.
    public var isNumberedByCollection: Bool {
        table("CFF ") != nil && harfBuzz.glyphName(for: 1).map { $0.hasPrefix("cid") } ?? true
    }

    /// The name the font gives a glyph.
    private func ownName(of glyph: UInt32) -> String? {
        // Version 3 of post says there are no names, where there are none in the outlines.
        if table("CFF ") == nil, table("post")?.u32(0) == 0x30000 { return nil }
        return harfBuzz.glyphName(for: glyph)
    }

    private var firstCharacters: [UInt32: UInt32] {
        let characters = characters
        return known.withLock { known in
            if let found = known.firstCharacters { return found }
            var found: [UInt32: UInt32] = [:]
            // A control or a radical only names a glyph that nothing else does.
            func isLast(_ value: UInt32) -> Bool { value < 0x20 || (0x2E80 ... 0x2FDF).contains(value) }
            for value in characters.joined().filter({ !isLast($0) }) + characters.joined().filter(isLast) {
                if let glyph = Unicode.Scalar(value).flatMap(glyph), found[glyph] == nil { found[glyph] = value }
            }
            known.firstCharacters = found
            return found
        }
    }

    // MARK: Measures

    /// How far a glyph moves the pen, in units; 0 for one the face hasn't.
    public func advance(of glyph: UInt32) -> Double {
        has(glyph) ? horizontalAdvance(of: glyph) : 0
    }

    /// How far each of many glyphs moves the pen, in units, stored at its place among them.
    ///
    /// - Parameter advances: Room for as many as there are glyphs.
    public func getAdvances(of glyphs: UnsafeBufferPointer<UInt16>, _ advances: UnsafeMutablePointer<Double>) {
        let count = tables.glyphCount
        known.withLock { known in
            if known.advances.isEmpty { known.advances = Array(repeating: [], count: count / 256 + 1) }
            var start = 0
            while start < glyphs.count {
                let page = Int(glyphs[start] >> 8)
                guard page < known.advances.count else {
                    advances[start] = 0
                    start += 1
                    continue
                }
                if known.advances[page].isEmpty, page * 256 < count {
                    // What is known is held here, so the advance that waits for it can't be asked.
                    let found = (page * 256 ..< min(page * 256 + 256, count)).map { horizontalAdvance(of: UInt32($0), in: &known) }
                    known.advances[page] = found
                }
                // Most that follow each other are of the same 256.
                start = known.advances[page].withUnsafeBufferPointer { own in
                    var index = start
                    while index < glyphs.count, Int(glyphs[index] >> 8) == page {
                        let place = Int(glyphs[index] & 255)
                        advances[index] = place < own.count ? own[place] : 0
                        index += 1
                    }
                    return index
                }
            }
        }
    }

    /// How far each of many glyphs moves the pen, in units, given to `body` with its place among them.
    public func forEachAdvance(of glyphs: UnsafeBufferPointer<UInt16>, _ body: (Int, Double) -> Void) {
        let count = tables.glyphCount
        known.withLock { known in
            if known.advances.isEmpty { known.advances = Array(repeating: [], count: count / 256 + 1) }
            for index in glyphs.indices {
                let glyph = Int(glyphs[index])
                guard glyph < count else { body(index, 0); continue }
                if known.advances[glyph >> 8].isEmpty {
                    let first = glyph & ~255
                    let found = (first ..< min(first + 256, count)).map { horizontalAdvance(of: UInt32($0), in: &known) }
                    known.advances[glyph >> 8] = found
                }
                body(index, known.advances[glyph >> 8][glyph & 255])
            }
        }
    }

    /// The box around what a glyph draws, in units from its origin; `nil` for one that draws nothing.
    ///
    /// A TrueType glyph's is the one its own data gives, as in Core Text, which may reach past the curves to
    /// their control points. That of a picture is as the font says.
    public func bounds(of glyph: UInt32) -> GlyphBounds? {
        guard has(glyph) else { return nil }
        if let bounds = known.withLock({ $0.bounds[glyph] }) { return bounds }
        let isColored = colors != nil
        return known.withLock { known in
            if let bounds = known.bounds[glyph] { return bounds }
            let bounds = findBounds(of: glyph, isColored: isColored)
            known.bounds[glyph] = .some(bounds)
            return bounds
        }
    }

    private func findBounds(of glyph: UInt32, isColored: Bool) -> GlyphBounds? {
        /// The box the font gives, whose height is given downward from its top.
        func extents() -> GlyphBounds? {
            guard let box = harfBuzz.extents(of: glyph), box.width != 0, box.height != 0 else { return nil }
            return GlyphBounds(left: Double(box.xBearing), bottom: Double(box.yBearing + min(box.height, 0)),
                               right: Double(box.xBearing + box.width), top: Double(box.yBearing + max(box.height, 0)))
        }
        // The box of its outline, though it may have a picture.
        if isColored, let box = tables.outlineBox(Int(glyph)) { return box.width != 0 && box.height != 0 ? box : nil }
        if table("glyf") != nil, let box = extents() { return box }
        if let outline = Font(face: self, size: Double(tables.unitsPerEm)).outline(of: glyph) {
            return hasShapeOutlines ? Self.wholeBounds(of: outline) : outline.bounds
        }
        return extents()
    }

    /// The box of whole units around the points of an outline of an `hvgl` table, with those that curves only bend towards.
    ///
    /// An edge at a whole unit goes to the next one out, but at the left. Observed in Core Text on macOS 27.0.1 with 1,900 glyphs of each
    /// PingFang font, where that holds for 97 of 100 such edges: Core Text's own aren't quite whole, and FreeType's are rounded.
    static func wholeBounds(of outline: [PathElement]) -> GlyphBounds? {
        var box: GlyphBounds?
        func add(_ points: Point...) {
            for point in points {
                let old = box ?? GlyphBounds(left: point.x, bottom: point.y, right: point.x, top: point.y)
                box = GlyphBounds(left: min(old.left, point.x), bottom: min(old.bottom, point.y), right: max(old.right, point.x), top: max(old.top, point.y))
            }
        }
        for element in outline {
            switch element {
            case .move(let to), .line(let to): add(to)
            case .quadCurve(let to, let control): add(to, control)
            case .curve(let to, let control1, let control2): add(to, control1, control2)
            case .close: break
            }
        }
        return box.map {
            GlyphBounds(left: $0.left.rounded(.down), bottom: $0.bottom.rounded(.up) - 1, right: $0.right.rounded(.down) + 1, top: $0.top.rounded(.down) + 1)
        }
    }

    /// Where carets go inside a ligature, in units from its origin, as the font says.
    public func ligatureCarets(of glyph: UInt32) -> [Double] { harfBuzz.ligatureCarets(of: glyph).map(Double.init) }

    /// The box around all of the face's glyphs that its `head` table gives, in units.
    public var boundingBox: GlyphBounds? {
        guard let head = table("head"), let left = head.i16(36), let bottom = head.i16(38), let right = head.i16(40), let top = head.i16(42) else { return nil }
        return GlyphBounds(left: Double(left), bottom: Double(bottom), right: Double(right), top: Double(top))
    }

    // MARK: Vertical text

    /// Where a glyph of vertical text goes, in units.
    public struct VerticalPlace: Hashable, Sendable {
        /// How far below it the next one is.
        public var advance: Double
        /// How far its origin is from its place in vertical text, which is in the middle of its top.
        public var origin: Point
    }

    /// Where a glyph goes in vertical text, also in a font that doesn't say, for which this is what Core Text does.
    ///
    /// An empty glyph goes as far down as it would go across, and isn't moved, but in a face with axes, or one
    /// with a box of no size, it is as low as the margin of others. PostScript outlines have their own height and
    /// a margin at each side, and TrueType ones the font's. That was observed on macOS 27.0.1 with a letter and a
    /// space of each of its 500 fonts.
    public func verticalPlace(of glyph: UInt32) -> VerticalPlace {
        func place(_ advance: Double, _ x: Double, _ y: Double) -> VerticalPlace { VerticalPlace(advance: advance, origin: Point(x: x, y: y)) }
        let index = Int(glyph), own = tables.verticalAdvance(index), box = bounds(of: glyph), heights = tables.typographicHeights
        let units = Double(tables.unitsPerEm), isVaried = !tables.axes.isEmpty, isCompact = tables.isCompact, margin = (units / 20).rounded(.down)
        // Half of a glyph's width is a whole number of units, but in a face with axes. A face may say that its
        // glyphs are centered already.
        let across = advance(of: glyph), half = across / 2
        let x = tables.isCenteredForVerticalText ? 0 : -(isVaried || own == nil && isCompact ? half : half.rounded(.down))
        if var (advance, bearing) = own.map({ (Double($0.advance), Double($0.bearing)) }) {
            // Where the face is on its axes changes both. QUIRK: the advance is a whole number of units, unlike one
            // across, and without a map of tops in VVAR a glyph's top is where its outline's own points for it go.
            // Observed on macOS 27.0.1 in vertical lines of the system font's kana at eight sizes and two weights;
            // `FontFaceTests.variedVerticalPlacesAsCoreText` pins it.
            if let verticalChanges {
                advance = (advance + verticalChanges.change(of: glyph)).rounded(.down)
                bearing = verticalChanges.hasTops ? bearing + verticalChanges.topChange(of: glyph) : variedTop(of: glyph) ?? bearing
            }
            // A glyph of an hvgl table is where it would be in its default weight.
            let isShape = table("hvgl") != nil, x = isShape ? -Double((tables.horizontalAdvance(index) ?? 0) / 2) : x
            if let origin = tables.verticalOrigin(index) { return place(advance, x, -Double(origin)) }
            guard let box else { return isShape ? place(advance, x, -Double(heights.ascent)) : place(advance, 0, 0) }
            return place(advance, x, -(box.top + bearing))
        }
        // What a face with axes says is rounded down in parts of 65536.
        let lost = isVaried && tables.unitsPerEm & (tables.unitsPerEm - 1) != 0 ? 1.0 : 0
        if isCompact {
            let margin = units * 102 / 2048
            return place(((box?.height ?? 0) + margin * 2).rounded(.down), x, -(box?.top ?? 0) - margin)
        }
        if let box, box.width > 0, box.height > 0 { return place(Double(heights.ascent + heights.descent) - lost, x, -Double(heights.ascent)) }
        if isVaried { return place(Double(tables.horizontalAdvance(index) ?? 0) - lost, x, -margin) }
        return box == nil ? place(across, 0, 0) : place(across, x, -margin)
    }

    /// How wide a line of vertical text is on each side of its middle, and the room asked for after it, in units.
    ///
    /// Without a table for vertical text, that is as wide as the box around all of the glyphs, or as the font is
    /// large for PostScript outlines and for a table of zeros. Observed in Core Text on macOS 27.0.1 with its 500 fonts.
    public var verticalHeights: (half: Double, gap: Double) {
        let vhea = table("vhea")
        if let vhea, let ascent = vhea.i16(4), let descent = vhea.i16(6), let gap = vhea.i16(8), ascent != descent {
            return (Double(ascent - descent) / 2, Double(gap))
        }
        if vhea != nil || tables.isCompact { return (Double(tables.unitsPerEm / 2), 0) }
        // One with axes is a unit wider at each side, but for what is lost to rounding.
        let isWider = !tables.axes.isEmpty && tables.unitsPerEm & (tables.unitsPerEm - 1) == 0
        return (((boundingBox?.width ?? 0) / 2).rounded(.down) + (isWider ? 1 : 0), 0)
    }
}
#endif
