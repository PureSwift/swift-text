/// A font file's bytes, in an array or in memory that something else keeps, such as a mapped file.
public struct FontData: Sendable {

    private enum Storage: @unchecked Sendable {
        case array([UInt8])
        case memory(UnsafeRawBufferPointer, owner: any AnyObject & Sendable)
    }

    private let storage: Storage

    public init(_ bytes: [UInt8]) { storage = .array(bytes) }

    /// Uses memory without copying it.
    ///
    /// - Parameters:
    ///   - memory: The bytes, which must stay as they are for as long as `owner` lives.
    ///   - owner: What keeps the memory; it is kept as long as this is.
    public init(unsafeMemory memory: UnsafeRawBufferPointer, owner: any AnyObject & Sendable) {
        storage = .memory(memory, owner: owner)
    }

    public var count: Int {
        switch storage {
        case .array(let bytes): bytes.count
        case .memory(let bytes, _): bytes.count
        }
    }

    /// Some bytes as one big-endian number; they must all be there.
    func number(_ offset: Int, _ count: Int) -> UInt32 {
        precondition(offset >= 0 && count <= 4 && offset <= self.count - count, "The offset is outside the font")
        var value: UInt32 = 0
        switch storage {
        case .array(let bytes):
            for index in offset ..< offset + count { value = value << 8 | UInt32(bytes[index]) }
        case .memory(let bytes, let owner):
            withExtendedLifetime(owner) {
                for index in offset ..< offset + count { value = value << 8 | UInt32(bytes[index]) }
            }
        }
        return value
    }

    func withUnsafeBytes<Result>(_ range: Range<Int>, _ body: (UnsafeRawBufferPointer) throws -> Result) rethrows -> Result {
        switch storage {
        case .array(let bytes): try bytes.withUnsafeBytes { try body(UnsafeRawBufferPointer(rebasing: $0[range])) }
        case .memory(let bytes, let owner): try withExtendedLifetime(owner) { try body(UnsafeRawBufferPointer(rebasing: bytes[range])) }
        }
    }
}

/// Part of a font file, such as one of its tables. Its numbers are big-endian, and `nil` past its end.
public struct TableBytes: Sendable {

    private let data: FontData
    private let range: Range<Int>

    public init(_ data: FontData) {
        self.data = data
        range = 0 ..< data.count
    }

    public init(_ bytes: [UInt8]) { self.init(FontData(bytes)) }

    private init(_ data: FontData, _ range: Range<Int>) { (self.data, self.range) = (data, range) }

    public var count: Int { range.count }

    private func number(_ offset: Int, _ count: Int) -> UInt32? {
        offset >= 0 && offset <= range.count - count ? data.number(range.lowerBound + offset, count) : nil
    }

    public func u8(_ offset: Int) -> Int? { number(offset, 1).map(Int.init) }

    public func u16(_ offset: Int) -> Int? { number(offset, 2).map(Int.init) }

    public func i16(_ offset: Int) -> Int? { number(offset, 2).map { Int(Int16(truncatingIfNeeded: $0)) } }

    public func u32(_ offset: Int) -> UInt32? { number(offset, 4) }

    /// A 16.16 number.
    public func fixed(_ offset: Int) -> Double? { u32(offset).map { Double(Int32(bitPattern: $0)) / 65536 } }

    /// A tag of four characters.
    public func tag(_ offset: Int) -> String? { u32(offset).map(FontFile.name) }

    /// Some of the bytes; `nil` if they aren't all there.
    public func slice(_ part: Range<Int>) -> TableBytes? {
        guard part.lowerBound >= 0, part.upperBound <= range.count else { return nil }
        return TableBytes(data, range.lowerBound + part.lowerBound ..< range.lowerBound + part.upperBound)
    }

    public func withUnsafeBytes<Result>(_ body: (UnsafeRawBufferPointer) throws -> Result) rethrows -> Result { try data.withUnsafeBytes(range, body) }
}

extension TableBytes: Hashable {

    /// Whether the bytes are the same, wherever they are.
    public static func == (first: TableBytes, second: TableBytes) -> Bool {
        first.count == second.count && first.withUnsafeBytes { first in second.withUnsafeBytes { first.elementsEqual($0) } }
    }

    public func hash(into hasher: inout Hasher) { withUnsafeBytes { hasher.combine(bytes: $0) } }
}
