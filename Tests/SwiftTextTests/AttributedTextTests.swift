#if Shaping
import Foundation
import SwiftTextFont
import Testing
@testable import SwiftText
#if canImport(CoreText)
import CoreText
#endif

/// Text with more than fonts, and its lines.
@Suite struct AttributedTextTests {

    typealias Attributes = AttributedText.Attributes

    static let font = Font(face: Fixtures.face(Fixtures.inter), size: 20)

    static func attributes(_ change: (inout Attributes) -> Void = { _ in }) -> Attributes {
        var attributes = Attributes(font: font)
        change(&attributes)
        return attributes
    }

    static func line(_ string: String, _ change: (inout Attributes) -> Void = { _ in }) -> TextLine {
        AttributedText(string, attributes: attributes(change), shaper: Fixtures.shaper).line()
    }

    /// A text whose middle has attributes that the rest hasn't.
    static func text(_ parts: (String, String, String), _ change: (inout Attributes) -> Void) -> AttributedText {
        var pieces: [AttributedText.Piece] = [], end = 0
        for (part, attributes) in [(parts.0, attributes()), (parts.1, attributes(change)), (parts.2, attributes())] {
            end += part.utf16.count
            pieces.append(.init(end: end, attributes: attributes))
        }
        return AttributedText(utf16: Array((parts.0 + parts.1 + parts.2).utf16), pieces: pieces, shaper: Fixtures.shaper)
    }

    static func isNear(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.001 }

    @Test func plainTextIsAsALineOfATypesetter() {
        let string = "Hello, AVATAR שלום", line = Self.line(string)
        let plain = Typesetter(StyledText(string, style: TextStyle(font: Self.font)), shaper: Fixtures.shaper).line(0 ..< string.utf16.count)
        #expect(line.width == plain.width && line.metrics == LineMetrics(plain) && line.range == plain.range)
        #expect(line.index(at: 30) == plain.index(at: 30) && line.glyphCount == plain.runs.reduce(0) { $0 + $1.run.glyphs.count })
        #expect(Self.line("").index(at: 0) == nil && Self.line("").bounds() == nil && Self.line("").width == 0)
    }

    @Test func fontsOwnTracking() {
        var tracked = Self.font
        tracked.tracking = 2
        let line = Self.line("abc") { $0.font = tracked }
        #expect(Self.isNear(line.width, Self.line("abc").width + 6))
        // It isn't kerning: the last caret is after it.
        #expect(Self.isNear(line.caret(at: 3).primary, line.width))
        #expect(Self.isNear(tracked.trackedAdvance(of: 5), Self.font.advance(of: 5) + 2))
    }

    @Test func fixedAdvance() {
        var fixed = Self.font
        fixed.fixedAdvance = 7
        #expect(Self.isNear(Self.line("iWm") { $0.font = fixed }.width, 21))
    }

    @Test func glyphInPlaceOfText() throws {
        let glyph = try #require(Self.font.face.glyph(for: "W"))
        let line = Self.text(("a", "xyz", "b")) { $0.glyph = glyph }.line()
        #expect(line.runs.map(\.range) == [0 ..< 1, 1 ..< 4, 4 ..< 5] && line.runs[1].glyphs.map(\.id) == [glyph])
        #expect(Self.isNear(line.width, Self.line("a").width + Self.line("b").width + Self.font.advance(of: glyph)))
    }

    @Test func fontsThatStandIn() {
        let line = Self.line("a\u{5D0}")
        #expect(line.runs.map(\.isFallback) == [false, true] && line.runs[1].font.face == Fixtures.face(Fixtures.hebrew))

        struct Taller: FontFallback {
            func face(for character: Character, insteadOf face: FontFace, language: String?) -> FontFace? { Fixtures.face(Fixtures.hebrew) }
            func adjusted(_ font: Font) -> Font {
                var font = font
                font.lineMetrics = LineMetrics(ascent: 90, descent: 9)
                return font
            }
        }
        let text = AttributedText("a\u{5D0}", attributes: Self.attributes(), shaper: TextShaper(fallback: Taller()))
        #expect(text.line().metrics.ascent == 90 && text.line(0 ..< 1).metrics.ascent == Self.font.ascent)
    }

    @Test func matrixOfAFont() throws {
        let wide = Font(face: Self.font.face, size: 20, matrix: FontMatrix(a: 2)), glyph = try #require(wide.face.glyph(for: "H"))
        let line = Self.line("HH") { $0.font = wide }, box = try #require(wide.bounds(of: glyph)), plain = try #require(Self.font.bounds(of: glyph))
        #expect(Self.isNear(line.width, Self.line("HH").width * 2) && Self.isNear(box.width, plain.width * 2) && box.height == plain.height)
        #expect(line.metrics == Self.line("HH").metrics)
        #expect(try #require(wide.outline(of: glyph)?.bounds).width > plain.width * 1.9)
    }

