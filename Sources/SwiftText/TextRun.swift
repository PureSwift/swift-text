#if Shaping
import SwiftTextFont

/// The glyphs of a ``TextLine`` that are beside one another, of one font and of one part of the text.
public struct TextRun: Sendable {

    /// A glyph in its line.
    public struct Glyph: Sendable {

        /// The glyph's index in the font.
        public let id: UInt32

        /// The UTF-16 index in the text of the first character it draws.
        public let stringIndex: Int

        /// From its place to the next glyph's.
        public internal(set) var advance: Double

        /// Where it is drawn from its place.
        public internal(set) var offset: Point

        /// Where it is drawn from the line's start.
        public internal(set) var position: Point

        /// How much of the one before's advance is kerning that was split between the two.
        var kerning = 0.0

        /// How much of its advance is its font's tracking, or for vertical text what it goes further down than
        /// across.
        var tracking = 0.0
    }

    /// The part of the text it draws. That of a token is what was left out.
    public internal(set) var range: Range<Int>

    /// From left to right.
    public private(set) var glyphs: [Glyph]

    /// Which of its text's pieces it is of.
    public let piece: Int

    /// Whether it is of a token, and so of another text.
    public let isToken: Bool

    /// The font it is drawn in, and whether that stands in for its text's.
    public let font: Font
    public let isFallback: Bool
    public let isRightToLeft: Bool

    /// Whether its glyphs are those of vertical text, turned in its line.
    public let isVertical: Bool

    /// How far its font, or the room set for it, goes from its own baseline, with any ruby.
    public private(set) var metrics: LineMetrics

    /// Small text beside its own.
    public private(set) var rubies: [PlacedRuby] = []

    /// The room before its first glyph.
    public private(set) var leading = 0.0

    /// How far its baseline is above the line's.
    public let baselineOffset: Double

    private(set) var addedAscent: Double

    /// How much of its descent is for ruby below it.
    private(set) var rubyDescent = 0.0

    /// How deeply directions are nested where it is.
    private let level: UInt8

    /// The script of its letters, if its font treats those of each in another way; `nil` too where all its characters are used in several, as spaces are.
    ///
    /// Kana are one script, as they are in fonts.
    private var script: String?

    init(_ placed: PlacedRun, piece: Int, attributes: AttributedText.Attributes, units: [UInt16]) {
        let run = placed.run, isBox = attributes.box != nil
        level = run.level
        range = run.range
        self.piece = piece
        isToken = placed.isToken
        isRightToLeft = run.isRightToLeft
        baselineOffset = attributes.baselineOffset
        // Characters that only take room are of the text's own font.
        isFallback = !isBox && run.font.face != attributes.font.face
        let font = isFallback ? run.font : attributes.font
        self.font = font
        let hasLetters = font.face.splitsScripts && !placed.isToken
            && String(decoding: units[run.range], as: UTF16.self).unicodeScalars.contains { ScriptItemizer.scripts(of: $0).count == 1 }
        script = hasLetters ? run.script == "Hira" ? "Kana" : run.script : nil
        isVertical = attributes.isVertical && !isBox
        let goesByHeight = attributes.goesByHeight && !isBox
        metrics = isBox ? attributes.metrics : goesByHeight ? font.verticalMetrics : font.metrics
        addedAscent = isBox || goesByHeight ? 0 : font.addedAscent

        let isToken = placed.isToken
        func unit(_ index: Int) -> UInt16 { units[index - (isToken ? run.range.lowerBound : 0)] }
        /// Whether an accent is a character by itself: the text's first, or after one that isn't shown. It has no tracking.
        func isLoneAccent(_ index: Int) -> Bool {
            func isAccent(_ unit: UInt16) -> Bool {
                guard unit >= 0x300, let category = Unicode.Scalar(unit)?.properties.generalCategory else { return false }
                return category == .nonspacingMark || category == .enclosingMark
            }
            guard isAccent(unit(index)) else { return false }
            // The accents before it are of its character.
            var place = index - (isToken ? run.range.lowerBound : 0)
            while place > 0, isAccent(units[place - 1]) { place -= 1 }
            guard place > 0, let before = Unicode.Scalar(units[place - 1])?.properties.generalCategory else { return place == 0 }
            return before == .control || before == .format || before == .lineSeparator || before == .paragraphSeparator
        }
        var x = placed.x
        glyphs = run.glyphs.map { glyph in
            defer { x += glyph.advance }
            return Glyph(id: attributes.glyph ?? Self.glyph(for: unit(glyph.stringIndex), font) ?? glyph.id,
                         stringIndex: glyph.stringIndex, advance: glyph.advance, offset: glyph.offset,
                         position: Point(x: x + glyph.offset.x, y: glyph.offset.y + attributes.baselineOffset))
        }
        guard !goesByHeight else {
            setDownwards(from: placed.x, CharacterStarts(isToken ? units[...] : units[run.range]),
                         added: attributes.tracking ?? attributes.kerning ?? 0, kerning: run.style.kerning ?? 0)
            return
        }
        // As it was shaped: none for what shows nothing.
        if !isBox, font.tracking != 0 {
            for index in glyphs.indices where glyphs[index].advance != 0 && unit(glyphs[index].stringIndex) >= 0x20 && !isLoneAccent(glyphs[index].stringIndex) {
                glyphs[index].tracking = font.tracking
            }
        }
        for index in glyphs.indices.dropLast() where glyphs[index].offset.y == 0 && glyphs[index].advance != 0 && glyphs[index + 1].advance != 0 {
            // Kerning is part of how far a letter moves the pen, not of where the next is drawn.
            glyphs[index].advance = glyphs[index + 1].position.x - glyphs[index].position.x
            glyphs[index].offset.x = 0
            glyphs[index + 1].kerning = glyphs[index + 1].offset.x
        }
        if let last = glyphs.last, last.offset.y == 0, last.advance != 0, glyphs.count > 1 {
            glyphs[glyphs.count - 1].advance = last.advance - last.offset.x
            glyphs[glyphs.count - 1].offset.x = 0
        }
    }

