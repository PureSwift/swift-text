#if Shaping
private import CHarfBuzz

/// Unicode's canonical forms, by HarfBuzz's own data. Foundation has them too, but FoundationEssentials doesn't.
enum Normalization {

    /// Text with each character in as many parts as it has, and accents in Unicode's order (NFD).
    static func decomposed(_ scalars: some Sequence<Unicode.Scalar>) -> [Unicode.Scalar] {
        var parts: [Unicode.Scalar] = []
        for scalar in scalars { decompose(scalar, into: &parts) }
        var start = 0
        while start < parts.count {
            var end = start + 1
            if order(parts[start]) != 0 {
                while end < parts.count, order(parts[end]) != 0 { end += 1 }
                // Accents of the same class stay as they are written.
                parts.replaceSubrange(start ..< end, with: parts[start ..< end].enumerated().sorted { (order($0.element), $0.offset) < (order($1.element), $1.offset) }.map(\.element))
            }
            start = end
        }
        return parts
    }

    /// Text with letters and accents in as few characters as there are for them (NFC).
    static func composed(_ scalars: some Sequence<Unicode.Scalar>) -> [Unicode.Scalar] {
        var composed: [Unicode.Scalar] = [], letter: Int?
        for scalar in decomposed(scalars) {
            let own = order(scalar)
            // An accent goes on the letter, past those of lower classes, which don't get in its way.
            if let place = letter, place == composed.count - 1 || order(composed[composed.count - 1]) < own && order(composed[composed.count - 1]) != 0,
               let whole = compose(composed[place], scalar) {
                composed[place] = whole
                continue
            }
            if own == 0 { letter = composed.count }
            composed.append(scalar)
        }
        return composed
    }

    private static func order(_ scalar: Unicode.Scalar) -> UInt8 { scalar.properties.canonicalCombiningClass.rawValue }

    private static func decompose(_ scalar: Unicode.Scalar, into parts: inout [Unicode.Scalar]) {
        var first: hb_codepoint_t = 0, second: hb_codepoint_t = 0
        guard hb_unicode_decompose(hb_unicode_funcs_get_default(), scalar.value, &first, &second) != 0, let start = Unicode.Scalar(first) else {
            parts.append(scalar)
            return
        }
        decompose(start, into: &parts)
        // One that stands for a single other character has no second part.
        if second != 0, let end = Unicode.Scalar(second) { decompose(end, into: &parts) }
    }

    private static func compose(_ letter: Unicode.Scalar, _ accent: Unicode.Scalar) -> Unicode.Scalar? {
        var whole: hb_codepoint_t = 0
        return hb_unicode_compose(hb_unicode_funcs_get_default(), letter.value, accent.value, &whole) != 0 ? Unicode.Scalar(whole) : nil
    }
}
#endif
