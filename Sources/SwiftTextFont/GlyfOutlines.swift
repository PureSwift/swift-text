import BinaryParsing

/// A point of a TrueType contour.
private struct ContourPoint {
    var x: Double
    var y: Double
    var onCurve: Bool
}

extension SfntFont {

    /// The byte range of a glyph's data in `glyf`, or nil if the glyph is empty.
    private func glyphRange(_ glyph: Int) throws(SfntError) -> Range<Int>? {
        guard let glyf = table(SfntTag.glyf), let loca = table(SfntTag.loca) else { throw .missingTable }
        let width = longLocations ? 4 : 2
        guard (glyph + 2) * width <= loca.length else { throw .truncated }
        let pair: (Int, Int) = try parse(bytes, at: loca.offset + glyph * width) { (input) throws(ParsingError) in
            if width == 4 {
                let a = Int(try UInt32(parsingBigEndian: &input))
                let b = Int(try UInt32(parsingBigEndian: &input))
                return (a, b)
            }
            let a = 2 * Int(try UInt16(parsingBigEndian: &input))
            let b = 2 * Int(try UInt16(parsingBigEndian: &input))
            return (a, b)
        }
        guard pair.1 > pair.0 else { return nil }
        guard pair.1 <= glyf.length else { throw .truncated }
        return (glyf.offset + pair.0) ..< (glyf.offset + pair.1)
    }

    /// A glyph's contours as path elements, with composite glyphs expanded.
    func quadraticElements(of glyph: UInt16, depth: Int) throws(SfntError) -> [GlyphOutline.Element] {
        var elements: [GlyphOutline.Element] = []
        for contour in try contours(of: Int(glyph), depth: depth) {
            append(contour, to: &elements)
        }
        return elements
    }

    private func contours(of glyph: Int, depth: Int) throws(SfntError) -> [[ContourPoint]] {
        guard depth <= 8, glyph < glyphCount, let range = try glyphRange(glyph) else { return [] }
        let count: Int = try parse(bytes, at: range.lowerBound) { (input) throws(ParsingError) in
            Int(try Int16(parsingBigEndian: &input))
        }
        if count >= 0 {
            return try simpleContours(range, count: count)
        }
        return try compositeContours(range, depth: depth)
    }

    private func simpleContours(_ range: Range<Int>, count: Int) throws(SfntError) -> [[ContourPoint]] {
        guard count > 0 else { return [] }
        return try parse(bytes, at: range.lowerBound + 10) { (input) throws(ParsingError) in
            var ends: [Int] = []
            for _ in 0 ..< count { ends.append(Int(try UInt16(parsingBigEndian: &input))) }
            let pointCount = (ends.last ?? -1) + 1
            guard pointCount > 0, pointCount <= 0xFFFF else { return [] }
            let instructions = Int(try UInt16(parsingBigEndian: &input))
            try input.seek(toRelativeOffset: instructions)
            var flags: [UInt8] = []
            flags.reserveCapacity(pointCount)
            while flags.count < pointCount {
                let flag = try UInt8(parsing: &input)
                flags.append(flag)
                if flag & 0x08 != 0 {
                    let repeats = Int(try UInt8(parsing: &input))
                    for _ in 0 ..< min(repeats, pointCount - flags.count) { flags.append(flag) }
                }
            }
            func coordinates(short: UInt8, same: UInt8) throws(ParsingError) -> [Double] {
                var values: [Double] = []
                values.reserveCapacity(pointCount)
                var current = 0
                for flag in flags {
                    if flag & short != 0 {
                        let delta = Int(try UInt8(parsing: &input))
                        current += flag & same != 0 ? delta : -delta
                    } else if flag & same == 0 {
                        current += Int(try Int16(parsingBigEndian: &input))
                    }
                    values.append(Double(current))
                }
                return values
            }
            let xs = try coordinates(short: 0x02, same: 0x10)
            let ys = try coordinates(short: 0x04, same: 0x20)
            var contours: [[ContourPoint]] = []
            var start = 0
            for last in ends {
                guard last >= start, last < pointCount else { break }
                var contour: [ContourPoint] = []
                contour.reserveCapacity(last - start + 1)
                for i in start ... last {
                    contour.append(ContourPoint(x: xs[i], y: ys[i], onCurve: flags[i] & 0x01 != 0))
                }
                contours.append(contour)
                start = last + 1
            }
            return contours
        }
    }

