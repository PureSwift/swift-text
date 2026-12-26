import Foundation
import SwiftTextFont
import Testing
#if canImport(CoreText)
import CoreText
#endif

@Suite struct FontFileTests {

    @Test func refusesWhatIsNotAFont() {
        #expect(FontFile(FontData([])) == nil)
        #expect(FontFile(FontData(Array("not a font at all".utf8))) == nil)
        // A directory with a table past the file's end.
        #expect(FontFile(FontData([0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0] + Array("head".utf8) + [0, 0, 0, 0, 0, 0, 0, 28, 0, 0, 1, 0])) == nil)
    }

    @Test func tagsAreFourCharacters() {
        #expect(FontFile.tag("head") == 0x6865_6164)
        #expect(FontFile.name(0x4F53_2F32) == "OS/2")
    }

    @Test func numbersEndWithTheTable() throws {
        let table = TableBytes([0xFF, 0xFE, 0, 1, 0x80])
        #expect(table.u8(4) == 0x80 && table.u8(5) == nil && table.u8(-1) == nil)
        #expect(table.u16(0) == 0xFFFE && table.i16(0) == -2 && table.u16(4) == nil)
        #expect(table.fixed(0) == -2 + 1.0 / 65536 && table.u32(2) == nil)
        let part = try #require(table.slice(2 ..< 4))
        #expect(part == TableBytes([0, 1]) && part.u16(0) == 1 && part.u8(2) == nil && part != TableBytes([0, 1, 0]))
        #expect(table.slice(2 ..< 6) == nil && part.slice(0 ..< 3) == nil && table.slice(-1 ..< 1) == nil)
    }

    /// Memory that isn't copied reads as an array does, and is kept as long as what reads it.
    @Test func memoryOfAnother() throws {
        final class Owner: Sendable {
            nonisolated(unsafe) let memory = UnsafeMutableRawBufferPointer.allocate(byteCount: 3, alignment: 1)
            deinit { memory.deallocate() }
        }
        weak var kept: Owner?
        func table() -> TableBytes {
            let owner = Owner()
            owner.memory.copyBytes(from: [1, 2, 3])
            kept = owner
            return TableBytes(FontData(unsafeMemory: UnsafeRawBufferPointer(owner.memory), owner: owner))
        }
        var own: TableBytes? = table()
        #expect(own == TableBytes([1, 2, 3]) && own?.u16(1) == 0x203 && own?.u8(3) == nil && kept != nil)
        own = nil
        #expect(kept == nil)
    }
}

/// A font of tables made here.
@Suite struct MadeFontTests {

    /// Appends big-endian numbers of 16 bits.
    private func words(_ values: Int...) -> [UInt8] { values.flatMap { [UInt8(truncatingIfNeeded: $0 >> 8), UInt8(truncatingIfNeeded: $0)] } }

    private func file(_ more: [String: [UInt8]] = [:]) throws -> FontFile {
        var head = [UInt8](repeating: 0, count: 54)
        (head[18], head[19]) = (0x03, 0xE8)
        var tables = ["head": head, "maxp": words(1, 0, 7), "hhea": words(1, 0, 800, -200, 90)]
        tables.merge(more) { $1 }
        return try #require(FontFile.bytes(of: tables.map { (FontFile.tag($0), TableBytes($1)) }).flatMap { FontFile(FontData($0)) })
    }

    @Test func tablesComeBack() throws {
        let file = try file(["post": words(3, 0, 1)]), post = FontFile.tag("post")
        #expect(file.faceCount == 1 && file.tags(face: 0).map(FontFile.name) == ["head", "hhea", "maxp", "post"] && file.tags(face: 1).isEmpty)
        #expect(file.table(post, face: 0) == TableBytes(words(3, 0, 1)) && file.table(post, face: 1) == nil)
        #expect(FontFile.bytes(of: []) == nil)
    }

    @Test func heights() throws {
        let tables = try #require(FontTables(file: file(), letterHeight: { $0 == "H" || $0 == "O" ? 700 : 500 }))
        #expect(tables.unitsPerEm == 1000 && tables.glyphCount == 7)
        #expect(tables.metrics.ascent == 800 && tables.metrics.descent == 200 && tables.metrics.lineGap == 90)
        #expect(tables.metrics.capHeight == 700 && tables.metrics.xHeight == 500 && tables.typographicHeights == (800, 200))
        #expect(tables.postScriptName == nil && tables.axes.isEmpty && !tables.isVaried && tables.italicAngle == 0 && tables.underline == nil)
    }

