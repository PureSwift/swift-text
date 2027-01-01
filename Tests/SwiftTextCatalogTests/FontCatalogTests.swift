#if Shaping
import CFontConfig
import Foundation
import SwiftText
import SwiftTextCatalog
import SwiftTextFont
import Testing

/// The fonts of the package's other tests.
private func path(_ name: String) -> String {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("SwiftTextTests/Resources/\(name).ttf").path
}

@Suite struct FontTraitsTests {

    /// A font of tables made here, with a class for its weight, width and design.
    private func tables(weight: Int, width: Int = 5, design: Int = 0, angle: Int = 0) throws -> FontTables {
        func words(_ values: Int...) -> [UInt8] { values.flatMap { [UInt8(truncatingIfNeeded: $0 >> 8), UInt8(truncatingIfNeeded: $0)] } }
        var head = [UInt8](repeating: 0, count: 54), os2 = [UInt8](repeating: 0, count: 96)
        head.replaceSubrange(18 ..< 20, with: words(1000))
        os2.replaceSubrange(4 ..< 8, with: words(weight, width))
        os2[30] = UInt8(design)
        let made = ["head": head, "maxp": words(1, 0, 1), "OS/2": os2, "post": words(3, 0, angle, 0, 0, 0, 0, 0)]
        let bytes = try #require(FontFile.bytes(of: made.map { (FontFile.tag($0), TableBytes($1)) }))
        return try #require(FontFile(FontData(bytes)).flatMap { FontTables(file: $0) })
    }

    /// What Core Text on macOS 27.0.1 gave for a font of each class.
    @Test(arguments: [(0, -0.9), (1, -0.6), (50, -0.75), (100, -0.6), (150, -0.5), (200, -0.4), (250, -0.315), (300, -0.23), (400, 0), (450, 0.1),
                      (500, 0.2), (600, 0.3), (700, 0.4), (750, 0.5), (800, 0.6), (900, 0.8), (1000, 1)])
    func weights(class value: Int, weight: Double) throws {
        let traits = try tables(weight: value).traits
        #expect(abs(traits.weight - weight) < 0.004 && traits.kinds == (weight > 0.2 ? .bold : []))
    }

    @Test(arguments: [(0, 0.0), (1, -0.4), (3, -0.2), (4, -0.1), (5, 0), (6, 0.1), (7, 0.2), (9, 0.4), (10, 0.4)])
    func widths(class value: Int, width: Double) throws {
        let traits = try tables(weight: 400, width: value).traits
        #expect(abs(traits.width - width) < 1e-9 && traits.kinds == (width <= -0.2 ? .condensed : width >= 0.2 ? .expanded : []))
    }

    @Test func designsAndSlants() throws {
        let traits = try tables(weight: 400, design: 10, angle: -12).traits
        #expect(traits.designClass == 10 && traits.kinds == .italic && abs(traits.slant - FontTraits.italicSlant) < 1e-9)
    }

    @Test func weightsOfOnesOwn() {
        let weights = (0 ... 10).map(Double.init)
        #expect(FontTraits.weight(class: 450, in: weights) == 4.5 && FontTraits.weight(class: 2000, in: weights) == 10)
    }
}

@Suite struct FontLibraryTests {

    @Test func facesAreOpenedOnce() throws {
        let location = FontLocation(.file(path("Inter-Regular-Shaping"))), face = try #require(FontLibrary.shared.face(at: location))
        #expect(FontLibrary.shared.face(at: location) == face && FontLibrary.shared.location(of: face) == location)
        #expect(FontLibrary.shared.faces(in: location.source) == [face])
        #expect(FontLibrary.shared.face(at: FontLocation(.file("/no/such/font.ttf"))) == nil)
        #expect(FontLibrary.shared.location(of: try FontFace(path: path("Inter-Regular-Shaping"))) == nil)
    }

