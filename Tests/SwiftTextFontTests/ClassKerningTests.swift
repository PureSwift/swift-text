import SwiftTextFont
import Testing

@Suite struct ClassKerningTests {
    private static func words(_ values: Int...) -> [UInt8] { values.flatMap { [UInt8(truncatingIfNeeded: $0 >> 8), UInt8(truncatingIfNeeded: $0)] } }
    private static func longs(_ values: Int...) -> [UInt8] { values.flatMap { words($0 >> 16, $0) } }

    /// A subtable of pairs: glyphs 5 and 6 are closer by 30, and 7 and 9 further by 12.
    private static func pairs(coverage: Int = 0) -> [UInt8] {
        let body = longs(2, 12, 1, 0) + words(5, 6, -30) + words(7, 9, 12)
        return longs(12 + body.count, coverage, 0) + body
    }

    /// A subtable of classes with rows of three values: glyphs 5 and 6 are of the second row, glyph 7 of the third; glyph 6 is of the
    /// second column and glyphs 8 and 9 of the third.
    private static func classes(coverage: Int = 2, tuples: Int = 0) -> [UInt8] {
        // A lookup of segments with one value each, and one of single glyphs; a row is six bytes.
        let left = words(2, 6, 2, 0, 0, 0) + words(6, 5, 6) + words(7, 7, 12)
        let right = words(6, 4, 3, 0, 0, 0) + words(6, 2) + words(8, 4) + words(9, 4)
        let values = words(0, 0, 0) + words(0, -10, -20) + words(0, 40, 50)
        let header = 28
        return longs(header + left.count + right.count + values.count, coverage, tuples)
            + longs(6, header, header + left.count, header + left.count + right.count) + left + right + values
    }

    private static func table(_ subtables: [[UInt8]], version: Int = 2) -> TableBytes {
        TableBytes(words(version, 0) + longs(subtables.count) + subtables.flatMap { $0 })
    }

    /// The classes are where a row starts and where a value is in it, in bytes.
    @Test func classesAreBytes() throws {
        let kerning = try #require(ClassKerning(Self.table([Self.pairs(), Self.classes()])))
        #expect(kerning.byClasses(left: 5, right: 6).asBytes == -10)
        #expect(kerning.byClasses(left: 6, right: 9).asBytes == -20)
        #expect(kerning.byClasses(left: 7, right: 6).asBytes == 40)
        #expect(kerning.byClasses(left: 7, right: 8).asBytes == 50)
        // Glyphs of no class are of the first row and the first column.
        #expect(kerning.byClasses(left: 4, right: 6).asBytes == 0)
        #expect(kerning.byClasses(left: 5, right: 10).asBytes == 0)
        // Read as numbers of values, they are twice as far: the second row's second value is the third row's last, and the third row's are
        // past the end.
        #expect(kerning.byClasses(left: 5, right: 6).asValues == 50)
        #expect(kerning.byClasses(left: 7, right: 8).asValues == 0)
    }

    @Test func pairsAreFound() throws {
        let kerning = try #require(ClassKerning(Self.table([Self.pairs(), Self.classes()])))
        #expect(kerning.byPairs(left: 5, right: 6) == -30)
        #expect(kerning.byPairs(left: 7, right: 9) == 12)
        #expect(kerning.byPairs(left: 6, right: 5) == 0)
        #expect(kerning.byPairs(left: 7, right: 8) == 0)
    }

    /// Subtables of several add up, and those that aren't for text across count for nothing.
    @Test func subtablesAddUp() throws {
        let two = try #require(ClassKerning(Self.table([Self.classes(), Self.classes(), Self.pairs(), Self.pairs()])))
        #expect(two.byClasses(left: 5, right: 6).asBytes == -20)
        #expect(two.byPairs(left: 5, right: 6) == -60)
        let others = try #require(ClassKerning(Self.table([Self.classes(), Self.classes(coverage: 0x8000_0002), Self.classes(coverage: 0x4000_0002),
                                                           Self.classes(tuples: 1), Self.pairs(coverage: 0x8000_0000)])))
        #expect(others.byClasses(left: 5, right: 6).asBytes == -10)
        #expect(others.byPairs(left: 5, right: 6) == 0)
    }

    /// A table without kerning by classes, or of an older kind, is none.
    @Test func othersAreNone() {
        #expect(ClassKerning(Self.table([Self.pairs()])) == nil)
        #expect(ClassKerning(Self.table([Self.classes()], version: 1)) == nil)
        #expect(ClassKerning(TableBytes([0, 2])) == nil)
        #expect(ClassKerning(Self.table([Array(Self.classes().prefix(20))])) == nil)
    }
}
