#if Shaping
/// A line of text, in points from where it is drawn: its left end on the baseline, after any spaces
/// that end a line that runs right to left.
public struct Line: Sendable {

    /// The part of the text it draws, in UTF-16 units.
    public let range: Range<Int>

    /// Where the last caret is: the range's end, or sooner in a line with a token.
    ///
    /// QUIRK: It is sooner by the spaces that are left out before the token. Observed on macOS 27.0.1 in 324 lines that were cut; `AttributedTextTests`
    /// pins it.
    public let caretEnd: Int

    /// Its runs from left to right.
    public let runs: [PlacedRun]

    /// Whether its paragraph runs right to left.
    public let isRightToLeft: Bool

    /// Its width, with any spaces at its end.
    public let width: Double

    /// How much of its width is spaces at its end.
    public let trailingWhitespaceWidth: Double

    /// How much of ``trailingWhitespaceWidth`` is left of where a line that runs right to left is drawn from: all of it, but for tabs and
    /// what is before them.
    let hangingWidth: Double

    /// What knows of its characters.
    private let typesetter: Typesetter

    /// - Parameter omitted: How many units before its range's end the last caret is.
    init(range: Range<Int>, omitted: Int = 0, runs: [PlacedRun], isRightToLeft: Bool, trailingWhitespaceWidth: Double, hangingWidth: Double? = nil,
         typesetter: Typesetter) {
        self.hangingWidth = hangingWidth ?? trailingWhitespaceWidth
        self.range = range
        caretEnd = range.upperBound - omitted
        self.runs = runs
        self.isRightToLeft = isRightToLeft
        self.trailingWhitespaceWidth = trailingWhitespaceWidth
        self.typesetter = typesetter
        width = runs.reduce(0) { $0 + $1.run.width }
    }

    /// How far its fonts rise above the baseline.
    public var ascent: Double { runs.map(\.run.ascent).max() ?? 0 }

    /// How far its fonts fall below the baseline; positive.
    public var descent: Double { runs.map(\.run.descent).max() ?? 0 }

    /// The largest gap its fonts ask for between lines.
    public var leading: Double { runs.map(\.run.leading).max() ?? 0 }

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
    fileprivate struct Cell: Sendable {
        var range: Range<Int>
        var left: Double
        var right: Double
        var isRightToLeft: Bool
        /// Whether it is the end of a ligature with no carets inside, where it has no room.
        var isInside = false
        /// Whether it is after others of its run, and text is shaped without it.
        var isLeftOut = false
        /// Where it would end without kerning, if that is elsewhere and text runs left to right.
        var unkernedRight: Double?

        /// Where the character starts and ends, as it is read.
        var leading: Double { isRightToLeft ? right : left }
        var trailing: Double { isRightToLeft ? left : right }
    }

    /// The carets before each user-perceived character, and at the end.
    public var carets: [Caret] { goesLeft ? caretsToTheLeft : carets(cells) }

    private func carets(_ cells: [Cell]) -> [Caret] {
        // The line's own ends, as if text in its direction came after it.
        let left = isRightToLeft ? -hangingWidth : 0
        let end = isRightToLeft ? left : left + width - kerningAtEnd
        guard !cells.isEmpty else { return [Caret(index: range.lowerBound, primary: 0, secondary: 0)] }
        return (0 ... cells.count).map { position in
            let after = position < cells.count ? cells[position].leading : end
            let before = position > 0 ? cells[position - 1].trailing : after
            let index = position < cells.count ? cells[position].range.lowerBound : range.upperBound
            return Caret(index: index, primary: isRightToLeft ? after : before, secondary: isRightToLeft ? before : after)
        }
    }

    /// A side of a user-perceived character, where a caret may go.
    public struct CaretEdge: Hashable, Sendable {

        public let x: Double

        /// The UTF-16 index in the text of the character's first unit at the side it starts on, and of
        /// its last at the other.
        public let index: Int
        public let isLeading: Bool
    }

