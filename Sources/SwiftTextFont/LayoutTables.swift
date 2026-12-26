// What a face's layout tables say: the features it has, and how it is set from top
// to bottom.

extension FontTables {
    /// The tags of the features in GSUB and GPOS, with the name a stylistic set or character variant gives itself.
    public var layoutFeatures: [String: String?] {
        var features: [String: String?] = [:]
        for name in ["GSUB", "GPOS"] {
            guard let table = table(name), let list = table.u16(6), let count = table.u16(list) else { continue }
            for index in 0 ..< count {
                let record = list + 2 + index * 6
                guard let tag = table.tag(record), let offset = table.u16(record + 4) else { continue }
                var own: String?
                if tag.hasPrefix("ss") || tag.hasPrefix("cv"), let parameters = table.u16(list + offset), parameters != 0 {
                    // The first value is the version of a set's parameters, or the format of a variant's.
                    own = table.u16(list + offset + parameters + 2).flatMap { self.name($0)?.string }
                }
                if let known = features[tag], known != nil { continue }
                features[tag] = .some(own)
            }
        }
        return features
    }

    /// Whether letters that are made to run the other way, as Latin ones from right to left, are kerned with those
    /// beside them as they are written; if not, it is as they are drawn.
    ///
    /// Core Text does the first with fonts that kern in GPOS, or have only OpenType's tables, and the second
    /// with those that have kern, kerx or morx tables instead. Observed on macOS 27.0.1 with 401 installed fonts.
    public var kernsAsWritten: Bool {
        hasFeature("kern", in: "GPOS") || ["kern", "kerx", "morx", "mort"].allSatisfy { table($0) == nil }
    }

    /// Whether its GSUB table treats letters of all scripts alike: it is for no script but simple ones, and has the same features with the same lookups for each.
    ///
    /// QUIRK: Core Text makes a run of the letters of each script in a font that doesn't, but for one with a morx table, which it shapes with instead.
    /// Observed on macOS 27.0.1 with 207 installed fonts, and one whose GSUB was replaced by 356 others; `FontTablesTests` pins it.
    public var treatsScriptsAlike: Bool {
        guard table("morx") == nil, let table = table("GSUB"), let scripts = table.u16(4), let features = table.u16(6), let count = table.u16(scripts) else { return true }
        let simple: Set = ["DFLT", "latn", "cyrl", "grek", "hani", "kana", "hebr", "armn", "geor", "cher", "ogam", "runr"]
        /// A feature that a script has, and what it does.
        struct Feature: Equatable { var tag: String?, lookups: [Int?] }
        var first: [Feature]?
        for index in 0 ..< count {
            let record = scripts + 2 + index * 6
            guard let tag = table.tag(record), simple.contains(tag), let offset = table.u16(record + 4) else { return false }
            if count == 1 { return true }
            // What it has for a language that it doesn't tell apart.
            guard let language = table.u16(scripts + offset), language != 0 else { return false }
            let list = scripts + offset + language + 4
            let own = (0 ..< (table.u16(list) ?? 0)).map { number -> Feature in
                guard let feature = table.u16(list + 2 + number * 2) else { return Feature(tag: nil, lookups: []) }
                let record = features + 2 + feature * 6, start = features + (table.u16(record + 4) ?? 0)
                return Feature(tag: table.tag(record), lookups: (0 ..< (table.u16(start + 2) ?? 0)).map { table.u16(start + 4 + $0 * 2) })
            }
            if let first, first != own { return false }
            first = own
        }
        return true
    }

    /// Whether letters are joined at places that go up and down, as in Nastaliq, by GPOS.
    public var joinsAtHeights: Bool { hasFeature("curs", in: "GPOS") }

    /// Whether GPOS has places for accents, on some letters at least.
    public var placesMarks: Bool { hasFeature("mark", in: "GPOS") }

    /// Whether letters are kerned by GPOS.
    public var kernsByPlaces: Bool { hasFeature("kern", in: "GPOS") }

