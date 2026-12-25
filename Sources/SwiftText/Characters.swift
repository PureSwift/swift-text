#if Shaping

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
