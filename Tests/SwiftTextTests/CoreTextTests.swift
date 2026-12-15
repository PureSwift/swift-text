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

    /// How far apart two positions may be at 100 points. Glyphs, fonts, string indexes and order
    /// must be equal.
    static let tolerance = 0.01

    static func shape(_ shapingCase: ShapingCase) -> ShapedLine {
        let style = TextStyle(font: Font(face: Fixtures.face(shapingCase.font), size: ShapingCase.size),
                              features: shapingCase.features.map { FontFeature($0.key, $0.value) })
        var runs = Fixtures.shaper.shape(StyledText(shapingCase.text, style: style))
        // Each case is in one direction, so a line of right-to-left runs is them reversed.
        if runs.contains(where: \.isRightToLeft) { runs.reverse() }
        let names = Dictionary(uniqueKeysWithValues: Fixtures.faces.map { ($0.value, $0.key) })
        var glyphs: [PlacedGlyph] = []
        var x = 0.0
        for run in runs {
            for (glyph, position) in zip(run.glyphs, run.positions) {
                glyphs.append(PlacedGlyph(font: names[run.font.face]!, id: glyph.id, stringIndex: glyph.stringIndex,
                                          x: x + position.x, y: position.y))
            }
            x += run.width
        }
        return ShapedLine(glyphs: glyphs, width: x)
    }

    static func compare(_ ours: ShapedLine, _ theirs: ShapedLine, _ shapingCase: ShapingCase,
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
        #expect(same, "\(shapingCase.text.debugDescription)\nours:\n\(describe(ours))\nCore Text's:\n\(describe(theirs))",
                sourceLocation: sourceLocation)
    }

    static let answers: [Answer] = {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: Fixtures.path("CoreTextAnswers", "json"))) else { return [] }
        return (try? JSONDecoder().decode([Answer].self, from: data)) ?? []
    }()

    @Test(arguments: ShapingCase.all)
    func matchesSavedAnswer(_ shapingCase: ShapingCase) throws {
        let answer = try #require(Self.answers.first { $0.shapingCase == shapingCase }, "No saved answer: save them again")
        Self.compare(Self.shape(shapingCase), answer.line, shapingCase)
    }

    #if canImport(CoreText)
    @Test(arguments: ShapingCase.all)
    func matchesCoreText(_ shapingCase: ShapingCase) {
        Self.compare(Self.shape(shapingCase), CoreTextLine.shape(shapingCase), shapingCase)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SWIFT_TEXT_SAVE_ANSWERS"] != nil))
    func savesAnswers() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        let answers = ShapingCase.all.map { Answer(shapingCase: $0, line: CoreTextLine.shape($0)) }
        let path = try #require(ProcessInfo.processInfo.environment["SWIFT_TEXT_SAVE_ANSWERS"])
        try encoder.encode(answers).write(to: URL(fileURLWithPath: path))
    }
    #endif
}
