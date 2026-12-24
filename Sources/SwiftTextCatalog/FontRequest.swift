#if Shaping
/// What is asked of a font: any of its names, and its traits.
public struct FontRequest: Hashable, Sendable {
    /// Its PostScript name, or another it goes by.
    public var name: String?
    /// The name people are shown.
    public var displayName: String?
    /// Its family's name, and its style's.
    public var family: String?, style: String?
    /// What it must be.
    public var kinds: FontTraits.Kinds?
    /// Its weight, width and slant.
    public var weight: Double?, width: Double?, slant: Double?

    /// A request for a font of a family and style, or of a name.
    public init(name: String? = nil, family: String? = nil, style: String? = nil) { (self.name, self.family, self.style) = (name, family, style) }

    /// Whether it asks for nothing.
    public var isEmpty: Bool { self == FontRequest() }

    /// The traits to be most like.
    var traits: FontTraits {
        let kinds = kinds ?? []
        return FontTraits(kinds: kinds, weight: weight ?? (kinds.contains(.bold) ? 0.4 : 0),
                          width: width ?? (kinds.contains(.condensed) ? -FontTraits.expandedWidth : kinds.contains(.expanded) ? FontTraits.expandedWidth : 0),
                          slant: slant ?? (kinds.contains(.italic) ? FontTraits.italicSlant : 0))
    }

    /// Whether a font is what it asks for.
    func matches(_ font: FontCatalog.Entry, ignoringTraits: Bool = false) -> Bool {
        func isSame(_ wanted: String?, _ names: String...) -> Bool { wanted.map { wanted in names.contains { $0.caseInsensitively(equals: wanted) } } ?? true }
        // A family's name finds all of its fonts where a font's name is asked for, as in Core Text (observed on
        // macOS 27.0.1 with "Arial").
        guard isSame(name, font.name, font.fullName, font.family), isSame(displayName, font.fullName), isSame(family, font.family), isSame(style, font.style) else { return false }
        if ignoringTraits { return true }
        if let kinds, !font.traits.kinds.isSuperset(of: kinds.intersection(.ofFaces)) { return false }
        if let weight, abs(font.traits.weight - weight) > 0.1 { return false }
        if let width, abs(font.traits.width - width) > 0.1 { return false }
        if let slant, (font.traits.slant > 0) != (slant > 0) { return false }
        return true
    }
}

extension String {
    func caseInsensitively(equals other: String) -> Bool { self == other || lowercased() == other.lowercased() }
}
#endif
