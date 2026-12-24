#if Shaping
import SwiftTextFont

/// How a face differs from others in its family.
public struct FontTraits: Hashable, Sendable {

    /// What a face is or isn't.
    public struct Kinds: OptionSet, Hashable, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }

        public static let italic = Kinds(rawValue: 1 << 0)
        public static let bold = Kinds(rawValue: 1 << 1)
        public static let expanded = Kinds(rawValue: 1 << 2)
        public static let condensed = Kinds(rawValue: 1 << 3)
        /// All of its letters are as wide.
        public static let monospaced = Kinds(rawValue: 1 << 4)
        /// Some of its glyphs are pictures, or in several colors.
        public static let colored = Kinds(rawValue: 1 << 5)
        /// It is put together from several fonts.
        public static let composite = Kinds(rawValue: 1 << 6)

        /// Those that tell faces of a family apart.
        public static let ofFaces: Kinds = [.italic, .bold, .expanded, .condensed, .monospaced]
    }

    public var kinds: Kinds

    /// The class that `OS/2` gives its design, from 0 for none to 15: serifs of some kind 1 to 5 and 7,
    /// none 8, ornaments 9, written by hand 10, and symbols 12.
    public var designClass: Int

    /// From -1 to 1, with 0 for regular and 0.4 for bold, as Core Text has them.
    public var weight: Double

    /// From -1 to 1, with 0 for a normal width.
    public var width: Double

    /// From -1 to 1, with 0 for upright: the degrees it leans clockwise, in halves of a circle.
    public var slant: Double

    public init(kinds: Kinds = [], designClass: Int = 0, weight: Double = 0, width: Double = 0, slant: Double = 0) {
        self.kinds = kinds
        self.designClass = designClass
        self.weight = weight
        self.width = width
        self.slant = slant
    }

    /// The slant to look for when only an italic is asked for: 12 degrees.
    public static let italicSlant = 12.0 / 180

    /// The least weight that is bold. Medium, at 0.23, isn't.
    public static let boldWeight = 0.24

    /// The least width that is expanded, and, negated, the greatest that is condensed.
    public static let expandedWidth = 0.2

    /// The weights of the classes 0, 100, 200 and so on to 1000.
    static let weights = [-0.9, -0.6, -0.4, -0.23, 0, 0.2, 0.3, 0.4, 0.6, 0.8, 1]

    /// The weight of a class from 1 to 1000, between those of the hundreds around it.
    ///
    /// - Parameter weights: Those of the eleven hundreds from 0 to 1000; `nil` for the usual ones.
    public static func weight(class value: Double, in weights: [Double]? = nil) -> Double {
        // Classes below 10 are the hundreds of old fonts.
        let value = value >= 1 && value < 10 ? value * 100 : value, weights = weights ?? Self.weights
        guard value < 1000 else { return weights[10] }
        let place = max(value, 0) / 100, below = Int(place)
        return weights[below] + (weights[below + 1] - weights[below]) * (place - Double(below))
    }

    /// The width of a class from 1 to 9.
    public static func width(class value: Double) -> Double { (min(max(value, 1), 9) - 5) / 10 }

    /// The class of a width in percent, as the `wdth` axis has them.
    static func widthClass(percent: Double) -> Double {
        let percents = [50, 62.5, 75, 87.5, 100, 112.5, 125, 150, 200]
        guard let above = percents.firstIndex(where: { percent <= $0 }) else { return 9 }
        guard above > 0 else { return 1 }
        return Double(above) + (percent - percents[above - 1]) / (percents[above] - percents[above - 1])
    }

    /// Changes its weight, and whether it is bold.
    public mutating func setWeight(_ weight: Double) {
        self.weight = weight
        if weight >= Self.boldWeight { kinds.insert(.bold) } else { kinds.remove(.bold) }
    }

    mutating func setWidth(_ width: Double) {
        self.width = width
        kinds.subtract([.expanded, .condensed])
        if width >= Self.expandedWidth { kinds.insert(.expanded) }
        if width <= -Self.expandedWidth { kinds.insert(.condensed) }
    }
}

extension FontTables {

    /// The face's weight, width and slant, from `OS/2`, `head` and `post`, or its place on the axes.
    public var traits: FontTraits { classedTraits.traits }

    /// The traits, and the class the weight is of; `nil` for one that isn't told by a class.
    var classedTraits: (traits: FontTraits, weightClass: Double?) {
        let os2 = table("OS/2"), widthClass = Double(os2?.u16(6) ?? 5), angle = italicAngle
        var traits = FontTraits(designClass: (os2?.u16(30) ?? 0) >> 8 & 0xF, slant: angle == 0 ? 0 : -angle / 180)
        traits.setWidth(FontTraits.width(class: position("wdth").map { FontTraits.widthClass(percent: $0 < 10 ? $0 * 100 : $0) } ?? (widthClass == 0 ? 5 : widthClass)))
        // Old variable fonts have 1 for regular weight, and not 400.
        let heaviness = axes.first { $0.tag == FontFile.tag("wght") && $0.maximum < 10 && $0.maximum > 1 }.flatMap { axis in
            position("wght").map { ($0 - 1) / (axis.maximum - 1) * 0.8 }
        }
        let weightClass = heaviness == nil ? position("wght") ?? Double(os2?.u16(4) ?? 400) : nil
        traits.setWeight(heaviness ?? FontTraits.weight(class: weightClass ?? 400))
        if angle != 0 || (position("ital") ?? 0) != 0 { traits.kinds.insert(.italic) }
        if (table("post")?.u32(12) ?? 0) != 0 { traits.kinds.insert(.monospaced) }
        if ["sbix", "COLR"].contains(where: { table($0) != nil }) { traits.kinds.insert(.colored) }
        return (traits, weightClass)
    }
}
#endif
