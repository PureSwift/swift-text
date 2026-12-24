#if Shaping
import Foundation
import SwiftTextFont

/// Data that stays where it is for as long as this lives.
private final class KeptData: @unchecked Sendable {

    private let data: NSData

    init(_ data: NSData) { self.data = data }

    var bytes: UnsafeRawBufferPointer { UnsafeRawBufferPointer(start: data.bytes, count: data.length) }
}

extension FontFile {

    private init?(_ data: NSData) {
        let kept = KeptData(data)
        self.init(FontData(unsafeMemory: kept.bytes, owner: kept))
    }

    /// Reads a font file or collection; `nil` for data that is neither.
    public init?(data: Data) { self.init(data as NSData) }

    /// Reads a font file, mapped from disk where it can be; `nil` if it can't be read or isn't a font.
    public init?(path: String) {
        guard let data = try? NSData(contentsOfFile: path, options: .mappedIfSafe) else { return nil }
        self.init(data)
    }
}
#endif
