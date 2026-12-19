import BinaryParsing

/// The outlines of an OpenType font's `CFF ` table: Type 2 charstrings, which
/// draw cubic curves.
struct CompactFontFormat: Sendable {

    /// What a font dictionary says about its glyphs.
    private struct Private: Sendable {
        var localSubrs: [Range<Int>] = []
        var defaultWidth = 0.0
        var nominalWidth = 0.0
    }

    private let bytes: [UInt8]

    private let charStrings: [Range<Int>]

    private let globalSubrs: [Range<Int>]

    private let privates: [Private]

    /// For each glyph, which of `privates` it uses, in a CID-keyed font.
    private let fontDictionaryOfGlyph: [UInt8]?

    /// The number of glyphs in the table.
    var glyphCount: Int { charStrings.count }

    /// Reads the `CFF ` table at `offset`; throws for `CFF2` and for charstring types other than 2.
    init(bytes: [UInt8], offset: Int, length: Int) throws(SfntError) {
        let end = offset + length
        let header: (Int, Int) = try parse(bytes, at: offset) { (input) throws(ParsingError) in
            let major = Int(try UInt8(parsing: &input))
            _ = try UInt8(parsing: &input)
            let size = Int(try UInt8(parsing: &input))
            return (major, size)
        }
        guard header.0 == 1 else { throw .unsupported }
        let names = try CompactFontFormat.index(bytes, at: offset + header.1, end: end)
        let tops = try CompactFontFormat.index(bytes, at: names.end, end: end)
        let strings = try CompactFontFormat.index(bytes, at: tops.end, end: end)
        let globals = try CompactFontFormat.index(bytes, at: strings.end, end: end)
        guard let topRange = tops.objects.first else { throw .truncated }
        let top = try CompactFontFormat.dictionary(bytes, topRange)
        if let type = top[0x0C06]?.first, type != 2 { throw .unsupported }
        guard let charStringsOffset = top[17]?.first else { throw .missingTable }
        self.charStrings = try CompactFontFormat.index(bytes, at: offset + Int(charStringsOffset), end: end).objects
        self.globalSubrs = globals.objects
        self.bytes = bytes

        func privateDictionary(_ values: [Double]?) throws(SfntError) -> Private {
            guard let values, values.count == 2 else { return Private() }
            let size = Int(values[0]), start = offset + Int(values[1])
            guard size >= 0, start >= offset, start + size <= end else { throw .truncated }
            let dict = try CompactFontFormat.dictionary(bytes, start ..< start + size)
            var result = Private()
            result.defaultWidth = dict[20]?.first ?? 0
            result.nominalWidth = dict[21]?.first ?? 0
            if let subrs = dict[19]?.first {
                result.localSubrs = try CompactFontFormat.index(bytes, at: start + Int(subrs), end: end).objects
            }
            return result
        }

        if let fdArray = top[0x0C24]?.first {
            // CID-keyed: one private dictionary per font dictionary.
            let fonts = try CompactFontFormat.index(bytes, at: offset + Int(fdArray), end: end).objects
            var privates: [Private] = []
            for range in fonts {
                privates.append(try privateDictionary(try CompactFontFormat.dictionary(bytes, range)[18]))
            }
            self.privates = privates
            if let select = top[0x0C25]?.first {
                self.fontDictionaryOfGlyph = try CompactFontFormat.select(bytes, at: offset + Int(select), glyphs: charStrings.count)
            } else {
                self.fontDictionaryOfGlyph = nil
            }
        } else {
            self.privates = [try privateDictionary(top[18])]
            self.fontDictionaryOfGlyph = nil
        }
    }

    // MARK: Parsing

    /// The objects of an INDEX at `offset` and where the next structure starts.
    private static func index(_ bytes: [UInt8], at offset: Int, end: Int) throws(SfntError) -> (objects: [Range<Int>], end: Int) {
        let count: Int = try parse(bytes, at: offset) { (input) throws(ParsingError) in
            Int(try UInt16(parsingBigEndian: &input))
        }
        guard count > 0 else { return ([], offset + 2) }
        let offSize: Int = try parse(bytes, at: offset + 2) { (input) throws(ParsingError) in
            Int(try UInt8(parsing: &input))
        }
        guard (1 ... 4).contains(offSize), count <= (end - offset) / offSize else { throw .truncated }
        let base = offset + 3 + (count + 1) * offSize - 1
        var offsets: [Int] = []
        offsets.reserveCapacity(count + 1)
        try parse(bytes, at: offset + 3) { (input) throws(ParsingError) in
            for _ in 0 ... count {
                var value = 0
                for _ in 0 ..< offSize { value = value << 8 | Int(try UInt8(parsing: &input)) }
                offsets.append(value)
            }
        }
        var objects: [Range<Int>] = []
        objects.reserveCapacity(count)
        for i in 0 ..< count {
            let start = base + offsets[i], stop = base + offsets[i + 1]
            guard offsets[i] >= 1, start <= stop, stop <= end, stop <= bytes.count else { throw .truncated }
            objects.append(start ..< stop)
        }
        return (objects, base + offsets[count])
    }

