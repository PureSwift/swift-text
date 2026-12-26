#if Shaping
import Foundation
import Testing
@testable import SwiftText
#if canImport(CoreText)
import CoreText
#endif

/// Accents in fonts that don't say where they go.
@Suite struct AccentTests {

    /// Inter has no accents of its own here, so other glyphs stand for them.
    private func placed(_ text: String, _ names: [Unicode.Scalar], startsText: Bool = true) throws -> (glyphs: [ShapedItem.Glyph], overhang: Float) {
        let face = Fixtures.face(Fixtures.inter), units = Array(text.utf16)
        var places = try #require(AccentPlaces(face, script: "Latn", units: units, range: units.indices))
        var glyphs = try names.enumerated().map { index, name in
            let glyph = try #require(face.glyph(for: name)), isAccent = (0x300 ..< 0x370).contains(units[index])
            return ShapedItem.Glyph(glyph: glyph, cluster: index, xAdvance: isAccent ? 0 : Float(face.horizontalAdvance(of: glyph)), xOffset: 0, yOffset: 0,
                                    isUnsafeToBreak: false)
        }
        places.place(&glyphs, startsText: startsText)
        return (glyphs, places.overhang)
    }

    @Test func besideTheirLetters() throws {
        let face = Fixtures.face(Fixtures.inter), metrics = face.tables.metrics
        let letter = try #require(face.glyph(for: "x")), mark = try #require(face.glyph(for: "'"))
        let x = try #require(face.bounds(of: letter)), box = try #require(face.bounds(of: mark)), advance = face.horizontalAdvance(of: letter)
        func isNear(_ value: Float, _ other: Double) -> Bool { abs(Double(value) - other) < 0.01 }

        // Above and below by a fifth of a small letter's height, over the middle of the letter's advance.
        let middle = advance / 2 - (box.left + box.right) / 2 - advance
        for (accent, y) in [("\u{301}", x.top + metrics.xHeight / 5 - box.bottom), ("\u{323}", x.bottom - metrics.xHeight / 5 - box.top),
                            ("\u{327}", x.bottom - box.top), ("\u{338}", metrics.capHeight / 2 - (box.top + box.bottom) / 2)] {
            let glyph = try placed("x" + accent, ["x", "'"]).glyphs[1]
            #expect(isNear(glyph.xOffset, middle) && isNear(glyph.yOffset, y) && glyph.xAdvance == 0, "\(accent.unicodeScalars.first!.value)")
        }
        // By an eighth of a capital's height from one.
        let capitalGlyph = try #require(face.glyph(for: "X")), capital = try #require(face.bounds(of: capitalGlyph))
        #expect(try isNear(placed("X\u{301}", ["X", "'"]).glyphs[1].yOffset, capital.top + metrics.capHeight / 8 - box.bottom))
        // A horn is at the letter's edges.
        let horn = try placed("x\u{31B}", ["x", "'"]).glyphs[1]
        #expect(isNear(horn.xOffset, x.right - box.right - advance) && isNear(horn.yOffset, x.top - box.bottom))
    }

    @Test func aboveOthers() throws {
        let face = Fixtures.face(Fixtures.inter), metrics = face.tables.metrics
        let mark = try #require(face.glyph(for: "'")), box = try #require(face.bounds(of: mark))
        let glyphs = try placed("x\u{301}\u{301}", ["x", "'", "'"]).glyphs
        let top = Double(glyphs[1].yOffset) + box.top
        let gap = top >= metrics.capHeight ? metrics.capHeight / 8 : metrics.xHeight / 5
        #expect(abs(Double(glyphs[2].yOffset) - (top + gap - box.bottom)) < 0.01 && glyphs[2].xOffset == glyphs[1].xOffset)
    }

    /// One wider than its letter reaches past the end of the text, but not past a letter.
    @Test func pastTheEnd() throws {
        let face = Fixtures.face(Fixtures.inter)
        let place = { (accent: Unicode.Scalar) throws in try placed("i\u{301}", ["i", accent]) }
        let wide = try place("W")
        #expect(wide.overhang == max(0, wide.glyphs[1].xOffset))
        #expect(try placed("i\u{301}x", ["i", "W", "x"]).overhang == 0)
        // One without a letter has no room but what it reaches to the left.
        let alone = try placed("\u{301}", ["'"]).glyphs[0]
        #expect(alone.xOffset == 0 && alone.xAdvance == (face.table("GPOS") == nil ? Float(face.horizontalAdvance(of: alone.glyph)) : 0))
        #expect(try placed("\u{301}", ["'"], startsText: false).glyphs[0].xAdvance == 0)
    }

    /// Other scripts have rules of their own, and most text has no accents.
    @Test func isForSomeTexts() {
        let face = Fixtures.face(Fixtures.inter), accented = Array("x\u{301}".utf16)
        #expect(AccentPlaces(face, script: "Latn", units: accented, range: 0 ..< 2) != nil)
        #expect(AccentPlaces(face, script: "Latn", units: accented, range: 0 ..< 1) == nil)
        #expect(AccentPlaces(face, script: "Arab", units: accented, range: 0 ..< 2) == nil)
    }

