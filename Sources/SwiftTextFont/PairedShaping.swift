/// Tells between which glyphs of a font shaping starts anew, so that a text of them is shaped as its pairs are.
///
/// It is for fonts whose kerning is of pairs. A ligature table of a `morx` table reads glyphs one after another and goes from state to state:
/// where it is at its start again between two, what is before them changes nothing of what is after. The rules of a `GSUB` table are
/// about glyphs beside each other, so text without two that one starts with is left as it is.
/// The formats are those of Apple's TrueType Reference Manual.
public struct PairedShaping: Sendable {

    /// A table of ligatures: the classes of glyphs, and what to do and where to go for each in each state.
    private struct Ligatures: Sendable {
        let bytes: TableBytes
        let classCount: Int, classes: Int, states: Int, entries: Int

        /// Where a state goes for a class, and its flags.
        func entry(_ state: Int, _ glyphClass: Int) -> (state: Int, flags: Int)? {
            guard let number = bytes.u16(states + (state * classCount + glyphClass) * 2), let next = bytes.u16(entries + number * 6),
                  let flags = bytes.u16(entries + number * 6 + 2) else { return nil }
            return (next, flags)
        }

        func glyphClass(of glyph: UInt32) -> Int {
            let found = ClassKerning.value(for: Int(glyph), at: classes, in: bytes) ?? 1
            return found < classCount ? found : 1
        }

        /// Where the start goes for a class; `nil` if it does something there, or if the start of a line goes elsewhere.
        func first(_ glyphClass: Int) -> Int? {
            guard let text = entry(0, glyphClass), let line = entry(1, glyphClass), text == line, text.flags & 0x6000 == 0 else { return nil }
            return text.state
        }

        func isSteady(_ left: UInt32, _ right: UInt32?) -> Bool {
            let next = right.map(glyphClass) ?? 0
            guard let state = first(glyphClass(of: left)), let start = first(next) else { return false }
            if state < 2 { return true }
            // It waits for more after the first: the second is to end that with nothing made, and to be read as it is at the start.
            guard let entry = entry(state, next), entry.flags & 0x2000 == 0 else { return false }
            return entry.flags & 0x4000 != 0 ? entry.state < 2 : right == nil || entry.state == start || entry.state < 2 && start < 2
        }
    }

    private let ligatures: [Ligatures]
    private let rules: [LayoutRules]

    /// - Parameters:
    ///   - substitutions: The lookups of the `GSUB` table that are on.
    ///   - places: The lookups of the `GPOS` table that are on.
    /// - Returns: `nil` for a font that has rules that reach further.
    public init?(_ tables: FontTables, substitutions: [Int], places: [Int]) {
        self.init(substitutions: substitutions, places: places, table: tables.table)
    }

    /// - Parameter table: Gives the font's table of a name.
    init?(substitutions: [Int] = [], places: [Int] = [], table: (String) -> TableBytes?) {
        guard table("mort") == nil, Self.kernsPairs(kerx: table("kerx"), kern: table("kern")) else { return nil }
        var rules: [LayoutRules] = []
        for (name, lookups) in [("GSUB", substitutions), ("GPOS", places)] {
            guard let bytes = table(name) else { continue }
            guard let own = LayoutRules(bytes, lookups: lookups, isOfPlaces: name == "GPOS") else { return nil }
            rules.append(own)
        }
        self.rules = rules
        guard let morx = table("morx") else { ligatures = []; return }
        guard let version = morx.u16(0), version >= 2, let chains = morx.u32(4) else { return nil }
        var ligatures: [Ligatures] = [], chain = 8
        for _ in 0 ..< chains {
            guard let usual = morx.u32(chain), let length = morx.u32(chain + 4), let features = morx.u32(chain + 8), let count = morx.u32(chain + 12) else { return nil }
            var start = chain + 16 + Int(features) * 12
            for _ in 0 ..< count {
                guard let length = morx.u32(start).map(Int.init), length >= 12, let coverage = morx.u32(start + 4), let flags = morx.u32(start + 8) else { return nil }
                defer { start += length }
                guard flags & usual != 0 else { continue }
                // Only those that are read in the order of the text.
                guard coverage & 0xFF == 2, coverage & 0x4000_0000 == 0, length > 12, let bytes = morx.slice(start + 12 ..< start + length),
                      let classCount = bytes.u32(0), classCount >= 4, let classes = bytes.u32(4), let states = bytes.u32(8), let entries = bytes.u32(12),
                      let format = bytes.u16(Int(classes)), [0, 2, 4, 6, 8].contains(format) else { return nil }
                ligatures.append(Ligatures(bytes: bytes, classCount: Int(classCount), classes: Int(classes), states: Int(states), entries: Int(entries)))
            }
            chain += Int(length)
        }
        self.ligatures = ligatures
    }

    /// Whether what comes before the second of two glyphs changes nothing of it and of what follows, but for the kerning of the two.
    ///
    /// - Parameter right: `nil` for the end of the text.
    public func isSteady(_ left: UInt32, _ right: UInt32?) -> Bool {
        ligatures.allSatisfy { $0.isSteady(left, right) } && !rules.contains { $0.areAbout(Int(left), right.map(Int.init)) }
    }

    /// Whether all the kerning is of two glyphs, and along the line.
    private static func kernsPairs(kerx: TableBytes?, kern: TableBytes?) -> Bool {
        if let kerx {
            guard let count = kerx.u32(4) else { return false }
            var start = 8
            for _ in 0 ..< count {
                guard let length = kerx.u32(start), length >= 12, let coverage = kerx.u32(start + 4), let tuples = kerx.u32(start + 8),
                      [0, 2, 6].contains(coverage & 0xFF), coverage >> 24 == 0, tuples == 0 else { return false }
                start += Int(length)
            }
        }
        guard let kern else { return true }
        // The table has two headers: the older one is of one number of two bytes, 0.
        guard let version = kern.u16(0) else { return false }
        let isOld = version == 0
        guard let count = isOld ? kern.u16(2) : kern.u32(4).map(Int.init) else { return false }
        var start = isOld ? 4 : 8
        for _ in 0 ..< count {
            guard let length = isOld ? kern.u16(start + 2) : kern.u32(start).map(Int.init), let coverage = kern.u16(start + 4) else { return false }
            let format = isOld ? coverage >> 8 : coverage & 0xFF, flags = isOld ? coverage & 0xFF : coverage >> 8
            guard format == 0 || format == 2, flags == (isOld ? 1 : 0) else { return false }
            start += length
        }
        return true
    }
}
