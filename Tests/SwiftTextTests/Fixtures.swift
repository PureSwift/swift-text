#if Shaping
import Foundation
@testable import SwiftText

/// The fonts in `Resources`, all under the SIL Open Font License: Inter (`Inter-OFL.txt`), and parts
/// of Noto Sans' Arabic, Devanagari, Hebrew and Thai (`Noto-OFL.txt`).
enum Fixtures {

    static let inter = "Inter-Regular-Shaping"
    static let arabic = "NotoSansArabic-Subset"
    static let devanagari = "NotoSansDevanagari-Subset"
    static let hebrew = "NotoSansHebrew-Subset"
    static let thai = "NotoSansThai-Subset"
    static let all = [inter, arabic, devanagari, hebrew, thai]

    static func path(_ name: String, _ type: String = "ttf") -> String {
        Bundle.module.url(forResource: name, withExtension: type, subdirectory: "Resources")!.path
    }

    /// Each font once, as faces are equal only to themselves.
    static let faces: [String: FontFace] = Dictionary(uniqueKeysWithValues: all.map {
        ($0, try! FontFace(path: path($0)))
    })

    static func face(_ name: String) -> FontFace { faces[name]! }

    /// A shaper that falls back only to the fonts here, so results don't depend on the machine's.
    static let shaper = TextShaper(fallback: FallbackList(all.map(face)))

    static func items(in text: StyledText) -> [TextShaper.Item] {
        shaper.items(in: text, directions: DirectionalText(text.units, direction: .natural))
    }
}
#endif
