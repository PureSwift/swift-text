/// A TrueType or OpenType file's bytes, and where the tables of each of its faces are.
///
/// ``SfntFont`` draws glyphs; this and ``FontTables`` tell what else a file says, without reading its outlines.
public struct FontFile: Sendable {
    /// The whole file.
    public let bytes: TableBytes
    /// Each face's tables, by tag.
    private let directories: [[UInt32: Range<Int>]]

    /// Reads a font file or collection; nil for bytes that are neither.
    public init?(_ data: FontData) {
        let file = TableBytes(data)
        guard let version = file.u32(0) else { return nil }
        let starts: [Int]
        if version == FontFile.tag("ttcf") {
            guard let count = file.u32(8), count > 0, count < 0x10000 else { return nil }
            starts = (0 ..< Int(count)).compactMap { file.u32(12 + $0 * 4).map(Int.init) }
        } else {
            starts = [0]
        }
        directories = starts.compactMap { FontFile.directory(file, at: $0) }
        guard !directories.isEmpty, directories.count == starts.count else { return nil }
        bytes = file
    }

    /// How many faces are in the file: one, but for a collection.
    public var faceCount: Int { directories.count }

    /// The tags of a face's tables, in order.
    public func tags(face: Int) -> [UInt32] { directories.indices.contains(face) ? directories[face].keys.sorted() : [] }

    /// A table of a face.
    public func table(_ tag: UInt32, face: Int) -> TableBytes? {
        guard directories.indices.contains(face), let range = directories[face][tag] else { return nil }
        return bytes.slice(range)
    }

    /// The number of a four-character tag.
    public static func tag(_ name: String) -> UInt32 { name.utf8.prefix(4).reduce(0) { $0 << 8 | UInt32($1) } }

    /// The four characters of a tag's number.
    public static func name(_ tag: UInt32) -> String {
        String([24, 16, 8, 0].map { Character(Unicode.Scalar(UInt8(truncatingIfNeeded: tag >> $0))) })
    }

    /// A font file of some tables; nil if there are none.
    public static func bytes(of tables: [(tag: UInt32, bytes: TableBytes)]) -> [UInt8]? {
        guard !tables.isEmpty else { return nil }
        let tables = tables.sorted { $0.tag < $1.tag }
        func bytes(_ value: UInt32) -> [UInt8] { withUnsafeBytes(of: value.bigEndian, Array.init) }
        let isCompact = tables.contains { $0.tag == tag("CFF ") || $0.tag == tag("CFF2") }
        var file = bytes(isCompact ? tag("OTTO") : 0x10000) + [UInt8(tables.count >> 8), UInt8(tables.count & 0xFF)] + [0, 0, 0, 0, 0, 0]
        var offset = 12 + tables.count * 16
        for table in tables {
            file.append(contentsOf: bytes(table.tag) + bytes(0) + bytes(UInt32(offset)) + bytes(UInt32(table.bytes.count)))
            offset += (table.bytes.count + 3) & ~3
        }
        for table in tables {
            table.bytes.withUnsafeBytes { file.append(contentsOf: $0) }
            file.append(contentsOf: [UInt8](repeating: 0, count: -table.bytes.count & 3))
        }
        return file
    }

    private static let versions: Set<UInt32> = [0x0001_0000, tag("OTTO"), tag("true"), tag("typ1")]

    /// A face's table directory; nil if it isn't one, or a table is outside the file.
    private static func directory(_ file: TableBytes, at start: Int) -> [UInt32: Range<Int>]? {
        guard let version = file.u32(start), versions.contains(version), let count = file.u16(start + 4), count > 0 else { return nil }
        var tables: [UInt32: Range<Int>] = [:]
        for index in 0 ..< count {
            let record = start + 12 + index * 16
            guard let tag = file.u32(record), let offset = file.u32(record + 8).map(Int.init), let length = file.u32(record + 12).map(Int.init),
                  offset + length <= file.count else { return nil }
            tables[tag] = offset ..< offset + length
        }
        return tables
    }
}