    /// Both sides of each user-perceived character, from the line's left end to its right.
    public var caretEdges: [CaretEdge] {
        if goesLeft { return caretEdgesToTheLeft }
        return cellsByRun.flatMap { cells -> [CaretEdge] in
            // A ligature with no carets inside has those of its two ends.
            let edges = cells.indices.map { position in
                (cells[position], isEnd: position + 1 == cells.count || !cells[position + 1].isInside)
            }
            return (cells.first?.isRightToLeft == true ? edges.reversed() : edges).flatMap { cell, isEnd -> [CaretEdge] in
                let leading = CaretEdge(x: cell.leading, index: cell.range.lowerBound, isLeading: true)
                let trailing = CaretEdge(x: cell.trailing, index: cell.range.upperBound - 1, isLeading: false)
                let sides = (cell.isInside ? [] : [leading]) + (isEnd ? [trailing] : [])
                return cell.isRightToLeft ? sides.reversed() : sides
            }
        }
    }

    /// The caret before a character of the line, or at its end. Inside a user-perceived character there
    /// is none, so it is the one after that.
    ///
    /// QUIRK: It is at the line's start for text with no more of the line's glyphs from there on, such as the rest of what an ellipsis at the end
    /// stands for, or an accent at the end. Observed on macOS 27.0.1 in 435 lines that were cut; `AttributedTextTests` pins it.
    public func caret(at index: Int) -> Caret { caret(at: index, places) }

    /// Where a line's characters and carets are, which takes work to find.
    struct Places: Sendable {
        fileprivate let goesLeft: Bool
        fileprivate let cells: [Cell]
        fileprivate let carets: [Caret]
        /// Whether carets are in the order of their indexes, as they are but where runs overlap in the text.
        fileprivate let isInOrder: Bool
        /// Where the glyphs' part of the text ends, and the left end of all characters; `nil` without any.
        fileprivate let glyphsEnd: Int?, left: Double?
        /// Where the text ends that isn't left out of shaping; `nil` if none of it is left out after that.
        fileprivate let shownEnd: Int?
    }

    /// The places, for asking of more than one.
    var places: Places {
        let goesLeft = goesLeft, cells = cells, carets = goesLeft ? caretsToTheLeft : carets(cells)
        return Places(goesLeft: goesLeft, cells: cells, carets: carets, isInOrder: zip(carets, carets.dropFirst()).allSatisfy { $0.index <= $1.index },
                      glyphsEnd: runs.map(\.run.range.upperBound).max(), left: cells.map(\.left).min(),
                      shownEnd: cells.contains(where: \.isLeftOut) ? cells.lazy.filter { !$0.isLeftOut }.map(\.range.upperBound).max() : nil)
    }

    func caret(at index: Int, _ places: Places) -> Caret {
        let carets = places.carets, index = min(index, caretEnd)
        // Nor has a line whose last spaces were left out one after them.
        let isPastGlyphs = index > (places.glyphsEnd ?? index)
        let next = places.isInOrder ? carets.partitioningIndex { $0.index >= index } : carets.firstIndex { $0.index >= index } ?? carets.count
        /// Whether a glyph's caret is at the index or after it.
        func hasGlyph() -> Bool {
            if places.isInOrder { return next < carets.count - 1 && carets[next].index < caretEnd }
            return carets.dropLast().contains { index ..< caretEnd ~= $0.index }
        }
        // QUIRK: So it is before characters at the end that text is shaped without, such as a control or a space of no width. Observed on macOS 27.0.1
        // with seven texts; `InvisibleTests` pins it.
        let isPastShown = places.shownEnd.map { index >= $0 && index < caretEnd } ?? false
        if isPastGlyphs || isPastShown || index >= range.lowerBound && index < caretEnd && !hasGlyph() {
            return Caret(index: index, primary: 0, secondary: 0)
        }
        // As at the end of any line, the last one is as far from its letter as without kerning.
        if index == caretEnd, index < range.upperBound, let end = places.cells.last(where: { $0.range.upperBound == index })?.unkernedRight {
            return Caret(index: index, primary: end, secondary: end)
        }
        return carets[min(next, carets.count - 1)]
    }

