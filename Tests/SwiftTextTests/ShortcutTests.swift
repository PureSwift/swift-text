#if Shaping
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
        }
    }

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
    @Test(arguments: ["", "a", "one\ntwo", "one\r\ntwo\r", "a\u{85}b\n", "12, 34\t5", "\n\nx", "(a) [b]", "a\u{1C}b\u{1D}c", "r\rs"])
    func plainDirections(_ string: String) {
        let units = Array(string.utf16), plain = DirectionalText(units, direction: .natural), other = DirectionalText(units + Array("\u{2029}א".utf16), direction: .natural)
        #expect(plain.isPlain && !other.isPlain)
        #expect(plain.levels == Array(other.levels.prefix(units.count)))
        for index in units.indices {
            #expect(plain.paragraphLevel(at: index) == other.paragraphLevel(at: index))
            #expect(plain.levels(inLine: 0 ..< index + 1) == other.levels(inLine: 0 ..< index + 1))
        }
    }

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
