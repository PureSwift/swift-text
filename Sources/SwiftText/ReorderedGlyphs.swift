#if Shaping
/// Glyphs that aren't in the order of their text, such as those of the Devanagari vowel i, which is drawn before its consonant.
///
/// QUIRK: Where a piece of a text ends among such glyphs, those of each piece are a run, and so are those that go back in the text, even
/// within a piece. Observed on macOS 27.0.1 with 14 syllables of Devanagari, Bengali and Tamil in fonts without a `morx` table.
struct ReorderedGlyphs {
    let text: AttributedText
    /// Where the text ends that is drawn so far, if that is after its run.
    private var drawn = 0

    init(_ text: AttributedText) { self.text = text }

    /// Whether a run is only made into itself.
    func isInOrder(_ placed: PlacedRun) -> Bool {
        let run = placed.run
        if placed.isToken || run.isRightToLeft || run.style.box != nil || text.pieces[run.style.tag].attributes.isVertical { return true }
        return drawn <= run.range.lowerBound && run.glyphs.indices.dropFirst().allSatisfy { run.glyphs[$0 - 1].stringIndex <= run.glyphs[$0].stringIndex }
    }

    /// The runs that a run is made into, each with its piece.
    ///
    /// - Parameter next: The run at its right.
    mutating func split(_ placed: PlacedRun, next: PlacedRun?) -> [(run: PlacedRun, piece: Int)] {
        let run = placed.run, whole = [(run: placed, piece: run.style.tag)]
        if isInOrder(placed) { return whole }
        let start = max(run.range.lowerBound, drawn)
        let indices = run.glyphs.map(\.stringIndex)
        guard var highest = indices.first, start > run.range.lowerBound || zip(indices, indices.dropFirst()).contains(where: >),
              run.font.face.tables.table("morx") == nil else { return whole }

        // Its last glyphs may be of the text after its own.
        var end = run.range.upperBound
        if let most = indices.max(), most >= end { end = next?.run.glyphs.map(\.stringIndex).min().flatMap { $0 > most ? $0 : nil } ?? most + 1 }
        drawn = end
        // Parts after which nothing goes back to before them.
        var lowest = indices
        for position in indices.indices.dropLast().reversed() { lowest[position] = min(lowest[position], lowest[position + 1]) }
        var bounds = [0]
        for position in indices.indices.dropFirst() {
            if lowest[position] > highest { bounds.append(position) }
            highest = max(highest, indices[position])
        }
        bounds.append(indices.count)

        var parts: [(glyphs: Range<Int>, text: Range<Int>, piece: Int)] = []
        for (first, last) in zip(bounds, bounds.dropFirst()) {
            let range = (first == 0 ? min(start, lowest[0]) : lowest[first]) ..< (last < indices.count ? lowest[last] : end)
            let own = indices[first ..< last]
            if !zip(own, own.dropFirst()).contains(where: >) || piece(at: range.lowerBound) == piece(at: range.upperBound - 1) {
                let number = first == 0 && last == indices.count ? run.style.tag : piece(at: range.lowerBound)
                // What is in order goes on.
                if let before = parts.last, before.piece == number, before.text.upperBound == range.lowerBound {
                    parts[parts.count - 1] = (before.glyphs.lowerBound ..< last, before.text.lowerBound ..< range.upperBound, number)
                } else {
                    parts.append((first ..< last, range, number))
                }
                continue
            }
            // A vowel drawn on both sides starts with its consonant.
            let places = own.indices.map { position in
                own[(position + 1)...].contains(own[position]) ? min(own[position], own[position...].min()!) : own[position]
            }
            var position = 0
            while position < places.count {
                let begin = position
                position += 1
                while position < places.count, places[position] == places[position - 1] || places[position] > places[position - 1]
                    && piece(at: places[position]) == piece(at: places[position - 1])
                    && !own.contains(where: { $0 > places[position - 1] && $0 < places[position] }) { position += 1 }
                let glyphs = first + begin ..< first + position, most = indices[glyphs].max()!
                parts.append((glyphs, places[begin] ..< (own.filter { $0 > most }.min() ?? range.upperBound), piece(at: places[begin])))
            }
        }
        var x = placed.x
        return parts.map { part in
            var style = run.style
            style.tag = part.piece
            let own = GlyphRun(range: part.text, style: style, font: run.font, script: run.script, level: run.level, glyphs: Array(run.glyphs[part.glyphs]))
            defer { x += own.width }
            return (PlacedRun(run: own, x: x, isToken: false), part.piece)
        }
    }

    private func piece(at index: Int) -> Int { text.pieces.partitioningIndex { $0.end > index } }
}
#endif
