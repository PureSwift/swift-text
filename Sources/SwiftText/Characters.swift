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

/// Whether a unit is a scalar that never joins others like it.
@inline(__always)
func isAlone(_ unit: UInt16) -> Bool {
    switch unit {
    case ..<0x300, 0x3001 ... 0x3029, 0x3041 ... 0x3096, 0x309B ... 0x30FF, 0x4E00 ... 0x9FFF: true
    default: false
    }
}

/// Whether a scalar is a kana, an ideograph or a mark between them that is always a character by itself: it shows, and is no accent.
@inline(__always)
func isWideAlone(_ scalar: Unicode.Scalar) -> Bool {
    scalar.value >= 0x3001 && scalar.value <= 0x9FFF && isAlone(UInt16(truncatingIfNeeded: scalar.value))
}

/// Goes through the user-perceived characters of part of a text.
///
/// Letters below U+0300, kana and ideographs next to one another are each a character, but for a carriage return and line
/// feed: Unicode's annex 29 joins none of them to its neighbors. Only the rest is looked at as a string.
///
/// - Parameter body: Is given where a character is, its scalar if it has only one, and a way to make it.
@inline(__always)
func forEachCharacter(in units: [UInt16], _ range: Range<Int>, _ body: (Range<Int>, Unicode.Scalar?, () -> Character) -> Void) {
    /// Whether a character surely ends before a unit.
    func isApart(_ index: Int) -> Bool {
        index == range.upperBound || isAlone(units[index]) && isAlone(units[index - 1]) && !(units[index] == 0x0A && units[index - 1] == 0x0D)
    }
    var index = range.lowerBound
    while index < range.upperBound {
        if isAlone(units[index]), isApart(index + 1), let scalar = Unicode.Scalar(units[index]) {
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
