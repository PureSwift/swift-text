/// The rules of a `GSUB` or `GPOS` table that are on for a text, as far as they tell which glyphs beside each other they may be about.
///
/// The formats are those of the OpenType specification. Where a rule may be about more than is read here, it is taken to be.
struct LayoutRules: Sendable {

    /// Places are from the table's start.
    private enum Rule: Sendable {
        /// Of glyphs wherever they are.
        case anywhere(glyphs: Int)
        case ligatures(subtable: Int)
        /// Of glyphs after some or before some.
        case beside(glyphs: Int, before: Int?, after: Int?)
    }

    private let table: TableBytes
    private var rules: [Rule] = []

    /// - Parameters:
    ///   - lookups: Which of the table's lookups are on.
    ///   - isOfPlaces: Whether it is a `GPOS` table.
    /// - Returns: `nil` if a rule may move more than the end of the first of two glyphs, or can't be read.
    init?(_ table: TableBytes, lookups: [Int], isOfPlaces: Bool) {
        self.table = table
        guard !lookups.isEmpty else { return }
        guard let list = table.u16(8) else { return nil }
        for number in lookups {
            guard let lookup = table.u16(list + 2 + number * 2).map({ list + $0 }), let type = table.u16(lookup), let flags = table.u16(lookup + 2),
                  // Letters and ligatures aren't to be passed over.
                  flags & 0x6 == 0, let count = table.u16(lookup + 4) else { return nil }
            for index in 0 ..< count {
                guard var start = table.u16(lookup + 6 + index * 2).map({ lookup + $0 }) else { return nil }
                var type = type
                if type == (isOfPlaces ? 9 : 7) {
                    guard let own = table.u16(start + 2), let offset = table.u32(start + 4) else { return nil }
                    (type, start) = (own, start + Int(offset))
                }
                guard isOfPlaces ? addPlaces(type, start) : addSubstitution(type, start) else { return nil }
            }
        }
    }

    private mutating func addSubstitution(_ type: Int, _ start: Int) -> Bool {
        switch type {
        case 1, 2, 3, 8: return addAnywhere(start)
        case 4: rules.append(.ligatures(subtable: start)); return true
        case 5, 6: return addContext(isChained: type == 6, start)
        default: return false
        }
    }

    private mutating func addPlaces(_ type: Int, _ start: Int) -> Bool {
        switch type {
        // One glyph's, which is the same beside any.
        case 1: return true
        // Only how far the first of two goes along the line.
        case 2: return table.u16(start + 4).map { $0 & ~0x44 == 0 } == true && table.u16(start + 6) == 0
        // Marks, which come first in the tables that place them.
        case 4, 5, 6: return addAnywhere(start)
        case 7, 8: return addContext(isChained: type == 8, start)
        default: return false
        }
    }

    private mutating func addAnywhere(_ start: Int) -> Bool {
        guard let glyphs = table.u16(start + 2) else { return false }
        rules.append(.anywhere(glyphs: start + glyphs))
        return true
    }

    private mutating func addContext(isChained: Bool, _ start: Int) -> Bool {
        guard let format = table.u16(start) else { return false }
        // The rules by glyphs and by classes are as many as they like, for each first glyph.
        guard format == 3 else { return addAnywhere(start) }
        var place = start + 2
        /// The first set of glyphs of each list, and how many there are.
        func sets(_ gap: Int = 0) -> [Int]? {
            guard let count = table.u16(place) else { return nil }
            let sets = (0 ..< min(count, 2)).compactMap { table.u16(place + 2 + gap + $0 * 2).map { start + $0 } }
            place += 2 + gap + count * 2
            return sets.count == min(count, 2) ? sets : nil
        }
        guard let before = isChained ? sets() : [], let glyphs = sets(isChained ? 0 : 2), let first = glyphs.first, let after = isChained ? sets() : [] else { return false }
        rules.append(.beside(glyphs: first, before: before.first, after: glyphs.count > 1 ? glyphs[1] : after.first))
        return true
    }

    /// Whether a rule may be about a glyph before another one or the end.
    func areAbout(_ left: Int, _ right: Int?) -> Bool {
        rules.contains { rule in
            switch rule {
            case let .anywhere(glyphs): return index(of: left, in: glyphs) != nil
            case let .ligatures(subtable): return joins(left, right, subtable)
            case let .beside(glyphs, before, after):
                if let after { return right.map { index(of: $0, in: after) != nil && index(of: left, in: glyphs) != nil } ?? false }
                if let before { return right.map { index(of: $0, in: glyphs) != nil && index(of: left, in: before) != nil } ?? false }
                return index(of: left, in: glyphs) != nil
            }
        }
    }

    /// Whether a ligature starts with two glyphs, or is of the first one alone.
    private func joins(_ left: Int, _ right: Int?, _ subtable: Int) -> Bool {
        guard let glyphs = table.u16(subtable + 2), let index = index(of: left, in: subtable + glyphs) else { return false }
        guard let set = table.u16(subtable + 6 + index * 2).map({ subtable + $0 }), let count = table.u16(set) else { return true }
        return (0 ..< count).contains { number in
            guard let ligature = table.u16(set + 2 + number * 2).map({ set + $0 }), let length = table.u16(ligature + 2) else { return true }
            return length < 2 || right != nil && table.u16(ligature + 4) == right
        }
    }

    /// Where a glyph is in a coverage table; `nil` if it isn't there.
    private func index(of glyph: Int, in coverage: Int) -> Int? {
        guard let format = table.u16(coverage), let count = table.u16(coverage + 2) else { return nil }
        let size = format == 1 ? 2 : 6
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2, place = coverage + 4 + middle * size
            guard let first = table.u16(place), let last = format == 1 ? first : table.u16(place + 2) else { return nil }
            if glyph < first { high = middle } else if glyph > last { low = middle + 1 } else {
                return format == 1 ? middle : table.u16(place + 4).map { $0 + glyph - first }
            }
        }
        return nil
    }
}
