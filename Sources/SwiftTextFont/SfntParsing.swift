import BinaryParsing

/// Runs a parser over `bytes` from an absolute offset, mapping a failure to
/// `SfntError.truncated`.
@inline(__always)
func parse<T>(_ bytes: [UInt8], at offset: Int, _ body: (inout ParserSpan) throws(ParsingError) -> T) throws(SfntError) -> T {
    guard offset >= 0, offset <= bytes.count else { throw .truncated }
    do {
        return try bytes.withParserSpan { (input: inout ParserSpan) throws(ParsingError) -> T in
            try input.seek(toAbsoluteOffset: offset)
            return try body(&input)
        }
    } catch {
        throw .truncated
    }
}

/// Four-character table tags as big-endian numbers.
enum SfntTag {
    static let trueTypeVersion: UInt32 = 0x0001_0000
    static let openType: UInt32 = 0x4F54_544F   // OTTO
    static let trueTypeApple: UInt32 = 0x7472_7565   // true
    static let collection: UInt32 = 0x7474_6366   // ttcf
    static let head: UInt32 = 0x6865_6164
    static let hhea: UInt32 = 0x6868_6561
    static let maxp: UInt32 = 0x6D61_7870
    static let hmtx: UInt32 = 0x686D_7478
    static let cmap: UInt32 = 0x636D_6170
    static let name: UInt32 = 0x6E61_6D65
    static let glyf: UInt32 = 0x676C_7966
    static let loca: UInt32 = 0x6C6F_6361
    static let cff: UInt32 = 0x4346_4620   // "CFF "
    static let cff2: UInt32 = 0x4346_4632
}
