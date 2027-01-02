#if Shaping
import CFontConfig
import Foundation
import Testing
@testable import SwiftText
#if canImport(CoreText)
import CoreText
#endif

@Suite struct ShaperTests {

    let inter = Fixtures.face(Fixtures.inter)

    @Test func measuresFonts() throws {
        let font = Font(face: inter, size: 100)
        #expect(font.ascent == 96.875 && font.descent == 24.12109375 && font.leading == 0)
        let a = try #require(inter.glyph(for: "A"))
        #expect(font.advance(of: a) > 60 && Font(face: inter, size: 50).advance(of: a) == font.advance(of: a) / 2)
        let outline = try #require(font.outline(of: a))
        #expect(outline.last == .close && outline.count > 5)
        let space = try #require(inter.glyph(for: " "))
        #expect(font.outline(of: space) == [])
        #expect(inter.glyph(for: "\u{4E00}") == nil && !inter.covers("\u{4E00}"))
        #expect(throws: (any Error).self) { try FontFace(path: "/nonexistent.ttf") }
        #expect(throws: (any Error).self) { try FontFace(data: Data("not a font".utf8)) }
        let data = try Data(contentsOf: URL(fileURLWithPath: Fixtures.path(Fixtures.inter)))
        #expect(try FontFace(data: data).glyph(for: "A") == a)
    }

    /// Fonts are looked for once for a character that comes again, in runs that differ in something else too.
    @Test func fallbacksAreAskedOnce() {
        final class Counting: FontFallback {
            let asked = Locked([Character: Int]()), adjusted = Locked(0)
            func face(for character: Character, insteadOf face: FontFace, language: String?) -> FontFace? {
                asked.withLock { $0[character, default: 0] += 1 }
                return Fixtures.face(Fixtures.hebrew)
            }
            func adjusted(_ font: Font) -> Font {
                adjusted.withLock { $0 += 1 }
                return font
            }
        }
        let fallback = Counting(), shaper = TextShaper(fallback: fallback)
        let style = TextStyle(font: Font(face: inter, size: 10))
        var spaced = style
        spaced.kerning = 2
        let units = Array("a\u{5D0} b\u{5D0}\u{5D1} c\u{5D0}".utf16)
        let text = StyledText(utf16: units, runs: [StyleRun(range: 0 ..< 4, style: style), StyleRun(range: 4 ..< units.count, style: spaced)])
        let runs = shaper.shape(text)
        #expect(runs.filter { $0.font.face != inter }.count == 3)
        #expect(fallback.asked.withLock { $0 } == ["\u{5D0}": 1, "\u{5D1}": 1] && fallback.adjusted.withLock { $0 } == 1)
    }

    /// A fallback that says when its answers change is asked once for a character that comes in one text after another,
    /// and again after a change; one that doesn't say is asked for each text.
    /// A font's own faces are looked in before what stands in for any font, and only for text in that font.
    @Test func fontsHaveFallbacksOfTheirOwn() {
        let hebrew = Fixtures.face(Fixtures.hebrew), arabic = Fixtures.face(Fixtures.arabic), thai = Fixtures.face(Fixtures.thai)
        let shaper = TextShaper(fallback: FallbackList([thai, hebrew]))
        let plain = Font(face: inter, size: 10)
        var listed = plain
        // Its first face hasn't the letter, its second has it, and the shaper's own list is never asked.
        listed.fallbacks = [arabic, hebrew]
        let units = Array("a\u{5D0}b\u{5D0}\u{E01}".utf16)
        var text = StyledText(utf16: units, runs: [StyleRun(range: 0 ..< 2, style: TextStyle(font: listed)), StyleRun(range: 2 ..< 5, style: TextStyle(font: plain))])
        #expect(shaper.shape(text).map(\.font.face) == [inter, hebrew, inter, hebrew, thai])
        // A letter that none of its own has is what stands in for any font.
        listed.fallbacks = [arabic]
        text = StyledText(utf16: units, runs: [StyleRun(range: 0 ..< 2, style: TextStyle(font: plain)), StyleRun(range: 2 ..< 5, style: TextStyle(font: listed))])
        #expect(shaper.shape(text).map(\.font.face) == [inter, hebrew, inter, hebrew, thai])
        // The same face with other faces of its own is asked again.
        let first = TextShaper(fallback: FallbackList([hebrew]))
        listed.fallbacks = [thai]
        let mixed = StyledText(utf16: Array("\u{E01}\u{E01}".utf16), runs: [StyleRun(range: 0 ..< 1, style: TextStyle(font: plain)), StyleRun(range: 1 ..< 2, style: TextStyle(font: listed))])
        #expect(first.shape(mixed).map(\.font.face) == [inter, thai])
        #expect(first.font(for: "\u{E01}", insteadOf: listed, language: nil)?.face == thai && first.font(for: "\u{E01}", insteadOf: plain, language: nil) == nil)
    }