    /// The index in the text of the caret closest to a place in the line, as for a click there.
    public func index(at x: Double) -> Int { index(at: x, places) }

    func index(at x: Double, _ places: Places) -> Int { min(place(at: x, places), caretEnd) }

    private func place(at x: Double, _ places: Places) -> Int {
        // Such a line has no room for a place to be in: it is before all of it or after.
        if places.goesLeft { return (x <= 0) == isRightToLeft ? range.upperBound : range.lowerBound }
        let cells = places.cells
        // Past either end of the line, the text's own end there.
        guard let left = places.left, x >= left else { return isRightToLeft ? range.upperBound : range.lowerBound }
        guard let position = cells.indices.first(where: { cells[$0].left <= x && x < cells[$0].right }) else {
            return isRightToLeft ? range.lowerBound : range.upperBound
        }
        let cell = cells[position]
        let isLeftHalf = x < (cell.left + cell.right) / 2
        if isLeftHalf == cell.isRightToLeft {
            // Past all of a ligature that has no carets inside.
            //
            // QUIRK: And past what shows nothing after it in its run. Observed on macOS 27.0.1 with 36 texts in two directions; `InvisibleTests` pins it.
            return cells[(position + 1)...].prefix { $0.isInside || $0.isLeftOut }.last?.range.upperBound ?? cell.range.upperBound
        }
        // Of characters in the same place, such as a line end and what follows it, the first.
        var first = position
        while first > 0, !cells[first - 1].isInside, !cells[first - 1].isLeftOut, cells[first - 1].left == cells[first - 1].right, abs(cells[first - 1].left - cell.leading) < 1e-6 {
            first -= 1
        }
        return cells[first].range.lowerBound
    }

    // MARK: Lines that go to the left

    /// Whether its glyphs follow each other to the left, as those of a mirrored font do.
    var goesLeft: Bool {
        width < 0 && runs.allSatisfy { placed in placed.run.glyphs.allSatisfy { placed.run.font.advance(of: $0.id) <= 0 } }
    }

    // QUIRK: In such a line a caret between two characters is where it would be if the glyphs were in the order of their places from the left, and each went
    // from its place as far as it is wide: in the middle of where one ends and the next is. So carets go back and forth, and none is at the line's start.
    // Observed on macOS 27.0.1 with eight strings in two fonts and four matrices; `AttributedTextTests` pins it.
    /// Its characters from the left, with their own places, and with those of carets between them.
    private var cellsFromTheLeft: [(own: Cell, shown: Cell)] {
        let cells = cells.enumerated().sorted { ($0.element.left, $0.offset) < ($1.element.left, $1.offset) }.map(\.element)
        var all = cells.map { (own: $0, shown: $0) }
        for place in cells.indices.dropLast() {
            let (end, next) = (cells[place].right, cells[place + 1].left)
            // One that has no width ends where the next is.
            let middle = end == cells[place].left ? next : (end + next) / 2
            all[place].shown.right = middle
            all[place + 1].shown.left = middle
        }
        return all
    }

    private var caretsToTheLeft: [Caret] {
        let cells = cellsFromTheLeft.sorted { $0.own.range.lowerBound < $1.own.range.lowerBound }
        guard let last = cells.last else { return [Caret(index: range.lowerBound, primary: 0, secondary: 0)] }
        return cells.indices.map { place -> Caret in
            let cell = cells[place], index = cell.own.range.lowerBound
            // Between two directions there are two, at the characters' own sides.
            guard place > 0, cells[place - 1].own.isRightToLeft != cell.own.isRightToLeft else {
                return Caret(index: index, primary: cell.shown.leading, secondary: cell.shown.leading)
            }
            let before = cells[place - 1].own.trailing, after = cell.own.leading
            return Caret(index: index, primary: isRightToLeft ? after : before, secondary: isRightToLeft ? before : after)
        } + [Caret(index: range.upperBound, primary: last.shown.trailing, secondary: last.shown.trailing)]
    }

