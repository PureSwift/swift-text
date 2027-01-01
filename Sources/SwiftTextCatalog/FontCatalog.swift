#if Shaping
private import CFontConfig
private import FontConfig
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import SwiftText
import SwiftTextFont

/// What a system knows of its fonts that their files don't say.
public protocol FontCatalogRules: Sendable {

    /// Font files that FontConfig doesn't list.
    var otherFiles: [String] { get }

    /// The traits of a font, where they aren't those its file gives.
    ///
    /// - Parameters:
    ///   - traits: What its file says.
    ///   - weightClass: The class from 1 to 1000 that the weight was told by, if it was.
    ///   - name: The font's PostScript name.
    ///   - path: The font's file; `nil` for one from memory.
    func traits(_ traits: FontTraits, weightClass: Double?, name: String, family: String, path: String?) -> FontTraits
}

extension FontCatalogRules {

    public var otherFiles: [String] { [] }

    public func traits(_ traits: FontTraits, weightClass: Double?, name: String, family: String, path: String?) -> FontTraits { traits }
}

/// Fonts are as their files say.
public struct PlainRules: FontCatalogRules {
    public init() {}
}

/// The fonts there are: the machine's, which FontConfig finds, and those the program registers.
public final class FontCatalog: Sendable {
    /// The fonts of this machine and program, as their files describe them.
    public static let standard = FontCatalog()

    private let rules: any FontCatalogRules

    /// A catalog of its own, whose registered fonts are still those of the whole program for FontConfig.
    public init(rules: any FontCatalogRules = PlainRules()) { self.rules = rules }

    /// A font there is, without its file being opened.
    public struct Entry: Hashable, Sendable {
        /// Its PostScript name.
        public var name: String
        /// The names of its family and its style, and the two together.
        public var family: String, style: String, fullName: String
        /// How it differs from others of its family.
        public var traits: FontTraits
        /// Where it is.
        public var location: FontLocation

        public init(name: String, family: String, style: String, fullName: String, traits: FontTraits, location: FontLocation) {
            self.name = name
            self.family = family
            self.style = style
            self.fullName = fullName
            self.traits = traits
            self.location = location
        }

        /// Whether it is kept from lists of fonts, as those are whose names start with a period.
        public var isHidden: Bool { name.hasPrefix(".") || family.hasPrefix(".") }
    }

    /// Why a file couldn't be registered or unregistered.
    public enum RegistrationError: Error { case fileNotFound, unrecognizedFormat, alreadyRegistered, notRegistered }

    private struct State {
        var listed: [Entry]?
        var byName: [String: Int] = [:]
        var disabled: Set<String> = []
        var registered: [String] = []
        /// Fonts registered that are in no file.
        var added: [Entry] = []
        /// The numbers of each family's fonts in the list.
        var families: [String: [Int]] = [:]
        /// The numbers of the fonts that have a name as their own, their full one or their family's, by it in small letters.
        var named: [String: [Int]] = [:]
        /// The fonts left out of the list for one of the same name, where a registered file has one of the two: by the name in
        /// small letters.
        var copies: [String: [Entry]] = [:]
        var changes = 0
    }

    private let state = Locked(State())

    /// How often fonts were registered and unregistered. What was found among the fonts there were holds only
    /// for as long as this is the same.
    public var changeCount: Int { state.withLock { $0.changes } }

    // MARK: Listing

    /// Every font, one for each PostScript name.
    public var entries: [Entry] { state.withLock { list(&$0) } }

    private func list(_ state: inout State) -> [Entry] {
        if let listed = state.listed { return listed }
        let keys: [Pattern.Key] = [.family, .familyLanguage, .style, .styleLanguage, .fullName, .fullNameLanguage, .postScriptName, .file, .index, .weight, .slant, .width, .spacing]
        // Both a file's whole variable font and its named places are listed; the tables say where those are.
        var entries: [Entry] = [], byName: [String: Int] = [:]
        let found = FontConfiguration.current.fonts(keys: keys).compactMap(entry) + rules.otherFiles.flatMap(entries(inFile:))
        var copies: [String: [Entry]] = [:]
        func isRegistered(_ entry: Entry) -> Bool { entry.location.path.map(state.registered.contains) ?? false }
        for entry in found.sorted(by: { $0.name < $1.name }) {
            let name = entry.name.lowercased()
            guard let first = byName[name] else {
                byName[name] = entries.count
                entries.append(entry)
                continue
            }
            // A name is one font wherever a font is looked for by it. Only matching has the others.
            if entry.location != entries[first].location, isRegistered(entry) || isRegistered(entries[first]), copies[name]?.contains(entry) != true {
                copies[name, default: []].append(entry)
            }
        }
        for entry in state.added where byName[entry.name.lowercased()] == nil {
            byName[entry.name.lowercased()] = entries.count
            entries.append(entry)
        }
        // A font's own name finds it before another's full name does.
        for (index, entry) in entries.enumerated() {
            for name in [entry.fullName, "\(entry.family) \(entry.style)"].map({ $0.lowercased() }) where byName[name] == nil { byName[name] = index }
        }
        var named: [String: [Int]] = [:]
        for (index, entry) in entries.enumerated() {
            for name in Set([entry.name, entry.fullName, entry.family].map({ $0.lowercased() })) { named[name, default: []].append(index) }
        }
        (state.listed, state.byName, state.families, state.named) = (entries, byName, Dictionary(grouping: entries.indices) { entries[$0].family }, named)
        state.copies = copies
        return entries
    }

