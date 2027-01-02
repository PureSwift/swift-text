#if Shaping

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

    /// What may come before each unit, and at the end. They are found when first asked for, as text
    /// that is all one line never needs them.
    private var breaks: [LineBreaker.Opportunity] {
        if let breaks = Self.lock.withLock({ _ in knownBreaks }) { return breaks }
        // Found outside the lock, which all share: two threads may both find the same.
        let breaks = LineBreaker.opportunities(in: text.units, words: words)
        Self.lock.withLock { _ in knownBreaks = breaks }
        return breaks
    }
    nonisolated(unsafe) private var knownBreaks: [LineBreaker.Opportunity]?
    nonisolated(unsafe) private var knownMeasures: Measures?
    private static let lock = Locked(())
    private let words: WordFinder?

    /// Where the text's tabs are.
    private let tabs: [Int]

    /// What is known of each unit for breaking lines and for carets. It is found when first asked for, too.
    private var measures: Measures {
        if let measures = Self.lock.withLock({ _ in knownMeasures }) { return measures }
        let measures = Measures(text, runs)
        Self.lock.withLock { _ in knownMeasures = measures }
        return measures
    }

    /// Whether a user-perceived character starts at each unit; true at the end.
    var startsCharacter: [Bool] { measures.startsCharacter }

    private final class Measures: Sendable {
        let startsCharacter: [Bool]

        /// Where they do, with the end.
        let places: [Int]

        /// The advances of all glyphs of the characters before each unit, and at the end. Lines are broken
        /// by these, as Core Text's are, so a ligature's width counts as its first character's.
        let advances: [Double]

        /// Whether the glyphs of the text before each unit are apart from those after it; true at the end.
        let canSplit: [Bool]

        /// Whether the glyphs beside a split before each unit might differ if each side were shaped alone.
        let isUnsafe: [Bool]
        /// Whether each unit has a glyph of its own, which the later ones of a ligature don't.
        let hasGlyph: [Bool]

        init(_ text: StyledText, _ runs: [GlyphRun]) {
            let count = text.units.count
            var starts = [Bool](repeating: false, count: count + 1)
            forEachCharacter(in: text.units, 0 ..< count) { range, _, _ in starts[range.lowerBound] = true }
            starts[count] = true
            startsCharacter = starts
            places = starts.indices.filter { starts[$0] }

            var widths = [Double](repeating: 0, count: count)
            var canSplit = [Bool](repeating: false, count: count + 1)
            canSplit[count] = true
            var isUnsafe = [Bool](repeating: false, count: count + 1)
            var hasGlyph = [Bool](repeating: false, count: count)
            for run in runs {
                for glyph in run.glyphs { hasGlyph[glyph.stringIndex] = true }
                for glyph in run.glyphs where text.units[glyph.stringIndex] != 0x09 || run.style.box != nil {
                    widths[glyph.stringIndex] += glyph.advance
                    if glyph.isUnsafeToBreak { isUnsafe[glyph.stringIndex] = true }
                }
                Typesetter.findSplits(in: run, units: text.units, &canSplit)
            }
            self.canSplit = canSplit
            self.isUnsafe = isUnsafe
            self.hasGlyph = hasGlyph
            var total = 0.0
            advances = [0] + widths.map { width in
                total += width
                return total
            }
        }
    }

    /// - Parameters:
    ///   - direction: The direction of the text's paragraphs.
    ///   - level: If not `nil`, all of the text runs left to right (`0`) or right to left (`1`), whatever
    ///     its letters.
    ///   - embeddings: Parts of the text that run ways of their own, in order, none in another. The
    ///     paragraphs around them keep their directions.
    ///   - words: Finds words in Thai, Lao, Khmer and Burmese. Without it such text breaks at spaces, or
    ///     between any two characters if it must.
    public convenience init(_ text: StyledText, direction: WritingDirection = .natural, level: UInt8? = nil,
                            embeddings: [EmbeddedDirection] = [], shaper: TextShaper, words: WordFinder? = nil) {
        self.init(text, direction: direction, level: level, embeddings: embeddings, shaper: shaper, words: words, finder: nil)
    }

    /// - Parameter finder: One that found some of the characters' faces before, if any.
    init(_ text: StyledText, direction: WritingDirection, level: UInt8?, embeddings: [EmbeddedDirection], shaper: TextShaper, words: WordFinder?,
         finder: FaceFinder?) {
        self.text = text
        self.shaper = shaper
        directions = DirectionalText(text.units, direction: direction, level: level, embeddings: embeddings)
        (items, runs) = shaper.shape(shaper.items(in: text, directions: directions, finder: finder), of: text)
        self.words = words
        tabs = text.units.indices.filter { text.units[$0] == 0x09 }
    }

    /// Marks the units at which a run's glyphs can be split in two.
    fileprivate static func findSplits(in run: GlyphRun, units: [UInt16], _ canSplit: inout [Bool]) {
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
            if scalar.isIgnorable {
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
    ///
    /// - Parameter offset: How far the line starts from where its tab stops are measured.
    public func lineBreak(from start: Int, width: Double, offset: Double = 0) -> Int {
        precondition(start >= 0 && start <= text.units.count, "The line starts outside the text")
        guard start < text.units.count else { return start }
        let breaks = breaks, measures = measures
        var best: Int?
        // QUIRK: A line may end after a space that an accent or a joiner follows, though the two are one character. Observed on macOS 27.0.1 with
        // `CTTypesetterSuggestLineBreak` for a space before U+0301 and before U+200D, at 52 widths; `BreakTests` pins it for the accent.
        for end in start + 1 ... text.units.count where breaks[end] != .prohibited && (measures.startsCharacter[end] || text.units[end - 1] == 0x20) {
            guard self.width(of: start ..< contentEnd(of: start ..< end), offset: offset, measures) <= width + Self.slack else {
                best = spacesEnd(in: max(start + 1, contentEnd(of: start ..< (best ?? start))) ..< end, from: start, width: width, offset: offset, measures) ?? best
                break
            }
            best = end
            if breaks[end] == .mandatory { break }
        }
        if let best {
            // Spaces may go past the width, but a tab that starts past it is for the next line.
            let content = contentEnd(of: start ..< best)
            return tabs[tabs.partitioningIndex { $0 >= max(content, start + 1) }...].first {
                $0 >= best || self.width(of: start ..< $0, offset: offset, measures) > width + Self.slack
            }.map { min($0, best) } ?? best
        }
        // The spaces after the last character that fits go with it.
        var end = clusterBreak(from: start, width: width, offset: offset)
        while end < text.units.count, breaks[end] != .mandatory, isSpace(end) { end += 1 }
        return end
    }

    /// Where a line ends whose first character that doesn't fit is a space in part of the text; `nil` if that is another character.
    ///
    /// QUIRK: Such a line ends after its spaces whatever follows them, such as a word joiner or a space of no width, before which none ends if the spaces fit.
    /// Observed on macOS 27.0.1 with 972 texts at 52 widths, but for a joiner right after a space; `BreakTests` pins it.
    private func spacesEnd(in part: Range<Int>, from start: Int, width: Double, offset: Double, _ measures: Measures) -> Int? {
        for index in part where isSpace(index) {
            guard self.width(of: start ..< index, offset: offset, measures) <= width + Self.slack else { return nil }
            guard self.width(of: start ..< index + 1, offset: offset, measures) > width + Self.slack else { continue }
            var end = index + 1
            while end < text.units.count, breaks[end] != .mandatory, isSpace(end) || text.units[end] == 0xA0 { end += 1 }
            return end
        }
        return nil
    }

    /// Where a line that starts at `start` ends to fit `width`, broken between any two characters, or at
    /// the end of a paragraph if that is sooner. It has one character at least.
    public func clusterBreak(from start: Int, width: Double, offset: Double = 0) -> Int {
        precondition(start >= 0 && start <= text.units.count, "The line starts outside the text")
        guard start < text.units.count else { return start }
        let breaks = breaks, measures = measures
        var best: Int?
        for end in start + 1 ... text.units.count where measures.startsCharacter[end] {
            guard best == nil || self.width(of: start ..< end, offset: offset, measures) <= width + Self.slack else { break }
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

    /// Whether a paragraph starts at an index, as one with a style of its own. Unlike for directions, that
    /// is only after a line feed, a carriage return or a paragraph separator.
    func startsParagraph(at index: Int) -> Bool {
        index == 0 || directions.startsParagraph(at: index) && [0x0A, 0x0D, 0x2029].contains(text.units[index - 1])
    }

    /// Whether the paragraph an index is in runs right to left.
    func isRightToLeft(at index: Int) -> Bool { directions.paragraphLevel(at: index) % 2 == 1 }

    /// Where a line that starts at `start` ends if it has all the room it needs.
    func lineEnd(from start: Int) -> Int {
        let breaks = breaks
        return breaks.indices.dropFirst(start + 1).first { breaks[$0] == .mandatory } ?? text.units.count
    }

    /// Where the user-perceived character at `start` ends.
    func characterEnd(after start: Int) -> Int {
        let starts = startsCharacter
        return starts.indices.dropFirst(start + 1).first { starts[$0] } ?? text.units.count
    }

    /// Sums of advances differ in their last digits from the same width added up in another order.
    private static let slack = 1e-6

    /// - Parameter offset: How far the text starts from where its line's tab stops are measured.
    private func width(of range: Range<Int>, offset: Double, _ measures: Measures) -> Double {
        let width = measures.advances[range.upperBound] - measures.advances[range.lowerBound]
        guard let tab = firstTab(in: range) else { return width + addedWidth(of: range, measures) }
        let added = addedWidth(of: range.lowerBound ..< tab, measures)
        return tabWidths(in: range, offset: offset + added, measures).reduce(width + added) { $0 + $1.width }
    }

    private func firstTab(in range: Range<Int>) -> Int? {
        let number = tabs.partitioningIndex { $0 >= range.lowerBound }
        return number < tabs.count && tabs[number] < range.upperBound ? tabs[number] : nil
    }

    /// How much wider a line is that starts in a ligature, or a letter with its accent in one glyph, for the other glyphs that draw the rest of it.
    ///
    /// QUIRK: A line that starts at an accent with a glyph of its own is broken as if that had no more room than after its letter, though it may have.
    /// Observed on macOS 27.0.1 with 17 strings in nine fonts; `AccentTests` pins it.
    private func addedWidth(of range: Range<Int>, _ measures: Measures) -> Double {
        guard !range.isEmpty, !measures.hasGlyph[range.lowerBound] else { return 0 }
        var item = items[items.partitioningIndex { $0.range.upperBound > range.lowerBound }]
        guard item.range.lowerBound < range.lowerBound, item.style.box == nil else { return 0 }
        item.range = range.clamped(to: item.range)
        return shaper.shape(item, of: text, within: range.lowerBound ..< text.units.count).width
            - (measures.advances[item.range.upperBound] - measures.advances[range.lowerBound])
    }

    // QUIRK: A line that starts between a letter and its accent is set as if the text started there: the accent has the room it has by itself. Observed on
    // macOS 27.0.1 with 11 strings in nine fonts; `AccentTests` pins it.
    /// Whether a line from an index on starts with an accent or other mark of a letter before it.
    private func startsWithinCharacter(_ index: Int) -> Bool {
        index > 0 && index < text.units.count && !startsCharacter[index]
            && [.nonspacingMark, .enclosingMark, .spacingMark].contains(Unicode.Scalar(text.units[index])?.properties.generalCategory)
    }

    /// The tabs in a line, each with the room it takes.
    private func tabWidths(in range: Range<Int>, offset: Double, _ measures: Measures) -> [(index: Int, width: Double)] {
        var number = tabs.partitioningIndex { $0 >= range.lowerBound }
        guard number < tabs.count, tabs[number] < range.upperBound else { return [] }
        var widths: [(index: Int, width: Double)] = []
        var place = offset, start = range.lowerBound
        while number < tabs.count, tabs[number] < range.upperBound {
            let tab = tabs[number]
            number += 1
            let style = runs[items.partitioningIndex { $0.range.upperBound > tab }].style
            guard style.box == nil else { continue }
            place += measures.advances[tab] - measures.advances[start]
            start = tab
            let next = number < tabs.count ? min(tabs[number], range.upperBound) : range.upperBound
            var width = 0.0
            if let stop = style.tabs.stop(after: place) {
                let isRightToLeft = isRightToLeft(at: tab)
                let given = stop.alignment
                var stop = stop
                stop.alignment = given.resolved(isRightToLeft: isRightToLeft)
                width = stop.position - place - room(beforeStopOf: stop, for: tab + 1 ..< next, measures.advances)
                // QUIRK: Text too long to end at a left stop, in a paragraph that runs right to left, starts at the stop. Text too long to end at a
                // right stop in one that runs left to right starts where the tab is. Observed on macOS 27.0.1 with lines of four texts and stops at
                // 55 and 70; `TabTests` pins it.
                if width < 0, isRightToLeft, given == .left { width = stop.position - place }
                width = max(0, width)
                // QUIRK: Accents that end the text right after a tab end at the tab's stop, though the last of them reaches past where the pen
                // is: the tab is narrower by that, even if that puts them before where it starts. Observed on macOS 27.0.1 with two accents
                // after a tab in eight fonts at 10 and 100 points; `AccentTests` pins it.
                if next == text.units.count, let last = runs.last, last.range.contains(tab) { width -= last.overhangAfterTab }
            }
            widths.append((tab, width))
            place += width
        }
        return widths
    }

    /// How much of the text after a tab goes before the tab's stop.
    private func room(beforeStopOf stop: TabStop, for range: Range<Int>, _ advances: [Double]) -> Double {
        if !stop.terminators.isEmpty, stop.alignment == .end,
           let end = range.first(where: { Unicode.Scalar(text.units[$0]).map(stop.terminators.contains) ?? false }) {
            // The terminator itself is in the middle of the stop.
            return (advances[end] + advances[end + 1]) / 2 - advances[range.lowerBound]
        }
        let width = advances[range.upperBound] - advances[range.lowerBound]
        return switch stop.alignment {
        case .start, .left: 0
        case .center: width / 2
        case .end, .right: width
        }
    }

    /// Whether a unit is a space or line end, which may go past the end of a line.
    func isSpace(_ index: Int) -> Bool {
        let unit = text.units[index]
        if unit < 0x80 { return unit == 0x20 || 0x09 ... 0x0D ~= unit }
        guard let scalar = Unicode.Scalar(unit), scalar.properties.isWhitespace else { return false }
        // No-break spaces are part of the words beside them.
        return LineBreakProperty(scalar).lineBreakClass != .GL
    }

    /// Where a line's characters end, before any spaces.
    private func contentEnd(of range: Range<Int>) -> Int {
        var end = range.upperBound
        while end > range.lowerBound, isSpace(end - 1) { end -= 1 }
        return end
    }

    /// Where the spaces at a line's end start, with what shows nothing after or between them. Lines aren't broken by it.
    private func trailingStart(of range: Range<Int>) -> Int {
        var start = range.upperBound
        while start > range.lowerBound {
            if isSpace(start - 1) { start -= 1; continue }
            // Most characters are below the first of these but for controls.
            let unit = text.units[start - 1]
            guard unit < 0x20 || unit >= 0x7F, let scalar = Unicode.Scalar(unit), scalar.isControl || scalar.isIgnorable, scalar.properties.generalCategory != .otherLetter else { break }
            start -= 1
        }
        return start
    }

    // MARK: Lines

    /// A line of part of the text, which is drawn as a line wherever it ends.
    ///
    /// - Parameter offset: How far the line starts from where its tab stops are measured.
    public func line(_ range: Range<Int>, offset: Double = 0) -> Line {
        precondition(range.lowerBound >= 0 && range.upperBound <= text.units.count, "The range is outside the text")
        // Text that is all one run, as most of one line is.
        if runs.count == 1, range == text.units.indices, items[0].range == range, directions.isPlain, tabs.isEmpty, !startsLeftOut(range) {
            let run = runs[0], content = trailingStart(of: range)
            var trailing = 0.0
            if content < range.upperBound { for glyph in run.glyphs where glyph.stringIndex >= content { trailing += glyph.advance } }
            return Line(range: range, omitted: 0, runs: [PlacedRun(run: run, x: 0, isToken: false)], isRightToLeft: false,
                        trailingWhitespaceWidth: trailing, typesetter: self)
        }
        return line(range, of: parts(of: range, offset: offset).map { LinePart(run: $0) })
    }

    /// A run in a line, before the line is put in order.
    private struct LinePart {
        var run: GlyphRun
        /// Whether it is of a token, for text that is left out.
        var isToken = false
        var tokenCarets = PlacedRun.TokenCarets.letters(isRightToLeft: false)
    }

    // QUIRK: A line that starts with a character that text is shaped without has no glyph in its place, which takes no room, so that a line of nothing
    // else is as high as any. Observed on macOS 27.0.1 with 95 texts in five fonts; `InvisibleTests` pins it.
    /// Whether a line starts with a character that text is shaped without.
    private func startsLeftOut(_ range: Range<Int>) -> Bool {
        guard !range.isEmpty, !(0x20 ..< 0x7F ~= text.units[range.lowerBound]), let scalar = TextShaper.scalar(at: range.lowerBound, in: text.units) else { return false }
        return scalar.isLeftOut(of: items[items.partitioningIndex { $0.range.upperBound > range.lowerBound }].face)
    }

    /// The runs of a line, in the order of the text.
    private func parts(of range: Range<Int>, offset: Double) -> [GlyphRun] {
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
        if startsLeftOut(range), parts[0].style.box == nil {
            let glyph = Glyph(id: Glyph.none, stringIndex: range.lowerBound, advance: 0, offset: Point(x: 0, y: 0), isUnsafeToBreak: false)
            parts[0].glyphs.insert(glyph, at: parts[0].isRightToLeft ? parts[0].glyphs.count : 0)
        }
        guard let tab = firstTab(in: range) else { return parts }
        // What is before the first may be wider than in the whole text, if the line starts in a ligature or at an accent.
        let place = parts.reduce(0) { sum, part in part.glyphs.reduce(sum) { $1.stringIndex < tab ? $0 + $1.advance : $0 } }
        var number = 0
        let measures = measures
        for (index, width) in tabWidths(in: range, offset: offset + place - (measures.advances[tab] - measures.advances[range.lowerBound]), measures) {
            while parts[number].range.upperBound <= index { number += 1 }
            for position in parts[number].glyphs.indices where parts[number].glyphs[position].stringIndex == index {
                parts[number].glyphs[position].advance = width
            }
        }
        return parts
    }

    /// Puts a line's runs in order.
    ///
    /// - Parameter omitted: How many units before the line's end its last caret is.
    private func line(_ range: Range<Int>, of parts: [LinePart], omitted: Int = 0) -> Line {
        let baseLevel = directions.paragraphLevel(at: range.lowerBound)
        let order = parts.allSatisfy { $0.run.level == 0 } ? Array(parts.indices) : BidiAlgorithm.visualOrder(of: parts.map(\.run.level))
        let content = trailingStart(of: range)
        var trailing = 0.0
        for part in parts where part.run.range.upperBound > content && !part.isToken {
            for glyph in part.run.glyphs where glyph.stringIndex >= content { trailing += glyph.advance }
        }
        // Spaces at the end of a line that runs right to left are left of where the line is drawn from.
        // QUIRK: A tab there isn't, nor are spaces before it: only the spaces after the last tab are. Observed on macOS 27.0.1 with thirteen
        // ends of lines and three lists of stops; `TabTests` pins it.
        var hanging = trailing
        if baseLevel % 2 == 1, let tab = (content ..< range.upperBound).last(where: { text.units[$0] == 0x09 }) {
            hanging = 0
            for part in parts where part.run.range.upperBound > tab + 1 && !part.isToken {
                for glyph in part.run.glyphs where glyph.stringIndex > tab { hanging += glyph.advance }
            }
        }
        var x = baseLevel % 2 == 1 ? -hanging : 0
        let placed = order.map { index in
            defer { x += parts[index].run.width }
            return PlacedRun(run: parts[index].run, x: x, isToken: parts[index].isToken, tokenCarets: parts[index].tokenCarets)
        }
        return Line(range: range, omitted: omitted, runs: placed, isRightToLeft: baseLevel % 2 == 1, trailingWhitespaceWidth: trailing, hangingWidth: hanging,
                    typesetter: self)
    }

    // MARK: Shortening and stretching

    /// Where a line too long for its width leaves text out.
    public enum Truncation: Hashable, Sendable {
        case start, middle, end
    }

    /// A line with some of its text left out to fit `width`, and a token such as an ellipsis in its
    /// place: the line as it is if it fits, or `nil` if the token doesn't. Spaces beside the token are
    /// left out too.
    ///
    /// - Parameter token: A line of the token, which may be of another typesetter; `nil` for none.
    public func truncatedLine(_ range: Range<Int>, width: Double, at truncation: Truncation = .end, token: Line? = nil,
                              offset: Double = 0) -> Line? {
        truncatedLine(range, width: width, at: truncation, token: token, offset: offset, whole: nil)
    }

    /// - Parameter whole: The line of all of `range` at `offset`, if it was made already, so that it isn't made again.
    func truncatedLine(_ range: Range<Int>, width: Double, at truncation: Truncation, token: Line?, offset: Double, whole: Line?) -> Line? {
        let line = whole ?? line(range, offset: offset)
        guard line.width > width + Self.slack else { return line }
        if line.width <= width + line.trailingWhitespaceWidth + Self.slack {
            return self.line(range, of: parts(of: range.lowerBound ..< contentEnd(of: range), offset: offset).map { LinePart(run: $0) })
        }
        // Spaces at its end take no room.
        let room = width + line.trailingWhitespaceWidth - (token?.width ?? 0) + Self.slack
        guard room >= 0 else { return nil }

        let measures = measures, canSplit = measures.canSplit
        let places = measures.places, first = places.partitioningIndex { $0 >= range.lowerBound }, last = places.partitioningIndex { $0 >= range.upperBound }
        /// Where the line's characters start, and its end.
        func end(_ number: Int) -> Int { first + number < last ? places[first + number] : range.upperBound }
        let numbers = 0 ..< last - first + 1
        let total = self.width(of: range, offset: offset, measures)
        /// Where the text from the line's start that fits in `room` ends.
        func head(_ room: Double) -> Int {
            end(max(0, numbers.partitioningIndex { self.width(of: range.lowerBound ..< end($0), offset: offset, measures) > room } - 1))
        }
        /// Where the text up to the line's end that fits in `room` starts.
        func tail(_ room: Double) -> Int {
            end(min(numbers.count - 1, numbers.partitioningIndex {
                total - self.width(of: range.lowerBound ..< end($0), offset: offset, measures) <= room
            }))
        }
        var left: Range<Int> = switch truncation {
        case .start: range.lowerBound ..< tail(room)
        case .end: head(room) ..< range.upperBound
        case .middle: { let start = head(room / 2); return start ..< max(start, tail(room / 2 + line.trailingWhitespaceWidth)) }()
        }
        // The token runs the way of the text it takes the place of, where that was cut.
        let cut = truncation == .start ? left.upperBound - 1 : left.lowerBound
        let level = range.contains(cut) ? directions.levels(inLine: range)[cut] : directions.paragraphLevel(at: range.lowerBound)
        var start = truncation == .start ? left.lowerBound : contentEnd(of: range.lowerBound ..< left.lowerBound)
        let omitted = left.lowerBound - start
        // No part of a ligature stays.
        while start > range.lowerBound, !canSplit[start] { start -= 1 }
        var end = left.upperBound
        while truncation != .end, end < range.upperBound, isSpace(end) { end += 1 }
        while end < range.upperBound, !canSplit[end] { end += 1 }
        left = start ..< end
        // Spaces at the line's end aren't of the token, unless it is there.
        let tokenEnd = truncation != .end && end == range.upperBound ? max(contentEnd(of: range), start + 1) : end

        let way = truncation == .middle ? token?.isRightToLeft == true : level % 2 == 1
        let shown = token?.runs ?? [], starts = shown.count > 1 ? shown.map(\.run.range.lowerBound).sorted() : []
        let tokens = shown.map { placed in
            let run = placed.run
            // Each run of it is for a part of what was left out, and the last for the rest.
            func place(_ index: Int) -> Int { max(left.lowerBound, min(left.lowerBound + index - (token?.range.lowerBound ?? 0), tokenEnd - 1)) }
            let own = place(run.range.lowerBound), next = starts.first { $0 > run.range.lowerBound }.map(place) ?? tokenEnd
            let glyphs = run.glyphs.map { glyph in
                Glyph(id: glyph.id, stringIndex: place(glyph.stringIndex), advance: glyph.advance, offset: glyph.offset, isUnsafeToBreak: false,
                      addedRoom: glyph.addedRoom)
            }
            return LinePart(run: GlyphRun(range: own ..< max(own + 1, next), style: run.style, font: run.font, script: run.script, level: level,
                                          glyphs: glyphs), isToken: true,
                            tokenCarets: run.isRightToLeft == way ? .letters(isRightToLeft: way) : .whole(isRightToLeft: way))
        }
        var all = parts(of: range.lowerBound ..< left.lowerBound, offset: offset).map { LinePart(run: $0) }
        // The token's runs are in order already.
        all += level % 2 == 1 ? tokens.reversed() : tokens
        all += parts(of: left.upperBound ..< range.upperBound, offset: offset).map { LinePart(run: $0) }
        return self.line(range, of: all, omitted: omitted)
    }

    /// A line too long for `width` with an ellipsis in place of what doesn't fit, in the style of the text
    /// there, or the line without one if there is no room for it.
    func truncatedLine(_ range: Range<Int>, width: Double, at truncation: Truncation, offset: Double) -> Line {
        let whole = line(range, offset: offset)
        guard whole.width - whole.trailingWhitespaceWidth > width + Self.slack else { return whole }
        let cut = truncation == .start ? range.lowerBound : clusterBreak(from: range.lowerBound, width: width, offset: offset) - 1
        guard let style = text.runs.first(where: { $0.range.contains(cut) })?.style else { return whole }
        var plain = style
        plain.box = nil
        let token = Typesetter(StyledText("…", style: plain), shaper: shaper).line(0 ..< 1)
        return truncatedLine(range, width: width, at: truncation, token: token, offset: offset) ?? whole
    }

    /// A line made wider or narrower to fit `width`: at its spaces first and then also between letters, but for Arabic ones, which
    /// a longer line joins before there is room anywhere else. The spaces at its end take no room. A line of nothing else stays as it is.
    ///
    /// - Parameter factor: How much of the difference to make up, from `0` for none to `1` for all.
    public func justifiedLine(_ range: Range<Int>, width: Double, factor: Double = 1, offset: Double = 0) -> Line {
        let factor = min(max(factor, 0), 1)
        guard factor > 0 else { return line(range, offset: offset) }
        var parts = parts(of: range, offset: offset)
        let content = contentEnd(of: range)
        guard content > range.lowerBound else { return line(range, offset: offset) }
        for number in parts.indices where parts[number].range.upperBound > content {
            for position in parts[number].glyphs.indices where parts[number].glyphs[position].stringIndex >= content {
                parts[number].glyphs[position].advance = 0
            }
        }
        let natural = parts.reduce(0) { $0 + $1.width }
        let extra = (width - natural) * factor

        // Text before a tab stays where its stops put it.
        let start = tabs.last { range.lowerBound <= $0 && $0 < content }.map { $0 + 1 } ?? range.lowerBound
        justify(&parts, by: extra, in: start ..< content)
        return line(range, of: parts.map { LinePart(run: $0) })
    }

    private func part(_ range: Range<Int>, of run: GlyphRun, _ item: TextShaper.Item, level: UInt8) -> GlyphRun {
        if level == run.level, range == run.range { return run }
        var item = item
        item.range = range
        item.level = level
        if startsWithinCharacter(range.lowerBound), level == run.level {
            return shaper.shape(item, of: text, within: range.lowerBound ..< text.units.count)
        }
        let startsInside = range.lowerBound > run.range.lowerBound, endsInside = range.upperBound < run.range.upperBound
        let measures = measures, (canSplit, isUnsafe) = (measures.canSplit, measures.isUnsafe)
        guard level == run.level, !startsInside || canSplit[range.lowerBound], !endsInside || canSplit[range.upperBound] else {
            // Each side of a ligature is shaped as if the other weren't there.
            return shaper.shape(item, of: text, joins: level != run.level)
        }
        var part = run.part(range)
        if endsInside, isUnsafe[range.upperBound], !run.isRightToLeft, run.style.box == nil, let last = part.glyphs.last, measures.startsCharacter[last.stringIndex],
           last.advance != 0, text.units[last.stringIndex] >= 0x20 {
            part.kerningAtEnd = last.advance - last.addedRoom - run.font.advance(of: last.id)
        }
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
        var part = GlyphRun(range: range, style: style, font: font, script: script, level: level, glyphs: Array(glyphs[start ..< end]))
        if end == glyphs.count { part.kerningAtEnd = kerningAtEnd }
        return part
    }
}
#endif
