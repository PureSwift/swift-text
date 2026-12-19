#if Shaping
/// A character's bidirectional class. The order is the table's.
enum BidiClass: UInt8, CaseIterable {
    case L, R, EN, ES, ET, AN, CS, B, S, WS, ON, BN, NSM, AL, LRO, RLO, LRE, RLE, PDF, LRI, RLI, FSI, PDI

    init(_ scalar: Unicode.Scalar) {
        self = BidiClass(rawValue: UInt8(UnicodeTables.value(of: scalar, in: UnicodeTables.bidiRanges)))!
    }

    var isIsolateInitiator: Bool { self == .LRI || self == .RLI || self == .FSI }

    /// Rule X9: characters that are as if they weren't there once levels are assigned.
    var isRemoved: Bool {
        switch self {
        case .LRE, .RLE, .LRO, .RLO, .PDF, .BN: true
        default: false
        }
    }

    /// `NI` in the rules.
    var isNeutralOrIsolate: Bool {
        switch self {
        case .B, .S, .WS, .ON, .FSI, .LRI, .RLI, .PDI: true
        default: false
        }
    }
}

/// Unicode's bidirectional algorithm, Annex 9, for one paragraph. An even level runs left to right
/// and an odd one right to left.
enum BidiAlgorithm {

    /// A bracket's pair, with the two angle brackets that are canonically the same as another two.
    struct Bracket {
        /// The closing bracket of the pair, whichever of the two this is.
        var closing: UInt32
        var opens: Bool

        init?(_ scalar: Unicode.Scalar) {
            guard let bracket = ScriptItemizer.brackets[scalar.value] else { return nil }
            opens = bracket.opens
            closing = opens ? bracket.pair : scalar.value
            if closing == 0x232A { closing = 0x3009 }
        }
    }

    private static let maximumDepth: UInt8 = 125

    /// The paragraph's level by its first strong character, rules P2 and P3, or `nil` if it has none.
    static func baseLevel(of classes: some Collection<BidiClass>) -> UInt8? {
        var isolates = 0
        for bidiClass in classes {
            switch bidiClass {
            case .L where isolates == 0: return 0
            case .R where isolates == 0, .AL where isolates == 0: return 1
            case .LRI, .RLI, .FSI: isolates += 1
            case .PDI: isolates = max(0, isolates - 1)
            case .B: return nil
            default: break
            }
        }
        return nil
    }

    /// Each character's level before lines are broken: rules X1 to I2. A character rule X9 removes has
    /// the level of the one before it.
    static func levels(of classes: [BidiClass], brackets: @autoclosure () -> [Bracket?], baseLevel: UInt8) -> [UInt8] {
        // Most text has nothing to reorder.
        if baseLevel == 0, classes.allSatisfy({ bidiClass in
            switch bidiClass {
            case .L, .EN, .ES, .ET, .CS, .B, .S, .WS, .ON, .BN, .NSM: true
            default: false
            }
        }) {
            return [UInt8](repeating: 0, count: classes.count)
        }
        var resolver = Resolver(classes: classes, brackets: brackets(), baseLevel: baseLevel)
        resolver.resolve()
        return resolver.levels
    }

    /// Rule L1: line ends, tabs, and spaces before them or at the line's end, go back to the
    /// paragraph's level. `classes` are the line's characters' own.
    static func resetWhitespace(in levels: inout ArraySlice<UInt8>, classes: ArraySlice<BidiClass>, baseLevel: UInt8) {
        var trailing = true
        for index in classes.indices.reversed() {
            switch classes[index] {
            case .B, .S:
                levels[index] = baseLevel
                trailing = true
            case .WS, .FSI, .LRI, .RLI, .PDI, .LRE, .RLE, .LRO, .RLO, .PDF, .BN:
                if trailing { levels[index] = baseLevel }
            default:
                trailing = false
            }
        }
    }

