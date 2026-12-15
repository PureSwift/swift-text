/// A line of text, in points from where it is drawn: its left end on the baseline, after any spaces
/// that end a line that runs right to left.
public struct Line: Sendable {

    /// The part of the text it draws, in UTF-16 units.
    public let range: Range<Int>

    /// Its runs from left to right.
    public let runs: [PlacedRun]

    /// Whether its paragraph runs right to left.
    public let isRightToLeft: Bool

    /// Its width, with any spaces at its end.
    public let width: Double

    /// How much of its width is spaces at its end.
    public let trailingWhitespaceWidth: Double

    /// Where its user-perceived characters start in the text.
    private let characters: [Int]
    private let units: [UInt16]

    init(range: Range<Int>, runs: [PlacedRun], isRightToLeft: Bool, trailingWhitespaceWidth: Double, characters: [Int],
         units: [UInt16]) {
        self.range = range
        self.runs = runs
        self.isRightToLeft = isRightToLeft
        self.trailingWhitespaceWidth = trailingWhitespaceWidth
        self.characters = characters
        self.units = units
        width = runs.reduce(0) { $0 + $1.run.width }
    }

    /// How far its fonts rise above the baseline.
    public var ascent: Double { runs.map(\.run.font.ascent).max() ?? 0 }

    /// How far its fonts fall below the baseline; positive.
    public var descent: Double { runs.map(\.run.font.descent).max() ?? 0 }

    /// The largest gap its fonts ask for between lines.
    public var leading: Double { runs.map(\.run.font.leading).max() ?? 0 }

    // MARK: Carets

    /// Where to draw a caret. Between text of two directions there are two places: at the end of the
    /// text before it, and at the start of the text after it.
    public struct Caret: Hashable, Sendable {

        /// The UTF-16 index in the text of the character it is before.
        public let index: Int

        /// Where text in the paragraph's own direction would go.
        public let primary: Double

        /// Where text in the other direction would go; elsewhere than between directions, the same.
        public let secondary: Double
    }

    /// A user-perceived character's place in the line.
    private struct Cell {
        var range: Range<Int>
        var left: Double
        var right: Double
        var isRightToLeft: Bool

        /// Where the character starts and ends, as it is read.
        var leading: Double { isRightToLeft ? right : left }
        var trailing: Double { isRightToLeft ? left : right }
    }

    /// The carets before each user-perceived character, and at the end.
    public var carets: [Caret] {
        let cells = cells
        // The line's own ends, as if text in its direction came after it.
        let left = isRightToLeft ? -trailingWhitespaceWidth : 0
        let end = isRightToLeft ? left : left + width
        guard !cells.isEmpty else { return [Caret(index: range.lowerBound, primary: 0, secondary: 0)] }
        return (0 ... cells.count).map { position in
            let after = position < cells.count ? cells[position].leading : end
            let before = position > 0 ? cells[position - 1].trailing : after
            let index = position < cells.count ? cells[position].range.lowerBound : range.upperBound
            return Caret(index: index, primary: isRightToLeft ? after : before, secondary: isRightToLeft ? before : after)
        }
    }

    /// The caret before a character of the line, or at its end. Inside a user-perceived character there
    /// is none, so it is the one after that.
    public func caret(at index: Int) -> Caret {
        let carets = carets
        return carets.first { $0.index >= index } ?? carets[carets.count - 1]
    }

    /// The index in the text of the caret closest to a place in the line, as for a click there.
    public func index(at x: Double) -> Int {
        let cells = cells
        // Past either end of the line, the text's own end there.
        guard let left = cells.map(\.left).min(), x >= left else { return isRightToLeft ? range.upperBound : range.lowerBound }
        guard let position = cells.indices.first(where: { cells[$0].left <= x && x < cells[$0].right }) else {
            return isRightToLeft ? range.lowerBound : range.upperBound
        }
        let cell = cells[position]
        let isLeftHalf = x < (cell.left + cell.right) / 2
        if isLeftHalf == cell.isRightToLeft { return cell.range.upperBound }
        // Of characters in the same place, such as a line end and what follows it, the first.
        var first = position
        while first > 0, cells[first - 1].left == cells[first - 1].right, abs(cells[first - 1].left - cell.leading) < 1e-6 {
            first -= 1
        }
        return cells[first].range.lowerBound
    }

