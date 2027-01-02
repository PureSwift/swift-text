// How glyphs change along a variable font's axes, in the gvar table of the OpenType specification, and the glyphs made of
// other glyphs in its glyf table:
// https://learn.microsoft.com/en-us/typography/opentype/spec/gvar
// https://learn.microsoft.com/en-us/typography/opentype/spec/glyf#composite-glyph-description

extension FontTables {

    /// The `gvar` table in which no glyph made of others moves the point at its left edge; `nil` at the axes' defaults, in a
    /// face whose HVAR table gives the advances, or where no such glyph moves it.
    ///
    /// The table moves a point at each edge of a glyph, and the glyph's advance is what is between the two.
    ///
    /// QUIRK: Core Text adds to the advance of a glyph made of others what the point at its right edge moves, and leaves out
    /// what the one at its left does. Observed on macOS 27.0.1 in the advances of all of Skia's glyphs at six places on its axes:
    /// 128 of its glyphs are made of others and change, and are as wide as this makes them. `FontFaceTests` pins it.
    public var variedComposites: [UInt8]? {
        guard isVaried, table("HVAR") == nil, let glyf = table("glyf"), let loca = table("loca"), let gvar = table("gvar"),
              let isLong = table("head")?.i16(50).map({ $0 != 0 }), let axes = gvar.u16(4), let known = gvar.u16(12), let flags = gvar.u16(14),
              let base = gvar.u32(16).map(Int.init) else { return nil }
        func outline(_ glyph: Int) -> Int? { isLong ? loca.u32(glyph * 4).map(Int.init) : loca.u16(glyph * 2).map { $0 * 2 } }
        func changes(_ glyph: Int) -> Int? { (flags & 1 != 0 ? gvar.u32(20 + glyph * 4).map(Int.init) : gvar.u16(20 + glyph * 2).map { $0 * 2 }).map { base + $0 } }
        var changed: [UInt8] = []
        for glyph in 0 ..< min(glyphCount, known) {
            guard let first = outline(glyph), let end = outline(glyph + 1), end - first > 12, let contours = glyf.i16(first), contours < 0,
                  let from = changes(glyph), let to = changes(glyph + 1), to - from > 4, to <= gvar.count,
                  let parts = Self.parts(of: glyf, from: first + 10, to: end), let count = gvar.u16(from), let data = gvar.u16(from + 2) else { continue }
            // The points of such a glyph are its parts, and after them the four at its edges, of which the left is the first.
            var header = from + 4, place = from + data
            var shared: [Int]??
            if count & 0x8000 != 0 {
                guard let (points, next) = Self.points(in: gvar, at: place) else { continue }
                (shared, place) = (.some(points), next)
            }
            for _ in 0 ..< count & 0xFFF {
                guard let size = gvar.u16(header), let kind = gvar.u16(header + 2) else { break }
                header += 4 + (kind & 0x8000 != 0 ? axes * 2 : 0) + (kind & 0x4000 != 0 ? axes * 4 : 0)
                defer { place += size }
                var start = place, points = shared
                if kind & 0x2000 != 0 {
                    guard let (own, next) = Self.points(in: gvar, at: place) else { continue }
                    (points, start) = (.some(own), next)
                }
                // No list of points is all of them, in their order.
                guard let listed = points, let index = listed.map({ $0.firstIndex(of: parts) }) ?? parts,
                      let value = Self.change(in: gvar, from: start, to: min(place + size, to), at: index) else { continue }
                if changed.isEmpty { changed = gvar.withUnsafeBytes { Array($0) } }
                for offset in value { changed[offset] = 0 }
            }
        }
        return changed.isEmpty ? nil : changed
    }

    /// How many glyphs a glyph is made of; `nil` if its list of them ends too soon.
    private static func parts(of glyf: TableBytes, from start: Int, to end: Int) -> Int? {
        var part = start, count = 0
        while part + 4 <= end, let flags = glyf.u16(part) {
            count += 1
            guard flags & 0x20 != 0 else { return count }
            part += 4 + (flags & 0x1 != 0 ? 4 : 2) + (flags & 0x8 != 0 ? 2 : flags & 0x40 != 0 ? 4 : flags & 0x80 != 0 ? 8 : 0)
        }
        return nil
    }

    /// The points that a list of changes is for, and where the list ends; `nil` for the points if it is for all of them.
    private static func points(in gvar: TableBytes, at start: Int) -> (points: [Int]?, end: Int)? {
        guard var count = gvar.u8(start) else { return nil }
        var place = start + 1
        if count == 0 { return (nil, place) }
        if count & 0x80 != 0 {
            guard let low = gvar.u8(place) else { return nil }
            (count, place) = ((count & 0x7F) << 8 | low, place + 1)
        }
        var points: [Int] = [], point = 0
        while points.count < count {
            guard let control = gvar.u8(place) else { return nil }
            place += 1
            for _ in 0 ... control & 0x7F where points.count < count {
                guard let step = control & 0x80 != 0 ? gvar.u16(place) : gvar.u8(place) else { return nil }
                place += control & 0x80 != 0 ? 2 : 1
                point += step
                points.append(point)
            }
        }
        return (points, place)
    }

    /// Where the bytes of one change are in a packed list of them; `nil` if it is nothing already, or the list ends before it.
    private static func change(in gvar: TableBytes, from start: Int, to end: Int, at index: Int) -> Range<Int>? {
        var place = start, passed = 0
        while place < end, let control = gvar.u8(place) {
            place += 1
            let count = control & 0x3F + 1, size = control & 0x80 != 0 ? 0 : control & 0x40 != 0 ? 2 : 1
            if index < passed + count {
                let found = place + (index - passed) * size
                return size == 0 || found + size > end || (found ..< found + size).allSatisfy({ gvar.u8($0) == 0 }) ? nil : found ..< found + size
            }
            (passed, place) = (passed + count, place + count * size)
        }
        return nil
    }
}