    /// Rule L2: the order to draw runs in, from left to right, by their levels.
    static func visualOrder(of levels: [UInt8]) -> [Int] {
        var order = Array(levels.indices)
        guard let highest = levels.max(), let lowestOdd = levels.filter({ $0 % 2 == 1 }).min() else { return order }
        for level in stride(from: highest, through: lowestOdd, by: -1) {
            var start = 0
            while start < order.count {
                guard levels[order[start]] >= level else { start += 1; continue }
                var end = start
                while end < order.count, levels[order[end]] >= level { end += 1 }
                order[start ..< end].reverse()
                start = end
            }
        }
        return order
    }

    private struct Resolver {

        /// The characters' own classes.
        let original: [BidiClass]
        /// Their classes as the rules change them.
        var classes: [BidiClass]
        let brackets: [Bracket?]
        let baseLevel: UInt8
        var levels: [UInt8]

        /// For each isolate initiator, its matching PDI, and for that PDI, the initiator.
        var matches: [Int: Int] = [:]

        init(classes: [BidiClass], brackets: [Bracket?], baseLevel: UInt8) {
            original = classes
            self.classes = classes
            self.brackets = brackets
            self.baseLevel = baseLevel
            levels = [UInt8](repeating: baseLevel, count: classes.count)
        }

        mutating func resolve() {
            matchIsolates()
            resolveExplicit()
            for sequence in isolatingRunSequences() {
                resolve(sequence)
            }
            var last = baseLevel
            for index in levels.indices {
                if original[index].isRemoved { levels[index] = last } else { last = levels[index] }
            }
        }

        // MARK: Explicit levels

        /// Definition BD9.
        private mutating func matchIsolates() {
            var open: [Int] = []
            for (index, bidiClass) in original.enumerated() {
                if bidiClass.isIsolateInitiator {
                    open.append(index)
                } else if bidiClass == .PDI, let initiator = open.popLast() {
                    matches[initiator] = index
                    matches[index] = initiator
                } else if bidiClass == .B {
                    open.removeAll()
                }
            }
        }

        /// Rules X1 to X8.
        private mutating func resolveExplicit() {
            var stack: [(level: UInt8, override: BidiClass?, isolate: Bool)] = [(baseLevel, nil, false)]
            var overflowIsolates = 0, overflowEmbeddings = 0, validIsolates = 0

            func next(_ level: UInt8, rightToLeft: Bool) -> UInt8 {
                rightToLeft ? (level + 1) | 1 : (level + 2) & ~1
            }

            for index in original.indices {
                let bidiClass = original[index]
                let current = stack[stack.count - 1]
                switch bidiClass {
                case .RLE, .LRE, .RLO, .LRO:
                    levels[index] = current.level
                    let rightToLeft = bidiClass == .RLE || bidiClass == .RLO
                    let level = next(current.level, rightToLeft: rightToLeft)
                    if level <= maximumDepth, overflowIsolates == 0, overflowEmbeddings == 0 {
                        stack.append((level, bidiClass == .RLO ? .R : bidiClass == .LRO ? .L : nil, false))
                    } else if overflowIsolates == 0 {
                        overflowEmbeddings += 1
                    }
                case .RLI, .LRI, .FSI:
                    levels[index] = current.level
                    if let override = current.override { classes[index] = override }
                    let rightToLeft: Bool
                    if bidiClass == .FSI {
                        // As the text it isolates begins.
                        let end = matches[index] ?? original.count
                        rightToLeft = BidiAlgorithm.baseLevel(of: original[(index + 1) ..< end]) == 1
                    } else {
                        rightToLeft = bidiClass == .RLI
                    }
                    let level = next(current.level, rightToLeft: rightToLeft)
                    if level <= maximumDepth, overflowIsolates == 0, overflowEmbeddings == 0 {
                        validIsolates += 1
                        stack.append((level, nil, true))
                    } else {
                        overflowIsolates += 1
                    }
                case .PDI:
                    if overflowIsolates > 0 {
                        overflowIsolates -= 1
                    } else if validIsolates > 0 {
                        overflowEmbeddings = 0
                        while !stack[stack.count - 1].isolate { stack.removeLast() }
                        stack.removeLast()
                        validIsolates -= 1
                    }
                    let current = stack[stack.count - 1]
                    levels[index] = current.level
                    if let override = current.override { classes[index] = override }
                case .PDF:
                    levels[index] = current.level
                    if overflowIsolates > 0 {
                        break
                    } else if overflowEmbeddings > 0 {
                        overflowEmbeddings -= 1
                    } else if !current.isolate, stack.count >= 2 {
                        stack.removeLast()
                    }
                case .B:
                    levels[index] = baseLevel
                    stack = [(baseLevel, nil, false)]
                    overflowIsolates = 0
                    overflowEmbeddings = 0
                    validIsolates = 0
                case .BN:
                    levels[index] = current.level
                default:
                    levels[index] = current.level
                    if let override = current.override { classes[index] = override }
                }
            }
        }

