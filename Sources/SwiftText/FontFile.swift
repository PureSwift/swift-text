#if Shaping
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Android)
import Android
#endif
import SwiftTextFont

#if canImport(Darwin)
/// Data that stays where it is for as long as this lives.
private final class MappedFile: @unchecked Sendable {

    private let data: NSData

    init?(path: String) {
        guard let data = try? NSData(contentsOfFile: path, options: .mappedIfSafe) else { return nil }
        self.data = data
    }

    var bytes: UnsafeRawBufferPointer { UnsafeRawBufferPointer(start: data.bytes, count: data.length) }
}
#else
/// A file mapped for as long as this lives. It isn't a `Data`, whose address Foundation marks so that leak checkers don't find it.
private final class MappedFile: @unchecked Sendable {

    let bytes: UnsafeRawBufferPointer

    init?(path: String) {
        let file = open(path, O_RDONLY | O_CLOEXEC)
        guard file >= 0 else { return nil }
        defer { close(file) }
        let count = Int(lseek(file, 0, SEEK_END))
        guard count > 0 else { return nil }
        let start: UnsafeMutableRawPointer? = mmap(nil, count, PROT_READ, MAP_PRIVATE, file, 0)
        // A failed mapping is at -1.
        guard let start, start != UnsafeMutableRawPointer(bitPattern: -1) else { return nil }
        bytes = UnsafeRawBufferPointer(start: start, count: count)
    }

    deinit { munmap(UnsafeMutableRawPointer(mutating: bytes.baseAddress!), bytes.count) }
}
#endif

extension FontFile {

    /// Reads a font file or collection from data, which is copied; `nil` for data that is neither.
    public init?(data: Data) { self.init(FontData([UInt8](data))) }

    /// Reads a font file, mapped from disk where it can be; `nil` if it can't be read or isn't a font.
    public init?(path: String) {
        if let file = MappedFile(path: path) {
            self.init(FontData(unsafeMemory: file.bytes, owner: file))
        } else if let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
            self.init(data: data)
        } else {
            return nil
        }
    }
}
#endif
