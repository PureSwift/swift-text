#if Shaping
import Testing
@testable import SwiftText

@Suite struct CharactersTests {

    /// Every text of four of these, which join their neighbors in all the ways of Unicode's annex 29, or are half of a
    /// surrogate pair, is split as `String` splits it.
    @Test func charactersAreAsInStrings() {
        let parts: [[UInt16]] = [
            [0x61], [0x0D], [0x0A], [0xA9], [0xAD], [0x2FF], [0x301], [0x200D], [0xFE0F], [0x600], [0x903], [0x915], [0x94D],
            [0x1100], [0x1161], [0x6F22], [0xD83C, 0xDDE6], [0xD83D, 0xDC68], [0xD83D], [0xDC68],
        ]
        for number in 0 ..< parts.count * parts.count * parts.count * parts.count {
            var units: [UInt16] = [], rest = number
            for _ in 0 ..< 4 {
                units += parts[rest % parts.count]
                rest /= parts.count
            }
            var found: [Character] = [], place = 0
            forEachCharacter(in: units, units.indices) { range, scalar, character in
                let character = character()
                #expect(range.lowerBound == place && range.count == character.utf16.count)
                #expect(scalar == (character.unicodeScalars.count == 1 ? character.unicodeScalars.first : nil))
                place = range.upperBound
                found.append(character)
            }
            let expected = Array(String(decoding: units, as: UTF16.self))
            if found != expected || place != units.count { Issue.record("\(units) was split into \(found)") }
        }
    }

    /// Part of a text is split as if it were alone.
    @Test func partsAreAlone() {
        var ranges: [Range<Int>] = []
        forEachCharacter(in: Array("ae\u{301}\r\nb\u{301}".utf16), 1 ..< 4) { range, _, _ in ranges.append(range) }
        #expect(ranges == [1 ..< 3, 3 ..< 4])
    }

    /// Kana, ideographs and the marks between them that are always characters by themselves show, and none is an accent.
    @Test func wideCharactersShow() {
        let wide = (0 ... 0x10FFFF).compactMap(Unicode.Scalar.init).filter(isWideAlone)
        #expect(wide.count > 0x5200 && wide.first == "\u{3001}" && !wide.contains("\u{3099}") && !wide.contains("\u{302A}"))
        for scalar in wide {
            let category = scalar.properties.generalCategory
            let isShown = ![.nonspacingMark, .enclosingMark, .control, .format, .lineSeparator, .paragraphSeparator].contains(category)
            #expect(isShown && !scalar.properties.isDefaultIgnorableCodePoint && !scalar.isLeftOut(of: Fixtures.face(Fixtures.inter)), "\(scalar.value)")
        }
    }
}
#endif
