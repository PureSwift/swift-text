@testable import SwiftTextFont
import Testing

/// Numbers one after another, as font tables have them.
struct TableBuilder {
    var bytes: [UInt8] = []

    mutating func add8(_ values: Int...) { for value in values { bytes.append(UInt8(truncatingIfNeeded: value)) } }
    mutating func add16(_ values: Int...) { for value in values { bytes += [UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)] } }
    mutating func add32(_ values: Int...) { for value in values { add16(value >> 16, value) } }
    mutating func add(_ text: String) { bytes += Array(text.utf8) }

    var table: TableBytes { TableBytes(bytes) }
}

/// Tables made as OpenType describes them.
@Suite struct ColorGlyphsTests {
    /// Pictures of three glyphs in two sizes: one's own, another's mirrored, and one that refers to itself. The fourth has none.
    private var pictures: ColorGlyphs? {
        var sbix = TableBuilder()
        sbix.add16(1, 1)
        sbix.add32(2, 16, 16 + 68)
        for size in [40, 20] {
            sbix.add16(size, 72)
            // Five offsets, from the size's start.
            sbix.add32(24, 24 + 12, 24 + 22, 24 + 32, 24 + 32)
            sbix.add16(3, -2)
            sbix.add("png ")
            sbix.add32(size)
            for (kind, glyph) in [("flip", 0), ("dupe", 2)] {
                sbix.add16(0, 0)
                sbix.add(kind)
                sbix.add16(glyph)
            }
            // To the next size's start.
            sbix.bytes += [UInt8](repeating: 0, count: 12)
        }
        let table = sbix.table
        return ColorGlyphs(glyphCount: 4) { $0 == "sbix" ? table : nil }
    }

    @Test(arguments: [(1.0, 20), (20, 20), (20.5, 40), (400, 40)]) func theSmallestPictureThatIsLargeEnough(asked: Double, size: Int) throws {
        let picture = try #require(pictures?.picture(0, pixelsPerEm: asked))
        #expect(picture.pixelsPerEm == size && picture.bytes == TableBytes([0, 0, 0, UInt8(size)]) && picture.x == 3 && picture.y == -2 && !picture.isMirrored)
    }

    @Test func picturesOfOtherGlyphs() throws {
        let pictures = try #require(pictures), mirrored = try #require(pictures.picture(1, pixelsPerEm: 20))
        #expect(mirrored.isMirrored && mirrored.bytes == pictures.picture(0, pixelsPerEm: 20)?.bytes)
        #expect(pictures.picture(2, pixelsPerEm: 20) == nil && pictures.picture(3, pixelsPerEm: 20) == nil && pictures.picture(900, pixelsPerEm: 20) == nil)
    }

    @Test func layersHaveColorsOfTheFirstPalette() throws {
        var colr = TableBuilder(), cpal = TableBuilder()
        colr.add16(0, 2)
        colr.add32(14, 26)
        colr.add16(3)
        // The second glyph has more layers than there are.
        colr.add16(5, 0, 3, 6, 2, 2)
        colr.add16(7, 1, 8, 0xFFFF, 9, 77)
        cpal.add16(0, 2, 1, 2)
        cpal.add32(14)
        cpal.add16(0)
        cpal.add8(255, 0, 0, 255, 0, 51, 255, 102)
        let tables = ["COLR": colr.table, "CPAL": cpal.table], colors = try #require(ColorGlyphs(glyphCount: 10) { tables[$0] })
        let layers = try #require(colors.layers(5))
        #expect(layers == [GlyphLayer(glyph: 7, color: .init(red: 1, green: 0.2, blue: 0, alpha: 0.4)), GlyphLayer(glyph: 8, color: nil)])
        #expect(colors.layers(6) == nil && colors.layers(7) == nil)
    }

    @Test func fontsWithoutColors() {
        #expect(ColorGlyphs(glyphCount: 4) { _ in nil } == nil)
        #expect(ColorGlyphs(glyphCount: 4) { _ in TableBytes([0, 1, 0]) } == nil)
    }

    /// A CFF table with some strings of its own, and a top dictionary.
    private func compact(_ strings: [String], _ dictionary: [Int]) -> TableBytes {
        var table = TableBuilder()
        func index(_ objects: [[UInt8]]) {
            table.add16(objects.count)
            guard !objects.isEmpty else { return }
            table.add8(1, 1)
            var end = 1
            for object in objects {
                end += object.count
                table.add8(end)
            }
            for object in objects { table.bytes += object }
        }
        table.add8(1, 0, 4, 1)
        index([Array("Name".utf8)])
        index([dictionary.map { UInt8($0) }])
        index(strings.map { Array($0.utf8) })
        return table.table
    }

    @Test(arguments: ["Japan1", "Identity"])
    func collections(ordering: String) {
        // The registry and ordering are strings 391 and 392, and the supplement 6; a real number is skipped.
        #expect(FontTables.characterCollection(compact(["Adobe", ordering], [30, 0x1A, 0x5F, 17, 248, 27, 248, 28, 145, 12, 30])) == ordering)
    }

    @Test func fontsWithoutACollection() {
        #expect(FontTables.characterCollection(compact(["Adobe", "Japan1"], [139, 17])) == nil)
        #expect(FontTables.characterCollection(compact([], [248, 27, 248, 28, 145, 12, 30])) == nil)
        #expect(FontTables.characterCollection(TableBytes([1, 0, 4])) == nil)
    }
}
