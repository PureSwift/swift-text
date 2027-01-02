#if Shaping
/// The direction a paragraph is written in.
public enum WritingDirection: Hashable, Sendable {

    /// As its first letter's script is written; left to right if it has no letters.
    case natural
    case leftToRight
    case rightToLeft
}

/// A part of a text that runs a way of its own, as between the Unicode Bidirectional Algorithm's embedding
/// or override characters.
public struct EmbeddedDirection: Hashable, Sendable {

    /// The UTF-16 units it is for. In each paragraph it is in, it is embedded there.
    public var range: Range<Int>
    public var isRightToLeft: Bool

    /// Whether its characters all run that way, whatever their own; otherwise only what is around them does.
    public var isOverride: Bool

    public init(range: Range<Int>, isRightToLeft: Bool, isOverride: Bool = false) {
        (self.range, self.isRightToLeft, self.isOverride) = (range, isRightToLeft, isOverride)
    }
}

/// A text's characters' directions, by UTF-16 unit.
struct DirectionalText: Sendable {

    /// Each unit's bidirectional class; none where the whole text plainly runs left to right.
    private let classes: [BidiClass]

    /// Each unit's level, before lines are broken. The units of a user-perceived character have one.
    let levels: [UInt8]

    /// The levels of short texts that plainly run left to right, by how many units they have: each such text has the same ones.
    private static let plainLevels = (0 ... 64).map { [UInt8](repeating: 0, count: $0) }
    /// The paragraphs of a text that is one, from left to right.
    private static let oneParagraph: [(start: Int, level: UInt8)] = [(0, 0)]

    /// Where each paragraph starts, and its own level.
    let paragraphs: [(start: Int, level: UInt8)]

    /// - Parameters:
    ///   - level: A level for all of the text, in place of those its characters have.
    ///   - embeddings: Parts that run ways of their own, in order, none in another.
    init(_ units: [UInt16], direction: WritingDirection, level forced: UInt8? = nil, embeddings: [EmbeddedDirection] = []) {
        if embeddings.isEmpty, forced == 0 || forced == nil && direction != .rightToLeft, units.allSatisfy(Self.isPlain) {
            classes = []
            levels = units.count < Self.plainLevels.count ? Self.plainLevels[units.count] : [UInt8](repeating: 0, count: units.count)
            var paragraphs = units.isEmpty ? [] : Self.oneParagraph
            for index in units.indices.dropLast() where units[index] < 0x20 || units[index] == 0x85 {
                guard Unicode.Scalar(units[index]).map(BidiClass.init) == .B, units[index] != 0x0D || units[index + 1] != 0x0A else { continue }
                paragraphs.append((index + 1, 0))
            }
            self.paragraphs = paragraphs
            return
        }
        let string = String(decoding: units, as: UTF16.self)
        let scalars = Array(string.unicodeScalars)
        let scalarClasses = scalars.map(BidiClass.init)

        var classes: [BidiClass] = [], levels: [UInt8] = []
        classes.reserveCapacity(units.count)
        levels.reserveCapacity(units.count)
        var paragraphs: [(start: Int, level: UInt8)] = []
        var start = 0
        /// Where each scalar starts, in units.
        var places: [Int] = []
        if !embeddings.isEmpty {
            places.reserveCapacity(scalars.count + 1)
            places.append(0)
            for scalar in scalars { places.append(places[places.count - 1] + UTF16.width(scalar)) }
        }
        while start < scalars.count {
            // A paragraph ends with its separator, or with both of a carriage return and line feed.
            var end = start
            while end < scalars.count, scalarClasses[end] != .B { end += 1 }
            if end < scalars.count {
                end += scalars[end] == "\r" && end + 1 < scalars.count && scalars[end + 1] == "\n" ? 2 : 1
            }
            let range = start ..< end
            let level: UInt8 = if let forced { forced } else { switch direction {
            case .natural: BidiAlgorithm.baseLevel(of: scalarClasses[range]) ?? 0
            case .leftToRight: 0
            case .rightToLeft: 1
            } }
            paragraphs.append((levels.count, level))
            // QUIRK: Where everything runs one way, what is embedded to run that way too is no deeper than the text around it. Observed on
            // macOS 27.0.1 with 36 texts; `InvisibleTests` pins it.
            let others: [BidiClass] = level == 0 ? [.R, .AL, .AN, .RLE, .RLO, .RLI] : [.L, .EN, .AN, .LRE, .LRO, .LRI, .FSI]
            let isFlat = level < 2 && !embeddings.contains { $0.isRightToLeft != (level == 1) } && !scalarClasses[range].contains(where: others.contains)
            var resolved = (forced ?? (isFlat ? level : nil)).map { [UInt8](repeating: $0, count: range.count) }
                ?? Self.levels(scalars, scalarClasses, range, baseLevel: level, embeddings, places)
            // What has no direction is of the text before it, or after it at a paragraph's start, as Core Text has it.
            let first = range.first { scalarClasses[$0] != .BN } ?? start
            for index in range where scalarClasses[index] == .BN { resolved[index - start] = resolved[(index < first ? first : max(index - 1, start)) - start] }
            for index in range {
                for _ in 0 ..< UTF16.width(scalars[index]) {
                    classes.append(scalarClasses[index])
                    levels.append(resolved[index - start])
                }
            }
            start = end
        }

        var index = 0
        for character in string {
            let end = index + character.utf16.count
            for unit in index ..< end where levels[unit] != levels[index] { levels[unit] = levels[index] }
            index = end
        }
        self.classes = classes
        self.levels = levels
        self.paragraphs = paragraphs
    }