    /// A circle goes around the letter's box, which starts later if the circle is wider, and there is room for the wider one.
    @Test func around() throws {
        let face = Fixtures.face(Fixtures.inter), units = Array("i\u{20DD}".utf16)
        var places = try #require(AccentPlaces(face, script: "Latn", units: units, range: 0 ..< 2))
        let glyphs = try ["i", "-"].map { try #require(face.glyph(for: $0)) }
        var placed = glyphs.enumerated().map { ShapedItem.Glyph(glyph: $1, cluster: $0, xAdvance: $0 == 0 ? Float(face.horizontalAdvance(of: $1)) : 0, xOffset: 0, yOffset: 0, isUnsafeToBreak: false) }
        places.place(&placed, startsText: true)
        let letter = try #require(face.bounds(of: glyphs[0])), circle = try #require(face.bounds(of: glyphs[1]))
        let x = Double(placed[0].xOffset), y = Double(placed[1].yOffset), circleX = Double(placed[0].xAdvance + placed[1].xOffset)
        #expect(abs(x == 0 ? 0 : circleX + circle.left) < 0.01 && (x > 0) == (circle.right - circle.left > letter.left + letter.right))
        #expect(abs(x + (letter.left + letter.right) / 2 - circleX - (circle.left + circle.right) / 2) < 0.01)
        #expect(abs(letter.bottom + letter.top - circle.bottom - circle.top - 2 * y) < 0.01)
        #expect(Double(placed[0].xAdvance + placed[1].xAdvance) >= circle.right - circle.left)
    }

    /// What isn't in the order that HarfBuzz would put it in is kept from that, where letter and accents don't become one.
    @Test func order() throws {
        let face = Fixtures.face(Fixtures.inter)
        func units(_ text: String) -> [UInt16]? { AccentOrder(Array(text.utf16), range: 0 ..< text.utf16.count, face: face)?.units }
        #expect(units("abc") == nil && units("x\u{301}y") == nil && units("x\u{323}\u{301}") == nil)
        #expect(units("ax\u{301}\u{323}b") == Array("ax\u{301}\u{34F}\u{323}b".utf16))
        // Another accent after a letter that has one.
        #expect(units("\u{E9}\u{323}") == Array("\u{E9}\u{34F}\u{323}".utf16))

        let order = try #require(AccentOrder(Array("x\u{301}\u{323}y".utf16), range: 0 ..< 4, face: face))
        #expect((0 ..< 5).map(order.original) == [0, 1, nil, 2, 3] && order.range(1 ..< 3) == 1 ..< 4 && order.range(2 ..< 4) == 3 ..< 5)
    }

    #if canImport(CoreText)
    /// The same places as Core Text's, in fonts of the system that don't say.
    @Test(arguments: ["Helvetica", "Times-Roman", "Courier", "Menlo-Regular", "Georgia", "Verdana", "Futura-Medium", "Cochin", "Monaco", "ArialMT"])
    func matchesCoreText(name: String) throws {
        let font = CTFontCreateWithName(name as CFString, 100, nil)
        guard CTFontCopyPostScriptName(font) as String == name, let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL else { return }
        let index = (0 ..< 40).first { (try? FontFace(path: url.path, index: $0))?.tables.name(6)?.string == name }
        let face = try FontFace(path: url.path, index: #require(index))
        let shaper = TextShaper(fallback: FallbackList([]))
        for text in ["x\u{301}", "x\u{323}", "X\u{301}", "q\u{308}", "x\u{301}\u{301}", "l\u{304}", "\u{301}", "\u{323}a", "x\u{301}a", "AV\u{301}A", "x\u{327}\u{301}", "x\u{301}\u{323}", "xe\u{301}\u{327}o",
                     "\u{E9}\u{323}", "e\u{301}\u{301}\u{327}"] {
            guard text.unicodeScalars.allSatisfy({ face.glyph(for: $0) != nil }) else { continue }
            let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, [kCTFontAttributeName: font] as CFDictionary))
            let theirs = CoreTextLine.describe(line)
            let styled = StyledText(text, style: TextStyle(font: Font(face: face, size: 100)))
            let ours = Typesetter(styled, shaper: shaper).line(styled.units.indices)
            let glyphs = ours.runs.flatMap { placed in
                zip(placed.run.glyphs, placed.run.positions).map { PlacedGlyph(font: name, id: $0.id, stringIndex: $0.stringIndex, x: placed.x + $1.x, y: $1.y) }
            }
            CoreTextTests.compare(ShapedLine(glyphs: glyphs, width: ours.width), theirs, "\(name) \(text.unicodeScalars.map(\.value))")
        }
    }
    #endif
}
#endif
