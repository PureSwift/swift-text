#if Shaping

/// Goes through the scalars of a text, each with where it starts. A surrogate without its other half is U+FFFD, as in a string.
@inline(__always)
func forEachScalar(in units: [UInt16], _ body: (Int, Unicode.Scalar) -> Void) {
    var index = 0
    while index < units.count {
        if let scalar = Unicode.Scalar(units[index]) {
            body(index, scalar)
            index += 1
        } else if UTF16.isLeadSurrogate(units[index]), index + 1 < units.count, UTF16.isTrailSurrogate(units[index + 1]) {
            body(index, UTF16.decode(UTF16.EncodedScalar([units[index], units[index + 1]])))
            index += 2
        } else {
            body(index, "\u{FFFD}")
            index += 1
        }
    }
}

/// Goes through the user-perceived characters of part of a text.
///
/// Letters below U+0300 next to one another are each a character, but for a carriage return and line feed: nothing
/// that Unicode's annex 29 joins to its neighbors is below that. Only the rest is looked at as a string.
///
/// - Parameter body: Is given where a character is, its scalar if it has only one, and a way to make it.
@inline(__always)
func forEachCharacter(in units: [UInt16], _ range: Range<Int>, _ body: (Range<Int>, Unicode.Scalar?, () -> Character) -> Void) {
    /// Whether a character surely ends before a unit.
    func isApart(_ index: Int) -> Bool {
        index == range.upperBound || units[index] < 0x300 && units[index - 1] < 0x300 && !(units[index] == 0x0A && units[index - 1] == 0x0D)
    }
    var index = range.lowerBound
    while index < range.upperBound {
        if units[index] < 0x300, isApart(index + 1), let scalar = Unicode.Scalar(units[index]) {
            body(index ..< index + 1, scalar) { Character(scalar) }
            index += 1
            continue
        }
        var end = index + 1
        while !isApart(end) { end += 1 }
        for character in String(decoding: units[index ..< end], as: UTF16.self) {
            let scalars = character.unicodeScalars, next = index + character.utf16.count
            body(index ..< next, scalars.index(after: scalars.startIndex) == scalars.endIndex ? scalars.first : nil) { character }
            index = next
        }
    }
}
#endif
