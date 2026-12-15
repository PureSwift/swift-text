/// Breaks a text into lines, and puts each line's glyphs in order.
///
/// The text is shaped once, when the typesetter is made. A line takes its part of those glyphs as they
/// are, kerning at its ends included, as Core Text's do. It is shaped again only where it ends inside a
/// ligature, or beside a glyph that was chosen for what is now on another line. A typesetter can be used from several threads at once.
public final class Typesetter: Sendable {

    /// Finds words in text of a script that writes no spaces between them, such as Thai: given the
    /// text's UTF-16 units, the offsets at which words start in it.
    public typealias WordFinder = @Sendable ([UInt16]) -> [Int]

    public let text: StyledText

    private let shaper: TextShaper
    private let directions: DirectionalText
    private let items: [TextShaper.Item]
    private let runs: [GlyphRun]

    /// What may come before each unit, and at the end.
    private let breaks: [LineBreaker.Opportunity]

    /// Whether a user-perceived character starts at each unit; true at the end.
    private let startsCharacter: [Bool]

    /// The advances of all glyphs of the characters before each unit, and at the end. Lines are broken
    /// by these, as Core Text's are, so a ligature's width counts as its first character's.
    private let advances: [Double]

    /// Whether the glyphs of the text before each unit are apart from those after it; true at the end.
    private let canSplit: [Bool]

    /// Whether the glyphs beside a split before each unit might differ if each side were shaped alone.
    private let isUnsafe: [Bool]

    /// - Parameters:
    ///   - direction: The direction of the text's paragraphs.
    ///   - words: Finds words in Thai, Lao, Khmer and Burmese. Without it such text breaks at spaces, or
    ///     between any two characters if it must.
    public init(_ text: StyledText, direction: WritingDirection = .natural, shaper: TextShaper, words: WordFinder? = nil) {
        self.text = text
        self.shaper = shaper
        directions = DirectionalText(text.units, direction: direction)
        items = shaper.items(in: text, directions: directions)
        runs = items.map { shaper.shape($0, of: text) }
        breaks = LineBreaker.opportunities(in: text.units, words: words)

        let count = text.units.count
        var starts = [Bool](repeating: false, count: count + 1)
        var index = 0
        for character in String(decoding: text.units, as: UTF16.self) {
            starts[index] = true
            index += character.utf16.count
        }
        starts[count] = true
        startsCharacter = starts

        var widths = [Double](repeating: 0, count: count)
        var canSplit = [Bool](repeating: false, count: count + 1)
        canSplit[count] = true
        var isUnsafe = [Bool](repeating: false, count: count + 1)
        for run in runs {
            for glyph in run.glyphs {
                widths[glyph.stringIndex] += glyph.advance
                if glyph.isUnsafeToBreak { isUnsafe[glyph.stringIndex] = true }
            }
            Self.findSplits(in: run, units: text.units, &canSplit)
        }
        self.canSplit = canSplit
        self.isUnsafe = isUnsafe
        var total = 0.0
        advances = [0] + widths.map { width in
            total += width
            return total
        }
    }

    /// Marks the units at which a run's glyphs can be split in two.
    private static func findSplits(in run: GlyphRun, units: [UInt16], _ canSplit: inout [Bool]) {
        canSplit[run.range.lowerBound] = true
        // In the order of the text, glyphs before a split must all be of characters before it.
        let indices = run.isRightToLeft ? run.glyphs.reversed().map(\.stringIndex) : run.glyphs.map(\.stringIndex)
        var highest = [Int](repeating: run.range.lowerBound - 1, count: indices.count + 1)
        for position in indices.indices { highest[position + 1] = max(highest[position], indices[position]) }
        var lowest = run.range.upperBound
        for position in indices.indices.reversed() {
            lowest = min(lowest, indices[position])
            // A character with no glyph of its own is part of a ligature, unless it shows nothing.
            if indices[position] == lowest, highest[position] < lowest { canSplit[lowest] = true }
        }
        var index = run.range.lowerBound
        for scalar in String(decoding: units[run.range], as: UTF16.self).unicodeScalars {
            let next = index + UTF16.width(scalar)
            if scalar.properties.isDefaultIgnorableCodePoint {
                // Before one that shows nothing is as good as after it.
                if next < run.range.upperBound ? canSplit[next] : true { canSplit[index] = true }
            }
            index = next
        }
    }

    // MARK: Breaking

    /// Where a line that starts at `start` ends to fit `width`: after a word, or at the end of a
    /// paragraph if that is sooner. Spaces at its end may go past `width`. A word that doesn't fit by
    /// itself is broken between characters, with one on the line at least.
    public func lineBreak(from start: Int, width: Double) -> Int {
        precondition(start >= 0 && start <= text.units.count, "The line starts outside the text")
        guard start < text.units.count else { return start }
        var best: Int?
        for end in start + 1 ... text.units.count where breaks[end] != .prohibited && startsCharacter[end] {
            guard self.width(of: start ..< contentEnd(of: start ..< end)) <= width + Self.slack else { break }
            best = end
            if breaks[end] == .mandatory { break }
        }
        if let best { return best }
        // The spaces after the last character that fits go with it.
        var end = clusterBreak(from: start, width: width)
        while end < text.units.count, breaks[end] != .mandatory, isSpace(end) { end += 1 }
        return end
    }

