#if Shaping
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import SwiftText
import SwiftTextFont

/// Where a face is.
public struct FontLocation: Hashable, Sendable {

    /// The font's file, or the number that ``FontLibrary`` gave a font made from data.
    public enum Source: Hashable, Sendable { case file(String), data(Int) }

    public var source: Source

    /// Which of the faces there it is.
    public var index: Int

    /// Where it is on its axes, by their tags, but for those at their defaults.
    public var variations: [UInt32: Double]

    public init(_ source: Source, index: Int = 0, variations: [UInt32: Double] = [:]) {
        self.source = source
        self.index = index
        self.variations = variations
    }

    /// The path of the font's file; `nil` for a font made from data.
    public var path: String? { if case .file(let path) = source { path } else { nil } }
}

/// The faces a program has opened. Each is opened once, so one asked for twice is the same object.
public final class FontLibrary: Sendable {

    public static let shared = FontLibrary()

    private struct State {
        var files: [FontLocation.Source: FontFile] = [:]
        var faces: [FontLocation: FontFace] = [:]
        var locations: [FontFace: FontLocation] = [:]
        /// Fonts from memory, by their numbers. They have bytes of their own, as Foundation marks the address of a
        /// `Data` on Linux so that leak checkers don't find it.
        var data: [FontFile] = []
    }

    private let state = Locked(State())

    init() {}

    /// Opens a face; `nil` if there is none there. Places past the ends of axes are at their ends.
    public func face(at location: FontLocation) -> FontFace? {
        state.withLock { state in
            if let face = state.faces[location] { return face }
            guard let file = Self.file(location.source, &state),
                  let plain = FontTables(file: file, face: location.index, variations: location.variations) else { return nil }
            // The same place, however it was asked for.
            var exact = location
            exact.variations = plain.variations
            let named = Dictionary(uniqueKeysWithValues: exact.variations.map { (FontFile.name($0.key), $0.value) })
            guard let face = state.faces[exact] ?? (try? FontFace(file: file, path: exact.path, index: exact.index, variations: named)) else { return nil }
            state.faces[exact] = face
            state.faces[location] = face
            state.locations[face] = exact
            return face
        }
    }

    /// The faces in a font file, with a variable font at its defaults.
    public func faces(in source: FontLocation.Source) -> [FontFace] {
        guard let count = state.withLock({ Self.file(source, &$0)?.faceCount }) else { return [] }
        return (0 ..< count).compactMap { face(at: FontLocation(source, index: $0)) }
    }

    /// The faces of a font in memory, which is copied once and kept.
    public func faces(data: Data) -> [FontFace] {
        guard let file = FontFile(FontData([UInt8](data))) else { return [] }
        let number = state.withLock { state -> Int in
            if let known = state.data.firstIndex(where: { $0.bytes.withUnsafeBytes { $0.elementsEqual(data) } }) { return known }
            state.data.append(file)
            return state.data.count - 1
        }
        return faces(in: .data(number))
    }

    /// Where a face that was opened here is; `nil` for another.
    public func location(of face: FontFace) -> FontLocation? { state.withLock { $0.locations[face] } }

    /// Reads a file again the next time it is asked for, as one may be where another was.
    public func forget(path: String) {
        state.withLock { state in
            state.files[.file(path)] = nil
            state.faces = state.faces.filter { $0.key.source != .file(path) }
        }
    }

    private static func file(_ source: FontLocation.Source, _ state: inout State) -> FontFile? {
        if let file = state.files[source] { return file }
        let file: FontFile? = switch source {
        case .file(let path): FontFile(path: path)
        case .data(let number): state.data.indices.contains(number) ? state.data[number] : nil
        }
        state.files[source] = file
        return file
    }
}
#endif