    /// The levels of a paragraph's scalars, with the characters that embed parts of it as if they were in it.
    private static func levels(_ scalars: [Unicode.Scalar], _ classes: [BidiClass], _ range: Range<Int>, baseLevel: UInt8,
                               _ embeddings: [EmbeddedDirection], _ places: [Int]) -> [UInt8] {
        // What ends a paragraph isn't in anything.
        var end = range.upperBound
        while end > range.lowerBound, classes[end - 1] == .B { end -= 1 }
        let parts = embeddings.compactMap { embedding -> (range: Range<Int>, start: BidiClass)? in
            let part = (places.partitioningIndex { $0 >= embedding.range.lowerBound } ..< places.partitioningIndex { $0 >= embedding.range.upperBound })
                .clamped(to: range.lowerBound ..< end)
            guard !part.isEmpty else { return nil }
            return (part, embedding.isOverride ? embedding.isRightToLeft ? .RLO : .LRO : embedding.isRightToLeft ? .RLE : .LRE)
        }
        var marked: [BidiClass] = [], brackets: [BidiAlgorithm.Bracket?] = [], own: [Int] = []
        func add(_ scalars: ArraySlice<Unicode.Scalar>, _ classes: ArraySlice<BidiClass>) {
            own += marked.count ..< marked.count + classes.count
            marked += classes
            brackets += scalars.map(BidiAlgorithm.Bracket.init)
        }
        func add(_ mark: BidiClass) {
            marked.append(mark)
            brackets.append(nil)
        }
        var start = range.lowerBound
        for part in parts {
            add(scalars[start ..< part.range.lowerBound], classes[start ..< part.range.lowerBound])
            add(part.start)
            add(scalars[part.range], classes[part.range])
            add(.PDF)
            start = part.range.upperBound
        }
        add(scalars[start ..< range.upperBound], classes[start ..< range.upperBound])
        let levels = BidiAlgorithm.levels(of: marked, brackets: brackets, baseLevel: baseLevel)
        return own.map { levels[$0] }
    }

    /// The levels of a line's units, with the spaces and line ends at its end at their paragraph's level.
    func levels(inLine line: Range<Int>) -> ArraySlice<UInt8> {
        var levels = levels[line]
        if isPlain { return levels }
        for number in paragraph(at: line.lowerBound) ..< paragraphs.count {
            let paragraph = paragraphs[number]
            guard paragraph.start < line.upperBound else { break }
            let end = number + 1 < paragraphs.count ? paragraphs[number + 1].start : classes.count
            let part = (paragraph.start ..< end).clamped(to: line)
            BidiAlgorithm.resetWhitespace(in: &levels, classes: classes[part], baseLevel: paragraph.level)
        }
        return levels
    }

    /// Whether a unit is of those that neither run to the left nor have other text do so: all below the Hebrew letters, most punctuation, and
    /// what is written in East Asia.
    static func isPlain(_ unit: UInt16) -> Bool {
        switch unit {
        case ..<0x590, 0x2010 ... 0x2027, 0x3000 ... 0xD7FF, 0xFF01 ... 0xFFEE: true
        default: false
        }
    }

    /// Whether the whole text plainly runs left to right.
    var isPlain: Bool { classes.isEmpty }

    /// The level of the paragraph a unit is in.
    func paragraphLevel(at index: Int) -> UInt8 {
        paragraphs.isEmpty ? 0 : paragraphs[paragraph(at: index)].level
    }

    /// Whether a paragraph starts at a unit, which the text's first is the start of.
    func startsParagraph(at index: Int) -> Bool {
        index < levels.count && paragraphs[paragraph(at: index)].start == index
    }

    /// The number of the paragraph a unit is in.
    private func paragraph(at index: Int) -> Int {
        max(0, paragraphs.partitioningIndex { $0.start > index } - 1)
    }
}

extension RandomAccessCollection {

    /// Where the elements a test is true of start, in a collection that has them all at its end.
    func partitioningIndex(where isInSecondPart: (Element) -> Bool) -> Index {
        var low = startIndex, count = count
        while count > 0 {
            let half = count / 2
            let middle = index(low, offsetBy: half)
            if isInSecondPart(self[middle]) {
                count = half
            } else {
                low = index(after: middle)
                count -= half + 1
            }
        }
        return low
    }
}
#endif
