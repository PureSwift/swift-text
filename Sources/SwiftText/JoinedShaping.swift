#if Shaping
import HarfBuzzSwift

/// Text whose parts differ only in what they are drawn like, such as in color, is shaped as one, as Core Text shapes it: letters
/// are kerned, join and change places over the parts' ends. Only ligatures that a font could do without end there.
/// Observed on macOS 27.0.1 with ten fonts, cut before each letter of their texts.
extension TextShaper {

    /// Shapes the parts of a text. A part starts later than its style where its first characters are drawn by the glyphs of the
    /// part before, such as an accent of another color than its letter, and is left out if all of them are.
    func shape(_ items: [Item], of text: StyledText) -> (items: [Item], runs: [GlyphRun]) {
        if items.count == 1 {
            var runs = [shape(items[0], of: text, kerns: false)]
            Self.kern(&runs, of: text)
            return (items, runs)
        }
        var kept: [Item] = [], runs: [GlyphRun] = [], start = 0
        kept.reserveCapacity(items.count)
        runs.reserveCapacity(items.count)
        while start < items.count {
            var end = start + 1
            while end < items.count, Self.areOne(items[end - 1], items[end]) { end += 1 }
            if end == start + 1 {
                kept.append(items[start])
                runs.append(shape(items[start], of: text, kerns: false))
            } else {
                for (item, run) in shapeGroup(items[start ..< end], of: text) {
                    kept.append(item)
                    runs.append(run)
                }
            }
            start = end
        }
        Self.kern(&runs, of: text)
        for index in runs.indices.dropFirst() where runs[index].font.face != runs[index - 1].font.face
            // Nothing that starts with one of these starts with an accent.
            && !(0x20 ..< 0x7F ~= text.units[runs[index].range.lowerBound] || Unicode.Scalar(text.units[runs[index].range.lowerBound]).map(isWideAlone) ?? false) {
            var (letters, marks) = (runs[index - 1], runs[index])
            AccentPlaces.place(&marks, after: &letters, units: text.units)
            (runs[index - 1], runs[index]) = (letters, marks)
        }
        return (kept, runs)
    }

    /// Shapes parts that are one text but for their languages.
    ///
    /// - Parameter bounds: Where the text is that their letters may join, if not all of it.
    private func shapeGroup(_ items: ArraySlice<Item>, of text: StyledText, within bounds: Range<Int>? = nil) -> [(Item, GlyphRun)] {
        guard let first = items.first, let last = items.last else { return [] }
        if items.count == 1 { return [(first, shape(first, of: text, within: bounds, kerns: false))] }
        let range = first.range.lowerBound ..< last.range.upperBound, context = context(of: range, in: text, within: bounds), language = first.style.language
        var parts = shapeAsOne(items, range, context, of: text, language: language)
        // A part in another language has the glyphs that all of them would have in it.
        let others = Set(items.map(\.style.language)).subtracting([language])
        for other in others {
            let own = shapeAsOne(items, range, context, of: text, language: other)
            guard own.map(\.0) == parts.map(\.0) else { continue }
            for number in parts.indices where parts[number].0.style.language == other { parts[number] = own[number] }
        }
        Self.moveKerning(in: &parts)
        let shaped = parts.enumerated().map { number, part in
            var run = shape(part.0, of: text, as: ShapedItem(glyphs: part.1), in: context)
            // The run to its right is of the part before where text runs right to left.
            if run.isRightToLeft ? number > 0 : number + 1 < parts.count, let last = part.1.last, last.xAdvance != 0 {
                run.kerningAtEnd = (Double(last.xAdvance) - part.0.face.horizontalAdvance(of: last.glyph)) * run.font.scale
            }
            return (part.0, run)
        }
        if others.isEmpty || first.face.tables.table("morx") != nil { return shaped }
        // In OpenType fonts letters are only kerned to those in another language, and don't change or join for them. Observed with Inter and
        // Noto Sans Arabic, where `morx` fonts such as Geeza Pro join letters all the same.
        let apart = items.split(byChangeOf: \.style.language).flatMap { own in
            // Text around all of the parts is still joined.
            let start = own.startIndex == items.startIndex ? context.lowerBound : items[own.startIndex].range.lowerBound
            let end = own.endIndex == items.endIndex ? context.upperBound : items[own.endIndex].range.lowerBound
            return shapeGroup(own, of: text, within: start ..< end)
        }
        return apart.map { $0.1.glyphs.map(\.id) } == shaped.map { $0.1.glyphs.map(\.id) } ? shaped : apart
    }

    /// Whether two parts, one after the other, are shaped as one text. Those that run left to right are, however deeply their directions
    /// are nested, but not those that run right to left: observed with Arabic in an embedding.
    private static func areOne(_ item: Item, _ next: Item) -> Bool {
        (item.level == next.level || item.level % 2 == 0 && next.level % 2 == 0) && item.script == next.script && item.face == next.face
            && item.style.font == next.style.font && item.style.box == nil && next.style.box == nil
            && item.style.group != nil && item.style.group == next.style.group
    }

