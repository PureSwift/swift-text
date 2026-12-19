#if Shaping
/// A character's line breaking class, after rule LB1. The order is the table's.
enum LineBreakClass: UInt8, CaseIterable {
    case BK, CR, LF, NL, SP, ZW, WJ, ZWJ, GL, CM, CL, CP, EX, SY, OP, QU, IS, NS, B2, CB, BA, HH, HY, BB, HL, AL, NU, PR, PO,
         IN, ID, EB, EM, RI, JL, JV, JT, H2, H3, AK, AP, AS, VF, VI, SA
}

/// What the line breaking rules ask of a character.
struct LineBreakProperty: Hashable {

    private let rawValue: UInt32
    /// The class the rules see.
    var lineBreakClass: LineBreakClass
    /// Whether it is in a script, such as Thai, whose words only a dictionary tells apart.
    let needsDictionary: Bool
    let isDottedCircle: Bool

    init(_ scalar: Unicode.Scalar) {
        rawValue = UnicodeTables.value(of: scalar, in: UnicodeTables.lineBreakRanges)
        lineBreakClass = LineBreakClass(rawValue: UInt8(rawValue & 0x3F))!
        needsDictionary = lineBreakClass == .SA
        if needsDictionary { lineBreakClass = rawValue & 1 << 10 != 0 ? .CM : .AL }
        isDottedCircle = scalar.value == 0x25CC
    }

    var isEastAsian: Bool { rawValue & 1 << 6 != 0 }
    var isInitialQuote: Bool { lineBreakClass == .QU && rawValue & 1 << 7 != 0 }
    var isFinalQuote: Bool { lineBreakClass == .QU && rawValue & 1 << 8 != 0 }
    var isUnassignedPictographic: Bool { rawValue & 1 << 9 != 0 }
}

/// Where lines may and must break, by Unicode's Annex 14.
enum LineBreaker {

    enum Opportunity: Hashable {
        case prohibited, allowed, mandatory
    }

    /// What may come at each UTF-16 index of a text: whether a line can end before that unit. There is
    /// one more than there are units, for the end, where a line must end.
    ///
    /// - Parameter words: Finds where words start in text of a script that writes no spaces between
    ///   them, such as Thai: given that text, the UTF-16 offsets in it. Without it, such text breaks only
    ///   where it has spaces or punctuation.
    static func opportunities(in units: [UInt16], words: (([UInt16]) -> [Int])? = nil) -> [Opportunity] {
        var result = [Opportunity](repeating: .prohibited, count: units.count + 1)
        result[units.count] = .mandatory
        let scalars = Array(String(decoding: units, as: UTF16.self).unicodeScalars)
        let properties = scalars.map(LineBreakProperty.init)
        var offsets: [Int] = [0]
        offsets.reserveCapacity(scalars.count + 1)
        for scalar in scalars { offsets.append(offsets[offsets.count - 1] + UTF16.width(scalar)) }

        for (position, opportunity) in opportunities(between: properties).enumerated() {
            result[offsets[position + 1]] = opportunity
        }
        if let words {
            var start = 0
            while start < properties.count {
                guard properties[start].needsDictionary else { start += 1; continue }
                var end = start
                while end < properties.count, properties[end].needsDictionary { end += 1 }
                let range = offsets[start] ..< offsets[end]
                for word in words(Array(units[range])) where word > 0 && word < range.count {
                    result[range.lowerBound + word] = .allowed
                }
                start = end
            }
        }
        return result
    }

    /// What may come after each character but the last.
    static func opportunities(between properties: [LineBreakProperty]) -> [Opportunity] {
        guard properties.count > 1 else { return [] }

        // Rules LB9 and LB10: marks and joiners go with the character they follow, and the rest of the
        // rules see one character for them all. `units` are those, with where each starts.
        typealias Class = LineBreakClass
        var units: [LineBreakProperty] = []
        var unitOf: [Int] = []
        var lastIsJoiner: [Bool] = []
        for property in properties {
            let joins = property.lineBreakClass == .CM || property.lineBreakClass == .ZWJ
            if joins, let last = units.last, ![.BK, .CR, .LF, .NL, .SP, .ZW].contains(last.lineBreakClass) {
                unitOf.append(units.count - 1)
                lastIsJoiner[units.count - 1] = property.lineBreakClass == .ZWJ
                continue
            }
            var unit = property
            if joins { unit.lineBreakClass = .AL }
            units.append(unit)
            unitOf.append(units.count - 1)
            lastIsJoiner.append(property.lineBreakClass == .ZWJ)
        }

        let context = Context(units: units, lastIsJoiner: lastIsJoiner)
        return (0 ..< properties.count - 1).map { index in
            unitOf[index] == unitOf[index + 1] ? .prohibited : context.opportunity(after: unitOf[index])
        }
    }