    /// The fonts of a file, with a variable one's at each place it names.
    private func entries(inFile path: String) -> [Entry] {
        guard let file = FontFile(path: path) else { return [] }
        return (0 ..< file.faceCount).flatMap { index -> [Entry] in
            guard let plain = FontTables(file: file, face: index, variations: [:]) else { return [] }
            let places = plain.instances.isEmpty ? [plain] : plain.instances.map { plain.at($0.location) }
            return places.compactMap { tables in
                // The place of the file's own defaults is beside the weight it is nearest.
                guard let name = tables.variedPostScriptName, !name.hasSuffix("-Default") else { return nil }
                return Entry(name: name, family: tables.family ?? name, style: tables.style ?? "Regular", fullName: tables.fullName ?? name, traits: traits(of: tables, path: path),
                             location: .init(.file(path), index: index, variations: tables.variations))
            }
        }
    }

    /// The font of a name, without its file being opened.
    public func entry(named name: String) -> Entry? {
        state.withLock { state in
            let entries = list(&state)
            return state.byName[name.lowercased()].map { entries[$0] }
        }
    }

    /// The fonts of a family, hidden or not.
    public func entries(ofFamily family: String) -> [Entry] {
        state.withLock { state in
            let entries = list(&state)
            return state.families[family]?.map { entries[$0] } ?? []
        }
    }

    /// The names of the fonts FontConfig knows to have some characters.
    public static func names(having characters: [Unicode.Scalar]) -> Set<String> {
        let pattern = Pattern()
        pattern.withUnsafePointer { pointer in
            guard let set = FcCharSetCreate() else { return }
            for scalar in characters { FcCharSetAddChar(set, scalar.value) }
            FcPatternAddCharSet(pointer, FC_CHARSET, set)
            FcCharSetDestroy(set)
        }
        return Set(FontConfiguration.current.fonts(matching: pattern, keys: [.postScriptName]).compactMap(\.postScriptName))
    }

    /// Forgets what was found among the fonts there were.
    private func changed(_ state: inout State) {
        state.listed = nil
        state.changes += 1
    }

    /// The traits of a face, as the rules have them.
    public func traits(of tables: FontTables, path: String?) -> FontTraits {
        let (traits, weightClass) = tables.classedTraits
        return rules.traits(traits, weightClass: weightClass, name: tables.variedPostScriptName ?? "", family: tables.family ?? "", path: path)
    }