    @Test func frames() throws {
        let text = AttributedText("one two three four", attributes: Self.attributes(), shaper: Fixtures.shaper)
        let width = Self.line("three four").width + 1, frame = text.frame(in: FrameShape(width: width, height: 200))
        #expect(frame.lines.count == 2 && frame.visibleRange == 0 ..< text.count && frame.origins[0].y > frame.origins[1].y && !frame.isVertical)
        #expect(frame.lines[0].range.upperBound == text.lineBreak(from: 0, width: width))
        #expect(text.size(width: width).range == 0 ..< text.count && text.size(width: width).width <= width)
    }

    @Test func truncation() throws {
        let line = Self.line("one two three four"), token = Self.line("…")
        let cut = try #require(line.truncated(width: 80, token: token))
        #expect(cut.width <= 80 && cut.range == line.range && cut.runs.last?.isToken == true && cut.truncated(width: 10) === cut)
        #expect(line.truncated(width: 1000) === line && line.truncated(width: 1, token: token) == nil)
        #expect(Self.isNear(line.justified(width: line.width + 10).width, line.width + 10))
    }

    @Test func mirroredLine() throws {
        let line = Self.line("ab"), mirrored = Self.line("ab") { $0.font.matrix = FontMatrix(a: -1) }
        let bounds = try #require(mirrored.bounds())
        #expect(line.width > 0 && mirrored.width == -line.width && bounds.left == 0 && bounds.right == -line.width)
    }

    @Test func rubyInALine() throws {
        let small = Self.line("abcdefghijkl") { $0.font.size = 10 }
        let text = Self.text(("one ", "two", " three")) { $0.ruby = Ruby(alignment: .center, texts: [.before: small]) }, line = text.line()
        let run = try #require(line.runs.first { $0.piece == 1 }), placed = try #require(run.rubies.first)
        #expect(line.width > Self.line("one two three").width && placed.place == .before && placed.origin.y > Self.font.ascent)
        #expect(line.metrics.ascent > Self.font.ascent + small.metrics.ascent)
        // It isn't broken but where it is wider than a line.
        #expect(text.lineBreak(from: 0, width: Self.line("one t").width) == 4)
    }

#if canImport(CoreText)
    /// What Core Text and this say of a line, which must be the same.
    struct Measured {
        var glyphs: [(id: UInt32, index: Int, x: Double, y: Double)] = []
        var numbers: [Double] = []
    }

    static func measure(_ line: TextLine, _ count: Int) -> Measured {
        let bounds = line.bounds(), ink = line.glyphBounds
        return Measured(glyphs: line.runs.flatMap { run in
            run.glyphs.map { ($0.id, $0.stringIndex, run.origin(of: $0).x, run.origin(of: $0).y) }
        }, numbers: [line.width, line.metrics.ascent, line.metrics.descent, line.trailingWhitespaceWidth, bounds?.left ?? 0, bounds?.bottom ?? 0,
                     bounds?.right ?? 0, bounds?.top ?? 0, ink?.left ?? 0, ink?.bottom ?? 0, ink?.right ?? 0, ink?.top ?? 0]
            + (0 ... count).flatMap { [line.caret(at: $0).primary, line.caret(at: $0).secondary] })
    }