    private struct Context {

        let units: [LineBreakProperty]
        let lastIsJoiner: [Bool]
        /// For each unit, the number of regional indicators in a row that end with it.
        private let indicators: [Int]
        /// For each unit, the last unit up to it that isn't a space.
        private let beforeSpaces: [Int]
        /// For each unit, whether it is in a number: one, or separators after one.
        private let inNumber: [Bool]

        init(units: [LineBreakProperty], lastIsJoiner: [Bool]) {
            self.units = units
            self.lastIsJoiner = lastIsJoiner
            var indicators: [Int] = [], beforeSpaces: [Int] = [], inNumber: [Bool] = []
            for (index, unit) in units.enumerated() {
                indicators.append(unit.lineBreakClass == .RI ? (indicators.last ?? 0) + 1 : 0)
                beforeSpaces.append(unit.lineBreakClass == .SP ? beforeSpaces.last ?? -1 : index)
                inNumber.append(unit.lineBreakClass == .NU
                    || ((unit.lineBreakClass == .SY || unit.lineBreakClass == .IS) && inNumber.last == true))
            }
            self.indicators = indicators
            self.beforeSpaces = beforeSpaces
            self.inNumber = inNumber
        }

        private func unit(_ index: Int) -> LineBreakProperty? {
            units.indices.contains(index) ? units[index] : nil
        }

        private func lineBreakClass(_ index: Int) -> LineBreakClass? {
            unit(index)?.lineBreakClass
        }

        private static func isAlphabetic(_ lineBreakClass: LineBreakClass?) -> Bool {
            lineBreakClass == .AL || lineBreakClass == .HL
        }

        private static func isHangul(_ lineBreakClass: LineBreakClass) -> Bool {
            switch lineBreakClass {
            case .JL, .JV, .JT, .H2, .H3: true
            default: false
            }
        }

        /// A consonant or the like of a Brahmic script whose syllables aren't split.
        private static func isAksara(_ unit: LineBreakProperty?) -> Bool {
            guard let unit else { return false }
            return unit.lineBreakClass == .AK || unit.lineBreakClass == .AS || unit.isDottedCircle
        }

