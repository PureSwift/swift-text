#if Shaping
import FontConfig
import CFontConfig
import FreeTypeSwift

/// Finds fonts for characters a text's own font lacks.
public protocol FontFallback: Sendable {

    /// A face that can draw `character`, in place of `face`; `nil` if there is none. Asked for each
    /// such character as text is shaped, so an answer that takes work should be kept.
    func face(for character: Character, insteadOf face: FontFace, language: String?) -> FontFace?

    /// The face that stands in for another in text set from top to bottom, if it isn't the one that was found
    /// here for text that goes across. By default it is that one. A ``TextShaper`` keeps the answer for characters
    /// of one scalar as it keeps the face.
    func upright(_ face: FontFace, insteadOf own: FontFace) -> FontFace

    /// A font of a face that was found here, with what else it needs, such as line heights of its own or
    /// tracking. Its face and size stay. By default it stays as it is. A ``TextShaper`` keeps the answer, so
    /// it must be the same each time.
    func adjusted(_ font: Font) -> Font

    /// A number that is another whenever ``face(for:insteadOf:language:)`` may answer differently than it did, as after fonts
    /// are installed; `nil`, the default, if that can't be told. While it stays the same a ``TextShaper`` keeps the answers
    /// for characters of one scalar, and doesn't ask again for each text.
    var changeCount: Int? { get }
}

extension FontFallback {

    public func upright(_ face: FontFace, insteadOf own: FontFace) -> FontFace { face }

    public func adjusted(_ font: Font) -> Font { font }

    public var changeCount: Int? { nil }
}

/// Falls back to the first of a list of faces that has the character.
public struct FallbackList: FontFallback {

    public var faces: [FontFace]

    public init(_ faces: [FontFace]) {
        self.faces = faces
    }

    public func face(for character: Character, insteadOf face: FontFace, language: String?) -> FontFace? {
        faces.first { $0.covers(character) }
    }

    /// The list is a value, so a shaper's copy of it doesn't change.
    public var changeCount: Int? { 0 }
}

/// Falls back to the installed font FontConfig finds closest to the text's own, in family, weight,
/// slant and width.
public final class SystemFontFallback: FontFallback {

    public static let shared = SystemFontFallback()

    private struct Request: Hashable {
        let character: Character
        let face: FontFace
        let language: String?
    }

    /// Where a face is: its file, its place in it, and the axes FontConfig sets for it.
    private struct Location: Hashable {
        let path: String
        let index: Int
        let variations: [String: Double]
    }

    /// What a face looks like, by FontConfig's scales.
    private struct Look {
        var values: [Pattern.Key: Int32] = [:]
    }

    private struct State {
        /// How the faces text was in look.
        var looks: [FontFace: Look] = [:]
        /// Answers so far; `nil` for a character no font has.
        var answers: [Request: FontFace?] = [:]
        /// Faces opened so far, so that each is opened once; `nil` for a file that doesn't open.
        var faces: [Location: FontFace?] = [:]
    }

    private let state = Locked(State())

    public init() {}

    /// What it found for a character is kept for as long as the process runs.
    public var changeCount: Int? { 0 }

    public func face(for character: Character, insteadOf face: FontFace, language: String?) -> FontFace? {
        let request = Request(character: character, face: face, language: language)
        return state.withLock { state in
            if let known = state.answers[request] { return known }
            var answer: FontFace?
            let look = state.looks[face] ?? Self.look(of: face)
            state.looks[face] = look
            if let location = Self.find(request, look: look) {
                let found: FontFace?
                if let known = state.faces[location] {
                    found = known
                } else {
                    found = try? FontFace(path: location.path, index: location.index, variations: location.variations)
                    state.faces[location] = .some(found)
                }
                // FontConfig always answers with some font, whether or not it has the character.
                if let found, found.covers(character) { answer = found }
            }
            state.answers[request] = .some(answer)
            return answer
        }
    }

    private static func look(of face: FontFace) -> Look {
        var look = Look()
        if let file = face.file,
           let described = FontConfiguration.faces(inFile: file.path)
               .first(where: { Int($0.integer(for: .index) ?? 0) & 0xFFFF == file.index }) {
            for key in [Pattern.Key.weight, .slant, .width] {
                // A variable font has a range here instead, which the axes below settle.
                look.values[key] = described.integer(for: key)
            }
        }
        if let weight = face.variations["wght"] {
            look.values[.weight] = FcWeightFromOpenType(Int32(weight.rounded()))
        }
        return look
    }

    private static func find(_ request: Request, look: Look) -> Location? {
        let pattern = Pattern()
        for (key, value) in look.values {
            pattern.setInteger(value, for: key)
        }
        if !request.face.familyName.isEmpty {
            pattern.family = request.face.familyName
        }
        pattern.withUnsafePointer { pointer in
            if let characters = FcCharSetCreate() {
                for scalar in request.character.unicodeScalars where scalar.needsGlyph {
                    FcCharSetAddChar(characters, scalar.value)
                }
                FcPatternAddCharSet(pointer, FC_CHARSET, characters)
                FcCharSetDestroy(characters)
            }
            if let language = request.language, let languages = FcLangSetCreate() {
                _ = language.withCString { tag in
                    tag.withMemoryRebound(to: FcChar8.self, capacity: language.utf8.count + 1) {
                        FcLangSetAdd(languages, $0)
                    }
                }
                FcPatternAddLangSet(pointer, FC_LANG, languages)
                FcLangSetDestroy(languages)
            }
        }
        let configuration = FontConfiguration.current
        _ = configuration.substitute(pattern: pattern, kind: FcMatchPattern)
        pattern.defaultSubstitutions()
        guard let match = configuration.match(pattern), let path = match.string(for: .file) else { return nil }
        // The low 16 bits are the face's place in its file, and the rest a variable font's instance.
        let index = Int(match.integer(for: .index) ?? 0)
        return Location(path: path, index: index & 0xFFFF,
                        variations: variations(match.string(for: "fontvariations")))
    }

    /// Reads FontConfig's `wght=400,wdth=100`.
    static func variations(_ string: String?) -> [String: Double] {
        var variations: [String: Double] = [:]
        for axis in string?.split(separator: ",") ?? [] {
            let parts = axis.split(separator: "=")
            if parts.count == 2, let value = Double(parts[1]) {
                variations[String(parts[0])] = value
            }
        }
        return variations
    }
}
#endif
