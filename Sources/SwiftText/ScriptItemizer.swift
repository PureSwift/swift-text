#if Shaping
extension UnicodeTables {

    /// The value a scalar has in a table of ranges: the low 11 bits of the last range that starts at
    /// or before it.
    static func value(of scalar: Unicode.Scalar, in ranges: [UInt32]) -> UInt32 {
        var low = 0, high = ranges.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if ranges[middle] >> 11 <= scalar.value { low = middle } else { high = middle }
        }
        return ranges[low] & 0x7FF
    }
}

/// Splits text where its script changes, as Unicode's Annex 24 describes: spaces, digits,
/// punctuation and marks go with the script around them, and a closing bracket with its opening one.
enum ScriptItemizer {

    struct Run: Hashable {
        var range: Range<Int>
        /// An ISO 15924 code; `Zyyy` for text that has no letters.
        var script: String
    }

    static let common = "Zyyy"
    static let inherited = "Zinh"
    static let unknown = "Zzzz"

    /// Each of the table's sets, split into codes; empty for one that goes with any script.
    private static let sets: [[String]] = UnicodeTables.scriptSets.map { set in
        let codes = set.split(separator: " ").map(String.init)
        return codes == [common] || codes == [inherited] || codes == [unknown] ? [] : codes
    }

    /// The scripts a character is used in, its own first; empty for one used in any.
    static func scripts(of scalar: Unicode.Scalar) -> [String] {
        sets[set(of: scalar)]
    }

    /// The sets of the first characters, which most text is of.
    private static let firstSets = (0 ..< 0x300).map { UInt16(UnicodeTables.value(of: Unicode.Scalar($0)!, in: UnicodeTables.scriptRanges)) }

    private static func set(of scalar: Unicode.Scalar) -> Int {
        if scalar.value < 0x300 { return Int(firstSets[Int(scalar.value)]) }
        return Int(UnicodeTables.value(of: scalar, in: UnicodeTables.scriptRanges))
    }

    /// The bracket that pairs with a character, and whether the character opens the pair.
    static let brackets: [UInt32: (pair: UInt32, opens: Bool)] =
        Dictionary(uniqueKeysWithValues: UnicodeTables.brackets.map { ($0.scalar, ($0.pair, $0.opens)) })

    /// The sets that have a bracket in them, which must be looked at each time.
    private static let setsWithBrackets = Set(brackets.keys.compactMap(Unicode.Scalar.init).map(set))

    /// Those below U+0300.
    private static let firstBrackets = brackets.keys.filter { $0 < 0x100 }.map(UInt8.init)

    static func runs(in units: [UInt16]) -> [Run] {
        var runs: [Run] = []
        var start = 0
        // The scripts the run so far could be in; empty while any would do.
        var candidates: [String] = []
        // The set the candidates were last cut down to: more of its characters change nothing.
        var last: Int?
        // Brackets still open: the one that would close each, and the run it opened in with the
        // script that run was in, if known by then.
        var open: [(closing: UInt32, run: Int, script: String?)] = []

        func finish(at end: Int) {
            if end > start {
                runs.append(Run(range: start ..< end, script: candidates.first ?? common))
            }
            start = end
        }

        let sets = sets
        forEachScalar(in: units) { index, scalar in
            let set = Self.set(of: scalar)
            let mayBeBracket = scalar.value < 0x300 ? firstBrackets.contains(UInt8(truncatingIfNeeded: scalar.value)) && scalar.value < 0x100 : setsWithBrackets.contains(set)
            if set == last, !mayBeBracket { return }
            var scripts = sets[set]
            if mayBeBracket, let bracket = brackets[scalar.value] {
                if bracket.opens {
                    open.append((bracket.pair, runs.count, candidates.first))
                } else if let match = open.lastIndex(where: { $0.closing == scalar.value }) {
                    let opening = open[match]
                    open.removeSubrange(match...)
                    // The opening bracket's script: its run's, which is known if the run has ended.
                    if scripts.isEmpty, let script = opening.run < runs.count ? runs[opening.run].script : opening.script,
                       script != common {
                        scripts = [script]
                    }
                }
            }
            guard !scripts.isEmpty else { return }
            last = set
            if candidates.isEmpty {
                candidates = scripts
                return
            }
            // Most are of one script.
            if scripts.count == 1, candidates.count == 1 {
                if scripts[0] != candidates[0] {
                    finish(at: index)
                    candidates = scripts
                }
                return
            }
            let shared = candidates.filter(scripts.contains)
            if shared.isEmpty {
                finish(at: index)
                candidates = scripts
            } else {
                candidates = shared
            }
        }
        finish(at: units.count)
        return runs
    }
}
#endif
