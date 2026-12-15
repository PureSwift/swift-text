# swift-text

Text layout in Swift: attributed text in, positioned glyphs out. [HarfBuzz](https://harfbuzz.github.io) shapes the text, [FreeType](https://freetype.org) reads the fonts and [FontConfig](https://www.freedesktop.org/wiki/Software/fontconfig/) finds them. It depends on no other text system, and its results are tested against Apple's Core Text.

So far it shapes text and breaks it into lines, with right-to-left text in order, tab stops and places for carets. Paragraphs, with alignment and line spacing, come next.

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

### Lines

A `Typesetter` shapes a text once and breaks it into lines:

```swift
let typesetter = Typesetter(text, shaper: shaper)         // or direction: .rightToLeft
for line in typesetter.lines(width: 320) {
    line.range                // the UTF-16 units it draws, with the spaces or line end after them
    line.width                // and ascent, descent, leading, trailingWhitespaceWidth
    for placed in line.runs { // from left to right
        placed.run            // a GlyphRun
        placed.x              // where its left end is
    }
    line.caret(at: 3)         // where a caret goes; two places between text of two directions
    line.index(at: 25)        // the index a click there is closest to
}
```

For lines of different widths, `lineBreak(from:width:)` gives each line's end and `line(_:)` the line. `clusterBreak(from:width:)` breaks between any two characters.

Thai, Lao, Khmer and Burmese write no spaces between words, and finding those takes a dictionary, which this doesn't have. Give `Typesetter(_:words:)` a function that finds them, such as one that calls ICU.

A line can also be cut or stretched to a width:

```swift
let token = Typesetter(StyledText("…", style: style), shaper: shaper).line(0 ..< 1)
typesetter.truncatedLine(0 ..< 20, width: 100, at: .middle, token: token)
typesetter.justifiedLine(0 ..< 20, width: 320)
```

### Styles and fonts

A `TextStyle` can also give a language and OpenType features:

```swift
text.setStyle(TextStyle(font: style.font, language: "tr", features: [FontFeature("liga", 0)]), in: 0 ..< 5)
```

It also gives what a line does with the text:

```swift
var style = style
style.kerning = 2                                         // points after each character; 0 turns kerning off
style.tabs = TabStops([TabStop(at: 100), TabStop(at: 300, alignment: .end)], interval: 50)
style.box = Box(width: 40, ascent: 30, descent: 10)       // room in place of each character, as for a picture
style.tag = 1                                             // your own number; each run is in one tag's text
```

Missing characters go to the installed font FontConfig finds closest. `TextShaper(fallback:)` takes another choice, such as a `FallbackList` of faces.

### What it does with a text

1. Finds the direction of each paragraph and character, following [Annex 9](https://www.unicode.org/reports/tr9/) of Unicode, and splits the text where it changes.
2. Splits it where the style or script changes, following [Annex 24](https://www.unicode.org/reports/tr24/): spaces, punctuation and marks go with the script around them.
3. Finds a font for each character the style's font lacks, keeping marks with their bases.
4. Shapes each part with HarfBuzz, which sees the text around it, so that Arabic letters join across a change of style.
5. Breaks lines where [Annex 14](https://www.unicode.org/reports/tr14/) allows, and puts each line's parts in order.

Line ends take a place in the text but no width. A tab has its width only in a line, where it goes to the next tab stop.

### Not yet

- Justifying a line narrower than it is, or so wide that its spaces grow by more than half the font's size, doesn't share the difference between spaces and letters just as Core Text does.
- Emoji and text presentation selectors don't affect which font is chosen.

## Testing

```sh
swift test --disable-xctest
```

Each text in `ShapingCases.swift` is shaped here and by Core Text with the same font file. Glyphs, fonts, string indexes and order must be equal, and positions within 0.01 points at 100 points. Those in `LineCases.swift` are also broken into lines at 21 widths, and their breaks, lines, carets and clicks compared, and those in `SettingCases.swift` are set with kerning, tab stops and boxes, cut and justified. The few things Core Text does that this doesn't follow are named there, with why. Elsewhere than on a Mac, Core Text's answers come from `Resources/CoreTextAnswers.json`. After changing the cases, save them again on a Mac:

```sh
SWIFT_TEXT_SAVE_ANSWERS=$PWD/Tests/SwiftTextTests/Resources/CoreTextAnswers.json swift test --disable-xctest --filter savesAnswers
```

Unicode's own tests of directions and line breaks run when `SWIFT_TEXT_UCD` is a directory with `BidiTest.txt`, `BidiCharacterTest.txt` (from [ucd](https://www.unicode.org/Public/17.0.0/ucd/)) and `LineBreakTest.txt` (from `ucd/auxiliary`). There are 800,000 cases, so use a release build:

```sh
SWIFT_TEXT_UCD=/path/to/files swift test -c release -Xswiftc -enable-testing --disable-xctest --filter ConformanceTests
```

The test fonts are Inter and parts of Noto Sans, under the SIL Open Font License (`Inter-OFL.txt` and `Noto-OFL.txt`).

`Sources/SwiftText/UnicodeTables.swift` is generated from Unicode 17's data by `Scripts/generate-unicode-tables.py`.

## License

MIT. The Unicode tables are under the [Unicode License](LICENSE-Unicode.txt).
