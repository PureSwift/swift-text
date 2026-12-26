/// What the tables of one face of a font file say of it, at a place on its variation axes.
public struct FontTables: Sendable {
    /// The file the face is in.
    public let file: FontFile
    /// Which of the file's faces it is.
    public let face: Int
    /// The face's variation axes.
    public let axes: [Axis]
    /// Where on each axis this is, in their order.
    public let location: [Double]
    /// How many units make the font's size.
    public let unitsPerEm: Int
    /// How many glyphs there are.
    public let glyphCount: Int
    /// The face's heights where it is on its axes, in units.
    public private(set) var metrics: Metrics
    /// The heights of its capital and small letters.
    private let letterHeights: (capital: LetterHeight, small: LetterHeight)

    /// The font's named places, with where each is by its axes' tags.
    public let instances: [Instance]

    /// The names by their numbers.
    private let names: [Int: [Name]]
    /// The PostScript name.
    public let postScriptName: String?

    /// How much further apart letters go, in units, at each size the font says it for.
    private let trackings: [(size: Double, value: Double)]

    /// A place on the axes that the font names.
    public struct Instance: Hashable, Sendable {
        /// What it is called.
        public var name: String
        /// Where it is, by the axes' tags.
        public var location: [UInt32: Double]
        /// Its PostScript name, if the font gives it one.
        public var postScriptName: String?
    }

    /// A direction a variable font changes in.
    public struct Axis: Hashable, Sendable {
        /// The axis' tag.
        public var tag: UInt32
        /// The least, default and greatest places on it.
        public var minimum: Double, defaultValue: Double, maximum: Double
        /// Whether people shouldn't be shown it.
        public var isHidden: Bool
        /// Its name, if the font gives one.
        public var name: String?
    }

    /// Heights, in units; the descent is how far below the baseline.
    public struct Metrics: Hashable, Sendable {
        /// The heights a line needs.
        public var ascent = 0, descent = 0, lineGap = 0
        /// The heights of capital letters and of an x.
        public var capHeight = 0.0, xHeight = 0.0
    }

    /// A height of letters at the axes' defaults, or 0 where the font doesn't give it, and the one it has where that and what the axes add are 0.
    private struct LetterHeight: Sendable {
        var given: Double, measured: Double

        /// With what the axes add, which is rounded alone, as Core Text does. Observed on macOS 27.0.1 with SF Compact and New York, whose
        /// small letters have a height of 0 to which the axes add.
        func changed(by change: Double) -> Double {
            let height = given + change.rounded()
            return height == 0 ? measured : height
        }
    }

    private struct Name: Sendable { var id: Int, language: String?, rank: Int, string: String }

    /// Reads a face, with places on axes by tag; nil if it lacks the tables every font has.
    /// `letterHeight` measures a letter, for a face that doesn't say how tall its letters are.
    public init?(file: FontFile, face: Int = 0, variations: [UInt32: Double] = [:], letterHeight: (Unicode.Scalar) -> Double = { _ in 0 }) {
        func table(_ name: String) -> TableBytes? { file.table(FontFile.tag(name), face: face) }
        guard let head = table("head"), let units = head.u16(18), units > 0, let glyphs = table("maxp")?.u16(4) else { return nil }
        (self.file, self.face, unitsPerEm, glyphCount) = (file, face, units, glyphs)
        let names = Dictionary(grouping: table("name").map(FontTables.names) ?? [], by: \.id)
        func name(_ id: Int) -> String? { FontTables.choose(id, from: names, languages: ["en"])?.string }
        let axes = table("fvar").map { FontTables.axes($0, name: name) } ?? []
        instances = table("fvar").map { FontTables.instances($0, axes: axes, name: name) } ?? []
        (self.names, self.axes) = (names, axes)
        postScriptName = name(6)
        trackings = table("trak").map(FontTables.trackings) ?? []
        location = axes.map { min(max(variations[$0.tag] ?? $0.defaultValue, $0.minimum), $0.maximum) }

        var metrics = Metrics()
        if let hhea = table("hhea") {
            metrics.ascent = hhea.i16(4) ?? 0
            metrics.descent = -(hhea.i16(6) ?? 0)
            metrics.lineGap = hhea.i16(8) ?? 0
        }
        /// A height from OS/2, else one between that of a flat letter and that of a round one, which is taller. Core Text takes the middle, in whole units
        /// (observed on macOS 27.0.1 with Skia, three of its styles and AppleMyungjo). A font that has neither letter has a part of its ascent (observed
        /// there with 30 fonts of symbols and of Arabic and Indic letters).
        func height(_ offset: Int, _ flat: Unicode.Scalar, _ round: Unicode.Scalar, part: (Int, Int)) -> LetterHeight {
            let given = Double(table("OS/2")?.i16(offset) ?? 0)
            guard given == 0 else { return LetterHeight(given: given, measured: given) }
            let heights = [letterHeight(flat), letterHeight(round)].filter { $0 > 0 }
            guard !heights.isEmpty else { return LetterHeight(given: 0, measured: Double(metrics.ascent * part.0 / part.1)) }
            return LetterHeight(given: 0, measured: (heights.reduce(0, +) / Double(heights.count)).rounded(.down))
        }
        letterHeights = (height(88, "H", "O", part: (8, 9)), height(86, "x", "o", part: (2, 3)))
        self.metrics = metrics
        varyMetrics()
    }