    /// Whether GPOS has places for glyphs that go down: kerning, or less room for some.
    public var placesDownwards: Bool { ["vkrn", "vpal", "vhal"].contains { hasFeature($0, in: "GPOS") } }

    /// What GDEF has a glyph as: 1 for a letter, 2 for a ligature, 3 for a mark, or 0; `nil` where it classes none.
    public func glyphClass(of glyph: Int) -> Int? {
        guard let table = table("GDEF"), let classes = table.u16(4), classes != 0, let format = table.u16(classes) else { return nil }
        if format == 1 {
            guard let first = table.u16(classes + 2), let count = table.u16(classes + 4) else { return nil }
            return first ..< first + count ~= glyph ? table.u16(classes + 6 + (glyph - first) * 2) : 0
        }
        guard let count = table.u16(classes + 2) else { return nil }
        for index in 0 ..< count {
            let range = classes + 4 + index * 6
            if let first = table.u16(range), let last = table.u16(range + 2), first <= last, first ... last ~= glyph { return table.u16(range + 4) }
        }
        return 0
    }

    private func hasFeature(_ tag: String, in name: String) -> Bool {
        guard let table = table(name), let list = table.u16(6), let count = table.u16(list) else { return false }
        return (0 ..< count).contains { table.tag(list + 2 + $0 * 6) == tag }
    }

    /// A type of feature that a feat table lists, and how it can be set.
    public struct TypedFeature: Hashable, Sendable {
        /// Its number.
        public var identifier: Int
        /// What people are shown.
        public var name: String
        /// Whether only one of its settings is on at once.
        public var isExclusive: Bool
        /// The numbers and names of its settings, in the table's order.
        public var settings: [Setting]
        /// Which of the settings, by its place in them, an exclusive one has without a choice.
        public var defaultSetting: Int?

        /// One of the ways it can be set.
        public struct Setting: Hashable, Sendable {
            /// Its number.
            public var identifier: Int
            /// What people are shown.
            public var name: String
        }
    }

    /// The types of features of a font with Apple's tables for shaping, from its feat table.
    public var typedFeatures: [TypedFeature] {
        guard let feat = table("feat"), let count = feat.u16(4) else { return [] }
        return (0 ..< count).compactMap { index in
            let record = 12 + index * 12
            guard let identifier = feat.u16(record), let count = feat.u16(record + 2), let offset = feat.u32(record + 4).map(Int.init),
                  let flags = feat.u16(record + 8), let name = feat.u16(record + 10).flatMap({ self.name($0) })?.string else { return nil }
            let wanted = flags & 0x4000 != 0 ? flags & 0xFF : 0
            var usual: Int?, settings: [TypedFeature.Setting] = []
            for setting in 0 ..< count {
                guard let number = feat.u16(offset + setting * 4), let name = feat.u16(offset + setting * 4 + 2).flatMap({ self.name($0) })?.string else { continue }
                if setting == wanted { usual = settings.count }
                settings.append(.init(identifier: number, name: name))
            }
            return TypedFeature(identifier: identifier, name: name, isExclusive: flags & 0x8000 != 0, settings: settings, defaultSetting: usual)
        }
    }

    /// The box of a glyph's outline that glyf gives, with no size for a glyph that has none; nil for a face without the table, or on axes.
    public func outlineBox(_ glyph: Int) -> GlyphBounds? {
        guard axes.isEmpty, let glyf = table("glyf"), let loca = table("loca"), let isLong = table("head")?.i16(50).map({ $0 != 0 }) else { return nil }
        func start(_ glyph: Int) -> Int? { isLong ? loca.u32(glyph * 4).map(Int.init) : loca.u16(glyph * 2).map { $0 * 2 } }
        guard let from = start(glyph), let to = start(glyph + 1) else { return nil }
        guard to > from, let left = glyf.i16(from + 2), let bottom = glyf.i16(from + 4), let right = glyf.i16(from + 6), let top = glyf.i16(from + 8) else {
            return GlyphBounds(left: 0, bottom: 0, right: 0, top: 0)
        }
        // A glyph starts as far from its origin as hmtx says, wherever its points are.
        let start = horizontalBearing(glyph) ?? left
        return GlyphBounds(left: Double(start), bottom: Double(bottom), right: Double(start + right - left), top: Double(top))
    }

