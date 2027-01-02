#if Shaping
import Foundation
import SwiftTextFont
import Testing
@testable import SwiftText
#if canImport(CoreText)
import CoreText
#endif

/// What a face says of its glyphs.
@Suite struct FontFaceTests {

    static let inter = Fixtures.face(Fixtures.inter)

    @Test func fileThatWasReadBefore() throws {
        let path = Fixtures.path(Fixtures.inter)
        let file = try #require(FontFile(path: path)), glyph = try #require(Self.inter.glyph(for: "g"))
        for face in [try FontFace(file: file, path: path), try FontFace(file: file, path: nil)] {
            #expect(face.familyName == "Inter" && face.tables.family == "Inter" && face.unitsPerEm == face.tables.unitsPerEm)
            #expect(face.glyph(for: "g") == glyph && face.bounds(of: glyph) == Self.inter.bounds(of: glyph))
        }
        #expect(throws: (any Error).self) { try FontFace(data: Data("not a font".utf8)) }
        #expect(FontFile(path: path + ".none") == nil && FontFile(data: Data()) == nil)
    }

    @Test func characters() throws {
        let characters = Self.inter.characters
        #expect(characters.contains { $0.contains(0x41) } && !characters.contains { $0.contains(0x4E00) })
        #expect(zip(characters, characters.dropFirst()).allSatisfy { $0.upperBound + 1 < $1.lowerBound })
        for value in characters.joined() { #expect(Self.inter.glyph(for: try #require(Unicode.Scalar(value))) != nil) }
    }

    @Test func names() throws {
        let count = UInt32(Self.inter.tables.glyphCount)
        for name in [Fixtures.inter, Fixtures.arabic, Fixtures.thai] {
            let face = Fixtures.face(name), glyph = UInt32(face.tables.glyphCount - 1), found = try #require(face.name(of: glyph))
            #expect(face.glyph(named: found) != nil, "\(found)")
            #expect(face.name(of: glyph + 1) == nil)
        }
        #expect(Self.inter.glyph(named: "nothing has this name") == nil && Self.inter.glyph(named: "gid\(count)") == nil)
        #expect(Self.inter.name(of: 0) == ".notdef" && !Self.inter.isNumberedByCollection)
    }

    @Test func measures() throws {
        let glyph = try #require(Self.inter.glyph(for: "A")), space = try #require(Self.inter.glyph(for: " "))
        let units = Double(Self.inter.unitsPerEm), box = try #require(Self.inter.bounds(of: glyph)), all = try #require(Self.inter.boundingBox)
        #expect(Self.inter.advance(of: glyph) == Font(face: Self.inter, size: units).advance(of: glyph) && Self.inter.advance(of: 0xFFFF) == 0)
        #expect(box.bottom == 0 && abs(box.top - Self.inter.tables.metrics.capHeight) <= 1 && box.width < Self.inter.advance(of: glyph))
        #expect(all.left <= box.left && all.top >= box.top)
        #expect(Self.inter.bounds(of: space) == nil && Self.inter.bounds(of: 0xFFFF) == nil && Self.inter.colors == nil)
    }

    /// A TrueType font without tables for vertical text has its own height, and an empty glyph its width.
    @Test func verticalPlaces() throws {
        let glyph = try #require(Self.inter.glyph(for: "A")), space = try #require(Self.inter.glyph(for: " "))
        let heights = Self.inter.tables.typographicHeights, place = Self.inter.verticalPlace(of: glyph)
        #expect(place.advance == Double(heights.ascent + heights.descent) && place.origin.y == -Double(heights.ascent))
        #expect(place.origin.x == -(Self.inter.advance(of: glyph) / 2).rounded(.down))
        #expect(Self.inter.verticalPlace(of: space) == .init(advance: Self.inter.advance(of: space), origin: Point(x: 0, y: 0)))
        #expect(Self.inter.verticalHeights.half == (try #require(Self.inter.boundingBox).width / 2).rounded(.down) && Self.inter.verticalHeights.gap == 0)
    }

#if canImport(CoreText)
    /// Fonts of a Mac: with TrueType and PostScript outlines, with names of glyphs and without, and for vertical text.
    static let files = ["/System/Library/Fonts/Helvetica.ttc", "/System/Library/Fonts/Times.ttc", "/System/Library/Fonts/Menlo.ttc",
                        "/System/Library/Fonts/ヒラギノ角ゴシック W3.ttc", "/System/Library/Fonts/STHeiti Light.ttc",
                        "/System/Library/Fonts/Supplemental/Arial.ttf", "/System/Library/Fonts/Supplemental/Skia.ttf"]
        .filter(FileManager.default.fileExists)

    /// Fonts of symbols: the first has a Unicode map, which has no letters, and the others have none, so their symbols stand for letters.
    @Test(arguments: ["Hoefler Text Ornaments.ttf", "Webdings.ttf", "Wingdings.ttf", "Symbol.ttf", "ZapfDingbats.ttf"]
        .map { "/System/Library/Fonts/Supplemental/" + $0 }.filter(FileManager.default.fileExists))
    func firstCharactersOfSymbolFonts(path: String) throws {
        let face = try FontFace(path: path), data = try #require(NSData(contentsOfFile: path))
        let font = CTFontCreateWithFontDescriptor(try #require(CTFontManagerCreateFontDescriptorFromData(data)), 12, nil)
        for value in 0x20 ..< 0x7F as Range<UInt16> {
            var unit = value, glyph: CGGlyph = 0
            CTFontGetGlyphsForCharacters(font, &unit, &glyph, 1)
            #expect(face.glyph(for: Unicode.Scalar(value)!) ?? 0 == UInt32(glyph), "U+\(String(value, radix: 16)) of \(path)")
        }
    }

    /// Fonts whose advances have parts of units between their masters, and one whose are rounded.
    @Test(arguments: ["/System/Library/Fonts/SFNS.ttf", "/System/Library/Fonts/NewYork.ttf", "/System/Library/Fonts/Supplemental/Skia.ttf"].filter(FileManager.default.fileExists))
    func variedAdvances(path: String) throws {
        let data = try #require(NSData(contentsOfFile: path)), file = try #require(FontFile(path: path)), start = try #require(CTFontManagerCreateFontDescriptorFromData(data))
        let axis = try #require(FontFace(file: file, path: path).tables.axes.first { $0.tag == FontFile.tag("wght") })
        for part in [0.13, 0.5, 0.77] {
            // Core Text goes by four decimals, and this weight has fewer.
            let weight = ((axis.minimum + (axis.maximum - axis.minimum) * part) * 100).rounded() / 100
            let varied = CTFontDescriptorCreateCopyWithAttributes(start, [kCTFontVariationAttribute: [axis.tag: weight]] as CFDictionary)
            let font = CTFontCreateWithFontDescriptor(varied, 2048, nil)
            // Core Text may set the axis of sizes by itself.
            let places = try #require(CTFontCopyVariation(font) as? [UInt32: Double])
            #expect(places[axis.tag] == weight)
            let face = try FontFace(file: file, path: path, variations: Dictionary(uniqueKeysWithValues: places.map { (FontFile.name($0.key), $0.value) }))
            let own = Font(face: face, size: 2048)
            #expect(CTFontGetUnitsPerEm(font) == 2048 && face.unitsPerEm == 2048)
            // Advances of the system's own fonts, whose names have a dot first, have the tracking for the size.
            let tracking = face.tables.postScriptName?.hasPrefix(".") == true ? face.tables.tracking(at: 2048) : 0
            for letter in "AHVagmo0. ".unicodeScalars {
                let glyph = try #require(face.glyph(for: letter))
                var id = CGGlyph(glyph)
                let theirs = CTFontGetAdvancesForGlyphs(font, .horizontal, &id, nil, 1)
                #expect(abs(own.advance(of: glyph) + tracking - theirs) < 0.01, "\(path) \(weight) \(letter) \(own.advance(of: glyph)) \(theirs)")
            }
        }
    }

    /// A font whose glyphs go further down for smaller text, by its VVAR table, which has no map of their tops.
    @Test(arguments: [[:], ["opsz": 19], ["opsz": 19.25], ["opsz": 19.5, "wght": 725], ["opsz": 19.75], ["opsz": 19.9], ["wght": 725], ["wght": 300, "opsz": 19]] as [[String: Double]])
    func variedVerticalPlacesAsCoreText(_ variations: [String: Double]) throws {
        let path = "/System/Library/Fonts/CJKSymbolsFallback.ttc"
        // Other systems may have another font there.
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27, let file = FontFile(path: path) else { return }
        let face = try FontFace(file: file, path: path, variations: variations)
        let name = try #require(face.tables.postScriptName), units = Double(face.unitsPerEm)
        let all = try #require(CTFontManagerCreateFontDescriptorsFromURL(URL(fileURLWithPath: path) as CFURL) as? [CTFontDescriptor])
        let plain = try #require(all.first { CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String == name })
        let places = Dictionary(uniqueKeysWithValues: variations.map { (FontFile.tag($0.key), $0.value) })
        let font = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateCopyWithAttributes(plain, [kCTFontVariationAttribute: places] as CFDictionary), units, nil)
        #expect((CTFontCopyVariation(font) as? [UInt32: Double] ?? [:]) == places)
        for letter in "あぁアー、。「〒".unicodeScalars {
            guard let glyph = face.glyph(for: letter) else { continue }
            var id = CGGlyph(glyph), advance = CGSize.zero, moved = CGSize.zero
            CTFontGetAdvancesForGlyphs(font, .vertical, &id, &advance, 1)
            CTFontGetVerticalTranslationsForGlyphs(font, &id, &moved, 1)
            let place = face.verticalPlace(of: glyph)
            // The system's own fonts have tracking for the size in what the font says of an advance, which a line leaves out.
            // The points that say where a glyph's top is are rounded as they are moved, so it may be a unit or two off.
            #expect(abs(place.advance + face.tables.tracking(at: units) - advance.width) < 0.01 && abs(place.origin.x - moved.width) < 0.01 && abs(place.origin.y - moved.height) < 2,
                    "\(variations) \(letter) \(place) \(advance) \(moved)")
        }
    }

