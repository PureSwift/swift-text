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

    /// Glyphs that go back in the text are runs of their own where a piece ends among them, as in Core Text.
    @Test func reorderedGlyphsAreOfTheirPiece() {
        func runs(_ parts: (String, String, String)) -> [String] {
            var end = 0
            let pieces = [parts.0, parts.1, parts.2].filter { !$0.isEmpty }.enumerated().map { number, part in
                end += part.utf16.count
                return AttributedText.Piece(end: end, attributes: Self.attributes { $0.font = Font(face: Fixtures.face(Fixtures.devanagari), size: 20); $0.baselineOffset = Double(number) })
            }
            let line = AttributedText(utf16: Array((parts.0 + parts.1 + parts.2).utf16), pieces: pieces, shaper: Fixtures.shaper).line()
            return line.runs.map { "\($0.range.lowerBound)+\($0.range.count) \($0.piece) " + $0.glyphs.map { String($0.stringIndex) }.joined(separator: ",") }
        }
        // The vowel i is drawn before its consonant.
        #expect(runs(("\u{939}\u{93F}", "", "")) == ["0+2 0 1,0"])
        #expect(runs(("\u{939}", "\u{93F}", "")) == ["1+1 1 1", "0+1 0 0"])
        #expect(runs(("\u{939}", "\u{93F}\u{939}", "")) == ["1+1 1 1", "0+1 0 0", "2+1 1 2"])
        #expect(runs(("\u{939}", "\u{939}", "\u{93F}")) == ["0+1 0 0", "2+1 2 2", "1+1 1 1"])
        #expect(runs(("\u{939}\u{93F}", "\u{939}", "")) == ["0+2 0 1,0", "2+1 1 2"])
    }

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

    /// Fonts that ask for less than nothing between lines: a line of them does too, its bounds don't, and a frame's lines are closer by
    /// just that.
    @Test func lessThanNothingBetweenLines() throws {
        var close = Self.font, closer = Self.font
        close.lineMetrics = LineMetrics(ascent: 18.2, descent: 5.3, leading: -1.25)
        closer.lineMetrics = LineMetrics(ascent: 18.2, descent: 5.3, leading: -2.5)
        let line = Self.line("one") { $0.font = close }
        #expect(line.metrics.leading == -1.25)
        let bounds = try #require(line.bounds())
        #expect(bounds.bottom == -5.3 && bounds.top == 18.2)
        // The most any of them asks for counts, and a font that asks for nothing makes that nothing.
        let two = AttributedText(utf16: Array("one two".utf16), pieces: [.init(end: 4, attributes: Self.attributes { $0.font = close }),
                                                                         .init(end: 7, attributes: Self.attributes { $0.font = closer })], shaper: Fixtures.shaper)
        #expect(two.line().metrics.leading == -1.25)
        let mixed = AttributedText(utf16: Array("one two".utf16), pieces: [.init(end: 4, attributes: Self.attributes { $0.font = close }),
                                                                           .init(end: 7, attributes: Self.attributes())], shaper: Fixtures.shaper)
        #expect(mixed.line().metrics.leading == Self.font.leading && Self.font.leading >= 0)

        let text = AttributedText("one two three four", attributes: Self.attributes { $0.font = close }, shaper: Fixtures.shaper)
        let frame = text.frame(in: FrameShape(width: Self.line("three four").width + 1, height: 200))
        #expect(frame.lines.count == 2)
        // The ascent and the descent are whole points, and what is between them is as it is.
        #expect(Self.isNear(frame.origins[0].y - frame.origins[1].y, 18 + 5 - 1.25))
    }

    /// A line is measured the same before its runs are made as after.
    @Test(arguments: ["one two", "a\u{5D0}b", "\u{65E5}\u{672C} ab", "", " ", "e\u{301}"])
    func measuresWithoutRuns(string: String) {
        let changes: [(inout Attributes) -> Void] = [{ _ in }, { $0.baselineOffset = 6 }, { $0.baselineOffset = -40 }, { $0.isVertical = true },
                                                     { $0.hasVerticalAdvances = true }, { $0.box = Box(width: 12, ascent: 30, descent: 4) }, { $0.font.lineMetrics = LineMetrics(ascent: 90, descent: 9, leading: 2) },
                                                     { $0.font.addedAscent = 3 }, { $0.tracking = 2 },
                                                     { $0.font.lineMetrics = LineMetrics(ascent: 18, descent: 5, leading: -1.25) }]
        for change in changes {
            let line = Self.line(string, change), token = Self.line("\u{2026}", change)
            let cut = string.isEmpty ? nil : line.truncated(width: line.width / 2, token: token)
            for line in [line, cut].compactMap({ $0 }) {
                let before = (line.metrics, line.spacedMetrics, line.bounds(), line.bounds(.withoutLeading))
                #expect(!line.runs.isEmpty || line.width == 0)
                #expect(before == (line.metrics, line.spacedMetrics, line.bounds(), line.bounds(.withoutLeading)), "\(string.debugDescription)")
            }
        }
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
        // A line that was made wider is cut as the one it was made from.
        let wider = try #require(line.justified(width: line.width + 10).truncated(width: 80, token: token))
        #expect(wider.width == cut.width && wider.runs.map(\.range) == cut.runs.map(\.range))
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
            #expect(zip(ours.numbers.dropFirst(12), theirs.numbers.dropFirst(12)).allSatisfy { abs($0 - $1) < 0.02 },
                    "\(string) \(matrix) \(String(describing: kerning)) carets\n\(ours.numbers.dropFirst(12))\n\(theirs.numbers.dropFirst(12))")
        }
    }

    /// Marks in vertical text follow their letters, or are around them, and a font for vertical text sets other text by its glyphs' heights.
    @Test(arguments: ["Helvetica", "HiraMinProN-W3", "STSongti-SC-Regular", "ArialUnicodeMS", "AppleSDGothicNeo-Regular"],
          ["x\u{301}", "\u{3042}\u{301}\u{3042}", "\u{4E00}\u{20DD}", "x\u{327}\u{301}a", "ab c"])
    func downwardsAsCoreText(_ name: String, _ string: String) throws {
        let font = CTFontCreateWithName(name as CFString, 100, nil)
        guard CTFontCopyPostScriptName(font) as String == name, let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL else { return }
        let face = try #require((0 ..< 40).lazy.compactMap { try? FontFace(path: url.path, index: $0) }.first { $0.tables.postScriptName == name })
        // What the font lacks is drawn in another, whose choice isn't tested here.
        guard string.unicodeScalars.allSatisfy({ face.glyph(for: $0) != nil }) else { return }
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontOrientationAttribute: CTFontOrientation.vertical.rawValue] as CFDictionary)
        let turned = CTFontCreateCopyWithAttributes(font, 100, nil, descriptor)
        // Text that isn't vertical has its accents where they would be beside turned letters, which isn't followed.
        let hasMarks = string.unicodeScalars.contains { $0.properties.generalCategory == .nonspacingMark || $0.properties.generalCategory == .enclosingMark }
        for isVertical in hasMarks ? [true] : [true, false] {
            let native = isVertical ? [kCTFontAttributeName: font, kCTVerticalFormsAttributeName: true] : [kCTFontAttributeName: turned] as [CFString: Any]
            let theirs = Self.measure(CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, string as CFString, native as CFDictionary)), 0)
            let ours = Self.measure(Self.line(string) {
                $0.font = Font(face: face, size: 100)
                ($0.isVertical, $0.hasVerticalAdvances) = (isVertical, !isVertical)
            }, 0)
            #expect(ours.glyphs.count == theirs.glyphs.count && zip(ours.glyphs, theirs.glyphs).allSatisfy {
                $0.id == $1.id && $0.index == $1.index && abs($0.x - $1.x) < 0.02 && abs($0.y - $1.y) < 0.02
            }, "\(isVertical)\n\(ours.glyphs)\n\(theirs.glyphs)")
            #expect(zip(ours.numbers.prefix(3), theirs.numbers).allSatisfy { abs($0 - $1) < 0.02 }, "\(isVertical) \(ours.numbers.prefix(3)) \(theirs.numbers.prefix(3))")
        }
    }

    /// Pieces with no text, at the start or after another, are as if they weren't given.
    @Test func piecesWithNoText() {
        let units = Array("AV To".utf16), plain = Self.attributes(), large = Self.attributes { $0.font = Font(face: Self.font.face, size: 30) }
        let whole = AttributedText(utf16: units, pieces: [.init(end: 2, attributes: plain), .init(end: 5, attributes: large)], shaper: Fixtures.shaper)
        let holed = AttributedText(utf16: units, pieces: [.init(end: 0, attributes: large), .init(end: 2, attributes: plain), .init(end: 2, attributes: large),
                                                          .init(end: 1, attributes: large), .init(end: 5, attributes: large)], shaper: Fixtures.shaper)
        #expect(holed.line().width == whole.line().width && holed.line().runs.count == whole.line().runs.count)
        #expect(holed.line().runs.map { $0.glyphs.map(\.id) } == whole.line().runs.map { $0.glyphs.map(\.id) })
    }

    /// A font's own tracking is after each character but an accent that is one by itself.
    @Test func noTrackingAfterLoneAccents() throws {
        let font = CTFontCreateWithName("Helvetica" as CFString, 20, nil)
        guard let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL,
              let face = (0 ..< 40).lazy.compactMap({ try? FontFace(path: url.path, index: $0) }).first(where: { $0.tables.postScriptName == "Helvetica" }) else { return }
        func width(_ string: String, _ tracking: Double) -> Double {
            var own = Font(face: face, size: 20)
            own.tracking = tracking
            return Self.line(string) { $0.font = own }.width
        }
        // One for the letter, none for the accent before it.
        for string in ["\u{301}b", "\u{323}b", "\u{20DD}b", "\u{308}\u{301}b", "\t\u{308}\u{301}b"] {
            #expect(abs(width(string, 2) - width(string, 0) - 2) < 0.001, "\(string.unicodeScalars.map { String($0.value, radix: 16) }) \(width(string, 2) - width(string, 0))")
        }
        // The caret after it is where the letter starts, as without tracking.
        for string in ["\u{301}b", "\u{323}b"] {
            var own = Font(face: face, size: 20)
            own.tracking = 2
            let tracked = Self.line(string) { $0.font = own }.caret(at: 1).primary
            own.tracking = 0
            #expect(abs(tracked - Self.line(string) { $0.font = own }.caret(at: 1).primary) < 0.001, "\(tracked)")
        }
        // An accent on a letter is of its character, which has it once.
        for string in ["x\u{301}b", "ab", "a\u{301}b"] {
            #expect(abs(width(string, 2) - width(string, 0) - 4) < 0.001, "\(string.unicodeScalars.map { String($0.value, radix: 16) }) \(width(string, 2) - width(string, 0))")
        }
    }

    /// The last caret is where the line ends in a font whose tracking HarfBuzz adds, though its text has none, and before any kerning.
    @Test(arguments: [12.0, 20, 40])
    func caretsWithTrackingAsCoreText(_ size: Double) throws {
        let font = CTFontCreateWithName("PingFangSC-Medium" as CFString, size, nil)
        guard let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL,
              let face = (0 ..< 40).lazy.compactMap({ try? FontFace(path: url.path, index: $0) }).first(where: { $0.tables.postScriptName == "PingFangSC-Medium" }) else { return }
        for string in ["\u{6F22}\u{3001}\u{6F22}", "nin", "nin  "] {
            for kerning in [nil, 0, 3, -1, -30] as [Double?] {
                var native = [kCTFontAttributeName: font] as [CFString: Any]
                native[kCTKernAttributeName] = kerning
                let theirs = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, string as CFString, native as CFDictionary))
                var own = Font(face: face, size: size)
                own.tracking = 0
                let ours = Self.line(string) { ($0.font, $0.kerning) = (own, kerning) }
                for index in 0 ... string.utf16.count {
                    let (place, other) = (ours.caret(at: index).primary, CTLineGetOffsetForStringIndex(theirs, index, nil))
                    #expect(abs(place - other) < 0.02, "\(string) \(String(describing: kerning)) \(index): \(place), not \(other)")
                }
            }
        }
    }

    /// Has all that Inter has no glyphs for in Inter, as far apart as it says.
    private struct Spaced: FontFallback {
        var tracking: Double
        func face(for character: Character, insteadOf face: FontFace, language: String?) -> FontFace? { Fixtures.face(Fixtures.inter) }
        func adjusted(_ font: Font) -> Font {
            var font = font
            font.tracking = tracking
            return font
        }
    }

    /// Dashes and quotes that another font draws have its tracking, which isn't known before that font is found.
    @Test func standInsHaveTheirTracking() {
        let font = Font(face: Fixtures.face(Fixtures.thai), size: 20)
        func runs(_ string: String, _ tracking: Double) -> [TextRun] {
            let text = AttributedText(string, attributes: AttributedText.Attributes(font: font), shaper: TextShaper(fallback: Spaced(tracking: tracking)))
            return text.line(0 ..< text.count).runs
        }
        for (string, count) in [("\u{E01}\u{2014}\u{E01}", 1), ("\u{201C}\u{2026}\u{201D}", 3), ("\u{2014}a\u{2014}", 2), ("\u{E01}a", 0)] {
            let widths = [0, 3].map { runs(string, $0).reduce(0) { $0 + $1.width } }
            #expect(abs(widths[1] - widths[0] - 3 * Double(count)) < 0.001, "\(string): \(widths)")
        }
    }

    /// A caret of vertical text is after all that its glyph goes down, in a font whose tracking HarfBuzz adds to text that goes
    /// across, and in one whose letters lie on their side.
    @Test(arguments: ["PingFangSC-Medium", "HiraginoSans-W3"], [12.0, 20])
    func verticalCaretsAsCoreText(_ name: String, _ size: Double) throws {
        let font = CTFontCreateWithName(name as CFString, size, nil)
        guard CTFontCopyPostScriptName(font) as String == name, let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL,
              let face = (0 ..< 40).lazy.compactMap({ try? FontFace(path: url.path, index: $0) }).first(where: { $0.tables.postScriptName == name }) else { return }
        for string in ["\u{6F22}", "\u{6F22}\u{6F22}a", "a\u{3042}\u{6F22}"] {
            let native = [kCTFontAttributeName: font, kCTVerticalFormsAttributeName: true] as [CFString: Any]
            let theirs = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, string as CFString, native as CFDictionary))
            var own = Font(face: face, size: size)
            own.tracking = 0
            let ours = Self.line(string) { ($0.font, $0.isVertical) = (own, true) }
            for index in 0 ... string.utf16.count {
                let (place, other) = (ours.caret(at: index).primary, CTLineGetOffsetForStringIndex(theirs, index, nil))
                #expect(abs(place - other) < 0.02, "\(string) \(index): \(place), not \(other)")
            }
        }
    }

    /// Letters of several scripts are one run in some fonts, and one for each script in others.
    @Test(arguments: ["ArialMT", "TimesNewRomanPSMT", "CourierNewPSMT", "Georgia", "PTSans-Regular", "Tahoma", "STIXTwoText", "PTMono-Regular", "ArialUnicodeMS"])
    func scriptsAsCoreText(_ name: String) throws {
        let font = CTFontCreateWithName(name as CFString, 20, nil)
        guard CTFontCopyPostScriptName(font) as String == name, let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL else { return }
        let face = try #require((0 ..< 40).lazy.compactMap { try? FontFace(path: url.path, index: $0) }.first { $0.tables.postScriptName == name })
        for string in ["ab \u{431}\u{432} cd", "a1\u{431}2c", "1\u{431}a", " \u{431}, a.", "(\u{431}) a", "\u{3B1}b \u{431}", "\u{5D0}\u{5D1}a \u{5D1}",
                       "\u{3042}\u{30A2}\u{6F22}\u{30FC}\u{3005}\u{30A2}"] where string.unicodeScalars.allSatisfy({ face.glyph(for: $0) != nil }) {
            let native = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, string as CFString, [kCTFontAttributeName: font] as CFDictionary))
            let theirs = (CTLineGetGlyphRuns(native) as! [CTRun]).map { CTRunGetStringRange($0) }.map { $0.location ..< $0.location + $0.length }
            #expect(Self.line(string) { $0.font = Font(face: face, size: 20) }.runs.map(\.range) == theirs, "\(string)")
        }
    }

    /// Vertical text is kerned by what a font has for it, and has room by its features for it, not by those for text across.
    @Test(arguments: ["HiraMinProN-W3", "HiraginoSans-W3", "STSongti-SC-Regular"],
          [nil, ("vpal", 1), ("vhal", 1), ("palt", 1), ("halt", 1), ("vert", 0)] as [(String, Int)?])
    func featuresDownwardsAsCoreText(_ name: String, _ feature: (String, Int)?) throws {
        var font = CTFontCreateWithName(name as CFString, 100, nil)
        guard CTFontCopyPostScriptName(font) as String == name, let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL else { return }
        let face = try #require((0 ..< 40).lazy.compactMap { try? FontFace(path: url.path, index: $0) }.first { $0.tables.postScriptName == name })
        // Those that take room from glyphs are as observed on macOS 27.0.1. On 26 they go by other rules, both across and down.
        if let feature, feature.0 != "vert", ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 27 { return }
        // Features that a font lacks change nothing.
        if let feature, face.tables.layoutFeatures[feature.0] == nil { return }
        if let feature {
            let setting = [kCTFontOpenTypeFeatureTag: feature.0, kCTFontOpenTypeFeatureValue: feature.1] as [CFString: Any]
            font = CTFontCreateCopyWithAttributes(font, 100, nil, CTFontDescriptorCreateWithAttributes([kCTFontFeatureSettingsAttribute: [setting]] as CFDictionary))
        }
        for string in ["AVAV", "\u{3057}\u{3066}\u{300C}\u{3042}\u{300D}", "\u{3001}\u{3002}\u{300C}"] {
            for isVertical in [true, false] {
                for kerning in [nil, 0, 5] as [Double?] {
                    var native = [kCTFontAttributeName: font, kCTVerticalFormsAttributeName: isVertical] as [CFString: Any]
                    native[kCTKernAttributeName] = kerning
                    let theirs = Self.measure(CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, string as CFString, native as CFDictionary)), 0)
                    let ours = Self.measure(Self.line(string) {
                        $0.font = Font(face: face, size: 100)
                        ($0.isVertical, $0.kerning) = (isVertical, kerning)
                        if let feature { $0.features = [FontFeature(feature.0, feature.1)] }
                    }, 0)
                    #expect(ours.glyphs.count == theirs.glyphs.count && zip(ours.glyphs, theirs.glyphs).allSatisfy {
                        $0.id == $1.id && $0.index == $1.index && abs($0.x - $1.x) < 0.02 && abs($0.y - $1.y) < 0.02
                    }, "\(string) \(isVertical) \(String(describing: kerning))\n\(ours.glyphs)\n\(theirs.glyphs)")
                }
            }
        }
    }

    /// A line that is cut between two kerned letters has all of their kerning at its end, but its caret there is where it would be without.
    /// What a token stands for has its carets at the token's glyphs, or at the line's start.
    @Test(arguments: ["Helvetica", "Times-Roman", "Arial"], ["AVATo", "To A V. Yo"])
    func cutLinesAsCoreText(_ name: String, _ string: String) throws {
        let font = CTFontCreateWithName(name as CFString, 20, nil), count = string.utf16.count
        guard CTFontCopyPostScriptName(font) as String == name || CTFontCopyFamilyName(font) as String == name,
              let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL else { return }
        let postScriptName = CTFontCopyPostScriptName(font) as String
        let face = try #require((0 ..< 40).lazy.compactMap { try? FontFace(path: url.path, index: $0) }.first { $0.tables.postScriptName == postScriptName })
        func native(_ string: String) -> CFAttributedString {
            CFAttributedStringCreate(nil, string as CFString, [kCTFontAttributeName: font] as CFDictionary)
        }
        func compare(_ ours: TextLine, _ theirs: CTLine, _ indices: ClosedRange<Int>, _ comment: String) {
            #expect(abs(ours.width - CTLineGetTypographicBounds(theirs, nil, nil, nil)) < 0.02, "\(comment)")
            let places = indices.map { ours.caret(at: $0).primary }, expected = indices.map { CTLineGetOffsetForStringIndex(theirs, $0, nil) }
            #expect(zip(places, expected).allSatisfy { abs($0 - $1) < 0.02 }, "\(comment)\n\(places)\n\(expected)")
        }
        let typesetter = CTTypesetterCreateWithAttributedString(native(string))
        let text = AttributedText(string, attributes: Self.attributes { $0.font = Font(face: face, size: 20) }, shaper: Fixtures.shaper)
        for start in 0 ..< count {
            for end in start + 1 ... count {
                compare(text.line(start ..< end), CTTypesetterCreateLine(typesetter, CFRange(location: start, length: end - start)), start ... end, "\(start) \(end)")
            }
        }
        for sign in ["\u{2026}", "xyz"] {
            let token = Self.line(sign) { $0.font = Font(face: face, size: 20) }
            let whole = CTLineCreateWithAttributedString(native(string)), theirToken = CTLineCreateWithAttributedString(native(sign))
            for (type, truncation) in [(CTLineTruncationType.start, Typesetter.Truncation.start), (.end, .end), (.middle, .middle)] {
                for width in stride(from: 31.0, to: 90, by: 7) {
                    let ours = text.line(0 ..< count).truncated(width: width, at: truncation, token: token)
                    guard let theirs = CTLineCreateTruncatedLine(whole, width, type, theirToken), let ours else { continue }
                    compare(ours, theirs, 0 ... count, "\(sign) \(truncation) \(width)")
                }
            }
        }
    }

    /// Spaces before a token make its line's text end sooner, and those at the line's end are of no run.
    @Test(arguments: ["ab cd ef gh", "abc   def   ghi", "ab cd  "], ["a", "xyz"])
    func tokensBesideSpacesAsCoreText(_ string: String, _ sign: String) {
        let font = CoreTextLine.font(Fixtures.inter, size: 20), count = string.utf16.count
        func native(_ string: String) -> CTLine {
            CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, string as CFString, [kCTFontAttributeName: font] as CFDictionary))
        }
        func line(_ string: String) -> TextLine { Self.line(string) { $0.font = Self.font } }
        for (type, truncation) in [(CTLineTruncationType.start, Typesetter.Truncation.start), (.end, .end), (.middle, .middle)] {
            for width in stride(from: 31.0, to: 110, by: 7) {
                guard let theirs = CTLineCreateTruncatedLine(native(string), width, type, native(sign)),
                      let ours = line(string).truncated(width: width, at: truncation, token: line(sign)) else { continue }
                let range = CTLineGetStringRange(theirs)
                #expect(ours.range == range.location ..< range.location + range.length, "\(truncation) \(width)")
                let runs = (CTLineGetGlyphRuns(theirs) as! [CTRun]).map { CTRunGetStringRange($0) }
                #expect(ours.runs.map(\.range) == runs.map { $0.location ..< $0.location + $0.length }, "\(truncation) \(width)")
                let places = (0 ... count).map { ours.caret(at: $0).primary }, expected = (0 ... count).map { CTLineGetOffsetForStringIndex(theirs, $0, nil) }
                // Core Text has one caret more after a token of several letters in the middle of a line that ends in spaces.
                let isKnown = truncation == .middle && string.hasSuffix(" ") && sign.count > 1
                #expect(isKnown || zip(places, expected).allSatisfy { abs($0 - $1) < 0.02 }, "\(truncation) \(width)\n\(places)\n\(expected)")
                for x in stride(from: 0.0, to: width, by: 5) {
                    #expect(ours.index(at: x) == CTLineGetStringIndexForPosition(theirs, CGPoint(x: x, y: 0)), "\(truncation) \(width) \(x)")
                }
            }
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