    /// Whether the usual ligatures of its morx table are for horizontal text alone.
    public var hasOnlyHorizontalLigatures: Bool {
        guard let morx = table("morx"), let chains = morx.u32(4) else { return false }
        var chain = 8, found = false
        for _ in 0 ..< min(chains, 64) {
            guard let length = morx.u32(chain + 4), let features = morx.u32(chain + 8), let subtables = morx.u32(chain + 12), length > 0 else { return false }
            // Which flag turns common ligatures (1) on (2).
            guard let ligatures = (0 ..< min(Int(features), 1024)).map({ chain + 16 + $0 * 12 }).first(where: { morx.u16($0) == 1 && morx.u16($0 + 2) == 2 }).flatMap({ morx.u32($0 + 4) }) else { chain += Int(length); continue }
            var subtable = chain + 16 + Int(features) * 12
            for _ in 0 ..< min(subtables, 1024) {
                guard let size = morx.u32(subtable), let coverage = morx.u32(subtable + 4), let flags = morx.u32(subtable + 8), size > 0 else { return false }
                if flags & ligatures != 0 {
                    // One of these bits is for vertical text alone, and the other for both.
                    if coverage & 0xA000_0000 != 0 { return false }
                    found = true
                }
                subtable += Int(size)
            }
            chain += Int(length)
        }
        return found
    }

    /// Whether its outlines are PostScript ones.
    public var isCompact: Bool { table("CFF ") != nil || table("CFF2") != nil }

    /// Whether its glyphs are drawn so that the middle of a line of vertical text is at their origins.
    public var isCenteredForVerticalText: Bool { (table("head")?.u16(16) ?? 0) & 0x20 != 0 }

    /// How far a glyph moves the pen, from hmtx, before any axis changes that.
    public func horizontalAdvance(_ glyph: Int) -> Int? {
        guard let hmtx = table("hmtx"), let count = table("hhea")?.u16(34), count > 0 else { return nil }
        return hmtx.u16(min(glyph, count - 1) * 4)
    }

    /// How far to the right of its origin a glyph starts, from hmtx.
    private func horizontalBearing(_ glyph: Int) -> Int? {
        guard let hmtx = table("hmtx"), let count = table("hhea")?.u16(34), count > 0 else { return nil }
        return hmtx.i16(glyph < count ? glyph * 4 + 2 : count * 4 + (glyph - count) * 2)
    }

    /// How far the next glyph is below one, from vmtx; nil for a face not made to be set that way.
    public func verticalAdvance(_ glyph: Int) -> (advance: Int, bearing: Int)? {
        guard let vmtx = table("vmtx"), let count = table("vhea")?.u16(34), count > 0, let advance = vmtx.u16(min(glyph, count - 1) * 4),
              let bearing = vmtx.i16(glyph < count ? glyph * 4 + 2 : count * 4 + (glyph - count) * 2) else { return nil }
        return (advance, bearing)
    }

    /// The height of a glyph's vertical origin, from VORG.
    public func verticalOrigin(_ glyph: Int) -> Int? {
        guard let vorg = table("VORG"), let common = vorg.i16(4), let count = vorg.u16(6) else { return nil }
        return (0 ..< count).first { vorg.u16(8 + $0 * 4) == glyph }.flatMap { vorg.i16(10 + $0 * 4) } ?? common
    }

    /// The heights lines are set at from top to bottom without vmtx: OS/2's typographic ones, else the face's own.
    public var typographicHeights: (ascent: Int, descent: Int) {
        guard let os2 = table("OS/2"), let ascent = os2.i16(68), let descent = os2.i16(70), ascent != 0 || descent != 0 else {
            return (metrics.ascent, metrics.descent)
        }
        return (ascent, -descent)
    }
}