    private func entry(_ pattern: Pattern) -> Entry? {
        guard var name = pattern.postScriptName, let path = pattern.file else { return nil }
        /// A name in English, which may be after others.
        func english(_ key: Pattern.Key, _ language: Pattern.Key) -> String? {
            // One of no language is what a font has in place of English.
            let languages = pattern.strings(for: language)
            return (languages.firstIndex(of: "en") ?? languages.firstIndex(of: "und")).flatMap { pattern.string(for: key, at: Int32($0)) } ?? pattern.string(for: key)
        }
        let family = english(.family, .familyLanguage) ?? name, index = Int(pattern.index ?? 0), instance = index >> 16
        var style = english(.style, .styleLanguage) ?? "Regular", fullName = english(.fullName, .fullNameLanguage) ?? "\(family) \(style)"
        var location = FontLocation(.file(path), index: index & 0xFFFF)
        func number(_ key: Pattern.Key) -> Double? { pattern.double(for: key) ?? pattern.integer(for: key).map(Double.init) }
        var weightClass: Double? = number(.weight).map(FontCatalog.weightClass) ?? 400
        var traits = FontTraits(slant: (number(.slant) ?? 0) > 0 ? FontTraits.italicSlant : 0)
        traits.setWeight(FontTraits.weight(class: weightClass ?? 400))
        traits.setWidth((FontTraits.width(class: FontTraits.widthClass(percent: number(.width) ?? 100)) * 10).rounded() / 10)
        if traits.slant > 0 { traits.kinds.insert(.italic) }
        if (number(.spacing) ?? 0) >= 90 { traits.kinds.insert(.monospaced) }
        if instance > 0 {
            guard let plain = FontLibrary.shared.face(at: location)?.tables, instance <= plain.instances.count else { return nil }
            let tables = plain.at(plain.instances[instance - 1].location)
            // The place that is the default is the font's own.
            guard tables.isVaried, let varied = tables.variedPostScriptName else { return nil }
            (name, style, fullName, location.variations) = (varied, tables.style ?? style, tables.fullName ?? varied, tables.variations)
            // FontConfig has weights only of axes that go by classes, which Skia's doesn't.
            (traits, weightClass) = tables.classedTraits
        } else if pattern.isVariable == true {
            // Listed for its axes; its default is listed too.
            return nil
        }
        traits = rules.traits(traits, weightClass: weightClass, name: name, family: family, path: path)
        return Entry(name: name, family: family, style: style, fullName: fullName, traits: traits, location: location)
    }

    /// The OS/2 class of one of FontConfig's weights.
    private static func weightClass(_ weight: Double) -> Double {
        let points: [(Double, Double)] = [(0, 100), (40, 200), (50, 300), (80, 400), (100, 500), (180, 600), (200, 700), (205, 800), (210, 900), (215, 1000)]
        for (low, high) in zip(points, points.dropFirst()) where weight <= high.0 {
            return low.1 + (high.1 - low.1) * max(weight - low.0, 0) / (high.0 - low.0)
        }
        return 1000
    }

    /// The languages a font has the letters of, in order.
    public func languages(of location: FontLocation) -> [String] {
        guard let path = location.path else { return [] }
        let wanted = Pattern()
        wanted.setString(path, for: .file)
        return FontConfiguration.current.fonts(matching: wanted, keys: [.index, .languages]).first { Int($0.index ?? 0) & 0xFFFF == location.index }?
            .languages().sorted() ?? []
    }

    /// Whether a font found by asking may be used.
    public func isEnabled(_ name: String) -> Bool { state.withLock { !$0.disabled.contains(name) } }

    /// Lets a font be found by asking, or not.
    public func setEnabled(_ name: String, _ isEnabled: Bool) {
        state.withLock { state in
            if isEnabled { state.disabled.remove(name) } else { state.disabled.insert(name) }
        }
    }

    // MARK: Finding

    /// The font of a PostScript name, a full name, or a variable font's name with a place on its axes.
    public func location(named name: String) -> FontLocation? {
        func known(_ name: String) -> FontLocation? {
            state.withLock { state in
                let entries = list(&state)
                return state.byName[name.lowercased()].map { entries[$0].location }
            }
        }
        if let location = known(name) { return location }
        for index in name.indices.reversed() where name[index] == "_" && index > name.startIndex {
            guard var base = known(String(name[..<index])),
                  let place = FontLibrary.shared.face(at: base)?.tables.location(named: String(name[name.index(after: index)...])) else { continue }
            base.variations.merge(place) { $1 }
            return base
        }
        return nil
    }

    /// The fonts a request is for, but for those disabled and the system's own.
    public func matches(_ request: FontRequest, ignoringTraits: Bool = false) -> [Entry] {
        if let name = request.name, name.contains("_"), state.withLock({ _ = list(&$0); return $0.byName[name.lowercased()] }) == nil, let location = location(named: name), let entry = entry(at: location) {
            return [entry]
        }
        let (entries, disabled, copies, registered) = state.withLock { state in
            let all = list(&state)
            // Each of these names must be one of the font's, so only the fonts that have it are looked at.
            guard let name = request.family ?? request.name ?? request.displayName else { return (all, state.disabled, state.copies, state.registered) }
            return (state.named[name.lowercased()]?.map { all[$0] } ?? [], state.disabled, state.copies, state.registered)
        }
        /// With the fonts of the same names that a registered file has, or that one has beside it.
        ///
        /// QUIRK: Core Text matches both a font and the one of a registered copy of its file, the registered one first. Observed on macOS 27.0.1
        /// with `CTFontDescriptorCreateMatchingFontDescriptors` for the family of Geneva and a copy of its file; `FontCatalogTests` pins it.
        func withCopies(_ found: [Entry]) -> [Entry] {
            guard !copies.isEmpty else { return found }
            return found.flatMap { entry -> [Entry] in
                guard let others = copies[entry.name.lowercased()] else { return [entry] }
                let all = [entry] + others
                func isRegistered(_ entry: Entry) -> Bool { entry.location.path.map(registered.contains) ?? false }
                return all.filter(isRegistered) + all.filter { !isRegistered($0) }
            }
        }
        let own = entries.filter { !disabled.contains($0.name) && (!$0.isHidden || request.name?.hasPrefix(".") == true || request.family?.hasPrefix(".") == true) }
        // A font that has just the name comes before a family of that name.
        if let name = request.name, case let exact = own.filter({ $0.name == name }), !exact.isEmpty {
            return withCopies(exact.filter { request.matches($0, ignoringTraits: ignoringTraits) })
        }
        return withCopies(FontCatalog.ordered(own.filter { request.matches($0, ignoringTraits: ignoringTraits) }))
    }

