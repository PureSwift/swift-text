import BinaryParsing

extension SfntFont {

    /// A string from the `name` table, by its name ID: 1 family, 2 style, 4 full name, 6 PostScript name.
    /// Prefers the Windows Unicode names, then Apple's Roman ones.
    public func name(id: Int) -> String? {
        guard let name = table(SfntTag.name), name.length >= 6 else { return nil }
        guard let header: (Int, Int) = try? parse(bytes, at: name.offset + 2, { (input) throws(ParsingError) in
            let count = Int(try UInt16(parsingBigEndian: &input))
            let strings = Int(try UInt16(parsingBigEndian: &input))
            return (count, strings)
        }) else { return nil }
        var best: (rank: Int, text: String)?
        for i in 0 ..< header.0 {
            guard 6 + 12 * (i + 1) <= name.length,
                  let record: (Int, Int, Int, Int, Int) = try? parse(bytes, at: name.offset + 6 + 12 * i, { (input) throws(ParsingError) in
                      let platform = Int(try UInt16(parsingBigEndian: &input))
                      let encoding = Int(try UInt16(parsingBigEndian: &input))
                      _ = try UInt16(parsingBigEndian: &input)
                      let nameID = Int(try UInt16(parsingBigEndian: &input))
                      let length = Int(try UInt16(parsingBigEndian: &input))
                      let offset = Int(try UInt16(parsingBigEndian: &input))
                      return (platform, encoding, nameID, length, offset)
                  }), record.2 == id else { continue }
            let start = name.offset + header.1 + record.4
            guard start >= 0, record.3 >= 0, start + record.3 <= bytes.count else { continue }
            let raw = bytes[start ..< start + record.3]
            var text = ""
            var rank = 0
            if record.0 == 3 || record.0 == 0 {
                var units: [UInt16] = []
                var index = raw.startIndex
                while index + 1 < raw.endIndex {
                    units.append(UInt16(raw[index]) << 8 | UInt16(raw[index + 1]))
                    index += 2
                }
                text = String(decoding: units, as: UTF16.self)
                rank = record.0 == 3 ? 3 : 2
            } else if record.0 == 1 {
                text = String(decoding: raw, as: UTF8.self)
                rank = 1
            } else {
                continue
            }
            if best == nil || rank > best!.rank { best = (rank, text) }
        }
        return best?.text
    }

    /// The family name (e.g. "Times New Roman").
    public var familyName: String? { name(id: 1) }

    /// The full name (e.g. "Times New Roman Bold").
    public var fullName: String? { name(id: 4) }

    /// The PostScript name (e.g. "TimesNewRomanPS-BoldMT").
    public var postScriptName: String? { name(id: 6) }
}