    @Test func fallbackAnswersAreKeptUntilTheyChange() {
        final class Counting: FontFallback {
            let asked = Locked(0), changes: Locked<Int?>
            init(_ changes: Int?) { self.changes = Locked(changes) }
            var changeCount: Int? { changes.withLock { $0 } }
            func face(for character: Character, insteadOf face: FontFace, language: String?) -> FontFace? {
                asked.withLock { $0 += 1 }
                return Fixtures.face(changes.withLock { $0 } == 2 ? Fixtures.thai : Fixtures.hebrew)
            }
        }
        let style = TextStyle(font: Font(face: inter, size: 10))
        func faces(_ shaper: TextShaper, _ text: String) -> [FontFace] { shaper.shape(StyledText(text, style: style)).map(\.font.face) }
        let hebrew = Fixtures.face(Fixtures.hebrew)

        let kept = Counting(1), keeping = TextShaper(fallback: kept)
        #expect(faces(keeping, "a\u{5D0}") == [inter, hebrew] && faces(keeping, "b\u{5D0}") == [inter, hebrew])
        #expect(kept.asked.withLock { $0 } == 1)
        kept.changes.withLock { $0 = 2 }
        #expect(faces(keeping, "c\u{5D0}") == [inter, Fixtures.face(Fixtures.thai)] && kept.asked.withLock { $0 } == 2)

        let asking = Counting(nil), unkept = TextShaper(fallback: asking)
        #expect(faces(unkept, "a\u{5D0}") == [inter, hebrew] && faces(unkept, "b\u{5D0}") == [inter, hebrew])
        #expect(asking.asked.withLock { $0 } == 2)
    }

    /// A key made of a whole text is the one made of the part of it that counts.
    @Test func cacheKeysOfPartsOfTexts() {
        func key(_ units: [UInt16], _ context: Range<Int>?) -> ShapingCache.Key {
            ShapingCache.Key(face: inter, units: units, range: 1 ..< 2, script: "Latn", isRightToLeft: false, language: nil, features: [], context: context)
        }
        let whole = key(Array("xxabcxx".utf16), 2 ..< 5), part = key(Array("abc".utf16), nil)
        #expect(whole == part && whole.hashValue == part.hashValue && whole.alone.units == part.units && whole.alone.context == nil)
        #expect(whole != key(Array("xxabdxx".utf16), 2 ..< 5) && whole != key(Array("xxabcxx".utf16), 1 ..< 5))
        var cache = ShapingCache(limit: 4)
        cache[part] = ShapedItem(glyphs: [])
        #expect(cache[whole] != nil)
    }

    @Test func runsCoverTheText() {
        let style = TextStyle(font: Font(face: inter, size: 10))
        // Unpaired surrogates too, which a UTF-16 string can hold.
        let texts = ShapingCase.all.map { Array($0.text.utf16) } + [[0xD800], [0x61, 0xDC00, 0x62], [0x61, 0xD83D]]
        for units in texts {
            var end = 0
            for run in Fixtures.shaper.shape(StyledText(utf16: units, style: style)) {
                #expect(run.range.lowerBound == end && !run.range.isEmpty)
                #expect(run.glyphs.allSatisfy { run.range.contains($0.stringIndex) })
                end = run.range.upperBound
            }
            #expect(end == units.count)
        }
    }

    @Test func cachedShapingIsTheSame() {
        let style = TextStyle(font: Font(face: inter, size: 10))
        let uncached = TextShaper(fallback: FallbackList([]), cacheLimit: 0)
        let small = TextShaper(fallback: FallbackList([]), cacheLimit: 2)
        for string in ["AV", "AV AV", "To", "AV", "a\tb", "AV AV", "xx AV"] {
            let text = StyledText(string, style: style)
            #expect(small.shape(text) == uncached.shape(text))
        }
        // The same words at another place and size: indexes and positions follow.
        let large = StyledText("AV", style: TextStyle(font: Font(face: inter, size: 20)))
        #expect(abs(small.shape(large)[0].width - 2 * small.shape(StyledText("AV", style: style))[0].width) < 1e-9)
    }