    /// Fonts with each family's together, the plainest first.
    static func ordered(_ entries: [Entry]) -> [Entry] {
        // A family's regular fonts are first, then the others from light to heavy, and those of other widths last;
        // upright ones are before slanted, as in Core Text (observed on macOS 27.0.1 with Helvetica Neue, Avenir Next
        // and Gill Sans).
        var families: [String: Int] = [:]
        for entry in entries where families[entry.family] == nil { families[entry.family] = families.count }
        let keys = entries.enumerated().map { index, entry in
            let traits = entry.traits
            return (families[entry.family]!, traits.width != 0 ? 2 : traits.weight != 0 ? 1 : 0, traits.weight, abs(traits.slant), index)
        }
        return keys.sorted { $0 < $1 }.map { entries[$0.4] }
    }

    /// A face, as the list would have it; `nil` if there is none there.
    public func entry(at location: FontLocation) -> Entry? {
        guard let face = FontLibrary.shared.face(at: location), let location = FontLibrary.shared.location(of: face) else { return nil }
        let tables = face.tables, name = tables.variedPostScriptName ?? tables.fullName ?? "Unknown"
        return Entry(name: name, family: tables.family ?? name, style: tables.style ?? "Regular", fullName: tables.fullName ?? name,
                     traits: traits(of: tables, path: location.path), location: location)
    }

    /// The font most like some traits: first as wide, then as slanted, then as heavy, and then of a design like theirs.
    public static func best(_ entries: [Entry], like traits: FontTraits) -> Entry? {
        func distance(_ entry: Entry) -> Double {
            abs(entry.traits.width - traits.width) * 40 + ((entry.traits.slant > 0) != (traits.slant > 0) ? 3 : 0) + abs(entry.traits.weight - traits.weight) * 2
                + (entry.traits.kinds.contains(.monospaced) != traits.kinds.contains(.monospaced) ? 0.5 : 0) + (entry.location.variations.isEmpty ? 0 : 0.01)
                + (entry.traits.designClass != traits.designClass ? 0.005 : 0)
        }
        return entries.enumerated().min { (distance($0.element), $0.offset) < (distance($1.element), $1.offset) }?.element
    }

    /// The font a request is best answered with. Traits none has are let go, unless they must be had.
    public func best(_ request: FontRequest, needsTraits: Bool = false) -> Entry? {
        let found = matches(request)
        return FontCatalog.best(found.isEmpty && !needsTraits ? matches(request, ignoringTraits: true) : found, like: request.traits)
    }

    /// The face of a family with some of the traits of another and some changed; `nil` where none has them.
    ///
    /// - Parameters:
    ///   - kinds: What it must be, of those in `changing`.
    ///   - changing: What isn't to be as in `traits`.
    public func face(ofFamily family: String, like traits: FontTraits, setting kinds: FontTraits.Kinds = [], in changing: FontTraits.Kinds = []) -> Entry? {
        FontCatalog.face(among: matches(FontRequest(family: family)), like: traits, setting: kinds, in: changing)
    }

