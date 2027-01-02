@testable import SwiftTextFont
import Testing

@Suite struct PairedShapingTests {
    private static func words(_ values: Int...) -> [UInt8] { values.flatMap { [UInt8(truncatingIfNeeded: $0 >> 8), UInt8(truncatingIfNeeded: $0)] } }
    private static func longs(_ values: Int...) -> [UInt8] { values.flatMap { words($0 >> 16, $0) } }

    private static let f: UInt32 = 10, i: UInt32 = 11, o: UInt32 = 12

    /// A table with one ligature, of `f` and `i`.
    ///
    /// - Parameter other: The flags of where anything else ends the wait for an `i`.
    private static func morx(kind: Int = 2, flags: Int = 1, other: Int = 0) -> TableBytes {
        let classes = words(8, 10, 2, 4, 5)
        // The start of the text, that of a line, and after an f; for the end, others, what was removed, the end of a line, f and i.
        let states = words(0, 0, 0, 0, 1, 0) + words(0, 0, 0, 0, 1, 0) + words(3, 3, 3, 3, 1, 2)
        let entries = words(0, 0, 0) + words(2, 0x8000, 0) + words(0, 0xA000, 0) + words(0, other, 0)
        let header = 28
        let body = longs(6, header, header + classes.count, header + classes.count + states.count, 0, 0, 0) + classes + states + entries
        let subtable = longs(12 + body.count, kind, flags) + body
        return TableBytes(words(2, 0) + longs(1) + longs(1, 16 + subtable.count, 0, 1) + subtable)
    }

    private static func shaping(_ tables: [String: TableBytes]) -> PairedShaping? { PairedShaping { tables[$0] } }

    @Test(arguments: [0, 0x4000]) func waitsBetweenLettersOfALigature(other: Int) throws {
        let shaping = try #require(Self.shaping(["morx": Self.morx(other: other)]))
        #expect(!shaping.isSteady(Self.f, Self.i))
        #expect(shaping.isSteady(Self.f, Self.o) && shaping.isSteady(Self.f, Self.f) && shaping.isSteady(Self.f, nil))
        #expect(shaping.isSteady(Self.i, Self.f) && shaping.isSteady(Self.o, Self.i) && shaping.isSteady(Self.o, nil))
    }

    /// Rules of other kinds may reach further than to the next glyph, but for those that are turned off.
    @Test func onlyOfLigaturesAndPairs() {
        #expect(Self.shaping([:])?.isSteady(Self.f, Self.i) == true)
        #expect(Self.shaping(["morx": Self.morx(kind: 1)]) == nil && Self.shaping(["morx": Self.morx(kind: 0x4000_0002)]) == nil)
        #expect(Self.shaping(["morx": Self.morx(kind: 1, flags: 2)])?.isSteady(Self.f, Self.i) == true)
        func kern(_ coverage: Int) -> [String: TableBytes] { ["kern": TableBytes(Self.words(0, 1, 0, 14, coverage, 0, 0, 0, 0))] }
        #expect(Self.shaping(kern(1)) != nil && Self.shaping(kern(0)) == nil && Self.shaping(kern(5)) == nil)
        func kerx(_ coverage: Int) -> [String: TableBytes] { ["kerx": TableBytes(Self.words(2, 0) + Self.longs(1, 12, coverage, 0))] }
        #expect(Self.shaping(kerx(0)) != nil && Self.shaping(kerx(2)) != nil && Self.shaping(kerx(1)) == nil && Self.shaping(kerx(4)) == nil)
    }

    // MARK: Lookups

    /// A GSUB or GPOS table with one lookup of one subtable.
    private static func layout(_ type: Int, flags: Int = 0, _ subtable: [UInt8]) -> TableBytes {
        TableBytes(words(1, 0, 0, 0, 10) + words(1, 4) + words(type, flags, 1, 8) + subtable)
    }

    private static func steady(_ type: Int, flags: Int = 0, isOfPlaces: Bool = false, _ subtable: [UInt8]) -> ((UInt32, UInt32?) -> Bool)? {
        let table = layout(type, flags: flags, subtable)
        let shaping = PairedShaping(substitutions: isOfPlaces ? [] : [0], places: isOfPlaces ? [0] : []) { $0 == (isOfPlaces ? "GPOS" : "GSUB") ? table : nil }
        return shaping.map { shaping in { shaping.isSteady($0, $1) } }
    }

    /// A ligature is waited for only where its first two letters are, which is so of longer ones too.
    @Test func ligaturesOfLookups() throws {
        // Of f, i and o: one ligature, in a set for f.
        let longer = Self.words(1, 8, 1, 14) + Self.words(1, 1, 10) + Self.words(1, 4) + Self.words(50, 3, 11, 12)
        let isSteady = try #require(Self.steady(4, longer))
        #expect(!isSteady(Self.f, Self.i))
        #expect(isSteady(Self.f, Self.o) && isSteady(Self.f, nil) && isSteady(Self.i, Self.o) && isSteady(Self.i, Self.f))
        // The same where the lookup is of the kind that says where another is.
        let extended = try #require(Self.steady(7, Self.words(1, 4) + Self.longs(8) + longer))
        #expect(!extended(Self.f, Self.i) && extended(Self.f, Self.o))
        #expect(Self.steady(4, flags: 2, longer) == nil)
    }

    @Test func contextsOfLookups() throws {
        // An i before an o, and an i after an o, each the only glyph of its set; then any i.
        let sets = Self.words(1, 1, 11) + Self.words(1, 1, 12)
        let before = try #require(Self.steady(6, Self.words(3, 0, 1, 14, 1, 20, 0) + sets))
        #expect(!before(Self.i, Self.o) && before(Self.o, Self.i) && before(Self.i, Self.f) && before(Self.i, nil))
        let after = try #require(Self.steady(6, Self.words(3, 1, 20, 1, 14, 0, 0) + sets))
        #expect(!after(Self.o, Self.i) && after(Self.i, Self.o) && after(Self.f, Self.i) && after(Self.i, nil))
        let single = try #require(Self.steady(1, Self.words(1, 6, 1) + Self.words(2, 1, 11, 12, 0)))
        #expect(!single(Self.i, nil) && !single(Self.o, Self.f) && single(Self.f, nil))
    }

    /// Only kerning that changes how far the first of two goes is of pairs.
    @Test func placesOfLookups() {
        func pairs(_ first: Int, _ second: Int) -> [UInt8] { Self.words(1, 10, first, second, 0) + Self.words(1, 1, 10) }
        #expect(Self.steady(2, isOfPlaces: true, pairs(4, 0))?(Self.f, Self.i) == true)
        #expect(Self.steady(2, isOfPlaces: true, pairs(1, 0)) == nil && Self.steady(2, isOfPlaces: true, pairs(4, 4)) == nil)
        #expect(Self.steady(3, isOfPlaces: true, pairs(4, 0)) == nil)
        // A table that isn't all there.
        #expect(PairedShaping(substitutions: [0]) { $0 == "GSUB" ? TableBytes([]) : nil } == nil)
    }
}