    private func compositeContours(_ range: Range<Int>, depth: Int) throws(SfntError) -> [[ContourPoint]] {
        var components: [(glyph: Int, a: Double, b: Double, c: Double, d: Double, dx: Double, dy: Double)] = []
        try parse(bytes, at: range.lowerBound + 10) { (input) throws(ParsingError) in
            var more = true
            while more && components.count < 64 {
                let flags = try UInt16(parsingBigEndian: &input)
                let glyph = Int(try UInt16(parsingBigEndian: &input))
                var dx = 0.0, dy = 0.0
                let words = flags & 0x0001 != 0
                if flags & 0x0002 != 0 {
                    if words {
                        dx = Double(try Int16(parsingBigEndian: &input))
                        dy = Double(try Int16(parsingBigEndian: &input))
                    } else {
                        dx = Double(try Int8(parsing: &input))
                        dy = Double(try Int8(parsing: &input))
                    }
                } else if words {
                    // Matching points, not offsets: kept in place.
                    _ = try UInt16(parsingBigEndian: &input)
                    _ = try UInt16(parsingBigEndian: &input)
                } else {
                    _ = try UInt8(parsing: &input)
                    _ = try UInt8(parsing: &input)
                }
                func fixed() throws(ParsingError) -> Double {
                    Double(try Int16(parsingBigEndian: &input)) / 16384
                }
                var a = 1.0, b = 0.0, c = 0.0, d = 1.0
                if flags & 0x0008 != 0 {
                    a = try fixed()
                    d = a
                } else if flags & 0x0040 != 0 {
                    a = try fixed()
                    d = try fixed()
                } else if flags & 0x0080 != 0 {
                    a = try fixed()
                    b = try fixed()
                    c = try fixed()
                    d = try fixed()
                }
                components.append((glyph, a, b, c, d, dx, dy))
                more = flags & 0x0020 != 0
            }
        }
        var contours: [[ContourPoint]] = []
        for component in components {
            for contour in try self.contours(of: component.glyph, depth: depth + 1) {
                contours.append(contour.map { p in
                    ContourPoint(x: component.a * p.x + component.c * p.y + component.dx,
                                 y: component.b * p.x + component.d * p.y + component.dy,
                                 onCurve: p.onCurve)
                })
            }
        }
        return contours
    }

    /// Turns a contour of on and off curve points into lines and quadratic curves.
    private func append(_ points: [ContourPoint], to elements: inout [GlyphOutline.Element]) {
        let n = points.count
        guard n >= 2 else { return }
        func point(_ p: ContourPoint) -> GlyphOutline.Point { .init(x: p.x, y: p.y) }
        func middle(_ a: ContourPoint, _ b: ContourPoint) -> ContourPoint {
            ContourPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, onCurve: true)
        }
        var start: ContourPoint
        var rest: ArraySlice<ContourPoint>
        if points[0].onCurve {
            start = points[0]
            rest = points[1...]
        } else if points[n - 1].onCurve {
            start = points[n - 1]
            rest = points[0 ..< n - 1]
        } else {
            start = middle(points[0], points[n - 1])
            rest = points[...]
        }
        elements.append(.move(to: point(start)))
        var control: ContourPoint?
        for p in rest {
            if p.onCurve {
                if let c = control {
                    elements.append(.quadCurve(to: point(p), control: point(c)))
                    control = nil
                } else {
                    elements.append(.line(to: point(p)))
                }
            } else {
                if let c = control {
                    elements.append(.quadCurve(to: point(middle(c, p)), control: point(c)))
                }
                control = p
            }
        }
        if let c = control {
            elements.append(.quadCurve(to: point(start), control: point(c)))
        }
        elements.append(.close)
    }
}