    /// The same among the fonts of a family. One must be as bold, slanted and wide as is wanted in all, not only in what is changed.
    public static func face(among entries: [Entry], like traits: FontTraits, setting kinds: FontTraits.Kinds = [], in changing: FontTraits.Kinds = []) -> Entry? {
        let mask = changing.intersection(.ofFaces)
        let wanted = traits.kinds.subtracting(mask).union(kinds.intersection(mask)).intersection(.ofFaces)
        var traits = traits
        // What is asked for is looked for as it usually is, even where the other has it in its own way.
        if mask.contains(.bold) { traits.weight = wanted.contains(.bold) ? 0.4 : 0 }
        if mask.contains(.italic) { traits.slant = wanted.contains(.italic) ? FontTraits.italicSlant : 0 }
        if !mask.isDisjoint(with: [.condensed, .expanded]) {
            traits.width = wanted.contains(.condensed) ? -FontTraits.expandedWidth : wanted.contains(.expanded) ? FontTraits.expandedWidth : 0
        }
        traits.kinds = wanted
        let told = mask.union([.bold, .italic, .condensed, .expanded])
        let faces = entries.filter { mask.isEmpty || $0.traits.kinds.symmetricDifference(wanted).isDisjoint(with: told) }
        return FontCatalog.best(faces, like: traits)
    }

    // MARK: Standing in

    /// The first of some fonts that there is, or else what FontConfig has for a kind of font.
    ///
    /// - Parameter generic: `sans-serif`, `serif` or `monospace`; `nil` for none of those.
    public func location(ofFirst names: [String], orGeneric generic: String? = nil) -> FontLocation? {
        for name in names { if let location = location(named: name) { return location } }
        guard let generic else { return nil }
        let pattern = Pattern()
        pattern.family = generic
        return FontCatalog.match(pattern) ?? entries.lazy.filter { !$0.isHidden }.map(\.location).first { FontLibrary.shared.face(at: $0) != nil }
    }

    private static func match(_ pattern: Pattern) -> FontLocation? {
        let configuration = FontConfiguration.current
        _ = configuration.substitute(pattern: pattern, kind: FcMatchPattern)
        pattern.defaultSubstitutions()
        return configuration.match(pattern).flatMap(location).flatMap { FontLibrary.shared.face(at: $0) == nil ? nil : $0 }
    }

    /// The face of a font FontConfig has prepared for use.
    private static func location(_ pattern: Pattern) -> FontLocation? {
        guard let path = pattern.file else { return nil }
        var place: [UInt32: Double] = [:]
        for axis in pattern.string(for: "fontvariations")?.split(separator: ",") ?? [] {
            let parts = axis.split(separator: "=")
            if parts.count == 2, let value = Double(parts[1]) { place[FontFile.tag(String(parts[0]))] = value }
        }
        return FontLocation(.file(path), index: Int(pattern.index ?? 0) & 0xFFFF, variations: place)
    }

    // MARK: Registering

    /// The files the program has registered, in order.
    public var registeredPaths: [String] { state.withLock { $0.registered } }

    /// Adds a font file's fonts to those there are.
    public func register(path: String) throws(RegistrationError) {
        guard FileManager.default.isReadableFile(atPath: path) else { throw .fileNotFound }
        guard !registeredPaths.contains(path) else { throw .alreadyRegistered }
        FontLibrary.shared.forget(path: path)
        guard !FontLibrary.shared.faces(in: .file(path)).isEmpty else { throw .unrecognizedFormat }
        state.withLock { state in
            state.registered.append(path)
            FontConfiguration.current.addApplicationFont(file: path)
            changed(&state)
        }
    }

    /// Adds a font that is in memory. One that is there already may be added again.
    public func register(_ location: FontLocation) {
        guard let entry = entry(at: location) else { return }
        state.withLock { state in
            if !state.added.contains(entry) { state.added.append(entry) }
            changed(&state)
        }
    }

    /// Takes a font that was added away.
    public func unregister(name: String) throws(RegistrationError) {
        let wasThere = state.withLock { state -> Bool in
            guard let index = state.added.firstIndex(where: { $0.name == name }) else { return false }
            state.added.remove(at: index)
            changed(&state)
            return true
        }
        if !wasThere { throw .notRegistered }
    }

    /// Takes a registered file's fonts away.
    public func unregister(path: String) throws(RegistrationError) {
        let wasThere = state.withLock { state -> Bool in
            guard let index = state.registered.firstIndex(of: path) else { return false }
            state.registered.remove(at: index)
            // FontConfig takes away all of a program's fonts or none.
            FontConfiguration.current.removeApplicationFonts()
            for path in state.registered { FontConfiguration.current.addApplicationFont(file: path) }
            changed(&state)
            return true
        }
        if !wasThere { throw .notRegistered }
    }
}

private extension Pattern.Key {
    /// The languages of a font's names, in the order the names are.
    static let familyLanguage = Pattern.Key(rawValue: "familylang"), styleLanguage = Pattern.Key(rawValue: "stylelang"), fullNameLanguage = Pattern.Key(rawValue: "fullnamelang")
}
#endif