    /// Skia's kern table has changes for bolder, lighter, wider and narrower letters.
    @Test(arguments: [(0.4799, 1), (0.74, 0.81), (1.2, 1.3), (1.55, 1), (2.5, 0.95), (3.1999, 1.3)] as [(Double, Double)])
    func variedKerning(weight: Double, width: Double) throws {
        let path = "/System/Library/Fonts/Supplemental/Skia.ttf"
        guard FileManager.default.fileExists(atPath: path) else { return }
        let data = try #require(NSData(contentsOfFile: path)), start = try #require(CTFontManagerCreateFontDescriptorFromData(data))
        let places = [FontFile.tag("wght"): weight, FontFile.tag("wdth"): width]
        let font = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateCopyWithAttributes(start, [kCTFontVariationAttribute: places] as CFDictionary), 2048, nil)
        let own = Font(face: try FontFace(path: path, variations: ["wght": weight, "wdth": width]), size: 2048), shaper = TextShaper()
        // Places are rounded another way before macOS 27, which moves halfway ones by a unit.
        let allowed = ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 27 ? 1.01 : 0.01
        func kerning(_ pair: String, _ width: (String) -> Double) -> Double { width(pair) - pair.reduce(0) { $0 + width(String($1)) } }
        for pair in ["AV", "To", "Ty", "LT", "Wa", "P.", "Yo", "AT", "r.", "y,"] {
            let theirs = kerning(pair) { text in
                let attributes = [kCTFontAttributeName: font, kCTTrackingAttributeName: 0] as CFDictionary
                return CTLineGetTypographicBounds(CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes)), nil, nil, nil)
            }
            let ours = kerning(pair) { Typesetter(StyledText($0, style: TextStyle(font: own)), shaper: shaper).line(0 ..< $0.utf16.count).width }
            #expect(theirs != 0 && abs(ours - theirs) < allowed, "\(pair) \(ours) \(theirs)")
        }
    }

    /// Skia has no table of advances, and the advances of its glyphs made of others change by what the point at their right edge moves.
    @Test(arguments: [(0.4799, 1), (0.74, 0.81), (1.2, 1.3), (1.55, 1), (2.5, 0.95), (3.1999, 1.3)] as [(Double, Double)])
    func advancesOfVariedComposites(weight: Double, width: Double) throws {
        let path = "/System/Library/Fonts/Supplemental/Skia.ttf"
        guard FileManager.default.fileExists(atPath: path) else { return }
        let data = try #require(NSData(contentsOfFile: path)), start = try #require(CTFontManagerCreateFontDescriptorFromData(data))
        let places = [FontFile.tag("wght"): weight, FontFile.tag("wdth"): width]
        let font = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateCopyWithAttributes(start, [kCTFontVariationAttribute: places] as CFDictionary), 2048, nil)
        let face = try FontFace(path: path, variations: ["wght": weight, "wdth": width]), own = Font(face: face, size: 2048)
        #expect(face.tables.variedComposites != nil)
        let glyphs = (0 ..< face.tables.glyphCount).map { CGGlyph($0) }
        var advances = [CGSize](repeating: .zero, count: glyphs.count)
        CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &advances, glyphs.count)
        // Halfway advances are rounded another way at some places, which is a unit.
        let allowed = 1.01
        let unlike = glyphs.filter { abs(own.advance(of: UInt32($0)) - advances[Int($0)].width) > allowed }
        #expect(unlike.isEmpty, "\(unlike.prefix(8).map { ($0, own.advance(of: UInt32($0)), advances[Int($0)].width) })")
    }

    @Test(arguments: files) func agreesWithCoreText(path: String) throws {
        let descriptors = CTFontManagerCreateFontDescriptorsFromURL(URL(fileURLWithPath: path) as CFURL) as? [CTFontDescriptor] ?? []
        let file = try #require(FontFile(path: path))
        let faces = try (0 ..< file.faceCount).map { try FontFace(file: file, path: path, index: $0) }
        for face in faces {
            let name = try #require(face.tables.postScriptName)
            guard let descriptor = descriptors.first(where: { CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String == name }) else { continue }
            let font = CTFontCreateWithFontDescriptor(descriptor, Double(face.unitsPerEm), nil)
            for letter in ["A", "g", "é", " ", "fi", "漢", "ー"].compactMap(\.unicodeScalars.first) {
                guard let glyph = face.glyph(for: letter) else { continue }
                var id = CGGlyph(glyph), advance = CGSize.zero, moved = CGSize.zero
                let theirs = CTFontCopyNameForGlyph(font, id) as String?
                #expect(face.name(of: glyph) == theirs, "\(name) \(letter)")
                if let theirs { #expect(face.glyph(named: theirs) == UInt32(CTFontGetGlyphWithName(font, theirs as CFString)), "\(name) \(letter)") }

                let box = CTFontGetBoundingRectsForGlyphs(font, .horizontal, &id, nil, 1)
                if let own = face.bounds(of: glyph) {
                    #expect(max(abs(own.left - box.minX), abs(own.right - box.maxX), abs(own.bottom - box.minY), abs(own.top - box.maxY)) < 1, "\(name) \(letter) \(own) \(box)")
                } else {
                    #expect(box.width == 0 || box.height == 0, "\(name) \(letter)")
                }
                // An empty glyph of a face with axes is where it was observed on macOS 27.0.1. On 26 it isn't moved, and
                // goes down by another amount.
                if face.bounds(of: glyph) == nil, !face.tables.axes.isEmpty, ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 27 { continue }
                CTFontGetAdvancesForGlyphs(font, .vertical, &id, &advance, 1)
                CTFontGetVerticalTranslationsForGlyphs(font, &id, &moved, 1)
                let place = face.verticalPlace(of: glyph)
                #expect(abs(place.advance - advance.width) < 1 && abs(place.origin.x - moved.width) < 1 && abs(place.origin.y - moved.height) < 1,
                        "\(name) \(letter) \(place) \(advance) \(moved)")
            }
        }
    }

    /// The boxes of outlines in an `hvgl` table are of whole units, and those at the end of the weights are no bolder than the system's.
    ///
    /// Core Text's edges aren't quite whole where FreeType's are, so one of them may be a unit off.
    @Test(arguments: ["PingFangSC-Ultralight", "PingFangSC-Regular", "PingFangSC-Medium", "PingFangSC-Semibold"])
    func shapeBoxesAsCoreText(_ name: String) throws {
        // Other systems may have the font in another format.
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 else { return }
        let font = CTFontCreateWithName(name as CFString, 1000, nil)
        guard CTFontCopyPostScriptName(font) as String == name, let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL else { return }
        let file = try #require(FontFile(path: url.path)), plain = "PingFangSC-Medium"
        let index = try #require((0 ..< file.faceCount).first { FontTables(file: file, face: $0)?.postScriptName == plain })
        let weight = (CTFontCopyVariation(font) as? [Int: Double])?[Int(FontFile.tag("wght"))]
        let face = try FontFace(file: file, path: url.path, index: index, variations: weight.map { ["wght": $0] } ?? [:])
        #expect(face.unitsPerEm == 1000)
        var count = 0, same = 0
        for glyph in stride(from: UInt32(1), to: UInt32(face.tables.glyphCount), by: 97) {
            guard let own = face.bounds(of: glyph) else { continue }
            var id = CGGlyph(glyph)
            let box = CTFontGetBoundingRectsForGlyphs(font, .horizontal, &id, nil, 1)
            let edges = [own.left - box.minX, own.bottom - box.minY, own.right - box.maxX, own.top - box.maxY].map { abs($0) }
            #expect(edges.allSatisfy { $0 < 1.01 }, "\(name) \(glyph) \(own) \(box)")
            count += 1
            if edges.allSatisfy({ $0 < 0.01 }) { same += 1 }
        }
        #expect(count > 300 && Double(same) > Double(count) * 0.95, "\(name) \(same) of \(count)")
    }

    /// Skia says nothing of its letters' heights, which are worked out for each of its styles.
    @Test(arguments: files) func lettersAreAsHighAsInCoreText(path: String) throws {
        let file = try #require(FontFile(path: path))
        for index in 0 ..< file.faceCount {
            let plain = try FontFace(file: file, path: path, index: index), name = try #require(plain.tables.postScriptName)
            for name in [name] + (name == "Skia-Regular" ? ["Skia-Regular_Black", "Skia-Regular_Light-Condensed", "Skia-Regular_Extended"] : []) {
                let font = CTFontCreateWithName(name as CFString, Double(plain.unitsPerEm), nil)
                guard CTFontCopyPostScriptName(font) as String == name else { continue }
                var places: [String: Double] = [:]
                for (tag, value) in CTFontCopyVariation(font) as? [UInt32: Double] ?? [:] { places[FontFile.name(tag)] = value }
                let metrics = places.isEmpty ? plain.tables.metrics : try FontFace(file: file, path: path, index: index, variations: places).tables.metrics
                #expect(abs(metrics.capHeight - CTFontGetCapHeight(font)) < 0.01 && abs(metrics.xHeight - CTFontGetXHeight(font)) < 0.01,
                        "\(name): \(metrics), \(CTFontGetCapHeight(font)) \(CTFontGetXHeight(font))")
            }
        }
    }
#endif
}
#endif
