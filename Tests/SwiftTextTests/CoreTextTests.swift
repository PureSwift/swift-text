#if Shaping
import Foundation
import Testing
@testable import SwiftText

/// Compares shaping with Core Text's: live on a Mac, and everywhere with the answers saved in
/// `Resources/CoreTextAnswers.json`, which a Mac writes when `SWIFT_TEXT_SAVE_ANSWERS` is a path.
@Suite struct CoreTextTests {

    struct Answer: Codable, Sendable {
        var shapingCase: ShapingCase
        var line: ShapedLine
    }

    struct LineAnswer: Codable, Sendable {
        var lineCase: LineCase
        var layout: LaidOutText
    }

    struct BreakAnswer: Codable, Sendable {
        var breakCase: BreakCase
        var breaks: [Int]
    }

    struct SettingAnswer: Codable, Sendable {
        var settingCase: SettingCase
        var setting: SetText
    }

    struct FrameAnswer: Codable, Sendable {
        var frameCase: FrameCase
        var frame: SetFrame
    }

    struct Answers: Codable, Sendable {
        var shaping: [Answer] = []
        var lines: [LineAnswer] = []
        var breaks: [BreakAnswer] = []
        var settings: [SettingAnswer] = []
        var frames: [FrameAnswer] = []
    }

    /// How far apart two positions may be at 100 points. Glyphs, fonts, string indexes and order
    /// must be equal.
    static let tolerance = 0.01

    /// Core Text puts a caret inside a ligature at a whole font unit, which is up to half a unit away.
    static let caretTolerance = 0.051

    static func shape(_ shapingCase: ShapingCase) -> ShapedLine {
        let style = TextStyle(font: Font(face: Fixtures.face(shapingCase.font), size: ShapingCase.size),
                              features: shapingCase.features.map { FontFeature($0.key, $0.value) })
        let text = StyledText(shapingCase.text, style: style)
        return describe(Typesetter(text, shaper: Fixtures.shaper).line(text.units.indices))
    }

    static func describe(_ line: Line) -> ShapedLine {
        let names = Dictionary(uniqueKeysWithValues: Fixtures.faces.map { ($0.value, $0.key) })
        var glyphs: [PlacedGlyph] = []
        for placed in line.runs {
            for (glyph, position) in zip(placed.run.glyphs, placed.run.positions) {
                glyphs.append(PlacedGlyph(font: names[placed.run.font.face]!, id: glyph.id, stringIndex: glyph.stringIndex,
                                          x: placed.x + position.x, y: position.y))
            }
        }
        return ShapedLine(glyphs: glyphs, width: line.width)
    }