    /// The operands of each operator in a DICT; two-byte operators are `0x0C00 | second byte`.
    private static func dictionary(_ bytes: [UInt8], _ range: Range<Int>) throws(SfntError) -> [Int: [Double]] {
        var result: [Int: [Double]] = [:]
        var operands: [Double] = []
        var i = range.lowerBound
        func byte() throws(SfntError) -> Int {
            guard i < range.upperBound else { throw .truncated }
            defer { i += 1 }
            return Int(bytes[i])
        }
        while i < range.upperBound {
            let b0 = try byte()
            switch b0 {
            case 0 ... 21:
                let op = b0 == 12 ? 0x0C00 | (try byte()) : b0
                result[op] = operands
                operands = []
            case 28:
                let a = try byte(), b = try byte()
                operands.append(Double(Int16(truncatingIfNeeded: a << 8 | b)))
            case 29:
                var v: UInt32 = 0
                for _ in 0 ..< 4 { v = v << 8 | UInt32(try byte()) }
                operands.append(Double(Int32(bitPattern: v)))
            case 30:
                var text = ""
                var done = false
                while !done {
                    let b = try byte()
                    for nibble in [b >> 4, b & 15] where !done {
                        switch nibble {
                        case 0 ... 9: text.append(Character(Unicode.Scalar(UInt8(48 + nibble))))
                        case 10: text.append(".")
                        case 11: text.append("E")
                        case 12: text.append("E-")
                        case 14: text.append("-")
                        case 15: done = true
                        default: break
                        }
                    }
                }
                operands.append(Double(text) ?? 0)
            case 32 ... 246: operands.append(Double(b0 - 139))
            case 247 ... 250: operands.append(Double((b0 - 247) * 256 + (try byte()) + 108))
            case 251 ... 254: operands.append(Double(-(b0 - 251) * 256 - (try byte()) - 108))
            default: break
            }
        }
        return result
    }

    /// Which font dictionary each glyph uses, from an FDSelect of format 0 or 3.
    private static func select(_ bytes: [UInt8], at offset: Int, glyphs: Int) throws(SfntError) -> [UInt8] {
        let format: Int = try parse(bytes, at: offset) { (input) throws(ParsingError) in
            Int(try UInt8(parsing: &input))
        }
        var result = [UInt8](repeating: 0, count: glyphs)
        switch format {
        case 0:
            try parse(bytes, at: offset + 1) { (input) throws(ParsingError) in
                for g in 0 ..< glyphs { result[g] = try UInt8(parsing: &input) }
            }
        case 3:
            try parse(bytes, at: offset + 1) { (input) throws(ParsingError) in
                let ranges = Int(try UInt16(parsingBigEndian: &input))
                var first = Int(try UInt16(parsingBigEndian: &input))
                for _ in 0 ..< ranges {
                    let fd = try UInt8(parsing: &input)
                    let next = Int(try UInt16(parsingBigEndian: &input))
                    if first < next { for g in first ..< min(next, glyphs) { result[g] = fd } }
                    first = next
                }
            }
        default:
            throw .unsupported
        }
        return result
    }

    // MARK: Charstrings

    /// A glyph's outline, or nil for a glyph the table doesn't have.
    func outline(of glyph: Int) throws(SfntError) -> GlyphOutline? {
        guard glyph >= 0, glyph < charStrings.count else { return nil }
        let fd = Int(fontDictionaryOfGlyph?[glyph] ?? 0)
        guard fd < privates.count else { throw .truncated }
        var run = Interpreter(font: self, private: privates[fd])
        run.execute(charStrings[glyph], depth: 0)
        run.closeContour()
        return GlyphOutline(elements: run.elements)
    }

    private static func bias(_ count: Int) -> Int {
        count < 1240 ? 107 : count < 33900 ? 1131 : 32768
    }

    private struct Interpreter {

        let font: CompactFontFormat
        let locals: [Range<Int>]
        var stack: [Double] = []
        var elements: [GlyphOutline.Element] = []
        var x = 0.0, y = 0.0
        var stems = 0
        var open = false
        var widthSeen = false
        var finished = false

