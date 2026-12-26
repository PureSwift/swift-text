#if Shaping
import Foundation
import Testing
@testable import SwiftText

@Suite struct NormalizationTests {

    /// Every character by itself, against Foundation's forms. Those of the newest versions of Unicode may not be known to both.
    @Test func characters() {
        for value in UInt32(0) ... 0x10FFFF {
            guard let scalar = Unicode.Scalar(value), let age = scalar.properties.age, age.major < 16 else { continue }
            let text = String(scalar)
            #expect(Normalization.decomposed([scalar]) == Array(text.decomposedStringWithCanonicalMapping.unicodeScalars), "U+\(String(value, radix: 16))")
            #expect(Normalization.composed([scalar]) == Array(text.precomposedStringWithCanonicalMapping.unicodeScalars), "U+\(String(value, radix: 16))")
        }
    }

    /// Letters with accents of the same class and of others, in any order, and the parts of Hangul.
    @Test func sequences() {
        let starts = ["a", "e", "o", "\u{1EA1}", "\u{1100}", "\u{AC00}", "\u{5D0}", "\u{915}", "\u{9C7}", "\u{304B}", "\u{301}", ""].map { Array($0.unicodeScalars) }
        let marks: [Unicode.Scalar] = ["\u{301}", "\u{302}", "\u{308}", "\u{323}", "\u{327}", "\u{31B}", "\u{34F}", "\u{345}", "\u{1161}", "\u{11A8}", "\u{5BC}", "\u{93C}", "\u{9BE}", "\u{3099}", "b"]
        for start in starts {
            for first in marks {
                for second in marks {
                    for third in marks {
                        let scalars = start + [first, second, third]
                        // Foundation on a Mac leaves the end of a syllable alone where the rest is one character already.
                        if scalars.starts(with: ["\u{AC00}", "\u{11A8}"]) { continue }
                        var text = ""
                        text.unicodeScalars.append(contentsOf: scalars)
                        #expect(Normalization.decomposed(scalars) == Array(text.decomposedStringWithCanonicalMapping.unicodeScalars), "\(scalars)")
                        #expect(Normalization.composed(scalars) == Array(text.precomposedStringWithCanonicalMapping.unicodeScalars), "\(scalars)")
                    }
                }
            }
        }
    }

    /// The syllable that the Unicode Standard has for a shorter one and the end of it.
    @Test func hangul() {
        #expect(Normalization.composed(["\u{AC00}", "\u{11A8}"]) == ["\u{AC01}"])
        #expect(Normalization.composed(["\u{1100}", "\u{1161}", "\u{11A8}"]) == ["\u{AC01}"])
        #expect(Normalization.decomposed(["\u{AC01}"]) == ["\u{1100}", "\u{1161}", "\u{11A8}"])
    }
}
#endif