        // MARK: Isolating run sequences

        private struct Sequence {
            /// The characters in it that aren't removed, in order.
            var indices: [Int]
            var level: UInt8
            var start: BidiClass
            var end: BidiClass
        }

        /// Definition BD13 and rule X10.
        private func isolatingRunSequences() -> [Sequence] {
            let kept = original.indices.filter { !original[$0].isRemoved }
            // The runs of one level, as ranges of `kept`.
            var runs: [Range<Int>] = []
            for position in kept.indices {
                if let last = runs.last, levels[kept[position]] == levels[kept[last.lowerBound]] {
                    runs[runs.count - 1] = last.lowerBound ..< position + 1
                } else {
                    runs.append(position ..< position + 1)
                }
            }
            var runStarting: [Int: Int] = [:]
            for (number, run) in runs.enumerated() { runStarting[kept[run.lowerBound]] = number }

            func direction(_ level: UInt8) -> BidiClass { level % 2 == 0 ? .L : .R }

            var sequences: [Sequence] = []
            for run in runs {
                let first = kept[run.lowerBound]
                // One that begins with a matched PDI goes on from its initiator's.
                if original[first] == .PDI, matches[first] != nil { continue }
                var indices: [Int] = []
                var current = run
                while true {
                    indices += kept[current]
                    let last = kept[current.upperBound - 1]
                    guard original[last].isIsolateInitiator, let end = matches[last], let next = runStarting[end] else { break }
                    current = runs[next]
                }
                let level = levels[first]
                let before = run.lowerBound > 0 ? levels[kept[run.lowerBound - 1]] : baseLevel
                let last = kept[current.upperBound - 1]
                let after = original[last].isIsolateInitiator || current.upperBound == kept.count
                    ? baseLevel : levels[kept[current.upperBound]]
                sequences.append(Sequence(indices: indices, level: level, start: direction(max(level, before)),
                                          end: direction(max(level, after))))
            }
            return sequences
        }

        private mutating func resolve(_ sequence: Sequence) {
            var types = sequence.indices.map { classes[$0] }
            resolveWeak(&types, sequence)
            resolveBrackets(&types, sequence)
            resolveNeutral(&types, sequence)
            // Rules I1 and I2.
            for (type, index) in zip(types, sequence.indices) {
                if sequence.level % 2 == 0 {
                    if type == .R { levels[index] = sequence.level + 1 }
                    if type == .AN || type == .EN { levels[index] = sequence.level + 2 }
                } else if type != .R {
                    levels[index] = sequence.level + 1
                }
            }
        }

        // MARK: Weak types