        init(font: CompactFontFormat, private: Private) {
            self.font = font
            self.locals = `private`.localSubrs
        }

        mutating func closeContour() {
            if open { elements.append(.close) }
            open = false
        }

        private mutating func moveTo(_ dx: Double, _ dy: Double) {
            closeContour()
            x += dx
            y += dy
            elements.append(.move(to: .init(x: x, y: y)))
            open = true
        }

        private mutating func lineTo(_ dx: Double, _ dy: Double) {
            x += dx
            y += dy
            elements.append(.line(to: .init(x: x, y: y)))
        }

        private mutating func curveTo(_ dx1: Double, _ dy1: Double, _ dx2: Double, _ dy2: Double, _ dx3: Double, _ dy3: Double) {
            let c1 = GlyphOutline.Point(x: x + dx1, y: y + dy1)
            let c2 = GlyphOutline.Point(x: c1.x + dx2, y: c1.y + dy2)
            x = c2.x + dx3
            y = c2.y + dy3
            elements.append(.curve(to: .init(x: x, y: y), control1: c1, control2: c2))
        }

        /// Drops the width a first operator may carry in front of its operands.
        private mutating func takeWidth(expecting count: Int, even: Bool = false) {
            guard !widthSeen else { return }
            widthSeen = true
            let extra = even ? stack.count % 2 == 1 : stack.count > count
            if extra && !stack.isEmpty { stack.removeFirst() }
        }