    static func compare(_ ours: ShapedLine, _ theirs: ShapedLine, _ text: String,
                        sourceLocation: SourceLocation = #_sourceLocation) {
        func describe(_ line: ShapedLine) -> String {
            line.glyphs.map { "\($0.font.prefix(14)) g\($0.id) i\($0.stringIndex) (\($0.x), \($0.y))" }
                .joined(separator: "\n") + "\nwidth \(line.width)"
        }
        let same = ours.glyphs.count == theirs.glyphs.count
            && abs(ours.width - theirs.width) <= tolerance
            && zip(ours.glyphs, theirs.glyphs).allSatisfy {
                $0.font == $1.font && $0.id == $1.id && $0.stringIndex == $1.stringIndex
                    && abs($0.x - $1.x) <= tolerance && abs($0.y - $1.y) <= tolerance
            }
        #expect(same, "\(text.debugDescription)\nours:\n\(describe(ours))\nCore Text's:\n\(describe(theirs))",
                sourceLocation: sourceLocation)
    }

    static func layOut(_ lineCase: LineCase) -> LaidOutText {
        let text = StyledText(lineCase.text, style: TextStyle(font: Font(face: Fixtures.face(lineCase.font), size: ShapingCase.size)))
        let typesetter = Typesetter(text, direction: lineCase.direction.direction, shaper: Fixtures.shaper)
        let count = text.units.count
        func breaks(_ width: Double, _ next: (Int, Double) -> Int) -> [Int] {
            var ends: [Int] = []
            while (ends.last ?? 0) < count { ends.append(next(ends.last ?? 0, width)) }
            return ends
        }
        let line = typesetter.line(0 ..< count)
        let lineBreaks = LineCase.widths.map { breaks($0) { typesetter.lineBreak(from: $0, width: $1) } }
        return LaidOutText(
            line: describe(line),
            trailingWhitespaceWidth: line.trailingWhitespaceWidth,
            carets: (0 ... count).map { line.caret(at: $0).primary },
            secondaryCarets: (0 ... count).map { line.caret(at: $0).secondary },
            clicks: stride(from: 1, to: line.width, by: LineCase.step).map(line.index),
            breaks: lineBreaks,
            clusterBreaks: LineCase.widths.map { breaks($0) { typesetter.clusterBreak(from: $0, width: $1) } },
            lines: lineCase.lineRanges(lineBreaks).map { describe(typesetter.line($0)) }
        )
    }

    static func compare(_ ours: LaidOutText, _ theirs: LaidOutText, _ lineCase: LineCase) {
        compare(ours.line, theirs.line, lineCase.text)
        #expect(abs(ours.trailingWhitespaceWidth - theirs.trailingWhitespaceWidth) <= tolerance)
        let text = lineCase.text.debugDescription
        if !lineCase.skipped.contains(.carets) {
            let starts = lineCase.text.indices.map { $0.utf16Offset(in: lineCase.text) } + [lineCase.text.utf16.count]
            for index in starts {
                #expect(abs(ours.carets[index] - theirs.carets[index]) <= caretTolerance, "caret \(index) of \(text)")
                #expect(abs(ours.secondaryCarets[index] - theirs.secondaryCarets[index]) <= caretTolerance,
                        "second caret \(index) of \(text)")
            }
        }
        if !lineCase.skipped.contains(.clicks) { #expect(ours.clicks == theirs.clicks, "\(text)") }
        for (index, width) in LineCase.widths.enumerated() {
            if lineCase.comparesBreaks(at: width) {
                #expect(ours.breaks[index] == theirs.breaks[index], "\(text) at \(width)")
            }
            if !lineCase.skipped.contains(.clusterBreaks) {
                #expect(ours.clusterBreaks[index] == theirs.clusterBreaks[index], "\(text) at \(width), clusters")
            }
        }
        // If not, their breaks differ, which is already reported.
        if lineCase.lineRanges(ours.breaks) == lineCase.lineRanges(theirs.breaks) {
            for (ours, theirs) in zip(ours.lines, theirs.lines) { compare(ours, theirs, "a line of " + lineCase.text) }
        }
    }

    static func set(_ settingCase: SettingCase) -> SetText {
        let font = Font(face: Fixtures.face(settingCase.font), size: ShapingCase.size)
        var style = TextStyle(font: font)
        style.kerning = settingCase.kerning
        if let stops = settingCase.stops {
            style.tabs = TabStops(stops.map { stop in
                let alignment: TabStop.Alignment = switch stop.alignment {
                case .start: .start
                case .center: .center
                case .end: .end
                }
                return TabStop(at: stop.position, alignment: alignment, terminators: Set(stop.terminators.unicodeScalars))
            }, interval: settingCase.interval ?? 0)
        }
        var text = StyledText(settingCase.text, style: style)
        if let box = settingCase.boxed {
            style.box = Box(width: SettingCase.box.width, ascent: SettingCase.box.ascent, descent: SettingCase.box.descent)
            text.setStyle(style, in: box)
        }
        let typesetter = Typesetter(text, level: settingCase.level.map(UInt8.init), shaper: Fixtures.shaper)
        let token = Typesetter(StyledText(SettingCase.token, style: TextStyle(font: font)), shaper: Fixtures.shaper).line(0 ..< SettingCase.token.utf16.count)
        let range = text.units.indices
        let line = typesetter.line(range, offset: settingCase.offset)
        return SetText(
            line: describe(line).withoutGlyphs(in: settingCase.boxed),
            ascent: line.ascent, descent: line.descent, trailingWhitespaceWidth: line.trailingWhitespaceWidth,
            carets: line.caretEdges.map { SetText.Caret(x: $0.x, index: $0.index, isLeading: $0.isLeading) },
            breaks: SettingCase.widths.map { width in
                var ends: [Int] = []
                while (ends.last ?? 0) < range.count {
                    ends.append(typesetter.lineBreak(from: ends.last ?? 0, width: width, offset: settingCase.offset))
                }
                return ends
            },
            truncated: settingCase.truncated.map { truncated in
                let truncation: Typesetter.Truncation = switch truncated.at {
                case .start: .start
                case .middle: .middle
                case .end: .end
                }
                return typesetter.truncatedLine(range, width: truncated.width, at: truncation, token: token).map(describe)
            },
            justified: settingCase.justified.map { describe(typesetter.justifiedLine(range, width: $0.width, factor: $0.factor)) }
        )
    }

    static func compare(_ ours: SetText, _ theirs: SetText, _ settingCase: SettingCase) {
        let text = settingCase.text
        compare(ours.line, theirs.line, text)
        for (name, ours, theirs) in [("ascent", ours.ascent, theirs.ascent), ("descent", ours.descent, theirs.descent),
                                     ("trailing space", ours.trailingWhitespaceWidth, theirs.trailingWhitespaceWidth)] {
            #expect(abs(ours - theirs) <= tolerance, "\(name) of \(text.debugDescription)")
        }
        if settingCase.comparesCarets {
            let same = ours.carets.count == theirs.carets.count && zip(ours.carets, theirs.carets).allSatisfy {
                abs($0.x - $1.x) <= caretTolerance && $0.index == $1.index && $0.isLeading == $1.isLeading
            }
            #expect(same, "carets of \(text.debugDescription)\nours: \(ours.carets)\nCore Text's: \(theirs.carets)")
        }
        #expect(ours.breaks == theirs.breaks, "\(text.debugDescription)")
        for (index, truncated) in settingCase.truncated.enumerated() {
            let name = "\(text), cut at the \(truncated.at) to \(truncated.width)"
            if let ours = ours.truncated[index], let theirs = theirs.truncated[index] {
                compare(ours, theirs, name)
            } else {
                #expect((ours.truncated[index] == nil) == (theirs.truncated[index] == nil), "\(name)")
            }
        }
        for (index, justified) in settingCase.justified.enumerated() {
            compare(ours.justified[index], theirs.justified[index], "\(text), justified to \(justified.width)")
        }
    }

    static func breaks(_ breakCase: BreakCase) -> [Int] {
        let units = Array(breakCase.text.utf16)
        return LineBreaker.opportunities(in: units).enumerated().filter { $0.element != .prohibited && $0.offset < units.count }.map(\.offset)
    }

    static func mark(_ text: String, _ breaks: [Int]) -> String {
        var marked = "", index = 0
        for character in text {
            if breaks.contains(index) { marked += "÷" }
            marked.append(character)
            index += character.utf16.count
        }
        return marked
    }

    static let answers: Answers = {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: Fixtures.path("CoreTextAnswers", "json"))) else { return Answers() }
        return (try? JSONDecoder().decode(Answers.self, from: data)) ?? Answers()
    }()

    @Test(arguments: ShapingCase.all)
    func matchesSavedAnswer(_ shapingCase: ShapingCase) throws {
        let answer = try #require(Self.answers.shaping.first { $0.shapingCase == shapingCase }, "No saved answer: save them again")
        Self.compare(Self.shape(shapingCase), answer.line, shapingCase.text)
    }

    @Test(arguments: LineCase.all)
    func matchesSavedLines(_ lineCase: LineCase) throws {
        let answer = try #require(Self.answers.lines.first { $0.lineCase == lineCase }, "No saved answer: save them again")
        Self.compare(Self.layOut(lineCase), answer.layout, lineCase)
    }

    @Test(arguments: BreakCase.all)
    func matchesSavedBreaks(_ breakCase: BreakCase) throws {
        let answer = try #require(Self.answers.breaks.first { $0.breakCase == breakCase }, "No saved answer: save them again")
        #expect(Self.mark(breakCase.text, Self.breaks(breakCase)) == Self.mark(breakCase.text, answer.breaks))
    }

    @Test(arguments: SettingCase.all)
    func matchesSavedSettings(_ settingCase: SettingCase) throws {
        let answer = try #require(Self.answers.settings.first { $0.settingCase == settingCase }, "No saved answer: save them again")
        Self.compare(Self.set(settingCase), answer.setting, settingCase)
    }

    #if canImport(CoreText)
    @Test(arguments: SettingCase.all)
    func matchesCoreTextSettings(_ settingCase: SettingCase) {
        // Arabic letters that are moved apart are joined as observed on macOS 27.0.1. On 26 they aren't; the saved answers are of 27.
        if settingCase.font == Fixtures.arabic, settingCase.kerning != nil, ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 27 { return }
        Self.compare(Self.set(settingCase), CoreTextLine.set(settingCase), settingCase)
    }

    @Test(arguments: LineCase.all)
    func matchesCoreTextLines(_ lineCase: LineCase) {
        Self.compare(Self.layOut(lineCase), CoreTextLine.layOut(lineCase), lineCase)
    }

    @Test(arguments: BreakCase.all)
    func matchesCoreTextBreaks(_ breakCase: BreakCase) {
        #expect(Self.mark(breakCase.text, Self.breaks(breakCase)) == Self.mark(breakCase.text, CoreTextLine.breaks(breakCase.text)))
    }

    @Test(arguments: ShapingCase.all)
    func matchesCoreText(_ shapingCase: ShapingCase) {
        Self.compare(Self.shape(shapingCase), CoreTextLine.shape(shapingCase), shapingCase.text)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SWIFT_TEXT_SAVE_ANSWERS"] != nil))
    func savesAnswers() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        let answers = Answers(
            shaping: ShapingCase.all.map { Answer(shapingCase: $0, line: CoreTextLine.shape($0)) },
            lines: LineCase.all.map { LineAnswer(lineCase: $0, layout: CoreTextLine.layOut($0)) },
            breaks: BreakCase.all.map { BreakAnswer(breakCase: $0, breaks: CoreTextLine.breaks($0.text)) },
            settings: SettingCase.all.map { SettingAnswer(settingCase: $0, setting: CoreTextLine.set($0)) },
            frames: FrameCase.all.map { FrameAnswer(frameCase: $0, frame: CoreTextLine.set($0)) }
        )
        let path = try #require(ProcessInfo.processInfo.environment["SWIFT_TEXT_SAVE_ANSWERS"])
        try encoder.encode(answers).write(to: URL(fileURLWithPath: path))
    }
    #endif
}
#endif
