#if Shaping
import Foundation
import Testing
@testable import SwiftTextFont
import SwiftText

@Suite struct SfntFontTests {

    static let path = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("SwiftTextTests/Resources/Inter-Regular-Shaping.ttf").path

    let font: SfntFont
    let reference: SwiftText.FontFace

    init() throws {
        font = try SfntFont(bytes: [UInt8](try Data(contentsOf: URL(fileURLWithPath: Self.path))))
        reference = try SwiftText.FontFace(path: Self.path)
    }

    @Test func readsNames() {
        #expect(font.familyName == "Inter" && font.fullName?.hasPrefix("Inter") == true)
        #expect(font.postScriptName?.hasPrefix("Inter") == true && font.name(id: 9999) == nil)
    }

    @Test func readsMetrics() {
        #expect(font.unitsPerEm == reference.unitsPerEm)
        #expect(font.ascent == reference.ascent)
        #expect(font.glyphCount > 100 && !font.hasCubicOutlines)
    }

    @Test func mapsCharactersLikeFreeType() {
        for value in UInt32(0x20) ... 0x24F {
            let scalar = Unicode.Scalar(value)!
            #expect(font.glyph(for: scalar) == UInt16(reference.glyph(for: scalar) ?? 0), "\(scalar)")
        }
        #expect(font.glyph(for: "\u{4E00}") == 0)
    }

    @Test func measuresLikeFreeType() throws {
        let scaled = SwiftText.Font(face: reference, size: Double(reference.unitsPerEm))
        for scalar in "AaWgi .,@" .unicodeScalars {
            let glyph = font.glyph(for: scalar)
            let advance = try #require(font.advance(of: glyph))
            #expect(Double(advance) == scaled.advance(of: UInt32(glyph)))
        }
        #expect(font.advance(of: UInt16(font.glyphCount)) == nil)
    }

    @Test func outlinesMatchFreeType() throws {
        let scaled = SwiftText.Font(face: reference, size: Double(reference.unitsPerEm))
        for scalar in "AaWgi@&%Q".unicodeScalars {
            let glyph = font.glyph(for: scalar)
            let outline = try #require(try font.outline(of: glyph))
            let expected = try #require(scaled.outline(of: UInt32(glyph)))
            // Same contours and the same curve points; FreeType may start a contour elsewhere.
            #expect(outline.elements.filter { $0 == .close }.count == expected.filter { $0 == .close }.count, "\(scalar)")
            // FreeType closes a contour with a line to its start, and rounds the midpoints between
            // control points to 1/64 unit.
            let mine = Self.points(outline), theirs = Self.points(expected)
            #expect(mine.count == theirs.count, "\(scalar)")
            #expect(mine.allSatisfy { m in theirs.contains { abs($0.0 - m.0) <= 1 && abs($0.1 - m.1) <= 1 } }, "\(scalar)")
        }
        #expect(try font.outline(of: font.glyph(for: " "))?.isEmpty == true)
    }

    @Test func rejectsBadFiles() {
        #expect(throws: SfntError.notAFont) { try SfntFont(bytes: [UInt8](repeating: 0, count: 64)) }
        #expect(throws: SfntError.notAFont) { try SfntFont(bytes: []) }
        #expect(throws: SfntError.noSuchFace) { try SfntFont(bytes: [UInt8](try Data(contentsOf: URL(fileURLWithPath: Self.path))), index: 1) }
        #expect(throws: (any Error).self) {
            let bytes = try [UInt8](Data(contentsOf: URL(fileURLWithPath: Self.path)))
            _ = try SfntFont(bytes: Array(bytes.prefix(200)))
        }
    }

    private static func points(_ outline: GlyphOutline) -> [(Double, Double)] {
        outline.elements.flatMap { (element) -> [GlyphOutline.Point] in
            switch element {
            case .move(let p), .line(let p): [p]
            case .quadCurve(let p, let c): [p, c]
            case .curve(let p, let c1, let c2): [p, c1, c2]
            case .close: []
            }
        }.map { ($0.x, $0.y) }.unique()
    }

    private static func points(_ elements: [PathElement]) -> [(Double, Double)] {
        elements.flatMap { (element) -> [SwiftText.Point] in
            switch element {
            case .move(let p), .line(let p): [p]
            case .quadCurve(let p, let c): [p, c]
            case .curve(let p, let c1, let c2): [p, c1, c2]
            case .close: []
            }
        }.map { ($0.x, $0.y) }.unique()
    }
}

private extension Array where Element == (Double, Double) {

    func unique() -> [(Double, Double)] {
        var result: [(Double, Double)] = []
        for p in self where !result.contains(where: { $0.0 == p.0 && $0.1 == p.1 }) { result.append(p) }
        return result
    }
}

/// The same checks on an OpenType font with cubic outlines, if the system has one.
@Suite struct CubicOutlineTests {

    static let path = "/System/Library/Fonts/Supplemental/STIXGeneral.otf"

    @Test func outlinesMatchFreeType() throws {
        guard FileManager.default.fileExists(atPath: Self.path) else { return }
        let font = try SfntFont(bytes: [UInt8](try Data(contentsOf: URL(fileURLWithPath: Self.path))))
        let reference = try SwiftText.FontFace(path: Self.path)
        #expect(font.hasCubicOutlines && font.unitsPerEm == reference.unitsPerEm)
        let scaled = SwiftText.Font(face: reference, size: Double(reference.unitsPerEm))
        for scalar in "AaWgi@&%Q8ß".unicodeScalars {
            let glyph = font.glyph(for: scalar)
            #expect(glyph == UInt16(reference.glyph(for: scalar) ?? 0), "\(scalar)")
            let outline = try #require(try font.outline(of: glyph))
            let expected = try #require(scaled.outline(of: UInt32(glyph)))
            #expect(!outline.isEmpty && outline.elements.filter { $0 == .close }.count
                == expected.filter { $0 == .close }.count, "\(scalar)")
            func ends(_ elements: [GlyphOutline.Element]) -> [(Double, Double)] {
                elements.compactMap { if case .curve(let p, _, _) = $0 { (p.x, p.y) } else { nil } }
            }
            let mine = ends(outline.elements)
            let theirs: [(Double, Double)] = expected.compactMap { if case .curve(let p, _, _) = $0 { (p.x, p.y) } else { nil } }
            #expect(mine.count == theirs.count, "\(scalar)")
            #expect(mine.allSatisfy { m in theirs.contains { abs($0.0 - m.0) <= 1 && abs($0.1 - m.1) <= 1 } }, "\(scalar)")
        }
    }
}
#endif
