// The kern table of Apple's TrueType Reference Manual, some of whose subtables are changes for a place on a variable font's
// axes: https://developer.apple.com/fonts/TrueType-Reference-Manual/RM06/Chap6kern.html

extension FontTables {

    /// The `kern` table for where the face is on its axes, whose subtables of changes count as much as they do there; `nil`
    /// if it has none of those, or is at the axes' defaults.
    ///
    /// The subtables of a plain table add up, so each change stays one of its own, or is left out where it adds nothing.
    /// Ones of a format other than 0 and 3, pairs of glyphs and of classes, are left out too.
    public var variedKerning: [UInt8]? {
        guard isVaried, let kern = table("kern"), kern.u32(0) == 0x10000, let count = kern.u32(4),
              let gvar = table("gvar"), let shared = gvar.u32(8), let place = VariedValues.place(of: self), gvar.u16(4) == place.count else { return nil }
        let isVariation = 0x2000
        var kept: [[UInt8]] = [], start = 8, isChanged = false
        for _ in 0 ..< count {
            guard let length = kern.u32(start).map(Int.init), length >= 8, let coverage = kern.u16(start + 4), let tuple = kern.u16(start + 6),
                  start + length <= kern.count else { return nil }
            defer { start += length }
            var subtable = kern.withUnsafeBytes { Array($0[start ..< start + length]) }
            if coverage & isVariation != 0 {
                isChanged = true
                guard gvar.u16(6).map({ tuple < $0 }) == true, let values = Self.kerningValues(in: TableBytes(subtable), format: coverage & 0xFF) else { continue }
                let weight = place.enumerated().reduce(1.0) { weight, axis in
                    let peak = Double(gvar.i16(Int(shared) + (tuple * place.count + axis.offset) * 2) ?? 0)
                    return weight * VariedValues.weight(of: axis.element * 16384, from: min(peak, 0), peak: peak, to: max(peak, 0))
                }
                guard weight > 0 else { continue }
                subtable[4] &= ~UInt8(isVariation >> 8)
                (subtable[6], subtable[7]) = (0, 0)
                for offset in values {
                    // Core Text drops the part of a unit of each change (observed on macOS 27.0.1 with Skia; `variedKerning` pins it).
                    let value = Int16(bitPattern: UInt16(subtable[offset]) << 8 | UInt16(subtable[offset + 1]))
                    let changed = UInt16(bitPattern: Int16(Double(value) * weight))
                    (subtable[offset], subtable[offset + 1]) = (UInt8(changed >> 8), UInt8(changed & 0xFF))
                }
            }
            kept.append(subtable)
        }
        guard isChanged else { return nil }
        return [0, 1, 0, 0] + withUnsafeBytes(of: UInt32(kept.count).bigEndian, Array.init) + kept.joined()
    }

    /// Where the values of a kern subtable are; `nil` if it isn't of a format read here, or ends too soon.
    private static func kerningValues(in subtable: TableBytes, format: Int) -> StrideTo<Int>? {
        let values: StrideTo<Int>
        switch format {
        case 0:
            guard let pairs = subtable.u16(8) else { return nil }
            values = stride(from: 20, to: 16 + pairs * 6, by: 6)
        case 3:
            guard let count = subtable.u8(10) else { return nil }
            values = stride(from: 14, to: 14 + count * 2, by: 2)
        default:
            return nil
        }
        return values.allSatisfy { $0 + 2 <= subtable.count } ? values : nil
    }
}
