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

    /// A wide letter that its font has, before an accent that the font hasn't: the letter too is of the font found for it.
    @Test(arguments: ["\u{3042}\u{323}", "\u{30A2}\u{323}", "x\u{3042}\u{323}y", "\u{3042}\u{323}\u{3042}"])
    func ownLettersOfOtherFonts(text: String) throws {
        func face(_ name: String) -> (font: CTFont, face: FontFace, file: String)? {
            let font = CTFontCreateWithName(name as CFString, 20, nil)
            guard CTFontCopyPostScriptName(font) as String == name, let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL,
                  let face = (0 ..< 40).lazy.compactMap({ try? FontFace(path: url.path, index: $0) }).first(where: { $0.tables.postScriptName == name }) else { return nil }
            return (font, face, url.lastPathComponent)
        }
        let names = ["HiraginoSansGB-W3", "Helvetica"], others = names.compactMap(face)
        guard let own = face("HiraginoSans-W3"), others.count == names.count else { return }
        let files = Dictionary((others + [own]).map { ($0.face, $0.file) }) { first, _ in first }
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, [kCTFontAttributeName: own.font] as CFDictionary))
        let theirs = (CTLineGetGlyphRuns(line) as! [CTRun]).flatMap { run -> [String] in
            var indexes = [CFIndex](repeating: 0, count: CTRunGetGlyphCount(run))
            CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &indexes)
            let file = (CTFontCopyAttribute((CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont, kCTFontURLAttribute) as? URL)?.lastPathComponent ?? ""
            return indexes.map { "\($0) \(file)" }
        }
        // Which fonts Core Text takes depends on the languages of whoever runs this.
        guard theirs.allSatisfy({ name in files.values.contains { name.hasSuffix($0) } }) else { return }
        let styled = StyledText(text, style: TextStyle(font: Font(face: own.face, size: 20)))
        let ours = Typesetter(styled, shaper: TextShaper(fallback: FallbackList(others.map(\.face)))).line(styled.units.indices).runs.flatMap { placed in
            placed.run.glyphs.map { "\($0.stringIndex) \(files[placed.run.font.face] ?? "")" }
        }
        #expect(ours == theirs)
    }

    /// A letter before an accent that its font hasn't, in a font with one glyph for the two: another font draws them.
    @Test(arguments: ["ArialNarrow", "Arial-Black", "AndaleMono"], ["e\u{301}", "o\u{308}", "c\u{327}", "xe\u{301}y"])
    func lettersOfFontsWithoutTheAccent(name: String, text: String) throws {
        func face(_ name: String) -> (font: CTFont, face: FontFace, file: String)? {
            let font = CTFontCreateWithName(name as CFString, 20, nil)
            guard CTFontCopyPostScriptName(font) as String == name, let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL,
                  let face = (0 ..< 40).lazy.compactMap({ try? FontFace(path: url.path, index: $0) }).first(where: { $0.tables.postScriptName == name }) else { return nil }
            return (font, face, url.lastPathComponent)
        }
        guard let own = face(name), own.face.glyph(for: "\u{301}") == nil, own.face.glyph(for: "\u{E9}") != nil else { return }
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, [kCTFontAttributeName: own.font] as CFDictionary))
        var other: (font: CTFont, face: FontFace, file: String)?
        let theirs = (CTLineGetGlyphRuns(line) as! [CTRun]).flatMap { run -> [String] in
            let count = CTRunGetGlyphCount(run), font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            var ids = [CGGlyph](repeating: 0, count: count), indexes = [CFIndex](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &ids)
            CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &indexes)
            let found = CTFontCopyPostScriptName(font) as String
            if found != name, other == nil { other = face(found) }
            return (0 ..< count).map { "\(indexes[$0]) \(found) g\(ids[$0])" }
        }
        // The font that Core Text takes is the one that stands in here.
        let stand = try #require(other)
        let names = [own.face: name, stand.face: CTFontCopyPostScriptName(stand.font) as String]
        let styled = StyledText(text, style: TextStyle(font: Font(face: own.face, size: 20)))
        let ours = Typesetter(styled, shaper: TextShaper(fallback: FallbackList([stand.face]))).line(styled.units.indices).runs.flatMap { placed in
            placed.run.glyphs.map { "\($0.stringIndex) \(names[placed.run.font.face] ?? "") g\($0.id)" }
        }
        #expect(ours == theirs)
    }

    /// Accents on a letter that another font than theirs draws: each is in the font found for it, and placed as in one font.
    @Test(arguments: ["\u{D55C}\u{301}", "\u{AC00}\u{308}x", "a\u{D55C}\u{323}", "\u{D55C}\u{301}\u{323}", "\u{D55C}\u{323}\u{301}", "\u{D55C}\u{20DD}", "\u{D55C}\u{301}\u{D55C}", "\u{D55C}\u{302}\u{301}"])
    func onLettersOfOtherFonts(text: String) throws {
        struct Placed: Equatable, CustomStringConvertible {
            var font: String, id: UInt32, index: Int, x: Int, y: Int
            var description: String { "\(font) g\(id) i\(index) (\(Double(x) / 100), \(Double(y) / 100))" }
        }
        /// A font of the system with its face and its file, which tells it from the others here.
        func face(_ name: String) -> (font: CTFont, face: FontFace, file: String)? {
            let font = CTFontCreateWithName(name as CFString, 20, nil)
            guard CTFontCopyPostScriptName(font) as String == name, let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL,
                  let face = (0 ..< 40).lazy.compactMap({ try? FontFace(path: url.path, index: $0) }).first(where: { $0.tables.postScriptName == name }) else { return nil }
            return (font, face, url.lastPathComponent)
        }
        let names = ["LucidaGrande", "AppleSDGothicNeo-Regular", "HiraginoSans-W3"], others = names.compactMap(face)
        guard let own = face("Helvetica"), others.count == names.count else { return }
        let files = Dictionary((others + [own]).map { ($0.face, $0.file) }) { first, _ in first }
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, [kCTFontAttributeName: own.font] as CFDictionary))
        let theirs = (CTLineGetGlyphRuns(line) as! [CTRun]).flatMap { run -> [Placed] in
            let count = CTRunGetGlyphCount(run), all = CFRange(location: 0, length: 0)
            var ids = [CGGlyph](repeating: 0, count: count), indexes = [CFIndex](repeating: 0, count: count), places = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, all, &ids)
            CTRunGetStringIndices(run, all, &indexes)
            CTRunGetPositions(run, all, &places)
            let file = (CTFontCopyAttribute((CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont, kCTFontURLAttribute) as? URL)?.lastPathComponent ?? ""
            return (0 ..< count).map { Placed(font: file, id: UInt32(ids[$0]), index: indexes[$0], x: Int((places[$0].x * 100).rounded()), y: Int((places[$0].y * 100).rounded())) }
        }
        // Which fonts Core Text takes depends on the languages of whoever runs this.
        guard theirs.count > 1, theirs.allSatisfy({ files.values.contains($0.font) }) else { return }
        let styled = StyledText(text, style: TextStyle(font: Font(face: own.face, size: 20)))
        let ours = Typesetter(styled, shaper: TextShaper(fallback: FallbackList(others.map(\.face)))).line(styled.units.indices).runs.flatMap { placed in
            zip(placed.run.glyphs, placed.run.positions).map {
                Placed(font: files[placed.run.font.face] ?? "", id: $0.id, index: $0.stringIndex, x: Int(((placed.x + $1.x) * 100).rounded()), y: Int(($1.y * 100).rounded()))
            }
        }
        #expect(ours == theirs, "\(text.unicodeScalars.map { String($0.value, radix: 16) }): \(ours) \(theirs)")
    }

    /// The signs for thousands and millions, which go around the letter's lower left corner.
    @Test(arguments: ["TimesNewRomanPSMT", "ArialMT", "CourierNewPSMT"], ["\u{430}", "\u{43C}", "\u{428}", "\u{456}", "A", "x"])
    func numeralSignsAsCoreText(name: String, letter: String) throws {
        try compare(["\u{488}", "\u{489}"].map { letter + $0 + "b" }, name)
    }

    /// Accents on ideographs, kana and Hangul, kana's marks for voiced sounds, and the marks for the tones of ideographs.
    @Test(arguments: ["HiraginoSans-W3", "HiraMinProN-W3", "ArialUnicodeMS", "STSongti-SC-Regular", "AppleSDGothicNeo-Regular"],
          ["\u{6F22}", "\u{3042}", "\u{30A2}", "\u{3001}", "\u{AC00}"])
    func marksOfEastAsiaAsCoreText(name: String, letter: String) throws {
        try compare(["\u{301}", "\u{323}", "\u{308}\u{301}", "\u{3099}", "\u{309A}", "\u{3099}\u{3099}", "\u{3099}\u{301}", "\u{302A}", "\u{302B}", "\u{302C}", "\u{302D}",
                     "\u{302A}\u{302B}"].map { letter + $0 }, name)
    }

    /// Accents right after a tab, which take no room.
    @Test(arguments: ["Helvetica", "Times-Roman", "Courier", "Menlo-Regular", "Georgia", "ArialMT", "HelveticaNeue"])
    func afterTabsAsCoreText(name: String) throws {
        try compare(["\t\u{301}", "a\t\u{301}", "a\t\u{301}b", "a\t\u{327}", "a\t\u{308}\u{301}b", "a\t\u{323}b\t\u{301}", "\t\u{301}\u{308}b",
                     "a\t\u{301}\u{301}b", "a\t\u{301}\u{308} ", "a\t\u{308}\u{301}", "\t\u{308}\u{301}", "a\t\u{301}\u{308}"], name,
                besides: ["\t"])
    }

    /// Compares texts that a font has all the characters of with Core Text's.
    ///
    /// - Parameter besides: Characters that the font needs no glyph for.
    private func compare(_ texts: [String], _ name: String, besides: Set<Unicode.Scalar> = []) throws {
        let font = CTFontCreateWithName(name as CFString, 100, nil)
        guard CTFontCopyPostScriptName(font) as String == name, let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL else { return }
        let face = try #require((0 ..< 40).lazy.compactMap { try? FontFace(path: url.path, index: $0) }.first { $0.tables.postScriptName == name })
        for text in texts where text.unicodeScalars.allSatisfy({ besides.contains($0) || face.glyph(for: $0) != nil }) {
            let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, [kCTFontAttributeName: font] as CFDictionary))
            let styled = StyledText(text, style: TextStyle(font: Font(face: face, size: 100)))
            let ours = Typesetter(styled, shaper: TextShaper(fallback: FallbackList([]))).line(styled.units.indices)
            let glyphs = ours.runs.flatMap { placed in
                zip(placed.run.glyphs, placed.run.positions).map { PlacedGlyph(font: name, id: $0.id, stringIndex: $0.stringIndex, x: placed.x + $1.x, y: $1.y) }
            }
            CoreTextTests.compare(ShapedLine(glyphs: glyphs, width: ours.width), CoreTextLine.describe(line), "\(name) \(text.unicodeScalars.map(\.value))")
        }
    }

    /// A line that starts between a letter and its accent is set as if the text started there. It is broken by that width only if the two are one glyph.
    @Test(arguments: ["Helvetica", "Times-Roman", "Menlo-Regular", "Georgia", "Verdana", "ArialMT"],
          ["AV\u{301}A", "x\u{301}A", "i\u{327}A", "V\u{301}", "xx\u{301} AVAV A", "e\u{301}VAVA", "A\u{301}VAV\u{301}A", "e\u{301}A\tVA"])
    func linesFromAccentsAsCoreText(name: String, text: String) throws {
        let font = CTFontCreateWithName(name as CFString, 100, nil)
        guard CTFontCopyPostScriptName(font) as String == name, let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL else { return }
        let index = (0 ..< 40).first { (try? FontFace(path: url.path, index: $0))?.tables.name(6)?.string == name }
        let face = try FontFace(path: url.path, index: #require(index))
        guard text.unicodeScalars.allSatisfy({ face.glyph(for: $0) != nil }) else { return }
        let string = CFAttributedStringCreate(nil, text as CFString, [kCTFontAttributeName: font] as CFDictionary)
        let theirs = CTTypesetterCreateWithAttributedString(string!), count = text.utf16.count
        let ours = Typesetter(StyledText(text, style: TextStyle(font: Font(face: face, size: 100))), shaper: TextShaper(fallback: FallbackList([])))
        let start = try #require(Array(text.utf16).firstIndex { 0x300 ..< 0x370 ~= $0 })
        for end in start + 1 ... count {
            let line = ours.line(start ..< end)
            let glyphs = line.runs.flatMap { placed in
                zip(placed.run.glyphs, placed.run.positions).map { PlacedGlyph(font: name, id: $0.id, stringIndex: $0.stringIndex, x: placed.x + $1.x, y: $1.y) }
            }
            CoreTextTests.compare(ShapedLine(glyphs: glyphs, width: line.width), CoreTextLine.describe(CTTypesetterCreateLine(theirs, CFRange(location: start, length: end - start))),
                                  "\(name) \(text.unicodeScalars.map(\.value)) \(end)")
        }
        for width in stride(from: 5.0, to: 400, by: 13) {
            #expect(ours.lineBreak(from: start, width: width) == start + CTTypesetterSuggestLineBreak(theirs, start, width), "\(name) \(width)")
        }
    }
    #endif
}
#endif