    @Test func fontsFromData() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: path("NotoSansThai-Subset")))
        let face = try #require(FontLibrary.shared.faces(data: data).first)
        #expect(FontLibrary.shared.faces(data: data) == [face] && FontLibrary.shared.location(of: face)?.path == nil)
        #expect(FontLibrary.shared.faces(data: Data("not a font".utf8)).isEmpty)
    }
}

/// One at a time, as registering changes the fonts of the whole program.
@Suite(.serialized) struct FontCatalogTests {

    /// A listed font has the traits that it has when it is open, wherever it is on its axes.
    @Test func traitsOfNamedPlaces() throws {
        let catalog = FontCatalog()
        for entry in catalog.entries(ofFamily: "Skia") + catalog.entries(ofFamily: "STIX Two Text") where !entry.location.variations.isEmpty {
            #expect(entry.traits == catalog.entry(at: entry.location)?.traits, "\(entry.name)")
        }
    }

    @Test func registering() throws {
        // FontConfig keeps its configuration until the process ends, with parts where the address sanitizer doesn't
        // find them on Linux. Letting it go at exit leaves only leaks of our own to report.
        atexit { FcFini() }
        let catalog = FontCatalog(), file = path("NotoSansHebrew-Subset"), changes = catalog.changeCount
        let tables = try #require(FontLibrary.shared.faces(in: .file(file)).first?.tables), name = try #require(tables.postScriptName), family = try #require(tables.family)
        #expect(throws: FontCatalog.RegistrationError.fileNotFound) { try catalog.register(path: "/no/such/font.ttf") }
        #expect(throws: FontCatalog.RegistrationError.unrecognizedFormat) { try catalog.register(path: #filePath) }
        try catalog.register(path: file)
        #expect(throws: FontCatalog.RegistrationError.alreadyRegistered) { try catalog.register(path: file) }
        #expect(catalog.registeredPaths == [file] && catalog.changeCount > changes)

        #expect(catalog.entry(named: name) != nil && catalog.location(named: name.uppercased()) != nil)
        #expect(catalog.entries(ofFamily: family).contains { $0.name == name })
        // A family's name finds its fonts, too.
        #expect(catalog.matches(FontRequest(name: family)).contains { $0.name == name })
        #expect(catalog.location(ofFirst: ["No Such Font", name]) == catalog.location(named: name))

        // A copy of the file has a font of the same name: it is matched too, and is no other font where one is looked for by name.
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftTextCatalogTests-\(UUID().uuidString).ttf").path
        try FileManager.default.copyItem(atPath: file, toPath: copy)
        defer { try? FileManager.default.removeItem(atPath: copy) }
        let alone = catalog.matches(FontRequest(family: family)).filter { $0.name == name }
        try catalog.register(path: copy)
        let both = catalog.matches(FontRequest(family: family)).filter { $0.name == name }
        #expect(alone.count == 1 && Set(both.compactMap(\.location.path)) == [file, copy], "\(both)")
        #expect(catalog.matches(FontRequest(name: name)).count == 2 && catalog.entries(ofFamily: family).filter { $0.name == name }.count == 1)
        try catalog.unregister(path: copy)
        #expect(catalog.matches(FontRequest(family: family)).filter { $0.name == name } == alone)

        catalog.setEnabled(name, false)
        #expect(!catalog.isEnabled(name) && !catalog.matches(FontRequest(family: family)).contains { $0.name == name })

        try catalog.unregister(path: file)
        #expect(catalog.registeredPaths.isEmpty)
        #expect(throws: FontCatalog.RegistrationError.notRegistered) { try catalog.unregister(path: file) }
    }