    /// Between a flat letter's height and a round one's, in whole units, unless the font has only one of them or says how tall they are.
    @Test func heightsOfLetters() throws {
        let heights: [Unicode.Scalar: Double] = ["H": 1339, "O": 1376.4, "x": 1034, "o": 1038.8]
        func metrics(_ file: FontFile, without letter: Unicode.Scalar? = nil) throws -> FontTables.Metrics {
            try #require(FontTables(file: file, letterHeight: { $0 == letter ? 0 : heights[$0] ?? 0 })).metrics
        }
        let plain = try metrics(file())
        #expect(plain.capHeight == 1357 && plain.xHeight == 1036)
        #expect(try metrics(file(), without: "O").capHeight == 1339)
        #expect(try #require(FontTables(file: file())).metrics.capHeight == 711)
        var table = [UInt8](repeating: 0, count: 96)
        (table[87], table[89]) = (50, 70)
        let told = try metrics(file(["OS/2": table]))
        #expect(told.capHeight == 70 && told.xHeight == 50)
    }

    /// Two sizes: letters are 100 units further apart at 10 points, and 3 closer at 20.
    @Test func tracking() throws {
        var trak = words(1, 0, 0, 12, 0, 0)
        trak += words(1, 2, 0, 28, 0, 0, 256, 36)
        trak += words(10, 0, 20, 0) + words(100, -3)
        let tables = try #require(FontTables(file: file(["trak": trak])))
        #expect([5, 10, 15, 20, 90].map(tables.tracking) == [100, 100, 48, -3, -3])
    }

    /// A height below 0 counts, and a font that gives none, and has no letters to measure, has parts of its ascent.
    @Test func letterHeights() throws {
        let hhea = words(1, 0, 830, -535, 0), os2 = [UInt8](repeating: 0, count: 86) + words(-1024, 0)
        let given = try #require(FontTables(file: file(["hhea": hhea, "OS/2": os2]))), none = try #require(FontTables(file: file(["hhea": hhea])))
        #expect(given.metrics.xHeight == -1024 && given.metrics.capHeight == 737)
        #expect(none.metrics.xHeight == 553 && none.metrics.capHeight == 737)
        let measured = try #require(FontTables(file: file(["hhea": hhea]), letterHeight: { $0 == "H" ? 700 : $0 == "O" ? 711 : 0 }))
        #expect(measured.metrics.capHeight == 705 && measured.metrics.xHeight == 553)
    }

    /// Letters and an underline that get taller up an axis from 100 to 900, and not below its default, 400.
    @Test func variedHeights() throws {
        let fvar = words(1, 0, 16, 2, 1, 20, 0, 8) + Array("wght".utf8) + words(100, 0, 400, 0, 900, 0, 0, 256)
        let rows = words(4, 1, 1, 0) + words(41, 10, -20, 7)
        let store = words(1, 0, 12, 1, 0, 22) + words(1, 1) + words(0, 16384, 16384) + rows
        var records: [UInt8] = []
        for (row, tag) in ["xhgt", "unds", "undo", "zzzz"].enumerated() { records += Array(tag.utf8) + words(0, row) }
        let mvar = words(1, 0, 0, 8, 4, 12 + records.count) + records + store
        let os2 = [UInt8](repeating: 0, count: 86) + words(500, 700), post = [UInt8](repeating: 0, count: 8) + words(-100, 50)
        let tables = try #require(FontTables(file: file(["fvar": fvar, "MVAR": mvar, "OS/2": os2, "post": post])))
        func heights(_ tables: FontTables) -> [Double] { [tables.metrics.xHeight, tables.metrics.capHeight, tables.underline?.position ?? 0, tables.underline?.thickness ?? 0] }
        #expect(heights(tables) == [500, 700, -100, 50])
        let top = tables.at([FontFile.tag("wght"): 900]), half = top.at([FontFile.tag("wght"): 650])
        #expect(heights(top) == [541, 700, -120, 60])
        // Heights of letters are whole units, and are changed from the font's own wherever it was before.
        #expect(heights(half) == [521, 700, -110, 55] && heights(top.at([:])) == heights(tables))
        #expect(heights(tables.at([FontFile.tag("wght"): 200])) == heights(tables))
        // A table that ends early changes nothing.
        let cut = try #require(FontTables(file: file(["fvar": fvar, "MVAR": Array(mvar.prefix(60)), "OS/2": os2, "post": post]), variations: [FontFile.tag("wght"): 900]))
        #expect(heights(cut) == heights(tables))
    }

