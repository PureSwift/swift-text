// How far glyphs of a variable font move the pen at a place on its axes, from the tables that
// OpenType has for it, HVAR.

/// What a place on a variable font's axes adds to its glyphs' advances, with parts of units.
public struct VariedAdvances: Sendable {

    private let table: TableBytes
    private let changes: VariedValues
    /// Where the table maps glyphs to its changes; `nil` if they are in the order of the glyphs.
    private let map: Int?

    /// The advances of a face where it is on its axes; `nil` if it has no HVAR table, or one of a newer kind.
    public init?(_ tables: FontTables) {
        guard let table = tables.table("HVAR"), table.u16(0) == 1, let store = table.u32(4).map(Int.init),
              let changes = VariedValues(table, store: store, of: tables) else { return nil }
        (self.table, self.changes) = (table, changes)
        map = table.u32(8).flatMap { $0 == 0 ? nil : Int($0) }
    }

    /// What is added to a glyph's advance, in units.
    public func change(of glyph: UInt32) -> Double {
        guard let map else { return changes.change(outer: 0, inner: Int(glyph)) }
        guard let format = table.u8(map), let entry = table.u8(map + 1), let count = format == 0 ? table.u16(map + 2) : table.u32(map + 2).map(Int.init), count > 0 else { return 0 }
        let size = (entry >> 4 & 3) + 1, start = map + (format == 0 ? 4 : 6) + min(Int(glyph), count - 1) * size
        var value = 0
        for offset in 0 ..< size { value = value << 8 | (table.u8(start + offset) ?? 0) }
        let bits = (entry & 15) + 1
        return changes.change(outer: value >> bits, inner: value & (1 << bits - 1))
    }
}
