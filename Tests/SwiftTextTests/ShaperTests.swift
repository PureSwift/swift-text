#if Shaping
import CFontConfig
import Foundation
import Testing
@testable import SwiftText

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
}
#endif