    /// Has each glyph of a character take the room it goes down, and the last also what is added after each
    /// character.
    private mutating func setDownwards(from x: Double, _ characters: CharacterStarts, added: Double, kerning: Double) {
        func character(_ index: Int) -> Int { characters[glyphs[index].stringIndex - range.lowerBound] }
        var start = 0, x = x
        while start < glyphs.count {
            let end = (start ..< glyphs.count).first { character($0) != character(start) } ?? glyphs.count
            var left = glyphs[start ..< end].reduce(0) { $0 + $1.advance }
            let last = glyphs[start ..< end].lastIndex { $0.advance != 0 }
            for index in start ..< end {
                if glyphs[index].advance != 0 {
                    glyphs[index].advance = index == last ? left : font.verticalForm(of: glyphs[index].id).advance
                    left -= glyphs[index].advance
                }
                glyphs[index].position.x = x + glyphs[index].offset.x
                x += glyphs[index].advance
            }
            // The line has all of that as kerning, but for the tracking that the shaper added for text that goes across, which is
            // left out of what a glyph goes down: the line has its caret after that already. `AttributedTextTests.verticalCaretsAsCoreText`
            // pins it.
            glyphs[end - 1].tracking = kerning - added + (font.tracking - font.addedTracking)
            start = end
        }
    }

    /// Moves its glyphs into the room that ruby has made around them, if that is after the last, and makes it as
    /// tall as with that.
    mutating func setRuby(_ placed: [PlacedRuby], _ added: RubyRoom, isFirst: Bool, isLast: Bool) {
        let room = added.leading
        for index in glyphs.indices {
            glyphs[index].position.x += room
            let isEnd = index + 1 == glyphs.count
            // That isn't what vertical text goes further down.
            if isVertical, isEnd || glyphs[index + 1].stringIndex != glyphs[index].stringIndex {
                glyphs[index].tracking -= isEnd && isLast ? added.last : added.gap
            }
        }
        if isFirst { (leading, rubies) = (room, placed) }
        if isLast, let last = glyphs.indices.last { glyphs[last].advance -= room }
        for ruby in placed {
            let height = ruby.line.metrics.ascent + ruby.line.metrics.descent
            switch ruby.place {
            case .before: (metrics.ascent, addedAscent) = (metrics.ascent + height, 0)
            case .after: (metrics.descent, rubyDescent) = (metrics.descent + height, height)
            case .column, .inline: break
            }
        }
    }

    /// The glyph for a character that shows nothing; `nil` for others.
    private static func glyph(for unit: UInt16, _ font: Font) -> UInt32? {
        // What a program puts where it draws something itself.
        if unit == 0xFFFC, font.face.glyph(for: "\u{FFFC}") == nil { return font.face.glyph(for: " ") ?? 0 }
        return nil
    }

    /// Adds the glyphs of the run after it, if that is the same but for a script that its font doesn't treat in another way; false if not.
    mutating func append(_ next: TextRun) -> Bool {
        guard piece == next.piece, isToken == next.isToken, !isToken, level == next.level, font == next.font,
              script == next.script || script == nil || next.script == nil,
              isRightToLeft ? next.range.upperBound == range.lowerBound : range.upperBound == next.range.lowerBound
        else { return false }
        range = min(range.lowerBound, next.range.lowerBound) ..< max(range.upperBound, next.range.upperBound)
        glyphs += next.glyphs
        script = script ?? next.script
        return true
    }

    // MARK: Measures

    /// How wide some of its glyphs are, with the room before the first.
    public func width(of part: Range<Int>) -> Double {
        glyphs[part].reduce(part.isEmpty || part.lowerBound > 0 ? 0 : leading) { $0 + $1.advance }
    }

    /// Its width.
    public var width: Double { width(of: glyphs.indices) }

    /// Where a glyph is drawn from the line's start: for vertical text, so that its middle is on the baseline and
    /// its top at its place.
    public func origin(of glyph: Glyph) -> Point {
        guard isVertical else { return glyph.position }
        let origin = font.verticalForm(of: glyph.id).origin
        return Point(x: glyph.position.x - origin.y, y: glyph.position.y + origin.x)
    }

    /// What some of its glyphs, or all of them, cover from the line's start; `nil` if they show nothing.
    ///
    /// Of its ruby only what is above the text counts, as in Core Text. Observed on macOS 27.0.1 with ruby at each
    /// place.
    public func bounds(of part: Range<Int>? = nil) -> GlyphBounds? {
        let above = rubies.first { $0.place == .before }?.bounds
        return glyphs[part ?? glyphs.indices].reduce(above) { all, glyph in
            guard let own = isVertical ? font.verticalFormBounds(of: glyph.id) : font.bounds(of: glyph.id),
                  own.width > 0 || own.height > 0 else { return all }
            let moved = own.moved(x: glyph.position.x, y: glyph.position.y)
            return all?.union(moved) ?? moved
        }
    }
}

extension Font {
    var metrics: LineMetrics { LineMetrics(ascent: ascent, descent: descent, leading: leading) }
}
#endif