    static func measure(_ line: CTLine, _ count: Int) -> Measured {
        var measured = Measured(), ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil), bounds = CTLineGetBoundsWithOptions(line, []), all = CFRange(location: 0, length: 0)
        let ink = CTLineGetImageBounds(line, nil)
        measured.numbers = [width, ascent, descent, CTLineGetTrailingWhitespaceWidth(line), bounds.minX, bounds.minY, bounds.maxX, bounds.maxY,
                            ink.minX, ink.minY, ink.maxX, ink.maxY]
        for index in 0 ... count {
            var secondary: CGFloat = 0
            let primary = CTLineGetOffsetForStringIndex(line, index, &secondary)
            measured.numbers += [primary, secondary]
        }
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let count = CTRunGetGlyphCount(run), matrix = CTRunGetTextMatrix(run)
            var ids = [CGGlyph](repeating: 0, count: count), indices = [CFIndex](repeating: 0, count: count), places = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, all, &ids)
            CTRunGetStringIndices(run, all, &indices)
            CTRunGetPositions(run, all, &places)
            for index in 0 ..< count {
                let place = places[index].applying(matrix)
                measured.glyphs.append((UInt32(ids[index]), indices[index], place.x, place.y))
            }
        }
        return measured
    }

    struct Change: Sendable, CustomTestStringConvertible {
        var testDescription: String
        var attributes: @Sendable (inout Attributes) -> Void
        var native: @Sendable () -> [CFString: Any]
    }

    static let changes = [
        Change(testDescription: "kerning", attributes: { $0.kerning = 3 }, native: { [kCTKernAttributeName: 3] }),
        Change(testDescription: "less kerning than there is room", attributes: { $0.kerning = -13 }, native: { [kCTKernAttributeName: -13] }),
        Change(testDescription: "less tracking than there is room", attributes: { $0.tracking = -30 }, native: { [kCTTrackingAttributeName: -30] }),
        Change(testDescription: "vertical, with less kerning than there is room", attributes: { ($0.isVertical, $0.kerning) = (true, -30) },
               native: { [kCTVerticalFormsAttributeName: true, kCTKernAttributeName: -30] }),
        Change(testDescription: "tracking", attributes: { $0.tracking = 3 }, native: { [kCTTrackingAttributeName: 3] }),
        Change(testDescription: "no tracking or kerning", attributes: { ($0.tracking, $0.kerning) = (0, 0) },
               native: { [kCTTrackingAttributeName: 0, kCTKernAttributeName: 0] }),
        Change(testDescription: "baseline", attributes: { $0.baselineOffset = 6 }, native: { [kCTBaselineOffsetAttributeName: 6] }),
        Change(testDescription: "vertical", attributes: { $0.isVertical = true }, native: { [kCTVerticalFormsAttributeName: true] }),
    ]

    @Test(arguments: 0 ..< 4, ["a, b.", "12 34", "abc def!", "AVAT (To)", "office", "\u{5D0}\u{5D1} cd"])
    func directionsAsCoreText(_ number: Int, _ string: String) {
        let native = [kCTFontAttributeName: CoreTextLine.font(Fixtures.inter, size: 20), kCTWritingDirectionAttributeName: [number]] as [CFString: Any]
        let theirs = Self.measure(CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, string as CFString, native as CFDictionary)), 0)
        let ours = Self.measure(Self.line(string) { $0.direction = .init(isRightToLeft: number & 1 != 0, isOverride: number & 2 != 0) }, 0)
        #expect(ours.glyphs.map(\.index) == theirs.glyphs.map(\.index) && ours.glyphs.map(\.id) == theirs.glyphs.map(\.id))
        #expect(zip(ours.glyphs, theirs.glyphs).allSatisfy { abs($0.x - $1.x) < 0.02 }, "\(ours.glyphs)\n\(theirs.glyphs)")
    }

    /// Letters that are turned around are kerned as they are written where a font does so in GPOS, and as they are
    /// drawn where it has a kern table.
    @Test(arguments: ["/System/Library/Fonts/Supplemental/Georgia.ttf", "/System/Library/Fonts/Supplemental/Arial.ttf",
                      "/System/Library/Fonts/Supplemental/Impact.ttf", "/System/Library/Fonts/Supplemental/Cochin.ttc"]
        .filter(FileManager.default.fileExists), ["AVAT", "To, Yo.", "a(b)c", "office"])
    func turnedLetters(_ path: String, _ string: String) throws {
        let file = try #require(FontFile(path: path)), face = try FontFace(file: file, path: path)
        let native = CTFontCreateWithName(try #require(face.tables.postScriptName) as CFString, 1000, nil)
        let attributes = [kCTFontAttributeName: native, kCTWritingDirectionAttributeName: [3]] as [CFString: Any]
        let theirs = Self.measure(CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, string as CFString, attributes as CFDictionary)), 0)
        let ours = Self.measure(Self.line(string) {
            $0.font = Font(face: face, size: 1000)
            $0.direction = .init(isRightToLeft: true, isOverride: true)
        }, 0)
        #expect(ours.glyphs.map(\.id) == theirs.glyphs.map(\.id))
        #expect(zip(ours.glyphs, theirs.glyphs).allSatisfy { $0.index == $1.index && abs($0.x - $1.x) < 2 }, "\(ours.glyphs)\n\(theirs.glyphs)")
    }

    /// Lines in fonts that are mirrored, on their side, slanted or turned, with the font's kerning, none, and some added.
    @Test(arguments: [FontMatrix(a: -1), FontMatrix(a: -2), FontMatrix(a: 0), FontMatrix(a: 0, b: 1, c: -1, d: 0), FontMatrix(c: 0.3),
                      FontMatrix(a: 0.8, b: 0.6, c: -0.6, d: 0.8), FontMatrix(a: -2, c: 0.3)],
          [nil, 0, 3, -3, 20, -30] as [Double?])
    func matricesAsCoreText(_ matrix: FontMatrix, _ kerning: Double?) {
        let isFlat = matrix.a * matrix.d == matrix.b * matrix.c
        for string in ["AVAV", "HI a", "To, Yo."] {
            let count = string.utf16.count
            var transform = CGAffineTransform(a: matrix.a, b: matrix.b, c: matrix.c, d: matrix.d, tx: 0, ty: 0)
            let font = CTFontCreateCopyWithAttributes(CoreTextLine.font(Fixtures.inter, size: 20), 20, &transform, nil)
            var native = [kCTFontAttributeName: font] as [CFString: Any]
            native[kCTKernAttributeName] = kerning
            let theirs = Self.measure(CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, string as CFString, native as CFDictionary)), count)
            let ours = Self.measure(Self.line(string) {
                $0.font = Font(face: Self.font.face, size: 20, matrix: matrix)
                $0.kerning = kerning
            }, count)
            #expect(ours.glyphs.count == theirs.glyphs.count && zip(ours.glyphs, theirs.glyphs).allSatisfy {
                // Core Text gives places before the matrix, which one that leaves no width can't be undone for.
                $0.id == $1.id && $0.index == $1.index && (isFlat || abs($0.x - $1.x) < 0.02 && abs($0.y - $1.y) < 0.02)
            }, "\(string)\n\(ours.glyphs)\n\(theirs.glyphs)")
            #expect(abs(ours.numbers[0] - theirs.numbers[0]) < 0.02, "\(string) \(ours.numbers[0]) \(theirs.numbers[0])")
            // In lines that go to the left, or nowhere, Core Text's carets go back and forth.
            #expect(matrix.a <= 0 || zip(ours.numbers.dropFirst(12), theirs.numbers.dropFirst(12)).allSatisfy { abs($0 - $1) < 0.02 },
                    "\(string) carets\n\(ours.numbers.dropFirst(12))\n\(theirs.numbers.dropFirst(12))")
        }
    }

    @Test(arguments: changes, ["ab  ", "AVAV", "Hello, world.", "office AV"])
    func sameAsCoreText(_ change: Change, _ string: String) {
        let count = string.utf16.count
        let native = change.native().merging([kCTFontAttributeName: CoreTextLine.font(Fixtures.inter, size: 20)]) { $1 }
        let theirs = Self.measure(CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, string as CFString, native as CFDictionary)), count)
        let ours = Self.measure(Self.line(string, change.attributes), count)
        #expect(ours.glyphs.count == theirs.glyphs.count && zip(ours.glyphs, theirs.glyphs).allSatisfy {
            $0.id == $1.id && $0.index == $1.index && abs($0.x - $1.x) < 0.02 && abs($0.y - $1.y) < 0.02
        }, "\(ours.glyphs)\n\(theirs.glyphs)")
        #expect(zip(ours.numbers, theirs.numbers).allSatisfy { abs($0 - $1) < 0.02 }, "\(ours.numbers)\n\(theirs.numbers)")
    }

    /// Lines from every character, with ruby that is narrower or wider than its text, or as wide, and what can't start a line after it.
    @Test(arguments: [("ab cd eh", "i"), ("abc", "wide ruby above"), ("ab cd eh", "ruby wider than it is")], [("", " gh ij"), ("x ", ", y")])
    func rubyBreaksAsCoreText(_ ruby: (String, String), _ around: (String, String)) throws {
        let font = CoreTextLine.font(Fixtures.inter, size: 20), native = NSMutableAttributedString()
        for (part, text) in [(around.0, nil), (ruby.0, ruby.1), (around.1, nil)] as [(String, String?)] {
            var attributes = [NSAttributedString.Key(kCTFontAttributeName as String): font as Any]
            if let text { attributes[.init(kCTRubyAnnotationAttributeName as String)] = CTRubyAnnotationCreateWithAttributes(.center, .auto, .before, text as CFString, [:] as CFDictionary) }
            native.append(NSAttributedString(string: part, attributes: attributes))
        }
        let theirs = CTTypesetterCreateWithAttributedString(native)
        let above = Self.line(ruby.1) { $0.font.size = 10 }
        let ours = Self.text((around.0, ruby.0, around.1)) { $0.ruby = Ruby(alignment: .center, texts: [.before: above]) }
        // Not at the very width of a part, which rounding could put on either side.
        for start in 0 ..< native.length {
            for width in stride(from: 0.37, to: 260, by: 3) {
                #expect(ours.lineBreak(from: start, width: width) - start == CTTypesetterSuggestLineBreak(theirs, start, width), "from \(start) at \(width)")
                #expect(ours.lineBreak(from: start, width: width, anywhere: true) - start == CTTypesetterSuggestClusterBreak(theirs, start, width),
                        "anywhere from \(start) at \(width)")
            }
        }
    }
#endif
}
#endif