    private init(_ other: FontTables, at place: [UInt32: Double]) {
        (file, face, unitsPerEm, glyphCount, axes) = (other.file, other.face, other.unitsPerEm, other.glyphCount, other.axes)
        (metrics, letterHeights) = (other.metrics, other.letterHeights)
        (instances, names, trackings, postScriptName) = (other.instances, other.names, other.trackings, other.postScriptName)
        location = axes.map { min(max(place[$0.tag] ?? $0.defaultValue, $0.minimum), $0.maximum) }
        varyMetrics()
    }

    /// Has the heights of letters be those of where this is on the axes.
    private mutating func varyMetrics() {
        let changes = metricChanges("cpht", "xhgt") ?? [0, 0]
        (metrics.capHeight, metrics.xHeight) = (letterHeights.capital.changed(by: changes[0]), letterHeights.small.changed(by: changes[1]))
    }

    /// What the place on the axes adds to some of the font's measures, by the tags MVAR has for them; `nil` if it adds nothing to any.
    private func metricChanges(_ names: String...) -> [Double]? {
        guard isVaried, let table = table("MVAR"), table.u16(0) == 1, let size = table.u16(6), let count = table.u16(8), let store = table.u16(10),
              let values = VariedValues(table, store: store, of: self) else { return nil }
        let tags = names.map(FontFile.tag)
        var changes = [Double](repeating: 0, count: tags.count)
        for record in (0 ..< count).map({ 12 + $0 * size }) {
            guard let tag = table.u32(record), let index = tags.firstIndex(of: tag), let outer = table.u16(record + 4), let inner = table.u16(record + 6) else { continue }
            changes[index] = values.change(outer: outer, inner: inner)
        }
        return changes
    }

    /// The same face elsewhere on its axes, for its names and traits.
    public func at(_ place: [UInt32: Double]) -> FontTables { FontTables(self, at: place) }

    /// Where on the axes this is, by their tags, but for those at their defaults.
    public var variations: [UInt32: Double] {
        var variations: [UInt32: Double] = [:]
        for (axis, value) in zip(axes, location) where value != axis.defaultValue { variations[axis.tag] = value }
        return variations
    }

    /// Whether its file has other faces beside it.
    public var isInCollection: Bool { file.faceCount > 1 }

    /// One of the face's tables.
    public func table(_ tag: UInt32) -> TableBytes? { file.table(tag, face: face) }
    /// One of the face's tables, by its tag's characters.
    public func table(_ name: String) -> TableBytes? { table(FontFile.tag(name)) }

    // MARK: Tracking

    /// How much further apart letters go at a size, in units: between sizes the font says it for, as far between.
    /// Only whole units, with the rest cut off, as in Core Text (observed on macOS 27.0.1 with the system's font from 5.5 to 17 points).
    public func tracking(at size: Double) -> Double {
        guard let next = trackings.firstIndex(where: { $0.size >= size }) else { return trackings.last?.value ?? 0 }
        guard next > 0 else { return trackings[0].value }
        let (low, high) = (trackings[next - 1], trackings[next])
        return (low.value + (high.value - low.value) * (size - low.size) / (high.size - low.size)).rounded(.towardZero)
    }

    /// The sizes of a trak table and the values of its normal track, 0, or else its first, for text that goes across.
    private static func trackings(_ trak: TableBytes) -> [(size: Double, value: Double)] {
        func fixed(_ offset: Int) -> Double? { trak.u32(offset).map { Double(Int32(bitPattern: $0)) / 65536 } }
        guard let data = trak.u16(6), data > 0, let tracks = trak.u16(data), let count = trak.u16(data + 2), let sizes = trak.u32(data + 4),
              case let places = (0 ..< tracks).map({ data + 8 + $0 * 8 }), let normal = places.first(where: { fixed($0) == 0 }) ?? places.first, let values = trak.u16(normal + 6) else { return [] }
        return (0 ..< count).compactMap { index in
            guard let size = fixed(Int(sizes) + index * 4), let value = trak.i16(values + index * 2) else { return nil }
            return (size, Double(value))
        }
    }

    // MARK: Names

