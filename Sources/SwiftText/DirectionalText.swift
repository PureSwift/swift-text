#if Shaping
/// The direction a paragraph is written in.
public enum WritingDirection: Hashable, Sendable {

    /// As its first letter's script is written; left to right if it has no letters.
    case natural
    case leftToRight
    case rightToLeft
}

/// A text's characters' directions, by UTF-16 unit.
struct DirectionalText: Sendable {

    /// Each unit's bidirectional class.
    let classes: [BidiClass]

    /// Each unit's level, before lines are broken. The units of a user-perceived character have one.
    let levels: [UInt8]

    /// Where each paragraph starts, and its own level.
    let paragraphs: [(start: Int, level: UInt8)]

    /// - Parameter level: A level for all of the text, in place of those its characters have.
    init(_ units: [UInt16], direction: WritingDirection, level forced: UInt8? = nil) {
        let string = String(decoding: units, as: UTF16.self)
        let scalars = Array(string.unicodeScalars)
        let scalarClasses = scalars.map(BidiClass.init)

        var classes: [BidiClass] = [], levels: [UInt8] = []
        classes.reserveCapacity(units.count)
        levels.reserveCapacity(units.count)
        var paragraphs: [(start: Int, level: UInt8)] = []
        var start = 0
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
            let resolved = forced.map { [UInt8](repeating: $0, count: range.count) } ?? BidiAlgorithm.levels(of: Array(scalarClasses[range]), brackets: scalars[range].map(BidiAlgorithm.Bracket.init), baseLevel: level)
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

    /// The levels of a line's units, with the spaces and line ends at its end at their paragraph's level.
    func levels(inLine line: Range<Int>) -> ArraySlice<UInt8> {
        var levels = levels[line]
        for number in paragraph(at: line.lowerBound) ..< paragraphs.count {
            let paragraph = paragraphs[number]
            guard paragraph.start < line.upperBound else { break }
            let end = number + 1 < paragraphs.count ? paragraphs[number + 1].start : classes.count
            let part = (paragraph.start ..< end).clamped(to: line)
            BidiAlgorithm.resetWhitespace(in: &levels, classes: classes[part], baseLevel: paragraph.level)
        }
        return levels
    }

    /// The level of the paragraph a unit is in.
    func paragraphLevel(at index: Int) -> UInt8 {
        paragraphs.isEmpty ? 0 : paragraphs[paragraph(at: index)].level
    }

    /// Whether a paragraph starts at a unit, which the text's first is the start of.
    func startsParagraph(at index: Int) -> Bool {
        index < classes.count && paragraphs[paragraph(at: index)].start == index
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