    /// The parts with the glyphs of each, whose clusters are indexes of the context.
    private func shapeAsOne(_ items: ArraySlice<Item>, _ range: Range<Int>, _ context: Range<Int>,
                            of text: StyledText, language: String?) -> [(Item, [ShapedItem.Glyph])] {
        guard var whole = items.first else { return [] }
        whole.range = range
        whole.style.language = language
        let cuts = items.dropFirst().map { $0.range.lowerBound - context.lowerBound }

        // What a style asks for is for its own part alone.
        let common = items.allSatisfy { $0.shapedFeatures == whole.shapedFeatures }
        var ranged = common ? [] : items.flatMap { item in
            item.shapedFeatures.map {
                RangedFeature(feature: $0, range: item.range.lowerBound - context.lowerBound ..< item.range.upperBound - context.lowerBound)
            }
        }
        var glyphs = shaped(whole, context, of: text, features: common ? whole.shapedFeatures : [], ranged: ranged).glyphs
        var apart: Set<Range<Int>> = []
        while true {
            let new = Self.ligatureParts(of: glyphs, over: cuts, in: text.units[context], end: range.upperBound - context.lowerBound)
                .filter { apart.insert($0).inserted }
            if new.isEmpty { break }
            // Ligatures that the font can't do without form again.
            ranged += new.flatMap { range in Self.ligatures.map { RangedFeature(feature: FontFeature($0, 0), range: range) } }
            glyphs = shaped(whole, context, of: text, features: common ? whole.shapedFeatures : [], ranged: ranged).glyphs
        }
        return Self.split(glyphs, from: context.lowerBound, isRightToLeft: whole.level % 2 == 1, among: items)
    }

    /// The features that make ligatures which aren't needed to write a script.
    private static let ligatures = ["liga", "clig", "dlig", "hlig"]

    /// For each cut that is inside a ligature, the smaller of its two parts: without it, the other can still be a ligature.
    private static func ligatureParts(of glyphs: [ShapedItem.Glyph], over cuts: [Int], in units: ArraySlice<UInt16>, end: Int) -> [Range<Int>] {
        let units = Array(units), clusters = Set(glyphs.map(\.cluster)).sorted()
        return cuts.compactMap { cut in
            // A character that shows nothing has no glyph either.
            var cut = cut
            while cut < end, let scalar = scalar(at: cut, in: units), scalar.isIgnorable { cut += UTF16.width(scalar) }
            guard cut < end else { return nil }
            let next = clusters.partitioningIndex { $0 >= cut }
            guard next > 0, next == clusters.count || clusters[next] != cut else { return nil }
            let before = clusters[next - 1] ..< cut, after = cut ..< (next < clusters.count ? clusters[next] : end)
            return before.count <= after.count ? before : after
        }
    }

    /// Gives each part its glyphs. One whose first glyphs are among those of the part before starts where they no longer are.
    private static func split(_ glyphs: [ShapedItem.Glyph], from origin: Int, isRightToLeft: Bool, among items: ArraySlice<Item>) -> [(Item, [ShapedItem.Glyph])] {
        let ordered = isRightToLeft ? glyphs.reversed() : glyphs
        // The lowest index of the text that is drawn at or after each glyph.
        var lowest = [Int](repeating: .max, count: ordered.count + 1)
        for position in ordered.indices.reversed() { lowest[position] = min(lowest[position + 1], origin + ordered[position].cluster) }

        var parts: [(Item, [ShapedItem.Glyph])] = [], position = 0
        func finish(_ end: Int, at index: Int) {
            guard !parts.isEmpty else { return }
            let own = ordered[position ..< end]
            parts[parts.count - 1].0.range = parts[parts.count - 1].0.range.lowerBound ..< index
            parts[parts.count - 1].1 = isRightToLeft ? own.reversed() : Array(own)
            position = end
        }
        for item in items {
            var end = position, highest = Int.min
            // Past what is before the part, and then past what is in one piece with that.
            while end < ordered.count, lowest[end] < item.range.lowerBound || highest >= lowest[end] {
                highest = max(highest, origin + ordered[end].cluster)
                end += 1
            }
            if !parts.isEmpty, lowest[end] >= item.range.upperBound { continue }
            let start = parts.isEmpty ? item.range.lowerBound : max(item.range.lowerBound, lowest[end])
            finish(end, at: start)
            var part = item
            part.range = start ..< item.range.upperBound
            parts.append((part, []))
        }
        finish(ordered.count, at: items.last?.range.upperBound ?? 0)
        return parts
    }

    /// Has the last glyph of each part take all of the kerning to the next one's first, which a `kern` table's is shared between.
    private static func moveKerning(in parts: inout [(Item, [ShapedItem.Glyph])]) {
        for number in parts.indices.dropLast() {
            let (left, right) = parts[number].0.level % 2 == 1 ? (number + 1, number) : (number, number + 1)
            guard let last = parts[left].1.indices.last, let first = parts[right].1.first,
                  first.xAdvance != 0, first.yOffset == 0, parts[left].1[last].xAdvance != 0, parts[left].1[last].yOffset == 0 else { continue }
            parts[left].1[last].xAdvance += first.xOffset
            parts[right].1[0].xAdvance -= first.xOffset
            parts[right].1[0].xOffset = 0
        }
    }
}

extension TextShaper.Item {

    /// What the style asks of the font, with its kerning turned off if the style has none.
    var shapedFeatures: [FontFeature] { style.features + (style.kerning == 0 ? [FontFeature("kern", 0)] : []) }
}

private extension ArraySlice {

    /// The parts within which a value stays the same.
    func split<Value: Equatable>(byChangeOf value: (Element) -> Value) -> [ArraySlice] {
        var parts: [ArraySlice] = [], start = startIndex
        for index in indices.dropFirst() where value(self[index]) != value(self[index - 1]) {
            parts.append(self[start ..< index])
            start = index
        }
        return parts + [self[start...]]
    }
}

/// A feature for part of a text.
struct RangedFeature: Hashable, Sendable {
    let feature: FontFeature
    let range: Range<Int>
}
#endif