    /// A name by its number, in the first of some languages the font has it in, else in any.
    public func name(_ id: Int, languages: [String] = ["en"]) -> (string: String, language: String?)? {
        FontTables.choose(id, from: names, languages: languages)
    }

    private static func choose(_ id: Int, from names: [Int: [Name]], languages: [String]) -> (string: String, language: String?)? {
        guard let names = names[id] else { return nil }
        for language in languages + ["en"] {
            if let name = names.filter({ $0.language == language }).min(by: { $0.rank < $1.rank }) { return (name.string, language) }
        }
        return names.min { $0.rank < $1.rank }.map { ($0.string, $0.language) }
    }

    private static func names(_ table: TableBytes) -> [Name] {
        guard let count = table.u16(2), let storage = table.u16(4) else { return [] }
        return (0 ..< count).compactMap { index in
            let record = 6 + index * 12
            guard let platform = table.u16(record), let language = table.u16(record + 4), let id = table.u16(record + 6),
                  let length = table.u16(record + 8), let offset = table.u16(record + 10),
                  let bytes = table.slice(storage + offset ..< storage + offset + length) else { return nil }
            switch platform {
            case 0, 3:
                let units = bytes.withUnsafeBytes { bytes in stride(from: 0, to: bytes.count - 1, by: 2).map { UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) } }
                return Name(id: id, language: platform == 3 ? windowsLanguages[language & 0x3FF] : nil, rank: platform == 3 ? 0 : 2,
                            string: String(decoding: units, as: UTF16.self))
            case 1:
                return Name(id: id, language: language == 0 ? "en" : nil, rank: 1, string: bytes.withUnsafeBytes { String($0.map { Character(Unicode.Scalar($0)) }) })
            default:
                return nil
            }
        }
    }

    /// The languages of Windows' primary language numbers.
    private static let windowsLanguages: [Int: String] = [
        0x01: "ar", 0x02: "bg", 0x03: "ca", 0x04: "zh", 0x05: "cs", 0x06: "da", 0x07: "de", 0x08: "el", 0x09: "en", 0x0A: "es", 0x0B: "fi",
        0x0C: "fr", 0x0D: "he", 0x0E: "hu", 0x0F: "is", 0x10: "it", 0x11: "ja", 0x12: "ko", 0x13: "nl", 0x14: "nb", 0x15: "pl", 0x16: "pt",
        0x18: "ro", 0x19: "ru", 0x1A: "hr", 0x1B: "sk", 0x1C: "sq", 0x1D: "sv", 0x1E: "th", 0x1F: "tr", 0x20: "ur", 0x21: "id", 0x22: "uk",
        0x23: "be", 0x24: "sl", 0x25: "et", 0x26: "lv", 0x27: "lt", 0x29: "fa", 0x2A: "vi", 0x2B: "hy", 0x2D: "eu", 0x39: "hi", 0x3E: "ms",
    ]

    /// The family name.
    public var family: String? { (name(16) ?? name(1))?.string }
    /// The style's name: that of the place on the axes, when it isn't their default.
    public var style: String? { variedStyle ?? (name(17) ?? name(2))?.string }
    /// The full name, which has the style always for a face with axes.
    public var fullName: String? { axes.isEmpty ? name(4)?.string : family.map { family in style.map { "\(family) \($0)" } ?? family } }

    // MARK: Axes

    private static func axes(_ fvar: TableBytes, name: (Int) -> String?) -> [Axis] {
        guard let offset = fvar.u16(4), let count = fvar.u16(8), let size = fvar.u16(10) else { return [] }
        return (0 ..< count).compactMap { index in
            let record = offset + index * size
            guard let tag = fvar.u32(record), let minimum = fvar.fixed(record + 4), let defaultValue = fvar.fixed(record + 8),
                  let maximum = fvar.fixed(record + 12), let flags = fvar.u16(record + 16), let id = fvar.u16(record + 18),
                  minimum <= maximum else { return nil }
            return Axis(tag: tag, minimum: minimum, defaultValue: defaultValue, maximum: maximum, isHidden: flags & 1 != 0, name: name(id))
        }
    }

    /// Whether this is anywhere but at the axes' defaults.
    public var isVaried: Bool { zip(axes, location).contains { $0.defaultValue != $1 } }

    /// Where on one of its axes this is; nil for one it hasn't.
    public func position(_ tag: String) -> Double? {
        axes.firstIndex { $0.tag == FontFile.tag(tag) }.map { location[$0] }
    }

    /// The name the font gives this place on its axes, if it names it.
    public var instanceName: String? { isVaried ? instance?.name : nil }

    private var instance: Instance? {
        instances.first { instance in axes.indices.allSatisfy { abs((instance.location[axes[$0].tag] ?? 0) - location[$0]) < 0.001 } }
    }

    /// The instance this place would be if it were set for the size that the instance is.
    public var instanceNameAtAnySize: String? {
        isVaried ? instanceAtAnySize?.name : nil
    }

    private var instanceAtAnySize: Instance? {
        let places = axes.indices.filter { axes[$0].tag != FontFile.tag("opsz") }
        return instances.first { instance in places.allSatisfy { abs((instance.location[axes[$0].tag] ?? 0) - location[$0]) < 0.001 } }
    }

    private static func instances(_ fvar: TableBytes, axes: [Axis], name: (Int) -> String?) -> [Instance] {
        guard let offset = fvar.u16(4), let axisSize = fvar.u16(10), let count = fvar.u16(12), let size = fvar.u16(14) else { return [] }
        return (0 ..< count).compactMap { index in
            let record = offset + axes.count * axisSize + index * size
            guard let title = fvar.u16(record).flatMap(name) else { return nil }
            var place: [UInt32: Double] = [:]
            for (index, axis) in axes.enumerated() {
                // Core Text cuts these to four decimals, but not places it is given (observed on macOS 27.0.1 with the styles of Skia).
                let value = fvar.fixed(record + 4 + index * 4)
                place[axis.tag] = value == axis.defaultValue ? value : value.map { ($0 * 10000).rounded(.down) / 10000 }
            }
            // The number of its PostScript name is last, where records have room for that.
            let last = 4 + axes.count * 4, named = size >= last + 2 ? fvar.u16(record + last).flatMap(name) : nil
            return Instance(name: title, location: place, postScriptName: named)
        }
    }

    /// The instance's name, else every axis and where on it this is; nil at the defaults.
    private var variedStyle: String? {
        guard isVaried else { return nil }
        return instanceName ?? zip(axes, location).map { axis, value in
            "\(axis.name ?? FontFile.name(axis.tag)) " + (value == value.rounded() ? String(Int(value)) : String(value))
        }.joined(separator: " ")
    }

    /// The PostScript name of this place on the axes: the font's own at the defaults, the font's with
    /// an instance's name, or with each axis and its value as a 16.16 number in hexadecimal.
    public var variedPostScriptName: String? {
        guard let name = postScriptName, isVaried else { return postScriptName }
        // A hidden font's name says nothing of the size it is set for, as in Core Text (observed on macOS 27.0.1).
        if let named = (name.hasPrefix(".") ? instanceAtAnySize : instance)?.postScriptName { return named }
        if let instance = instanceName { return name + "_" + String(instance.map { $0 == " " ? "-" : $0 }) }
        return name + zip(axes, location).map { axis, value in
            "_" + FontFile.name(axis.tag) + (value == axis.defaultValue ? "" : String(FontTables.bits(value), radix: 16, uppercase: true))
        }.joined()
    }

    private static func bits(_ value: Double) -> UInt32 { UInt32(bitPattern: Int32(clamping: Int((value * 65536).rounded(.down)))) }

    /// Where the end of a varied font's name, after the font's own, says it is.
    public func location(named place: String) -> [UInt32: Double]? {
        if let instance = instances.first(where: { $0.name.filter { $0 != " " }.lowercased() == place.filter { $0 != "-" }.lowercased() }) { return instance.location }
        let parts = place.split(separator: "_", omittingEmptySubsequences: false)
        guard !axes.isEmpty, parts.count == axes.count else { return nil }
        var location: [UInt32: Double] = [:]
        for (part, axis) in zip(parts, axes) {
            let tag = FontFile.name(axis.tag)
            guard part.hasPrefix(tag) else { return nil }
            let digits = part.dropFirst(tag.count)
            guard let bits = digits.isEmpty ? FontTables.bits(axis.defaultValue) : UInt32(digits, radix: 16) else { return nil }
            location[axis.tag] = Double(Int32(bitPattern: bits)) / 65536
        }
        return location
    }

    // MARK: Traits

    /// The angle letters lean at, in degrees, negative for those that lean forward.
    public var italicAngle: Double {
        let angle = position("slnt") ?? table("post")?.fixed(4) ?? 0
        // A font that is italic by its head table, but gives no angle, leans 15 degrees, as in Core Text (observed on macOS 27.0.1).
        return angle == 0 && (table("head")?.u16(44) ?? 0) & 2 != 0 ? -15 : angle
    }

    /// The post table's underline where this is on the axes, in units: its middle's height and its thickness; nil where it is left at 0.
    public var underline: (position: Double, thickness: Double)? {
        guard let post = table("post"), let position = post.i16(8), let thickness = post.i16(10), position != 0 || thickness != 0 else { return nil }
        let changes = metricChanges("undo", "unds") ?? [0, 0]
        return (Double(position) + changes[0], Double(thickness) + changes[1])
    }
}