    private var caretEdgesToTheLeft: [CaretEdge] {
        let edges = cellsFromTheLeft.flatMap { _, cell -> [CaretEdge] in
            let leading = CaretEdge(x: cell.leading, index: cell.range.lowerBound, isLeading: true)
            let trailing = CaretEdge(x: cell.trailing, index: cell.range.upperBound - 1, isLeading: false)
            return cell.isRightToLeft ? [trailing, leading] : [leading, trailing]
        }
        return edges.enumerated().sorted { ($0.element.x, $0.offset) < ($1.element.x, $1.offset) }.map(\.element)
    }

    /// The place of each user-perceived character, in the order of the text.
    private var cells: [Cell] {
        zip(runs, cellsByRun).sorted { $0.0.run.range.lowerBound < $1.0.run.range.lowerBound }.flatMap(\.1)
    }

    /// Each run's cells, in the order of the text.
    /// Whether a place in the text is after the start of a user-perceived character and before its end.
    func isInsideCharacter(_ index: Int) -> Bool {
        let starts = typesetter.startsCharacter
        return starts.indices.contains(index) && !starts[index]
    }

    private var cellsByRun: [[Cell]] {
        var all = runs.map(cells)
        if goesLeft { return all }
        // Accents in another font than their letter's are of the letter's character, and have no caret before them.
        let startsCharacter = typesetter.startsCharacter
        for number in all.indices.dropFirst() where !runs[number].run.isRightToLeft && !runs[number - 1].run.isRightToLeft && !runs[number].isToken && !runs[number - 1].isToken {
            guard let first = all[number].first, let last = all[number - 1].last, startsCharacter.indices.contains(first.range.lowerBound),
                  !startsCharacter[first.range.lowerBound], first.left == first.right, last.range.upperBound == first.range.lowerBound,
                  runs[number].run.font.face != runs[number - 1].run.font.face else { continue }
            all[number - 1][all[number - 1].count - 1].range = last.range.lowerBound ..< first.range.upperBound
            all[number].removeFirst()
        }
        // Where the room added after a run's last character ends, a caret is in its middle, as it is
        // between characters of a run.
        for (number, placed) in runs.enumerated() where number + 1 < runs.count && !all[number].isEmpty {
            let kerning = kerning(atEndOf: placed.run) + placed.run.kerningAtEnd
            // QUIRK: An accent that is a character by itself is moved to start where the text does, and the caret after it is after all of that.
            // Observed on macOS 27.0.1 in the offsets of lines of three accents before a letter in the font of user interfaces;
            // `AttributedTextTests` pins it.
            guard kerning != 0, !(placed.run.glyphs.last.map { isLoneAccent($0.stringIndex) } ?? false) else { continue }
            all[number][placed.run.isRightToLeft ? 0 : all[number].count - 1].right -= kerning / 2
            if !all[number + 1].isEmpty {
                let next = runs[number + 1].run.isRightToLeft ? all[number + 1].count - 1 : 0
                all[number + 1][next].left -= kerning / 2
            }
        }
        if let last = runs.indices.last, !all[last].isEmpty {
            all[last][runs[last].run.isRightToLeft ? 0 : all[last].count - 1].right -= kerningAtEnd
        }
        return all
    }

