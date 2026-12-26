// Values that change along a variable font's axes, as the OpenType specification has them: an item variation store, and
// avar for how places are spread along the axes.

/// What a place on a variable font's axes adds to the values of a table.
struct VariedValues: Sendable {

    private let table: TableBytes
    private let store: Int
    /// How much each region of the axes counts at the place, from 0 to 1.
    private let weights: [Double]

    /// The changes in a table's store, which starts at an offset, where a face is on its axes; `nil` if it isn't one.
    init?(_ table: TableBytes, store: Int, of tables: FontTables) {
        guard store > 0, table.u16(store) == 1, let place = VariedValues.place(of: tables),
              let regions = table.u32(store + 2).map({ store + Int($0) }), table.u16(regions) == place.count, let count = table.u16(regions + 2) else { return nil }
        var weights: [Double] = []
        for region in 0 ..< count {
            var weight = 1.0
            for (axis, value) in place.enumerated() {
                let record = regions + 4 + (region * place.count + axis) * 6
                guard let start = table.i16(record), let peak = table.i16(record + 2), let end = table.i16(record + 4) else { return nil }
                weight *= VariedValues.weight(of: value * 16384, from: Double(start), peak: Double(peak), to: Double(end))
            }
            weights.append(weight)
        }
        (self.table, self.store, self.weights) = (table, store, weights)
    }

    /// How much an axis counts at a value: all of it at the peak, less towards the ends, and nothing past them.
    static func weight(of value: Double, from start: Double, peak: Double, to end: Double) -> Double {
        if peak == 0 || start > peak || peak > end || (start < 0 && end > 0) || value == peak { return 1 }
        if value <= start || value >= end { return 0 }
        return value < peak ? (value - start) / (peak - start) : (end - value) / (end - peak)
    }

    /// The nearest number of 2.14 bits, which is what the specification has places be.
    private static func rounded(_ place: Double) -> Double { (place * 16384).rounded() / 16384 }

    /// Where a face is on each axis, from -1 to 1 with the default at 0; `nil` if the font spreads its places in a way that isn't read here.
    static func place(of tables: FontTables) -> [Double]? {
        let avar = tables.table("avar")
        if let avar, avar.u16(0) != 1 { return nil }
        var record = 8
        return tables.axes.map { axis in
            // Places have 16 bits after the point, and Core Text drops the rest of one (observed on macOS 27.0.1).
            let value = ((tables.variations[axis.tag] ?? axis.defaultValue) * 65536).rounded(.down) / 65536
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

    /// What is added to a value, by the numbers its table has for it.
    func change(outer: Int, inner: Int) -> Double {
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