    /// Where a line that starts at `start` ends to fit `width`, broken between any two characters, or at
    /// the end of a paragraph if that is sooner. It has one character at least.
    public func clusterBreak(from start: Int, width: Double) -> Int {
        precondition(start >= 0 && start <= text.units.count, "The line starts outside the text")
        guard start < text.units.count else { return start }
        var best: Int?
        for end in start + 1 ... text.units.count where startsCharacter[end] {
            guard best == nil || self.width(of: start ..< end) <= width + Self.slack else { break }
            best = end
            if breaks[end] == .mandatory { break }
        }
        return best ?? text.units.count
    }

    /// The text's lines, each as long as fits `width`.
    public func lines(width: Double) -> [Line] {
        var lines: [Line] = []
        var start = 0
        while start < text.units.count {
            let end = lineBreak(from: start, width: width)
            lines.append(line(start ..< end))
            start = end
        }
        return lines
    }

    /// Sums of advances differ in their last digits from the same width added up in another order.
    private static let slack = 1e-6

    private func width(of range: Range<Int>) -> Double {
        advances[range.upperBound] - advances[range.lowerBound]
    }

    /// Whether a unit is a space or line end, which may go past the end of a line.
    private func isSpace(_ index: Int) -> Bool {
        guard let scalar = Unicode.Scalar(text.units[index]), scalar.properties.isWhitespace else { return false }
        // No-break spaces are part of the words beside them.
        return LineBreakProperty(scalar).lineBreakClass != .GL
    }

    /// Where a line's characters end, before any spaces.
    private func contentEnd(of range: Range<Int>) -> Int {
        var end = range.upperBound
        while end > range.lowerBound, isSpace(end - 1) { end -= 1 }
        return end
    }

    // MARK: Lines

    /// A line of part of the text, which is drawn as a line wherever it ends.
    public func line(_ range: Range<Int>) -> Line {
        precondition(range.lowerBound >= 0 && range.upperBound <= text.units.count, "The range is outside the text")
        let baseLevel = directions.paragraphLevel(at: range.lowerBound)
        let levels = directions.levels(inLine: range)

        var parts: [GlyphRun] = []
        for number in items.partitioningIndex(where: { $0.range.upperBound > range.lowerBound }) ..< items.count {
            let item = items[number], run = runs[number]
            guard item.range.lowerBound < range.upperBound else { break }
            let whole = item.range.clamped(to: range)
            var start = whole.lowerBound
            while start < whole.upperBound {
                var end = start + 1
                while end < whole.upperBound, levels[end] == levels[start] { end += 1 }
                parts.append(part(start ..< end, of: run, item, level: levels[start]))
                start = end
            }
        }
        let order = BidiAlgorithm.visualOrder(of: parts.map(\.level))
        let content = contentEnd(of: range)
        var trailing = 0.0
        for part in parts where part.range.upperBound > content {
            for glyph in part.glyphs where glyph.stringIndex >= content { trailing += glyph.advance }
        }
        // Spaces at the end of a line that runs right to left are left of where the line is drawn from.
        var x = baseLevel % 2 == 1 ? -trailing : 0
        let placed = order.map { index in
            defer { x += parts[index].width }
            return PlacedRun(run: parts[index], x: x)
        }
        return Line(range: range, runs: placed, isRightToLeft: baseLevel % 2 == 1, trailingWhitespaceWidth: trailing,
                    characters: range.filter { startsCharacter[$0] }, units: Array(text.units[range]))
    }

    private func part(_ range: Range<Int>, of run: GlyphRun, _ item: TextShaper.Item, level: UInt8) -> GlyphRun {
        if level == run.level, range == run.range { return run }
        var item = item
        item.range = range
        item.level = level
        let startsInside = range.lowerBound > run.range.lowerBound, endsInside = range.upperBound < run.range.upperBound
        guard level == run.level, !startsInside || canSplit[range.lowerBound], !endsInside || canSplit[range.upperBound] else {
            // Each side of a ligature is shaped as if the other weren't there.
            return shaper.shape(item, of: text, joins: level != run.level)
        }
        let part = run.part(range)
        if startsInside && isUnsafe[range.lowerBound] || endsInside && isUnsafe[range.upperBound] {
            // Kerning with the next line stays, but not a glyph chosen for it.
            let alone = shaper.shape(item, of: text)
            if alone.glyphs.map(\.id) != part.glyphs.map(\.id) { return alone }
        }
        return part
    }
}

extension GlyphRun {

    /// The glyphs of part of the run's text, which must be apart from the rest.
    func part(_ range: Range<Int>) -> GlyphRun {
        let start, end: Int
        if isRightToLeft {
            start = glyphs.partitioningIndex { $0.stringIndex < range.upperBound }
            end = glyphs.partitioningIndex { $0.stringIndex < range.lowerBound }
        } else {
            start = glyphs.partitioningIndex { $0.stringIndex >= range.lowerBound }
            end = glyphs.partitioningIndex { $0.stringIndex >= range.upperBound }
        }
        return GlyphRun(range: range, style: style, font: font, script: script, level: level, glyphs: Array(glyphs[start ..< end]))
    }
}