    @Test func fontsInMemory() throws {
        let catalog = FontCatalog(), data = try Data(contentsOf: URL(fileURLWithPath: path("NotoSansDevanagari-Subset")))
        let face = try #require(FontLibrary.shared.faces(data: data).first), location = try #require(FontLibrary.shared.location(of: face))
        let entry = try #require(catalog.entry(at: location))
        catalog.register(location)
        #expect(catalog.entries.contains { $0.name == entry.name })
        try catalog.unregister(name: entry.name)
        #expect(throws: FontCatalog.RegistrationError.notRegistered) { try catalog.unregister(name: entry.name) }
    }

    /// The nearest is as wide, then as slanted, then as heavy.
    @Test func nearestTraits() {
        func entry(_ name: String, _ traits: FontTraits) -> FontCatalog.Entry {
            .init(name: name, family: "F", style: name, fullName: name, traits: traits, location: FontLocation(.data(0)))
        }
        let entries = [entry("Regular", FontTraits()), entry("Bold", FontTraits(kinds: .bold, weight: 0.4)),
                       entry("Italic", FontTraits(kinds: .italic, slant: FontTraits.italicSlant)), entry("Condensed", FontTraits(kinds: .condensed, width: -0.2))]
        #expect(FontCatalog.best(entries, like: FontTraits(weight: 0.3))?.name == "Bold")
        #expect(FontCatalog.best(entries, like: FontTraits(weight: 0.4, slant: 0.05))?.name == "Italic")
        #expect(FontCatalog.best(entries, like: FontTraits(weight: 0.4, width: -0.2))?.name == "Condensed")
        #expect(FontCatalog.best([], like: FontTraits()) == nil)
    }

    /// As Core Text finds Avenir's and Helvetica Neue's.
    @Test func facesWithChangedTraits() {
        func entry(_ name: String, _ weight: Double, _ kinds: FontTraits.Kinds = []) -> FontCatalog.Entry {
            let slant = kinds.contains(.italic) ? FontTraits.italicSlant : 0, width = kinds.contains(.condensed) ? -0.2 : 0
            return .init(name: name, family: "F", style: name, fullName: name, traits: FontTraits(kinds: kinds, weight: weight, width: width, slant: slant), location: FontLocation(.data(0)))
        }
        let entries = [entry("Black", 0.62, .bold), entry("BlackItalic", 0.62, [.bold, .italic]), entry("Bold", 0.4, .bold), entry("BoldItalic", 0.4, [.bold, .italic]),
                       entry("Light", -0.4), entry("Regular", 0), entry("CondensedBold", 0.4, [.bold, .condensed])]
        func changed(_ index: Int, _ kinds: FontTraits.Kinds, _ mask: FontTraits.Kinds) -> String? {
            FontCatalog.face(among: entries, like: entries[index].traits, setting: kinds, in: mask)?.name
        }
        // The weight stays, unless how bold it is was asked for.
        #expect(changed(0, .italic, .italic) == "BlackItalic")
        #expect(changed(0, [.bold, .italic], [.bold, .italic]) == "BoldItalic")
        #expect(changed(1, [], [.bold, .italic]) == "Regular")
        // None is condensed and not bold, or condensed and slanted.
        #expect(changed(5, .condensed, .condensed) == nil && changed(2, .condensed, .condensed) == "CondensedBold")
        #expect(changed(6, [], .bold) == nil && changed(6, .italic, .italic) == nil)
    }

    @Test func rulesChangeTraits() throws {
        struct Heavy: FontCatalogRules {
            func traits(_ traits: FontTraits, weightClass: Double?, name: String, family: String, path: String?) -> FontTraits {
                var traits = traits
                if weightClass == 400, path != nil { traits.setWeight(0.5) }
                return traits
            }
        }
        let location = FontLocation(.file(path("Inter-Regular-Shaping")))
        let plain = try #require(FontCatalog().entry(at: location)), heavy = try #require(FontCatalog(rules: Heavy()).entry(at: location))
        #expect(plain.traits.weight == 0 && !plain.traits.kinds.contains(.bold) && heavy.traits.weight == 0.5 && heavy.traits.kinds.contains(.bold))
    }
}
#endif