        /// Whether a line may or must break between a unit and the next. The rules are in their order,
        /// and the first that applies decides.
        func opportunity(after index: Int) -> Opportunity {
            let left = units[index], right = units[index + 1]
            let a = left.lineBreakClass, b = right.lineBreakClass

            // LB4 to LB6: line ends.
            if a == .BK || a == .LF || a == .NL { return .mandatory }
            if a == .CR { return b == .LF ? .prohibited : .mandatory }
            switch b {
            case .BK, .CR, .LF, .NL: return .prohibited
            // LB7: spaces and zero-width spaces.
            case .SP, .ZW: return .prohibited
            default: break
            }
            // The last character before any spaces, which some rules look through.
            let base = beforeSpaces[index]
            let baseClass = lineBreakClass(base)
            // LB8 and LB8a.
            if baseClass == .ZW { return .allowed }
            if lastIsJoiner[index] { return .prohibited }
            // LB11 and LB12: word joiners and glue.
            if a == .WJ || b == .WJ || a == .GL { return .prohibited }
            if b == .GL, ![.SP, .BA, .HY, .HH].contains(a) { return .prohibited }
            // LB13 and LB14: closing and opening punctuation.
            if b == .CL || b == .CP || b == .EX || b == .SY { return .prohibited }
            if baseClass == .OP { return .prohibited }
            // LB15a to LB15d: quotation marks, and a decimal point that starts a number.
            if base >= 0, units[base].isInitialQuote {
                switch lineBreakClass(base - 1) {
                case nil, .BK, .CR, .LF, .NL, .OP, .QU, .GL, .SP, .ZW: return .prohibited
                default: break
                }
            }
            if right.isFinalQuote {
                switch lineBreakClass(index + 2) {
                case nil, .SP, .GL, .WJ, .CL, .QU, .CP, .EX, .IS, .SY, .BK, .CR, .LF, .NL, .ZW: return .prohibited
                default: break
                }
            }
            if a == .SP, b == .IS, lineBreakClass(index + 2) == .NU { return .allowed }
            if b == .IS { return .prohibited }
            // LB16 to LB18.
            if baseClass == .CL || baseClass == .CP, b == .NS { return .prohibited }
            if baseClass == .B2, b == .B2 { return .prohibited }
            if a == .SP { return .allowed }
            // LB19 and LB19a: quotation marks that could be either kind.
            if b == .QU, !right.isInitialQuote { return .prohibited }
            if a == .QU, !left.isFinalQuote { return .prohibited }
            if b == .QU, !left.isEastAsian || unit(index + 2).map({ !$0.isEastAsian }) ?? true { return .prohibited }
            if a == .QU, !right.isEastAsian || unit(index - 1).map({ !$0.isEastAsian }) ?? true { return .prohibited }
            // LB20 and LB20a: objects, and a hyphen that starts a word.
            if a == .CB || b == .CB { return .allowed }
            if a == .HY || a == .HH, Self.isAlphabetic(b) {
                switch lineBreakClass(index - 1) {
                case nil, .BK, .CR, .LF, .NL, .SP, .ZW, .CB, .GL: return .prohibited
                default: break
                }
            }
            // LB21 to LB22.
            if b == .BA || b == .HH || b == .HY || b == .NS || a == .BB { return .prohibited }
            if a == .HY || a == .HH, lineBreakClass(index - 1) == .HL, b != .HL { return .prohibited }
            if a == .SY, b == .HL { return .prohibited }
            if b == .IN { return .prohibited }
            // LB23 to LB25: numbers, with their signs, units and punctuation.
            if Self.isAlphabetic(a) && b == .NU || a == .NU && Self.isAlphabetic(b) { return .prohibited }
            if a == .PR, b == .ID || b == .EB || b == .EM { return .prohibited }
            if a == .ID || a == .EB || a == .EM, b == .PO { return .prohibited }
            if a == .PR || a == .PO, Self.isAlphabetic(b) { return .prohibited }
            if Self.isAlphabetic(a), b == .PR || b == .PO { return .prohibited }
            if b == .PO || b == .PR {
                if inNumber[index] { return .prohibited }
                if a == .CL || a == .CP, index > 0, inNumber[index - 1] { return .prohibited }
            }
            if a == .PO || a == .PR {
                if b == .NU { return .prohibited }
                if b == .OP {
                    let next = lineBreakClass(index + 2)
                    if next == .NU || (next == .IS && lineBreakClass(index + 3) == .NU) { return .prohibited }
                }
            }
            if b == .NU, a == .HY || a == .IS || inNumber[index] { return .prohibited }
            // LB26 and LB27: Korean syllables.
            switch (a, b) {
            case (.JL, .JL), (.JL, .JV), (.JL, .H2), (.JL, .H3), (.JV, .JV), (.JV, .JT), (.H2, .JV), (.H2, .JT),
                 (.JT, .JT), (.H3, .JT): return .prohibited
            default: break
            }
            if Self.isHangul(a), b == .PO { return .prohibited }
            if a == .PR, Self.isHangul(b) { return .prohibited }
            // LB28 and LB28a: letters, and Brahmic syllables.
            if Self.isAlphabetic(a), Self.isAlphabetic(b) { return .prohibited }
            if a == .AP, Self.isAksara(right) { return .prohibited }
            if Self.isAksara(left), b == .VF || b == .VI { return .prohibited }
            if a == .VI, Self.isAksara(unit(index - 1)), b == .AK || right.isDottedCircle { return .prohibited }
            if Self.isAksara(left), Self.isAksara(right), lineBreakClass(index + 2) == .VF { return .prohibited }
            // LB29 and LB30.
            if a == .IS, Self.isAlphabetic(b) { return .prohibited }
            if Self.isAlphabetic(a) || a == .NU, b == .OP, !right.isEastAsian { return .prohibited }
            if a == .CP, !left.isEastAsian, Self.isAlphabetic(b) || b == .NU { return .prohibited }
            // LB30a and LB30b: flags are pairs, and an emoji keeps its modifier.
            if a == .RI, b == .RI, indicators[index] % 2 == 1 { return .prohibited }
            if b == .EM, a == .EB || left.isUnassignedPictographic { return .prohibited }
            return .allowed
        }
    }
}
#endif
