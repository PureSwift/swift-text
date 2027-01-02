#if Shaping && canImport(Darwin)
import Foundation
import Testing
@testable import SwiftText

@Suite struct LetterPairsTests {

    private struct Numbers: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state ^ state >> 29
        }
    }

    /// The first face of each of the system's font files, of those that are shaped by pairs, and the font of user interfaces as it is used.
    private static let faces: [FontFace] = {
        let folders = ["/System/Library/Fonts", "/System/Library/Fonts/Supplemental"]
        let files = folders.flatMap { folder in ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted().map { folder + "/" + $0 } }
        let used = [["wght": 700, "opsz": 17], ["wght": 590, "opsz": 20, "wdth": 90]].compactMap { try? FontFace(path: folders[0] + "/SFNS.ttf", variations: $0) }
        return (files.compactMap { try? FontFace(path: $0) } + used).filter { LetterPairs($0) != nil }
    }()

    private static func shaped(_ units: [UInt16], _ face: FontFace, _ range: Range<Int>) -> ShapedItem {
        TextShaper.shape(ShapingCache.Key(face: face, units: units, range: range, script: "Latn", isRightToLeft: false, language: nil, features: [], ranged: []))
    }

    private static func describe(_ item: ShapedItem) -> [String] {
        item.glyphs.map { "\($0.glyph) \($0.cluster) \($0.xAdvance) \($0.xOffset) \($0.yOffset) \($0.isUnsafeToBreak)" }
    }

    /// Texts put together from pairs seen in others are as HarfBuzz shapes them.
    @Test func asShaped() throws {
        var numbers = Numbers(state: 7), texts = 0
        // Letters that ligatures and kerning are often of are there more than once.
        let letters = Array((0x20 ..< 0x7F).map { UInt8($0) } + Array("fffiiilltTAVWYLor.,' 1/2".utf8)).map(UInt16.init)
        for face in Self.faces {
            var pairs = try #require(LetterPairs(face)), found = 0
            func text() -> [UInt16] { (0 ..< Int.random(in: 1 ... 9, using: &numbers)).map { _ in letters.randomElement(using: &numbers)! } }
            for _ in 0 ..< 1200 {
                let units = text()
                pairs.learn(Self.shaped(units, face, units.indices), units, units.indices, from: 0)
            }
            for _ in 0 ..< 500 {
                let units = text(), range = Int.random(in: 0 ..< units.count, using: &numbers) ..< units.count
                guard let known = pairs.shaped(units, range, from: 0) else { continue }
                found += 1
                let expected = Self.shaped(units, face, range)
                #expect(Self.describe(known) == Self.describe(expected), "\(face.tables.postScriptName ?? "") \(String(decoding: units, as: UTF16.self))")
            }
            texts += found
        }
        #expect(Self.faces.isEmpty || texts > Self.faces.count * 50, "\(texts) of \(Self.faces.count) fonts")
    }

    /// A ligature is never put together of its letters, and what is not a first letter isn't known.
    @Test func onlyWhatWasSeen() throws {
        guard let face = Self.faces.first(where: { $0.tables.postScriptName == "Helvetica" }) else { return }
        var pairs = try #require(LetterPairs(face))
        func learn(_ text: String) { pairs.learn(Self.shaped(Array(text.utf16), face, 0 ..< text.utf16.count), Array(text.utf16), 0 ..< text.utf16.count, from: 0) }
        func isKnown(_ text: String) -> Bool { pairs.shaped(Array(text.utf16), 0 ..< text.utf16.count, from: 0) != nil }
        #expect(!isKnown("on"))
        learn("on")
        #expect(isKnown("on") && isKnown("n") && !isKnown("o") && !isKnown("no"))
        learn("fi")
        #expect(!isKnown("fi"))
        learn("caf\u{E9}")
        #expect(!isKnown("caf\u{E9}") && !isKnown(""))
    }
}
#endif