    private func cells(of placed: PlacedRun) -> [Cell] {
        let run = placed.run
        if placed.isToken {
            // Each of its glyphs stands for a unit of what was left out, and the last one for the rest of it too.
            let isRightToLeft: Bool
            switch placed.tokenCarets {
            case .letters(let direction): isRightToLeft = direction
            case .whole(let direction):
                let start = run.glyphs.map(\.stringIndex).min() ?? run.range.lowerBound
                return [Cell(range: start ..< run.range.upperBound, left: placed.x, right: placed.x + run.width, isRightToLeft: direction)]
            }
            var cells: [Cell] = [], x = placed.x
            for glyph in run.glyphs {
                if cells.last?.range.lowerBound == glyph.stringIndex {
                    cells[cells.count - 1].right += glyph.advance
                } else {
                    cells.append(Cell(range: glyph.stringIndex ..< run.range.upperBound, left: x, right: x + glyph.advance, isRightToLeft: isRightToLeft))
                }
                x += glyph.advance
            }
            // A token's own text may run the other way.
            cells.sort { $0.range.lowerBound < $1.range.lowerBound }
            for position in cells.indices.dropLast() { cells[position].range = cells[position].range.lowerBound ..< cells[position + 1].range.lowerBound }
            return cells
        }
        let startsCharacter = typesetter.startsCharacter
        var starts = run.range.clamped(to: self.range).filter { startsCharacter[$0] }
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
        var kernings = [Double](repeating: 0, count: starts.count)
        let goesLeft = goesLeft
        // Letters with room after them that is filled.
        var filled: Set<Int> = []
        var x = placed.x
        for glyph in run.glyphs {
            let owner = character(at: glyph.stringIndex)
            lefts[owner] = min(lefts[owner] ?? x, x)
            x += glyph.advance
            rights[owner] = max(rights[owner] ?? x, x)
            glyphCounts[owner] += 1
            if glyph.isFiller { filled.insert(owner) }
            // A letter with marks has its caret at its own edge, as Core Text's do.
            // One with no width, as in a font on its side, has nothing for the next to overlap.
            let advance = run.font.advance(of: glyph.id)
            let isApart = glyphCounts[owner] > 1 || isControl(glyph.stringIndex) || run.style.box != nil || advance == 0 && !goesLeft
            kernings[owner] = isApart ? 0 : (advance - glyph.advance) / 2
        }

        /// What kerning took from a character at its right, which is a ligature's if it ends one.
        func kerning(of position: Int) -> Double {
            var owner = position
            while !run.isRightToLeft, owner > 0, lefts[owner] == nil { owner -= 1 }
            return kernings[owner]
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
            while end < starts.count, lefts[end] == nil, !isIgnorable(range(end)), !isLeftOut(starts[end], of: run.font.face) { end += 1 }
            // One with no glyph before it has no room: it is where the text before it ended.
            let edge = cells.last?.trailing ?? (run.isRightToLeft ? placed.x + run.width : placed.x)
            let left = lefts[position] ?? edge, right = rights[position] ?? edge
            // A ligature with room after it has no carets inside, as in Core Text (observed on macOS 27.0.1 with a lam and an alef).
            let isFilled = filled.contains(position)
            let width = isFilled ? right - left : (right - left) / Double(end - position)
            for part in position ..< end {
                if isFilled, part > position {
                    cells.append(Cell(range: range(part), left: left, right: left, isRightToLeft: run.isRightToLeft, isInside: true))
                    continue
                }
                let offset = isFilled ? 0 : Double(run.isRightToLeft ? end - part - 1 : part - position) * width
                let isLeftOut = lefts[part] == nil && part == position && !cells.isEmpty
                    && isLeftOut(starts[part], of: run.font.face)
                cells.append(Cell(range: range(part), left: left + offset, right: left + offset + width, isRightToLeft: run.isRightToLeft, isLeftOut: isLeftOut))
            }
            position = end
        }
        if goesLeft {
            // They are as wide as without kerning.
            for position in cells.indices where position + 1 == cells.count || lefts[position + 1] != nil { cells[position].right += kerning(of: position) * 2 }
            return cells
        }
        // A caret between kerned characters is in the middle of where they overlap.
        for position in cells.indices.dropLast() {
            let (left, right) = run.isRightToLeft ? (position + 1, position) : (position, position + 1)
            // Not between the characters of a ligature, whose kerning is after the last of them.
            let inside = lefts[position + 1] == nil && !isIgnorable(cells[position + 1].range)
            let kerning = inside ? 0 : kerning(of: left)
            guard kerning != 0, abs(cells[left].right - cells[right].left) < 1e-6 else { continue }
            if !run.isRightToLeft { cells[left].unkernedRight = cells[left].right + kerning * 2 }
            cells[left].right += kerning
            cells[right].left += kerning
        }
        for position in cells.indices.reversed() where cells[position].isInside {
            cells[position].right = cells[position].left
            cells[position - 1].left = cells[position].left
        }
        return cells
    }

