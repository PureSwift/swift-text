# swift-text

Text layout in Swift: attributed text in, positioned glyphs out. [HarfBuzz](https://harfbuzz.github.io) shapes the text, [FreeType](https://freetype.org) reads the fonts and [FontConfig](https://www.freedesktop.org/wiki/Software/fontconfig/) finds them. It depends on no other text system, and its results are tested against Apple's Core Text.

So far it shapes text. Right-to-left order in lines that mix directions, line breaking and paragraphs come next.

## Requirements

Swift 6, and HarfBuzz, FreeType and FontConfig: `brew install harfbuzz freetype fontconfig` on macOS 15 or later, `apt install libharfbuzz-dev libfreetype-dev libfontconfig-dev` on Linux.

## Usage

```swift
import SwiftText

let face = try FontFace(path: "/path/to/font.ttf")        // or data:, index: for .ttc, variations:
let style = TextStyle(font: Font(face: face, size: 17))
var text = StyledText("Hello, สวัสดี", style: style)

let shaper = TextShaper()
for run in shaper.shape(text) {
    run.font                  // the style's font, or a fallback for characters it lacks
    run.range                 // the UTF-16 units it draws
    for (glyph, position) in zip(run.glyphs, run.positions) {
        glyph.id              // the glyph's index in the font
        glyph.stringIndex     // the UTF-16 index of its character
        position              // where to draw it, from the run's left end on the baseline
    }
}
```

A `FontFace` is equal only to itself, so make each once and keep it. Keep the shaper too: it remembers what it shaped, so measuring the same text again is cheap. Both can be used from several threads at once.

A `TextStyle` can also give a language and OpenType features:

```swift
text.setStyle(TextStyle(font: style.font, language: "tr", features: [FontFeature("liga", 0)]), in: 0 ..< 5)
```

Missing characters go to the installed font FontConfig finds closest. `TextShaper(fallback:)` takes another choice, such as a `FallbackList` of faces.

### What it does with a text

1. Splits it where the style or script changes, following [Unicode's Annex 24](https://www.unicode.org/reports/tr24/): spaces, punctuation and marks go with the script around them.
2. Finds a font for each character the style's font lacks, keeping marks with their bases.
3. Shapes each part with HarfBuzz, which sees the text around it, so that Arabic letters join across a change of style.

Tabs and line ends take a place in the text but no width, as in Core Text before layout.

### Not yet

- The direction of text is its script's. Digits among Arabic or Hebrew letters come out in the wrong order until the bidirectional algorithm is in.
- Emoji and text presentation selectors don't affect which font is chosen.

## Testing

```sh
swift test --disable-xctest
```

Each text in `ShapingCases.swift` is shaped here and by Core Text with the same font file. Glyphs, fonts, string indexes and order must be equal, and positions within 0.01 points at 100 points. Elsewhere than on a Mac, Core Text's answers come from `Resources/CoreTextAnswers.json`. After changing the cases, save them again on a Mac:

```sh
SWIFT_TEXT_SAVE_ANSWERS=$PWD/Tests/SwiftTextTests/Resources/CoreTextAnswers.json swift test --disable-xctest --filter savesAnswers
```

The test fonts are Inter and parts of Noto Sans, under the SIL Open Font License (`Inter-OFL.txt` and `Noto-OFL.txt`).

`Sources/SwiftText/UnicodeTables.swift` is generated from Unicode 17's data by `Scripts/generate-unicode-tables.py`.

## License

MIT. The Unicode tables are under the [Unicode License](LICENSE-Unicode.txt).
