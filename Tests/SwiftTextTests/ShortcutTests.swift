#if Shaping
#if canImport(Darwin)
import Foundation
#endif
import SwiftTextFont
import Testing
@testable import SwiftText

/// What is done in a shorter way for most text is as it would be in the long one.
@Suite struct ShortcutTests {

    static let faces = [Fixtures.inter, Fixtures.arabic, Fixtures.thai].map(Fixtures.face)

    @Test func advancesOfManyGlyphs() {
        for face in Self.faces {
            let count = min(face.tables.glyphCount, 0xFFFF), glyphs = (0 ... count).map(UInt16.init) + [0xFFFF, 0]
            var advances = [Double](repeating: -1, count: glyphs.count)
            glyphs.withUnsafeBufferPointer { glyphs in face.forEachAdvance(of: glyphs) { advances[$0] = $1 } }
            #expect(advances == glyphs.map { face.advance(of: UInt32($0)) })
            // In another order, in which each is of another part of them than the one before as often as can be.
            let mixed = glyphs.indices.map { glyphs[$0 * 257 % glyphs.count] }
            mixed.withUnsafeBufferPointer { mixed in advances.withUnsafeMutableBufferPointer { face.getAdvances(of: mixed, $0.baseAddress!) } }
            #expect(advances == mixed.map { face.advance(of: UInt32($0)) })
        }
    }

    #if canImport(Darwin)
    /// The part of a unit that a variable font's glyph has is what its tables give, the first time it is asked for and after.
    @Test func remaindersAskedAgain() throws {
        let path = "/System/Library/Fonts/SFNS.ttf"
        guard FileManager.default.fileExists(atPath: path) else { return }
        let face = try FontFace(path: path, variations: ["wght": 512.5]), changes = try #require(VariedAdvances(face.tables))
        let count = UInt32(face.tables.glyphCount)
        var parts = 0
        for glyph in [0, 40, 41, 2000, count - 1, count, 0xFFFFF] {
            let change = changes.change(of: glyph), expected = change - change.rounded()
            #expect(face.advanceRemainder(of: glyph) == expected && face.advanceRemainder(of: glyph) == expected)
            if expected != 0 { parts += 1 }
        }
        #expect(parts > 0)
    }

    /// Advances of many glyphs of a face with axes, which are found while what is known of its glyphs is held.
    @Test func advancesOfFacesWithAxes() throws {
        let path = "/System/Library/Fonts/SFNS.ttf"
        guard FileManager.default.fileExists(atPath: path) else { return }
        let face = try FontFace(path: path, variations: ["wght": 512.5])
        let glyphs: [UInt16] = [40, 41, 300, 2000, 41, UInt16(truncatingIfNeeded: face.tables.glyphCount - 1), 0xFFFF]
        var each = [Double](repeating: -1, count: glyphs.count), all = each
        glyphs.withUnsafeBufferPointer { glyphs in
            face.forEachAdvance(of: glyphs) { each[$0] = $1 }
            all.withUnsafeMutableBufferPointer { face.getAdvances(of: glyphs, $0.baseAddress!) }
        }
        #expect(each == glyphs.map { face.advance(of: UInt32($0)) })
        #expect(all == each)
        #expect(each.contains { $0 != $0.rounded() })
    }
    #endif

    /// The characters below U+0300 that a face has.
    @Test func firstCharacters() {
        for face in Self.faces {
            for value in 0 ..< 0x300 as Range<UInt16> {
                guard let scalar = Unicode.Scalar(value) else { continue }
                #expect(face.hasFirst([value]) == (face.glyph(for: scalar) != nil || !scalar.needsGlyph), "\(value)")
                let set = UnicodeTables.scriptSets[Int(UnicodeTables.value(of: scalar, in: UnicodeTables.scriptRanges))]
                #expect(ScriptItemizer.scripts(of: scalar).joined(separator: " ") == (["Zyyy", "Zinh", "Zzzz"].contains(set) ? "" : set), "\(value)")
            }
            #expect(!face.hasFirst([0x300]) && !face.hasFirst([0x41, 0x4E00]) && face.hasFirst([]))
        }
    }

    @Test func askedAgain() {
        // "é" of two scalars, one that isn't in Inter, and one that is only there in parts.
        for character in ["e\u{301}", "漢", "\u{212B}", "a"] as [Character] {
            let first = Fixtures.face(Fixtures.inter).covers(character)
            #expect(Fixtures.face(Fixtures.inter).covers(character) == first)
        }
    }

    /// Text that plainly runs left to right has the levels it has beside a paragraph that doesn't.
    @Test(arguments: ["", "a", "one\ntwo", "one\r\ntwo\r", "a\u{85}b\n", "12, 34\t5", "\n\nx", "(a) [b]", "a\u{1C}b\u{1D}c", "r\rs", "日本(語)。12 \n", "ｱ１２\u{3000}", "한국… 5"])
    func plainDirections(_ string: String) {
        let units = Array(string.utf16), plain = DirectionalText(units, direction: .natural), other = DirectionalText(units + Array("\u{2029}א".utf16), direction: .natural)
        #expect(plain.isPlain && !other.isPlain)
        #expect(plain.levels == Array(other.levels.prefix(units.count)))
        for index in units.indices {
            #expect(plain.paragraphLevel(at: index) == other.paragraphLevel(at: index))
            #expect(plain.levels(inLine: 0 ..< index + 1) == other.levels(inLine: 0 ..< index + 1))
        }
    }