    /// The room added after the line's last character at its right end, where a caret doesn't go.
    private var kerningAtEnd: Double {
        // QUIRK: That of a line that ends between two kerned letters is as far from the last one as without kerning. Observed on macOS 27.0.1 in
        // the offsets of lines of five letters in three fonts; `AttributedTextTests` pins it.
        runs.last.map { kerning(atEndOf: $0.run) + $0.run.kerningAtEnd } ?? 0
    }

    private func kerning(atEndOf run: GlyphRun) -> Double {
        guard run.style.kerning != nil, run.style.box == nil, let glyph = run.glyphs.last, !isControl(glyph.stringIndex) else {
            return 0
        }
        // As between characters, not after a letter with marks.
        if run.glyphs.count > 1 {
            let other = run.glyphs[run.glyphs.count - 2].stringIndex
            let first = min(glyph.stringIndex, other), last = max(glyph.stringIndex, other)
            let startsCharacter = typesetter.startsCharacter
            if !(first + 1 ..< last + 1).clamped(to: range).contains(where: { startsCharacter[$0] }) { return 0 }
        }
        // Some of it may only take back what the shaper added.
        return glyph.addedRoom + run.font.shapedTracking * run.font.scale
    }

    /// Whether a character of the text is one accent and nothing else.
    private func isLoneAccent(_ index: Int) -> Bool {
        let units = typesetter.text.units, starts = typesetter.startsCharacter
        guard units.indices.contains(index), units[index] >= 0x300, starts[index], index + 1 == units.count || starts[index + 1],
              let category = Unicode.Scalar(units[index])?.properties.generalCategory else { return false }
        return category == .nonspacingMark || category == .enclosingMark
    }

    private func isControl(_ index: Int) -> Bool {
        Unicode.Scalar(typesetter.text.units[index])?.isControl ?? false
    }

    /// Whether a character is one that text is shaped without, such as a control.
    private func isLeftOut(_ index: Int, of face: FontFace) -> Bool {
        TextShaper.scalar(at: index, in: typesetter.text.units)?.isLeftOut(of: face) ?? false
    }

    private func isIgnorable(_ range: Range<Int>) -> Bool {
        String(decoding: typesetter.text.units[range], as: UTF16.self).unicodeScalars.allSatisfy(\.properties.isDefaultIgnorableCodePoint)
    }
}

/// A run in a line.
public struct PlacedRun: Hashable, Sendable {

    public let run: GlyphRun

    /// The run's left end, in points from where the line is drawn.
    public let x: Double

    /// Whether it is of the token of a truncated line, for the text of its range, which is left out.
    public let isToken: Bool

    /// How the carets of a token go.
    var tokenCarets = TokenCarets.letters(isRightToLeft: false)

    /// QUIRK: A run of one that takes the place of a line's start or end has a caret only before and after it if it runs the other way than what it is in
    /// place of. In a line's middle that is so if it runs the other way than the token itself does. Observed on macOS 27.0.1 in 648 lines with tokens of both directions;
    /// `AttributedTextTests` pins it.
    enum TokenCarets: Hashable, Sendable {
        case whole(isRightToLeft: Bool)
        case letters(isRightToLeft: Bool)
    }
}
#endif