    /// The place of each user-perceived character, in the order of the text.
    private var cells: [Cell] {
        var cells: [Cell] = []
        for placed in runs.sorted(by: { $0.run.range.lowerBound < $1.run.range.lowerBound }) {
            cells += self.cells(of: placed)
        }
        return cells
    }

    private func cells(of placed: PlacedRun) -> [Cell] {
        let run = placed.run
        var starts = characters.filter { run.range.contains($0) }
        if starts.first != run.range.lowerBound { starts.insert(run.range.lowerBound, at: 0) }

        /// The place in `starts` of the character a unit is part of.
        func character(at index: Int) -> Int {
            var low = 0, high = starts.count
            while high - low > 1 {
                let middle = (low + high) / 2
                if starts[middle] <= index { low = middle } else { high = middle }
            }
            return low
        }

        var glyphCounts = [Int](repeating: 0, count: starts.count)
        var lefts = [Double?](repeating: nil, count: starts.count), rights = lefts
        // Half of what kerning took from each character's last glyph, where the next overlaps it.
        var kerning = [Double](repeating: 0, count: starts.count)
        var x = placed.x
        for glyph in run.glyphs {
            let owner = character(at: glyph.stringIndex)
            lefts[owner] = min(lefts[owner] ?? x, x)
            x += glyph.advance
            rights[owner] = max(rights[owner] ?? x, x)
            glyphCounts[owner] += 1
            // A letter with marks has its caret at its own edge, as Core Text's do.
            kerning[owner] = glyphCounts[owner] > 1 || isControl(glyph.stringIndex)
                ? 0 : (run.font.advance(of: glyph.id) - glyph.advance) / 2
        }

        func range(_ position: Int) -> Range<Int> {
            starts[position] ..< (position + 1 < starts.count ? starts[position + 1] : run.range.upperBound)
        }
        var cells: [Cell] = []
        var position = 0
        while position < starts.count {
            // The characters after this one with no glyphs of their own are drawn by its ligature, but
            // for those that show nothing.
            var end = position + 1
            while end < starts.count, lefts[end] == nil, !isIgnorable(range(end)) { end += 1 }
            // One with no glyph before it has no room: it is where the text before it ended.
            let edge = cells.last?.trailing ?? (run.isRightToLeft ? placed.x + run.width : placed.x)
            let left = lefts[position] ?? edge, right = rights[position] ?? edge
            let width = (right - left) / Double(end - position)
            for part in position ..< end {
                let offset = Double(run.isRightToLeft ? end - part - 1 : part - position) * width
                cells.append(Cell(range: range(part), left: left + offset, right: left + offset + width,
                                  isRightToLeft: run.isRightToLeft))
            }
            position = end
        }
        // A caret between kerned characters is in the middle of where they overlap.
        for position in cells.indices.dropLast() {
            let (left, right) = run.isRightToLeft ? (position + 1, position) : (position, position + 1)
            guard kerning[left] != 0, abs(cells[left].right - cells[right].left) < 1e-6 else { continue }
            cells[left].right += kerning[left]
            cells[right].left += kerning[left]
        }
        return cells
    }

    private func isControl(_ index: Int) -> Bool {
        Unicode.Scalar(units[index - range.lowerBound])?.isControl ?? false
    }

    private func isIgnorable(_ range: Range<Int>) -> Bool {
        let units = units[range.lowerBound - self.range.lowerBound ..< range.upperBound - self.range.lowerBound]
        return String(decoding: units, as: UTF16.self).unicodeScalars.allSatisfy(\.properties.isDefaultIgnorableCodePoint)
    }
}

/// A run in a line.
public struct PlacedRun: Hashable, Sendable {

    public let run: GlyphRun

    /// The run's left end, in points from where the line is drawn.
    public let x: Double
}