        /// Rules W1 to W7.
        private func resolveWeak(_ types: inout [BidiClass], _ sequence: Sequence) {
            // W1: marks are as what they are on.
            var previous = sequence.start
            for index in types.indices {
                if types[index] == .NSM {
                    types[index] = previous.isIsolateInitiator || previous == .PDI ? .ON : previous
                }
                previous = types[index]
            }
            // W2 and W3: numbers after Arabic letters, which are then right to left.
            var strong = sequence.start
            for index in types.indices {
                switch types[index] {
                case .L, .R: strong = types[index]
                case .AL:
                    strong = .AL
                    types[index] = .R
                case .EN where strong == .AL: types[index] = .AN
                default: break
                }
            }
            // W4: one separator between numbers of a kind.
            if types.count > 2 {
                for index in 1 ..< types.count - 1 where types[index] == .ES || types[index] == .CS {
                    let before = types[index - 1]
                    if before == types[index + 1], before == .EN || (before == .AN && types[index] == .CS) {
                        types[index] = before
                    }
                }
            }
            // W5 and W6: terminators beside a European number are part of it, and what is left is neutral.
            var index = 0
            while index < types.count {
                guard types[index] == .ET else { index += 1; continue }
                var end = index
                while end < types.count, types[end] == .ET { end += 1 }
                if (index > 0 && types[index - 1] == .EN) || (end < types.count && types[end] == .EN) {
                    for position in index ..< end { types[position] = .EN }
                }
                index = end
            }
            for index in types.indices where types[index] == .ET || types[index] == .ES || types[index] == .CS {
                types[index] = .ON
            }
            // W7: European numbers in left-to-right text are part of it.
            strong = sequence.start
            for index in types.indices {
                if types[index] == .L || types[index] == .R { strong = types[index] }
                if types[index] == .EN, strong == .L { types[index] = .L }
            }
        }

        // MARK: Neutral types

        /// The direction a type counts as beside neutrals; numbers are right to left.
        private func strongDirection(_ type: BidiClass) -> BidiClass? {
            switch type {
            case .L: .L
            case .R, .EN, .AN: .R
            default: nil
            }
        }

        /// Rule N0: both brackets of a pair take one direction.
        private func resolveBrackets(_ types: inout [BidiClass], _ sequence: Sequence) {
            var open: [(closing: UInt32, position: Int)] = []
            var pairs: [(opening: Int, closing: Int)] = []
            for (position, index) in sequence.indices.enumerated() {
                guard types[position] == .ON, let bracket = brackets[index] else { continue }
                if bracket.opens {
                    // The algorithm looks no deeper.
                    if open.count == 63 { break }
                    open.append((bracket.closing, position))
                } else if let match = open.lastIndex(where: { $0.closing == bracket.closing }) {
                    pairs.append((open[match].position, position))
                    open.removeSubrange(match...)
                }
            }
            let embedding: BidiClass = sequence.level % 2 == 0 ? .L : .R
            for pair in pairs.sorted(by: { $0.opening < $1.opening }) {
                var inside: BidiClass?
                for position in pair.opening + 1 ..< pair.closing {
                    guard let direction = strongDirection(types[position]) else { continue }
                    inside = direction
                    if direction == embedding { break }
                }
                guard let inside else { continue }
                var direction = embedding
                if inside != embedding {
                    // As the text before the pair, if that runs the same way as the text inside.
                    let before = types[..<pair.opening].reversed().lazy.compactMap(strongDirection).first ?? sequence.start
                    if before == inside { direction = inside }
                }
                for bracket in [pair.opening, pair.closing] {
                    types[bracket] = direction
                    // Marks on the bracket go with it.
                    var position = bracket + 1
                    while position < types.count, original[sequence.indices[position]] == .NSM {
                        types[position] = direction
                        position += 1
                    }
                }
            }
        }

        /// Rules N1 and N2.
        private func resolveNeutral(_ types: inout [BidiClass], _ sequence: Sequence) {
            let embedding: BidiClass = sequence.level % 2 == 0 ? .L : .R
            var index = 0
            while index < types.count {
                guard types[index].isNeutralOrIsolate else { index += 1; continue }
                var end = index
                while end < types.count, types[end].isNeutralOrIsolate { end += 1 }
                let before = index > 0 ? strongDirection(types[index - 1]) : sequence.start
                let after = end < types.count ? strongDirection(types[end]) : sequence.end
                let direction = before == after ? before ?? embedding : embedding
                for position in index ..< end { types[position] = direction }
                index = end
            }
        }
    }
}
#endif