    @Test func cacheDropsWhatIsOld() {
        var cache = ShapingCache(limit: 4)
        func key(_ unit: UInt16) -> ShapingCache.Key {
            ShapingCache.Key(face: inter, units: [unit], range: 0 ..< 1, script: "Latn", isRightToLeft: false, language: nil, features: [])
        }
        let item = ShapedItem(glyphs: [])
        for unit in 0 ..< 20 as Range<UInt16> {
            cache[key(unit)] = item
            // The first is used throughout, so it stays.
            #expect(cache[key(0)] != nil && cache.count <= 4)
        }
        #expect(cache[key(19)] != nil && cache[key(5)] == nil)
    }

    @Test func shapesFromSeveralThreads() async {
        let shaper = TextShaper(fallback: FallbackList(Fixtures.all.map(Fixtures.face)), cacheLimit: 8)
        let texts = ShapingCase.all.map { StyledText($0.text, style: TextStyle(font: Font(face: Fixtures.face($0.font), size: 10))) }
        let expected = texts.map { shaper.shape($0) }
        let results = await withTaskGroup(of: Bool.self) { group in
            for _ in 0 ..< 16 { group.addTask { texts.map { shaper.shape($0) } == expected } }
            return await group.reduce(into: []) { $0.append($1) }
        }
        #expect(results.count == 16 && results.allSatisfy { $0 })
    }

    @Test func fallsBackToInstalledFonts() {
        // FontConfig keeps its configuration until the process ends, which the address sanitizer
        // reports as a leak on Linux. Letting it go at exit leaves only leaks of our own to report.
        atexit { FcFini() }
        // Whatever is installed, an answer has the character, and is the same face each time.
        let fallback = SystemFontFallback()
        for character in ["α", "я", "ب"] as [Character] {
            guard let face = fallback.face(for: character, insteadOf: inter, language: nil) else { continue }
            #expect(face.covers(character))
            #expect(fallback.face(for: character, insteadOf: inter, language: nil) == face)
        }
        #if !canImport(CoreText)
        // A character that is nobody's. A Mac has a font of last resort that claims them all.
        #expect(fallback.face(for: "\u{10FFFD}", insteadOf: inter, language: nil) == nil)
        #endif
        #expect(SystemFontFallback.variations("wght=700,wdth=87.5") == ["wght": 700, "wdth": 87.5])
        #expect(SystemFontFallback.variations(nil).isEmpty && SystemFontFallback.variations("").isEmpty)
    }

    #if canImport(CoreText)
    /// Spaces, digits and punctuation without letters of their font beside them, as Core Text shapes them: as Latin text. Euphemia UCAS
    /// makes a space narrower there than among its syllabics.
    @Test(arguments: [" ", "  ", "1, 2", "\u{41F} \u{3B1}", "\u{41F} a", "a \u{3B1}", "\u{1401} \u{1402}", "\u{41F} \u{41F} \u{41F}", "a b"])
    func textWithoutLettersAsCoreText(text: String) throws {
        let path = "/System/Library/Fonts/Supplemental/EuphemiaCAS.ttc", other = "/System/Library/Fonts/Helvetica.ttc"
        guard FileManager.default.fileExists(atPath: path), FileManager.default.fileExists(atPath: other) else { return }
        let face = try FontFace(path: path, index: 0), helvetica = try FontFace(path: other, index: 0)
        let font = CTFontCreateWithName("EuphemiaUCAS" as CFString, 100, nil)
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, [kCTFontAttributeName: font] as CFDictionary))
        let theirs = (CTLineGetGlyphRuns(line) as! [CTRun]).flatMap { run -> [Double] in
            var advances = [CGSize](repeating: .zero, count: CTRunGetGlyphCount(run))
            CTRunGetAdvances(run, CFRange(), &advances)
            return advances.map { Double($0.width) }
        }
        let styled = StyledText(text, style: TextStyle(font: Font(face: face, size: 100)))
        let ours = Typesetter(styled, shaper: TextShaper(fallback: FallbackList([helvetica]))).line(styled.units.indices).runs.flatMap { $0.run.glyphs.map(\.advance) }
        #expect(ours.count == theirs.count && zip(ours, theirs).allSatisfy { abs($0 - $1) < 0.01 }, "\(text.debugDescription): \(ours) \(theirs)")
    }
    #endif
}
#endif