    /// Nothing that is taken to run plainly left to right runs to the left, starts a paragraph or changes what is around it.
    @Test func plainUnits() {
        for value in 0x300 ... UInt16.max where DirectionalText.isPlain(value) {
            guard let scalar = Unicode.Scalar(value) else { continue }
            #expect([.L, .EN, .ES, .ET, .CS, .ON, .NSM, .BN, .WS].contains(BidiClass(scalar)), "\(value)")
        }
    }

    /// Each that is taken to be a character by itself is one beside any of a few others.
    @Test func charactersAlone() {
        for value in 0 ... UInt16.max where isAlone(value) {
            guard let scalar = Unicode.Scalar(value) else { continue }
            #expect(scalar.needsGlyph == (!scalar.isControl && !scalar.isIgnorable), "\(value)")
            for other in ["a", "漢", "か", "ー", "\r"] as [Unicode.Scalar] {
                #expect(String(String.UnicodeScalarView([scalar, other])).count == 2, "\(value)")
                #expect(String(String.UnicodeScalarView([other, scalar])).count == (other == "\r" && value == 0x0A ? 1 : 2), "\(value)")
            }
        }
    }

    /// Parts of a text go to the faces they would alone, though what was found for one is kept for the next.
    @Test func facesOfParts() {
        let font = Font(face: Fixtures.face(Fixtures.inter), size: 20)
        let parts = ["ab", "ไทย", "سلام", "漢字", "e\u{301}"], units = parts.map { Array($0.utf16) }
        var end = 0
        let pieces = units.enumerated().map { number, part in
            end += part.count
            return AttributedText.Piece(end: end, attributes: { var a = AttributedText.Attributes(font: font); a.kerning = Double(number); return a }())
        }
        let line = AttributedText(utf16: units.flatMap { $0 }, pieces: pieces).line()
        let faces = parts.map { AttributedText($0, attributes: .init(font: font)).line().runs.map(\.font.face) }
        #expect(Set(line.runs.map(\.font.face)) == Set(faces.flatMap { $0 }))
    }

    #if canImport(Darwin)
    /// Kana and ideographs have the glyphs that they have beside other text when they are shaped by themselves.
    @Test(arguments: ["/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc", "/System/Library/Fonts/Hiragino Sans GB.ttc", "/System/Library/Fonts/ヒラギノ明朝 ProN.ttc"])
    func ideographsBesideText(_ path: String) throws {
        guard FileManager.default.fileExists(atPath: path) else { return }
        let style = TextStyle(font: Font(face: try FontFace(path: path), size: 20)), shaper = TextShaper(fallback: FallbackList([]))
        for string in ["1日本語の文章をここに書いて、試します。2", "a「カー」ー々x", "漢 が、ぎ"] {
            let text = StyledText(string, style: style)
            for item in shaper.items(in: text, directions: DirectionalText(text.units, direction: .natural)) {
                let alone = shaper.shaped(item, item.range, of: text, features: item.shapedFeatures).glyphs
                let beside = shaper.shaped(item, text.units.indices, of: text, features: item.shapedFeatures).glyphs
                #expect(alone.map(\.glyph) == beside.map(\.glyph) && alone.map(\.xAdvance) == beside.map(\.xAdvance))
                #expect(alone.map(\.xOffset) == beside.map(\.xOffset) && alone.map { $0.cluster + item.range.lowerBound } == beside.map(\.cluster))
                #expect(alone.map(\.isUnsafeToBreak) == beside.map(\.isUnsafeToBreak))
            }
        }
    }
    #endif

    /// A caret at the left end of text that goes there is at 0, and not at -0, which programs that print it would show.
    @Test func signsOfCarets() {
        let line = AttributedText("سلام", attributes: .init(font: Font(face: Fixtures.face(Fixtures.arabic), size: 20))).line(), end = line.caret(at: 4)
        #expect(end.primary == 0 && end.primary.sign == .plus && end.secondary.sign == .plus)
    }

    /// Text that is one run makes the line that two runs drawn alike make.
    @Test(arguments: ["Settings", "a b  ", "AVAVA", "ffi", "é\u{301}x", " ", "12 (3)"])
    func linesOfOneRun(_ string: String) throws {
        let units = Array(string.utf16), attributes = AttributedText.Attributes(font: Font(face: Fixtures.face(Fixtures.inter), size: 17))
        let one = AttributedText(string, attributes: attributes).line()
        // A paragraph after it keeps it from being all of its text.
        let part = AttributedText(string + "\nab", attributes: attributes).line(0 ..< units.count)
        #expect(one.runs.flatMap { $0.glyphs.map(\.id) } == part.runs.flatMap { $0.glyphs.map(\.id) })
        #expect(one.runs.flatMap { $0.glyphs.map(\.position) } == part.runs.flatMap { $0.glyphs.map(\.position) })
        #expect(one.width == part.width && one.trailingWhitespaceWidth == part.trailingWhitespaceWidth)
        for index in 0 ... units.count { #expect(one.caret(at: index) == part.caret(at: index)) }
    }
}
#endif
