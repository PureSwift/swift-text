/// Why a font file couldn't be read.
public enum SfntError: Error, Equatable, Sendable {

    /// The bytes aren't a TrueType, OpenType or font collection file.
    case notAFont

    /// The file ends before something it says is there, or points outside itself.
    case truncated

    /// The file has a table the reader needs missing, such as `head`.
    case missingTable

    /// The file uses something this reader doesn't read, such as outlines of a
    /// kind it can't decode yet.
    case unsupported

    /// A face index beyond the collection's last.
    case noSuchFace
}
