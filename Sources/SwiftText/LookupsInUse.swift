#if Shaping
private import CHarfBuzz
import SwiftTextFont

/// Which lookups of a font's `GSUB` and `GPOS` tables HarfBuzz uses for Latin text without features of its own.
struct LookupsInUse {
    private(set) var substitutions: [Int] = []
    private(set) var places: [Int] = []

    /// The tables that tell.
    private final class Tables {
        let tables: FontTables

        init(_ tables: FontTables) { self.tables = tables }

        static let names = ["GSUB", "GPOS", "GDEF", "fvar", "avar", "maxp", "head"]

        func blob(_ tag: hb_tag_t) -> OpaquePointer? {
            let name = String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: tag >> $0) }, as: UTF8.self)
            guard Self.names.contains(name), let table = tables.table(name) else { return nil }
            return table.withUnsafeBytes { bytes in
                hb_blob_create(bytes.baseAddress?.assumingMemoryBound(to: CChar.self), UInt32(bytes.count), HB_MEMORY_MODE_DUPLICATE, nil, nil)
            }
        }
    }

    init(_ tables: FontTables) {
        guard tables.table("GSUB") != nil || tables.table("GPOS") != nil else { return }
        let source = Unmanaged.passRetained(Tables(tables))
        let face = hb_face_create_for_tables({ _, tag, source in source.flatMap { Unmanaged<Tables>.fromOpaque($0).takeUnretainedValue().blob(tag) } }, source.toOpaque()) {
            $0.map { Unmanaged<Tables>.fromOpaque($0).release() }
        }
        defer { hb_face_destroy(face) }
        let font = hb_font_create(face)
        defer { hb_font_destroy(font) }
        let variations = tables.variations.map { hb_variation_t(tag: $0.key, value: Float($0.value)) }
        if !variations.isEmpty { hb_font_set_variations(font, variations, UInt32(variations.count)) }
        var count: UInt32 = 0
        let places = hb_font_get_var_coords_normalized(font, &count)
        var segment = hb_segment_properties_t()
        segment.direction = HB_DIRECTION_LTR
        segment.script = HB_SCRIPT_LATIN
        segment.language = hb_language_from_string("und", -1)
        // These are only on beside a fraction slash.
        let off = (["frac", "numr", "dnom"] as [String]).map { hb_feature_t(tag: hb_tag_from_string($0, 4), value: 0, start: 0, end: .max) }
        let plan = hb_shape_plan_create2(face, &segment, off, UInt32(off.count), places, count, nil)
        defer { hb_shape_plan_destroy(plan) }
        func lookups(_ table: String) -> [Int] {
            let found = hb_set_create()
            defer { hb_set_destroy(found) }
            hb_ot_shape_plan_collect_lookups(plan, hb_tag_from_string(table, 4), found)
            var lookups: [Int] = [], lookup = hb_codepoint_t.max
            while hb_set_next(found, &lookup) != 0 { lookups.append(Int(lookup)) }
            return lookups
        }
        (substitutions, self.places) = (lookups("GSUB"), lookups("GPOS"))
    }
}
#endif
