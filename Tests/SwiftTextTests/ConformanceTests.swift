#if Shaping
import Foundation
import Testing
@testable import SwiftText

/// Unicode's own tests of its algorithms, run in full when `SWIFT_TEXT_UCD` is a directory that holds
/// them: they are 18 MB, too much to keep here.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SWIFT_TEXT_UCD"] != nil))
struct ConformanceTests {

    static func lines(_ file: String) throws -> [Substring] {
        let directory = try #require(ProcessInfo.processInfo.environment["SWIFT_TEXT_UCD"])
        let text = try String(contentsOf: URL(fileURLWithPath: directory).appendingPathComponent(file), encoding: .utf8)
        #expect(text.contains("-\(UnicodeTables.version).txt"), "\(file) is of another Unicode version than the tables")
        return text.split(separator: "\n").filter { !$0.hasPrefix("#") }
    }

    static func scalar(_ hex: Substring) -> Unicode.Scalar? {
        UInt32(hex, radix: 16).flatMap(Unicode.Scalar.init)
    }

    /// Levels as the files write them, and the visual order of the characters that aren't removed.
    static func resolve(_ classes: [BidiClass], _ brackets: [BidiAlgorithm.Bracket?], _ baseLevel: UInt8)
        -> (levels: [UInt8?], order: [Int]) {
        var levels = BidiAlgorithm.levels(of: classes, brackets: brackets, baseLevel: baseLevel)[...]
        BidiAlgorithm.resetWhitespace(in: &levels, classes: classes[...], baseLevel: baseLevel)
        let kept = classes.indices.filter { !classes[$0].isRemoved }
        return (classes.indices.map { classes[$0].isRemoved ? nil : levels[$0] },
                BidiAlgorithm.visualOrder(of: kept.map { levels[$0] }).map { kept[$0] })
    }

    static func levels(_ field: some StringProtocol) -> [UInt8?] {
        field.split(separator: " ").map { UInt8($0) }
    }

    @Test func bidiClasses() throws {
        let names = Dictionary(uniqueKeysWithValues: BidiClass.allCases.map { (Substring("\($0)"), $0) })
        var expected: [UInt8?] = [], order: [Int] = []
        var count = 0, failures: [String] = []
        for line in try Self.lines("BidiTest.txt") {
            if line.hasPrefix("@Levels:") {
                expected = Self.levels(line.dropFirst(8).trimmingCharacters(in: .whitespaces))
            } else if line.hasPrefix("@Reorder:") {
                order = line.dropFirst(9).split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
            } else if !line.hasPrefix("@") {
                let fields = line.split(separator: ";")
                let classes = fields[0].split(separator: " ").map { names[$0]! }
                let directions = Int(fields[1].trimmingCharacters(in: .whitespaces))!
                let brackets = [BidiAlgorithm.Bracket?](repeating: nil, count: classes.count)
                for (bit, base) in [BidiAlgorithm.baseLevel(of: classes) ?? 0, 0, 1].enumerated() where directions & 1 << bit != 0 {
                    count += 1
                    let result = Self.resolve(classes, brackets, base)
                    if result.levels != expected || result.order != order { failures.append("\(line) at \(base): \(result)") }
                }
            }
        }
        #expect(count > 700_000 && failures.isEmpty, "\(failures.count) of \(count): \(failures.prefix(5))")
    }

    @Test func bidiCharacters() throws {
        var count = 0, failures: [String] = []
        for line in try Self.lines("BidiCharacterTest.txt") {
            let fields = line.split(separator: ";", omittingEmptySubsequences: false)
            let scalars = fields[0].split(separator: " ").compactMap(Self.scalar)
            let classes = scalars.map(BidiClass.init)
            let base: UInt8 = fields[1] == "0" ? 0 : fields[1] == "1" ? 1 : BidiAlgorithm.baseLevel(of: classes) ?? 0
            let result = Self.resolve(classes, scalars.map(BidiAlgorithm.Bracket.init), base)
            count += 1
            if base != UInt8(fields[2]) || result.levels != Self.levels(fields[3])
                || result.order != fields[4].split(separator: " ").compactMap({ Int($0) }) {
                failures.append("\(line): \(base) \(result)")
            }
        }
        #expect(count > 90_000 && failures.isEmpty, "\(failures.count) of \(count): \(failures.prefix(5))")
    }

    @Test func lineBreaks() throws {
        var count = 0, failures: [String] = []
        for line in try Self.lines("LineBreakTest.txt") {
            let parts = line.prefix { $0 != "#" }.split(whereSeparator: \.isWhitespace)
            var string = String.UnicodeScalarView(), expected: Set<Int> = []
            for part in parts {
                if part == "÷" { expected.insert(String(string).utf16.count) } else if let scalar = Self.scalar(part) { string.append(scalar) }
            }
            let units = Array(String(string).utf16)
            let found = Set(LineBreaker.opportunities(in: units).enumerated().filter { $0.element != .prohibited }.map(\.offset))
            count += 1
            if found != expected { failures.append("\(line)") }
        }
        #expect(count > 19_000 && failures.isEmpty, "\(failures.count) of \(count):\n\(failures.prefix(12).joined(separator: "\n"))")
    }
}
#endif