        mutating func execute(_ range: Range<Int>, depth: Int) {
            guard depth < 10 else { finished = true; return }
            let bytes = font.bytes
            var i = range.lowerBound
            while i < range.upperBound && !finished {
                let b0 = Int(bytes[i])
                i += 1
                if b0 >= 32 || b0 == 28 {
                    if b0 == 28 {
                        guard i + 2 <= range.upperBound else { finished = true; return }
                        stack.append(Double(Int16(bitPattern: UInt16(bytes[i]) << 8 | UInt16(bytes[i + 1]))))
                        i += 2
                    } else if b0 <= 246 {
                        stack.append(Double(b0 - 139))
                    } else if b0 <= 250 {
                        guard i < range.upperBound else { finished = true; return }
                        stack.append(Double((b0 - 247) * 256 + Int(bytes[i]) + 108))
                        i += 1
                    } else if b0 <= 254 {
                        guard i < range.upperBound else { finished = true; return }
                        stack.append(Double(-(b0 - 251) * 256 - Int(bytes[i]) - 108))
                        i += 1
                    } else {
                        guard i + 4 <= range.upperBound else { finished = true; return }
                        var v: UInt32 = 0
                        for k in 0 ..< 4 { v = v << 8 | UInt32(bytes[i + k]) }
                        stack.append(Double(Int32(bitPattern: v)) / 65536)
                        i += 4
                    }
                    if stack.count > 96 { finished = true }
                    continue
                }
                switch b0 {
                case 1, 3, 18, 23: // stems
                    takeWidth(expecting: 0, even: true)
                    stems += stack.count / 2
                    stack.removeAll(keepingCapacity: true)
                case 19, 20: // hintmask, cntrmask
                    takeWidth(expecting: 0, even: true)
                    stems += stack.count / 2
                    stack.removeAll(keepingCapacity: true)
                    i += (stems + 7) / 8
                case 21:
                    takeWidth(expecting: 2)
                    if stack.count >= 2 { moveTo(stack[stack.count - 2], stack[stack.count - 1]) }
                    stack.removeAll(keepingCapacity: true)
                case 22:
                    takeWidth(expecting: 1)
                    if let dx = stack.last { moveTo(dx, 0) }
                    stack.removeAll(keepingCapacity: true)
                case 4:
                    takeWidth(expecting: 1)
                    if let dy = stack.last { moveTo(0, dy) }
                    stack.removeAll(keepingCapacity: true)
                case 5:
                    var k = 0
                    while k + 1 < stack.count { lineTo(stack[k], stack[k + 1]); k += 2 }
                    stack.removeAll(keepingCapacity: true)
                case 6, 7:
                    var horizontal = b0 == 6
                    for d in stack {
                        if horizontal { lineTo(d, 0) } else { lineTo(0, d) }
                        horizontal.toggle()
                    }
                    stack.removeAll(keepingCapacity: true)
                case 8:
                    var k = 0
                    while k + 5 < stack.count {
                        curveTo(stack[k], stack[k + 1], stack[k + 2], stack[k + 3], stack[k + 4], stack[k + 5])
                        k += 6
                    }
                    stack.removeAll(keepingCapacity: true)
                case 24: // rcurveline
                    var k = 0
                    while k + 7 < stack.count {
                        curveTo(stack[k], stack[k + 1], stack[k + 2], stack[k + 3], stack[k + 4], stack[k + 5])
                        k += 6
                    }
                    if k + 1 < stack.count { lineTo(stack[k], stack[k + 1]) }
                    stack.removeAll(keepingCapacity: true)
                case 25: // rlinecurve
                    var k = 0
                    while k + 7 < stack.count { lineTo(stack[k], stack[k + 1]); k += 2 }
                    if k + 5 < stack.count {
                        curveTo(stack[k], stack[k + 1], stack[k + 2], stack[k + 3], stack[k + 4], stack[k + 5])
                    }
                    stack.removeAll(keepingCapacity: true)
                case 26: // vvcurveto
                    var k = 0
                    var dx1 = 0.0
                    if stack.count % 4 == 1 { dx1 = stack[0]; k = 1 }
                    while k + 3 < stack.count {
                        curveTo(dx1, stack[k], stack[k + 1], stack[k + 2], 0, stack[k + 3])
                        dx1 = 0
                        k += 4
                    }
                    stack.removeAll(keepingCapacity: true)
                case 27: // hhcurveto
                    var k = 0
                    var dy1 = 0.0
                    if stack.count % 4 == 1 { dy1 = stack[0]; k = 1 }
                    while k + 3 < stack.count {
                        curveTo(stack[k], dy1, stack[k + 1], stack[k + 2], stack[k + 3], 0)
                        dy1 = 0
                        k += 4
                    }
                    stack.removeAll(keepingCapacity: true)
                case 30, 31: // vhcurveto, hvcurveto
                    var horizontal = b0 == 31
                    var k = 0
                    while k + 3 < stack.count {
                        let last = stack.count - k == 5 ? stack[k + 4] : 0
                        if horizontal {
                            curveTo(stack[k], 0, stack[k + 1], stack[k + 2], last, stack[k + 3])
                        } else {
                            curveTo(0, stack[k], stack[k + 1], stack[k + 2], stack[k + 3], last)
                        }
                        horizontal.toggle()
                        k += 4
                    }
                    stack.removeAll(keepingCapacity: true)
                case 10, 29:
                    guard let number = stack.popLast() else { finished = true; return }
                    let subrs = b0 == 10 ? locals : font.globalSubrs
                    let index = Int(number) + CompactFontFormat.bias(subrs.count)
                    guard index >= 0, index < subrs.count else { finished = true; return }
                    execute(subrs[index], depth: depth + 1)
                case 11:
                    return
                case 14:
                    takeWidth(expecting: 0, even: false)
                    finished = true
                case 12:
                    guard i < range.upperBound else { finished = true; return }
                    let b1 = Int(bytes[i])
                    i += 1
                    escape(b1)
                default:
                    finished = true
                }
            }
        }

        private mutating func escape(_ op: Int) {
            switch op {
            case 35 where stack.count >= 12: // flex
                curveTo(stack[0], stack[1], stack[2], stack[3], stack[4], stack[5])
                curveTo(stack[6], stack[7], stack[8], stack[9], stack[10], stack[11])
            case 34 where stack.count >= 7: // hflex
                curveTo(stack[0], 0, stack[1], stack[2], stack[3], 0)
                curveTo(stack[4], 0, stack[5], -stack[2], stack[6], 0)
            case 36 where stack.count >= 9: // hflex1
                curveTo(stack[0], stack[1], stack[2], stack[3], stack[4], 0)
                curveTo(stack[5], 0, stack[6], stack[7], stack[8], -(stack[1] + stack[3] + stack[7]))
            case 37 where stack.count >= 11: // flex1
                let dx = stack[0] + stack[2] + stack[4] + stack[6] + stack[8]
                let dy = stack[1] + stack[3] + stack[5] + stack[7] + stack[9]
                curveTo(stack[0], stack[1], stack[2], stack[3], stack[4], stack[5])
                if abs(dx) > abs(dy) {
                    curveTo(stack[6], stack[7], stack[8], stack[9], stack[10], -dy)
                } else {
                    curveTo(stack[6], stack[7], stack[8], stack[9], -dx, stack[10])
                }
            default:
                // Arithmetic and storage operators are deprecated: stop at them.
                finished = true
            }
            stack.removeAll(keepingCapacity: true)
        }
    }
}
