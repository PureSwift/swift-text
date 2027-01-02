/// The Unicode map of a face that also has a map of symbols, which puts its glyphs at U+F020 and after.
///
/// Such a face is often asked for the characters from U+0020 to U+00FF in place of those, as older software did. A face that has a
/// Unicode map of its own says what it has for them, and is to be taken at its word.
public struct SymbolLetters: Sendable {
    private let map: CharacterMap
    private let bytes: [UInt8]

    /// Reads a `cmap` table; `nil` if it has no map of symbols, or no Unicode map.
    public init?(cmap: TableBytes) {
        guard let count = cmap.u16(2) else { return nil }
        let isOfSymbols = (0 ..< count).contains { cmap.u16(4 + $0 * 8) == 3 && cmap.u16(6 + $0 * 8) == 0 }
        guard isOfSymbols else { return nil }
        let bytes = cmap.withUnsafeBytes { Array($0) }
        guard let map = try? CharacterMap(bytes: bytes, offset: 0, length: bytes.count) else { return nil }
        (self.map, self.bytes) = (map, bytes)
    }

    /// The glyph the Unicode map has for a character, or `nil` if it has none.
    public func glyph(for scalar: Unicode.Scalar) -> UInt32? {
        map.glyph(for: scalar.value, in: bytes).map(UInt32.init)
    }
}