    /// One axis from 100 to 900 with 400 as its default, whose place halfway up counts as three quarters.
    @Test func variedAdvances() throws {
        let fvar = words(1, 0, 16, 2, 1, 20, 0, 8) + Array("wght".utf8) + words(100, 0, 400, 0, 900, 0, 0, 256)
        let avar = words(1, 0, 0, 1, 4, -16384, -16384, 0, 0, 8192, 12288, 16384, 16384)
        // Two regions, up and down the axis, and two rows of changes, the first of 16 bits and the second of 8.
        let regions = words(1, 2) + words(0, 16384, 16384) + words(-16384, -16384, 0)
        let rows = words(2, 1, 2, 0, 1) + words(300) + [UInt8(bitPattern: -5)] + words(-50) + [7]
        let store = words(1, 0, 12, 1, 0, 28) + regions + rows
        // The first glyph has the second row, and all others the first.
        let hvar = words(1, 0, 0, 20, 0, 20 + store.count, 0, 0, 0, 0) + store + [0, 0, 0, 2, 1, 0]
        let varied = try #require(FontTables(file: file(["fvar": fvar, "avar": avar, "HVAR": hvar])))
        func changes(_ weight: Double) -> [Double]? { VariedAdvances(varied.at([FontFile.tag("wght"): weight])).map { changes in [0, 1, 5].map(changes.change) } }
        #expect(changes(400) == [0, 0, 0])
        #expect(changes(650) == [-37.5, 225, 225] && changes(900) == [-50, 300, 300] && changes(2000) == changes(900))
        #expect(changes(250) == [3.5, -2.5, -2.5])
        // Without a map, rows are in the order of glyphs, and those past them don't change.
        let plain = words(1, 0, 0, 20, 0, 0, 0, 0, 0, 0) + store
        let other = try #require(FontTables(file: file(["fvar": fvar, "HVAR": plain]), variations: [FontFile.tag("wght"): 650]))
        #expect(VariedAdvances(other).map { changes in [0, 1, 5].map(changes.change) } == [150, -25, 0])
        // Tables that end early or are of a kind not known.
        #expect(VariedAdvances(try #require(FontTables(file: file(["fvar": fvar])))) == nil)
        #expect(VariedAdvances(try #require(FontTables(file: file(["fvar": fvar, "HVAR": Array(hvar.prefix(40))])))) == nil)
        #expect(VariedAdvances(try #require(FontTables(file: file(["fvar": fvar, "avar": words(2, 0, 0, 1), "HVAR": hvar])))) == nil)
    }

