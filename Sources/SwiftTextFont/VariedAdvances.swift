// How far glyphs of a variable font move the pen at a place on its axes, from the tables that
// OpenType has for it: HVAR for text that goes across, and VVAR for text that goes down.

/// What a place on a variable font's axes adds to its glyphs' advances, with parts of units.
public struct VariedAdvances: Sendable {

    private let table: TableBytes
    private let changes: VariedValues
    /// Where the table maps glyphs to its changes of advances; `nil` if they are in the order of the glyphs.
    private let map: Int?
    /// Where a table for vertical text maps glyphs to the changes of the room above them; `nil` if it has none.
    private let topMap: Int?

    /// The advances of a face where it is on its axes; `nil` if it has no HVAR table, or VVAR for vertical text, or one of a newer kind.
    public init?(_ tables: FontTables, isVertical: Bool = false) {
        guard let table = tables.table(isVertical ? "VVAR" : "HVAR"), table.u16(0) == 1, let store = table.u32(4).map(Int.init),
              let changes = VariedValues(table, store: store, of: tables) else { return nil }
        (self.table, self.changes) = (table, changes)
        map = table.u32(8).flatMap { $0 == 0 ? nil : Int($0) }
        topMap = isVertical ? table.u32(12).flatMap { $0 == 0 ? nil : Int($0) } : nil
    }

    /// What is added to a glyph's advance, in units.
    public func change(of glyph: UInt32) -> Double {
        guard let map else { return changes.change(outer: 0, inner: Int(glyph)) }
        return change(of: glyph, in: map)
    }

    /// Whether the table says how the room above glyphs changes.
    public var hasTops: Bool { topMap != nil }

    /// What is added to the room above a glyph of vertical text, in units; 0 if the table doesn't say.
    public func topChange(of glyph: UInt32) -> Double {
        topMap.map { change(of: glyph, in: $0) } ?? 0
    }

    private func change(of glyph: UInt32, in map: Int) -> Double {
        guard let format = table.u8(map), let entry = table.u8(map + 1), let count = format == 0 ? table.u16(map + 2) : table.u32(map + 2).map(Int.init), count > 0 else { return 0 }
        let size = (entry >> 4 & 3) + 1, start = map + (format == 0 ? 4 : 6) + min(Int(glyph), count - 1) * size
        var value = 0
        for offset in 0 ..< size { value = value << 8 | (table.u8(start + offset) ?? 0) }
        let bits = (entry & 15) + 1
        return changes.change(outer: value >> bits, inner: value & (1 << bits - 1))
    }
}
