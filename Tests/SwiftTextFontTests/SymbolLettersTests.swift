import SwiftTextFont
import Testing

@Suite struct SymbolLettersTests {
    private static func words(_ values: Int...) -> [UInt8] { values.flatMap { [UInt8(truncatingIfNeeded: $0 >> 8), UInt8(truncatingIfNeeded: $0)] } }

    /// A map of format 4 with a space, as glyph 3, and the symbols from U+F041 to U+F043, as glyphs 13 to 15.
    private static let segments = words(4, 40, 0, 6, 4, 1, 2) + words(0x20, 0xF043, 0xFFFF) + words(0) + words(0x20, 0xF041, 0xFFFF)
        + words(3 - 0x20, 13 - 0xF041, 1) + words(0, 0, 0)

    /// A `cmap` table with the same map for each platform and encoding.
    private static func table(_ kinds: [(platform: Int, encoding: Int)]) -> TableBytes {
        let start = 4 + kinds.count * 8
        return TableBytes(words(0, kinds.count) + kinds.flatMap { words($0.platform, $0.encoding, 0, start) } + segments)
    }

    /// Only what the Unicode map lists is there: the symbols don't stand for letters.
    @Test func unicodeMapIsTakenAtItsWord() throws {
        let letters = try #require(SymbolLetters(cmap: Self.table([(0, 3), (3, 0)])))
        #expect(letters.glyph(for: " ") == 3)
        #expect(letters.glyph(for: "A") == nil && letters.glyph(for: "\u{E9}") == nil)
        #expect(letters.glyph(for: "\u{F041}") == 13 && letters.glyph(for: "\u{F043}") == 15)
        #expect(letters.glyph(for: "\u{F044}") == nil)
    }

    /// A face with only a map of symbols, or with none, is not of this kind.
    @Test func othersAreNone() {
        #expect(SymbolLetters(cmap: Self.table([(3, 0)])) == nil)
        #expect(SymbolLetters(cmap: Self.table([(1, 0), (3, 0)])) == nil)
        #expect(SymbolLetters(cmap: Self.table([(0, 3), (3, 1)])) == nil)
        #expect(SymbolLetters(cmap: TableBytes([0, 0])) == nil)
    }
}
