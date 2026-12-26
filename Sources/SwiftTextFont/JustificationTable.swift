/// How a font says its glyphs make a line wider or narrower: its `just` table, for horizontal text.
///
/// The table is described in Apple's TrueType Reference Manual:
/// https://developer.apple.com/fonts/TrueType-Reference-Manual/RM06/Chap6just.html
public struct JustificationTable: Sendable {
    /// How much room a glyph takes or gives, as parts of the font's size.
    public struct Behavior: Hashable, Sendable {
        /// How much wider and narrower its left side can become.
        public var growthBefore = 0.0, shrinkageBefore = 0.0
        /// How much wider and narrower its right side can become.
        public var growthAfter = 0.0, shrinkageAfter = 0.0
        /// Which glyphs are asked first when a line grows and when it shrinks, from 0 for those joined by a line.
        public var growthPriority = 0, shrinkagePriority = 0
        /// Whether it takes, or gives, all that is left when others can't.
        public var growsWithoutLimit = false, shrinksWithoutLimit = false
        /// The glyph that is drawn in the room after it, again and again; `nil` where that stays empty.
        public var filler: UInt16?
    }

    private let table: TableBytes
    /// Where the parts are that say each glyph's class, how it behaves, and what fills its room.
    private let classes: Int, behaviors: Int, fillers: Int, lookup: Int

    /// Reads a table; `nil` if it says nothing of horizontal text.
    public init?(_ table: TableBytes) {
        guard table.u16(4) == 0, let start = table.u16(6), start != 0, let classes = table.u16(start), let behaviors = table.u16(start + 2),
              let fillers = table.u16(start + 4) else { return nil }
        (self.table, self.classes, self.behaviors, self.fillers, lookup) = (table, classes, behaviors, fillers, start + 6)
    }

    /// How each glyph of a line behaves, which depends on those around it; `nil` for one that the font says nothing of.
    ///
    /// - Parameter glyphs: The glyphs from left to right.
    public func behaviors(of glyphs: [UInt16]) -> [Behavior?] {
        zip(glyphs, glyphClasses(of: glyphs)).map(behavior)
    }

    private func behavior(of glyph: UInt16, class number: Int) -> Behavior? {
        guard let offset = value(of: glyph, at: lookup), let count = table.u32(behaviors + offset) else { return nil }
        let first = behaviors + offset + 4
        guard let record = (0 ..< min(Int(count), 128)).lazy.map({ first + $0 * 24 }).first(where: { table.u32($0).map { Int($0 & 0x7F) } == number }),
              let growthBefore = table.fixed(record + 4), let shrinkageBefore = table.fixed(record + 8), let growthAfter = table.fixed(record + 12),
              let shrinkageAfter = table.fixed(record + 16), let growth = table.u16(record + 20), let shrinkage = table.u16(record + 22) else { return nil }
        return Behavior(growthBefore: growthBefore, shrinkageBefore: shrinkageBefore, growthAfter: growthAfter, shrinkageAfter: shrinkageAfter,
                        growthPriority: growth & 0xF, shrinkagePriority: shrinkage & 0xF, growsWithoutLimit: growth & 0x1000 != 0,
                        shrinksWithoutLimit: shrinkage & 0x1000 != 0, filler: filler(of: glyph, class: number))
    }

    private func filler(of glyph: UInt16, class number: Int) -> UInt16? {
        guard fillers != 0, let offset = value(of: glyph, at: fillers), offset != 0, let count = table.u32(fillers + offset) else { return nil }
        var action = fillers + offset + 4
        for _ in 0 ..< min(Int(count), 128) {
            guard let own = table.u16(action), let type = table.u16(action + 2), let length = table.u32(action + 4), length >= 8 else { return nil }
            // Added once, or as often as there is room.
            if own == number, type == 1 || type == 5 { return table.u16(action + (type == 1 ? 8 : 10)).map(UInt16.init) }
            action += Int(length)
        }
        return nil
    }

    /// Runs the state machine that gives glyphs their classes, which are 0 without one.
    private func glyphClasses(of glyphs: [UInt16]) -> [Int] {
        var numbers = [Int](repeating: 0, count: glyphs.count)
        let machine = classes + 8
        guard classes != 0, let coverage = table.u16(classes + 2), let width = table.u16(machine), width > 4, let kinds = table.u16(machine + 2),
              let states = table.u16(machine + 4), let entries = table.u16(machine + 6),
              let firstGlyph = table.u16(machine + kinds), let count = table.u16(machine + kinds + 2) else { return numbers }
        /// Which column a glyph is in; those the table doesn't have are in the second.
        func kind(_ glyph: UInt16) -> Int {
            let index = Int(glyph) - firstGlyph
            guard index >= 0, index < count, let kind = table.u8(machine + kinds + 4 + index), kind < width else { return 1 }
            return kind
        }
        // Some go through a line from its right.
        let order = coverage & 0x4000 == 0 ? Array(glyphs.indices) : glyphs.indices.reversed()
        var state = states, marked: Int?, position = 0, waits = 0
        while position <= order.count {
            let current = position < order.count ? order[position] : nil
            guard let entry = table.u8(machine + state + (current.map { kind(glyphs[$0]) } ?? 0)),
                  let next = table.u16(machine + entries + entry * 4), let flags = table.u16(machine + entries + entry * 4 + 2) else { break }
            if flags & 0x8000 != 0 { marked = current }
            if let marked, flags >> 7 & 0x7F != 0 { numbers[marked] = flags >> 7 & 0x7F }
            if let current, flags & 0x7F != 0 { numbers[current] = flags & 0x7F }
            state = next
            // One that stays at a glyph for ever is moved on.
            if flags & 0x4000 != 0, waits < 8 {
                waits += 1
            } else {
                position += 1
                waits = 0
            }
        }
        return numbers
    }

    /// The value that a lookup table has for a glyph.
    private func value(of glyph: UInt16, at start: Int) -> Int? {
        let glyph = Int(glyph)
        guard let format = table.u16(start) else { return nil }
        switch format {
        case 0:
            return table.u16(start + 2 + glyph * 2)
        case 2, 4, 6:
            guard let size = table.u16(start + 2), size >= 4, let count = table.u16(start + 4) else { return nil }
            // Units are in the order of their glyphs, by the last one of each.
            var low = 0, high = count
            while low < high {
                let middle = (low + high) / 2
                if (table.u16(start + 12 + middle * size) ?? 0xFFFF) < glyph { low = middle + 1 } else { high = middle }
            }
            let unit = start + 12 + low * size
            guard low < count, let last = table.u16(unit), last != 0xFFFF else { return nil }
            if format == 6 { return last == glyph ? table.u16(unit + 2) : nil }
            guard let first = table.u16(unit + 2), first <= glyph, let value = table.u16(unit + 4) else { return nil }
            return format == 2 ? value : table.u16(start + value + (glyph - first) * 2)
        case 8:
            guard let first = table.u16(start + 2), let count = table.u16(start + 4), glyph >= first, glyph < first + count else { return nil }
            return table.u16(start + 6 + (glyph - first) * 2)
        default:
            return nil
        }
    }
}
