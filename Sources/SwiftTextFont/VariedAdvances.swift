// How far glyphs of a variable font move the pen at a place on its axes, from the tables that
// OpenType has for it: HVAR, and avar for how places are spread along the axes.

/// What a place on a variable font's axes adds to its glyphs' advances, with parts of units.
public struct VariedAdvances: Sendable {

    private let table: TableBytes
    private let store: Int
    /// Where the table maps glyphs to its changes; `nil` if they are in the order of the glyphs.
    private let map: Int?
    /// How much each region of the axes counts at the place, from 0 to 1.
    private let weights: [Double]

    /// The advances of a face where it is on its axes; `nil` if it has no HVAR table, or one of a newer kind.
    public init?(_ tables: FontTables) {
        guard let table = tables.table("HVAR"), table.u16(0) == 1, let store = table.u32(4).map(Int.init), store > 0, table.u16(store) == 1,
              let place = VariedAdvances.place(of: tables),
              let regions = table.u32(store + 2).map({ store + Int($0) }), table.u16(regions) == place.count, let count = table.u16(regions + 2) else { return nil }
        var weights: [Double] = []
        for region in 0 ..< count {
            var weight = 1.0
            for (axis, value) in place.enumerated() {
                let record = regions + 4 + (region * place.count + axis) * 6
                guard let start = table.i16(record), let peak = table.i16(record + 2), let end = table.i16(record + 4) else { return nil }
                weight *= VariedAdvances.weight(of: value * 16384, from: Double(start), peak: Double(peak), to: Double(end))
            }
            weights.append(weight)
        }
        (self.table, self.store, self.weights) = (table, store, weights)
        map = table.u32(8).flatMap { $0 == 0 ? nil : Int($0) }
    }

    /// How much an axis counts at a value: all of it at the peak, less towards the ends, and nothing past them.
    private static func weight(of value: Double, from start: Double, peak: Double, to end: Double) -> Double {
        if peak == 0 || start > peak || peak > end || (start < 0 && end > 0) || value == peak { return 1 }
        if value <= start || value >= end { return 0 }
        return value < peak ? (value - start) / (peak - start) : (end - value) / (end - peak)
    }

    /// The nearest number of 2.14 bits, which is what the specification has places be.
    private static func rounded(_ place: Double) -> Double { (place * 16384).rounded() / 16384 }

    /// Where a face is on each axis, from -1 to 1 with the default at 0; `nil` if the font spreads its places in a way that isn't read here.
    private static func place(of tables: FontTables) -> [Double]? {
        let avar = tables.table("avar")
        if let avar, avar.u16(0) != 1 { return nil }
        var record = 8
        return tables.axes.map { axis in
            let value = tables.variations[axis.tag] ?? axis.defaultValue
            let side = value < axis.defaultValue ? axis.defaultValue - axis.minimum : axis.maximum - axis.defaultValue
            let place = side == 0 ? 0 : rounded((value - axis.defaultValue) / side)
            guard let avar, let count = avar.u16(record) else { return place }
            let points = (0 ..< count).compactMap { index -> (from: Double, to: Double)? in
                guard let from = avar.i16(record + 2 + index * 4), let to = avar.i16(record + 4 + index * 4) else { return nil }
                return (Double(from) / 16384, Double(to) / 16384)
            }
            record += 2 + count * 4
            guard let next = points.firstIndex(where: { $0.from >= place }), next > 0 else { return place }
            let (low, high) = (points[next - 1], points[next])
            return high.from == low.from ? high.to : rounded(low.to + (high.to - low.to) * (place - low.from) / (high.from - low.from))
        }
    }

    /// What is added to a glyph's advance, in units.
    public func change(of glyph: UInt32) -> Double {
        var (outer, inner) = (0, Int(glyph))
        if let map {
            guard let format = table.u8(map), let entry = table.u8(map + 1), let count = format == 0 ? table.u16(map + 2) : table.u32(map + 2).map(Int.init), count > 0 else { return 0 }
            let size = (entry >> 4 & 3) + 1, start = map + (format == 0 ? 4 : 6) + min(inner, count - 1) * size
            var value = 0
            for offset in 0 ..< size { value = value << 8 | (table.u8(start + offset) ?? 0) }
            let bits = (entry & 15) + 1
            (outer, inner) = (value >> bits, value & (1 << bits - 1))
        }
        guard let count = table.u16(store + 6), outer < count, let data = table.u32(store + 8 + outer * 4).map({ store + Int($0) }),
              let rows = table.u16(data), inner < rows, let words = table.u16(data + 2), let regions = table.u16(data + 4) else { return 0 }
        // The first changes of a row are twice as wide as the others.
        let isLong = words & 0x8000 != 0, wide = min(words & 0x7FFF, regions), narrow = isLong ? 2 : 1
        var place = data + 6 + regions * 2 + inner * (wide * narrow * 2 + (regions - wide) * narrow), change = 0.0
        for index in 0 ..< regions {
            let size = index < wide ? narrow * 2 : narrow, region = table.u16(data + 6 + index * 2) ?? weights.count
            let value: Int? = switch size {
            case 1: table.u8(place).map { Int(Int8(truncatingIfNeeded: $0)) }
            case 2: table.i16(place)
            default: table.u32(place).map { Int(Int32(bitPattern: $0)) }
            }
            if region < weights.count { change += Double(value ?? 0) * weights[region] }
            place += size
        }
        return change
    }
}
