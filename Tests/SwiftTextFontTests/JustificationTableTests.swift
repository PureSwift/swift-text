import SwiftTextFont
import Testing

@Suite struct JustificationTableTests {

    /// A `just` table in which glyph 5 is plain and glyph 6 grows, and is of another class after a glyph 7.
    private static func table(coverage: Int = 0) -> [UInt8] {
        func words(_ values: Int...) -> [UInt8] { values.flatMap { [UInt8(truncatingIfNeeded: $0 >> 8), UInt8(truncatingIfNeeded: $0)] } }
        func fixed(_ value: Double) -> [UInt8] { words(Int(value * 65536) >> 16, Int(value * 65536)) }
        // Classes: end, others, deleted, line end, and one for glyph 7 and one for glyph 6.
        let kinds = words(6, 2) + [5, 4]
        let states: [UInt8] = [0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 2]
        let machineHeader = 8, entries = machineHeader + kinds.count + states.count
        let machine = words(6, machineHeader, machineHeader + kinds.count, entries) + kinds + states
            // Nothing, on to the second state, and class 2 for this glyph.
            + words(machineHeader + kinds.count, 0) + words(machineHeader + kinds.count + 6, 0) + words(machineHeader + kinds.count, 2)
        let classes = words(0, coverage, 0, 1) + machine
        func record(_ number: Int, _ after: Double, _ flags: Int) -> [UInt8] {
            words(0, number) + fixed(0) + fixed(0) + fixed(after) + fixed(-0.125) + words(flags, 2)
        }
        let behaviors = words(0, 2) + record(0, 0.25, 1) + record(2, 0.5, 0x1000)
        // One action, which adds glyph 9 for class 2.
        let actions = words(0, 1) + words(2, 1) + words(0, 12) + words(9, 0)
        // A lookup of format 8 of the behaviors, and one of the actions; the offsets are from the start of their part.
        let start = 10, lookup = words(8, 6, 1, 0)
        let classesAt = start + 6 + lookup.count, behaviorsAt = classesAt + classes.count, fillersAt = behaviorsAt + behaviors.count + 4
        let fillers = words(8, 6, 1, 8) + actions
        // An offset of 0 would be one too, so the behaviors start 4 bytes in.
        return words(1, 0, 0, start, 0) + words(classesAt, behaviorsAt, fillersAt) + words(8, 6, 1, 4) + classes + words(0, 0) + behaviors + fillers
    }

    @Test func glyphsBehaveByTheirClass() throws {
        let table = try #require(JustificationTable(TableBytes(Self.table())))
        let behaviors = table.behaviors(of: [5, 6, 7, 6])
        #expect(behaviors[0] == nil && behaviors[2] == nil)
        let plain = try #require(behaviors[1]), after = try #require(behaviors[3])
        #expect(plain.growthAfter == 0.25 && plain.shrinkageAfter == -0.125 && plain.growthBefore == 0)
        #expect(plain.growthPriority == 1 && plain.shrinkagePriority == 2 && !plain.growsWithoutLimit && plain.filler == nil)
        #expect(after.growthAfter == 0.5 && after.growthPriority == 0 && after.growsWithoutLimit && after.filler == 9)
    }

    @Test func someTablesGoFromTheRight() throws {
        let table = try #require(JustificationTable(TableBytes(Self.table(coverage: 0x4000))))
        let behaviors = table.behaviors(of: [6, 7, 6])
        #expect(behaviors[0]?.growthAfter == 0.5 && behaviors[2]?.growthAfter == 0.25)
    }

    @Test func cutTablesAreRead() {
        #expect(JustificationTable(TableBytes([])) == nil)
        let whole = Self.table()
        // Wherever it ends, it is read without a crash.
        for count in whole.indices {
            _ = JustificationTable(TableBytes(Array(whole[..<count])))?.behaviors(of: [5, 6, 7, 6])
        }
    }
}
