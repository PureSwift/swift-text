/// A font file's bytes, in an array or in memory that something else keeps, such as a mapped file.
public struct FontData: Sendable {

    /// The bytes, unless they are in ``memory``.
    private let array: [UInt8]

    /// Memory that ``owner`` keeps. The two aren't an enum's, which would mark the owner's address so that leak
    /// checkers don't find it.
    private nonisolated(unsafe) let memory: UnsafeRawBufferPointer?
    private let owner: (any AnyObject & Sendable)?

    public init(_ bytes: [UInt8]) {
        array = bytes
        memory = nil
        owner = nil
    }

    /// Uses memory without copying it.
    ///
    /// - Parameters:
    ///   - memory: The bytes, which must stay as they are for as long as `owner` lives.
    ///   - owner: What keeps the memory; it is kept as long as this is.
    public init(unsafeMemory memory: UnsafeRawBufferPointer, owner: any AnyObject & Sendable) {
        array = []
        self.memory = memory
        self.owner = owner
    }

    public var count: Int { memory?.count ?? array.count }

    /// Some bytes as one big-endian number; they must all be there.
    func number(_ offset: Int, _ count: Int) -> UInt32 {
        precondition(offset >= 0 && count <= 4 && offset <= self.count - count, "The offset is outside the font")
        var value: UInt32 = 0
        if let memory {
            withExtendedLifetime(owner) {
                for index in offset ..< offset + count { value = value << 8 | UInt32(memory[index]) }
            }
        } else {
            for index in offset ..< offset + count { value = value << 8 | UInt32(array[index]) }
        }
        return value
    }

    func withUnsafeBytes<Result>(_ range: Range<Int>, _ body: (UnsafeRawBufferPointer) throws -> Result) rethrows -> Result {
        guard let memory else { return try array.withUnsafeBytes { try body(UnsafeRawBufferPointer(rebasing: $0[range])) } }
        return try withExtendedLifetime(owner) { try body(UnsafeRawBufferPointer(rebasing: memory[range])) }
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