    /// Which fonts have a run for the letters of each script in Core Text, as observed on macOS 27.0.1 with one whose GSUB was replaced by such tables.
    @Test func scriptsAlike() throws {
        /// A GSUB table with four features, and each script's own; `nil` for a script without any for a language it doesn't tell apart.
        func isAlike(_ scripts: [(String, [Int]?)], _ more: [String: [UInt8]] = [:]) throws -> Bool {
            let features = [("liga", 0), ("dlig", 1), ("liga", 0), ("liga", 2)]
            var records = words(scripts.count), lists: [UInt8] = []
            for (tag, own) in scripts {
                records += Array(tag.utf8) + words(2 + scripts.count * 6 + lists.count)
                lists += own.map { words(4, 0, 0, 0xFFFF, $0.count) + $0.flatMap { words($0) } } ?? words(0, 0)
            }
            var list = words(features.count), tables: [UInt8] = []
            for (tag, lookup) in features {
                list += Array(tag.utf8) + words(2 + features.count * 6 + tables.count)
                tables += words(0, 1, lookup)
            }
            let start = 10 + records.count + lists.count
            let table = words(1, 0, 10, start, start + list.count + tables.count) + records + lists + list + tables + words(0)
            return try #require(FontTables(file: file(["GSUB": table].merging(more) { $1 }), face: 0)).treatsScriptsAlike
        }
        #expect(try #require(FontTables(file: file(), face: 0)).treatsScriptsAlike)
        // One script, if that is a simple one.
        for tag in ["DFLT", "latn", "hani", "kana", "hebr", "armn", "cher"] { #expect(try isAlike([(tag, [0, 1])]), "\(tag)") }
        for tag in ["hang", "arab", "thai", "deva", "math", "zzzz"] {
            #expect(try !isAlike([(tag, [0, 1])]) && !isAlike([("latn", [0]), (tag, [0])]), "\(tag)")
        }
        #expect(try isAlike([("latn", nil)]) && !isAlike([("cyrl", nil), ("latn", nil)]) && !isAlike([("cyrl", nil), ("latn", [0])]))
        // Several, if they have the same features in the same order, that do the same.
        #expect(try isAlike([("DFLT", [0, 1]), ("cyrl", [0, 1]), ("latn", [2, 1])]) && isAlike([("cyrl", []), ("latn", [])]))
        for (first, second) in [([0, 1], [0]), ([0], [1]), ([0], [3]), ([0, 1], [1, 0]), ([0], [])] {
            #expect(try !isAlike([("cyrl", first), ("latn", second)]), "\(first) \(second)")
        }
        // One with a morx table is shaped with that.
        #expect(try isAlike([("thai", [0])], ["morx": words(0, 2, 0, 0)]))
    }

    @Test func features() throws {
        /// A name table's strings, from 256 on.
        let names = ["Case", "Upper", "Lower"], start = 6 + names.count * 12
        var name = words(0, names.count, start), end = 0
        for (index, text) in names.enumerated() {
            name += words(1, 0, 0, 256 + index, text.utf8.count, end)
            end += text.utf8.count
        }
        name += names.flatMap(\.utf8)
        // The second of three settings has no name, and the third is as the font is.
        let feat = words(1, 0, 1, 0, 0, 0) + words(3, 3, 0, 24, 0xC002, 256) + words(0, 257, 1, 900, 2, 258)
        let tables = try #require(FontTables(file: file(["name": name, "feat": feat]))), type = try #require(tables.typedFeatures.first)
        #expect(tables.typedFeatures.count == 1 && type.identifier == 3 && type.name == "Case" && type.isExclusive)
        #expect(type.settings.map(\.identifier) == [0, 2] && type.settings.map(\.name) == ["Upper", "Lower"] && type.defaultSetting == 1)
    }

    /// A pair that is kerned by -100, and -51 more on the way to an axis's end.
    @Test func kerningAlongAnAxis() throws {
        func subtable(_ coverage: Int, _ value: Int) -> [UInt8] { words(0, 22, coverage, 0, 1, 6, 0, 0, 3, 4, value & 0xFFFF) }
        let fvar = words(1, 0, 16, 2, 1, 20, 0, 8) + Array("wght".utf8) + words(100, 0, 400, 0, 900, 0, 0, 256)
        let gvar = words(1, 0, 1, 1, 0, 20, 0, 0, 0, 0) + words(0x4000)
        let font = try file(["fvar": fvar, "gvar": gvar, "kern": words(1, 0, 0, 2) + subtable(0, -100) + subtable(0x2000, -51)])
        func kerning(at weight: Double) throws -> [UInt8]? { try #require(FontTables(file: font, variations: [FontFile.tag("wght"): weight])).variedKerning }
        try #expect(kerning(at: 400) == nil)
        try #expect(kerning(at: 650) == words(1, 0, 0, 2) + subtable(0, -100) + subtable(0, -25))
        try #expect(kerning(at: 900) == words(1, 0, 0, 2) + subtable(0, -100) + subtable(0, -51))
        try #expect(kerning(at: 200) == words(1, 0, 0, 1) + subtable(0, -100))
    }
}

#if canImport(CoreText)
/// The system's Core Text and these tables, asked about the same font files.
@Suite struct SystemFontTablesTests {

    static let files = ["/System/Library/Fonts/Helvetica.ttc", "/System/Library/Fonts/Menlo.ttc", "/System/Library/Fonts/Times.ttc",
                        "/System/Library/Fonts/Supplemental/Arial.ttf", "/System/Library/Fonts/Supplemental/Georgia Bold Italic.ttf",
                        "/System/Library/Fonts/Supplemental/Verdana.ttf"]
        .filter(FileManager.default.fileExists)

    @Test(arguments: files) func agreesWithCoreText(path: String) throws {
        let descriptors = CTFontManagerCreateFontDescriptorsFromURL(URL(fileURLWithPath: path) as CFURL) as? [CTFontDescriptor] ?? []
        let file = try #require(FontFile(FontData([UInt8](Data(contentsOf: URL(fileURLWithPath: path))))))
        #expect(file.faceCount == descriptors.count)
        let faces = (0 ..< file.faceCount).compactMap { FontTables(file: file, face: $0) }
        for descriptor in descriptors {
            let font = CTFontCreateWithFontDescriptor(descriptor, 1000, nil), name = CTFontCopyPostScriptName(font) as String
            let tables = try #require(faces.first { $0.postScriptName == name }, "\(name)")
            #expect(tables.unitsPerEm == Int(CTFontGetUnitsPerEm(font)) && tables.glyphCount == CTFontGetGlyphCount(font), "\(name)")
            #expect(tables.family == CTFontCopyFamilyName(font) as String && tables.fullName == CTFontCopyFullName(font) as String, "\(name)")
            #expect(abs(tables.italicAngle - CTFontGetSlantAngle(font)) < 0.01, "\(name)")
            #expect(Set(file.tags(face: tables.face)) == Set(availableTables(font)), "\(name)")
        }
    }

    private func availableTables(_ font: CTFont) -> [UInt32] {
        guard let tags = CTFontCopyAvailableTables(font, []) else { return [] }
        return (0 ..< CFArrayGetCount(tags)).map { UInt32(UInt(bitPattern: CFArrayGetValueAtIndex(tags, $0))) }
    }
}
#endif
