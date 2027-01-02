# swift-text

Text layout in Swift: attributed text in, positioned glyphs out. [HarfBuzz](https://harfbuzz.github.io) shapes the text, [FreeType](https://freetype.org) reads the fonts and [FontConfig](https://www.freedesktop.org/wiki/Software/fontconfig/) finds them. It depends on no other text system, and its results are tested against Apple's Core Text.

It shapes text, breaks it into lines, with right-to-left text in order, tab stops and places for carets, and sets paragraphs in frames of any shape.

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

### Frames

A `Framesetter` sets paragraphs in a shape, from its top:

```swift
var paragraph = ParagraphStyle()
paragraph.alignment = .justified
paragraph.firstLineIndent = 20
paragraph.lineSpacing = 4

let framesetter = Framesetter(typesetter, style: paragraph)
let size = framesetter.size(width: 320)                        // the room the text needs
let frame = framesetter.frame(in: FrameShape(width: 320, height: size.height))
for placed in frame.lines {
    draw(placed.line, at: placed.origin)                       // the left end of its baseline, y up
}
```

`Framesetter(_:metrics:style:)` takes a style for each paragraph, and how tall lines are if not as their fonts have them. A style also has tail indents, least, most and multiplied line heights, spacing between paragraphs, and what becomes of one too long for its line: words or characters go on in the next, or it is clipped or cut with an ellipsis.

A `FrameShape` is any path, with others for text to go around:

```swift
let picture = FrameShape.Outline([.move(to: Point(x: 100, y: 100)), /* ... */ .close], width: 10)  // kept 5 points clear
let shape = FrameShape(FrameShape.Outline(page), excluding: [picture])
```

`progression: .rightToLeft` has lines run down and follow one another to the left, for vertical text.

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

Missing characters go to the installed font FontConfig finds closest. `TextShaper(fallback:)` takes another choice, such as a `FallbackList` of faces, and a font's own `fallbacks` are looked in before either.

### Attributed text

An `AttributedText` has what a font alone doesn't say: tracking, baselines moved up or down, ligatures, directions, upright vertical text, ruby and glyphs of your choice. Its lines and frames are measured as Core Text's are.

```swift
var attributes = AttributedText.Attributes(font: font)
attributes.tracking = 1.5                                 // kerning stays on
attributes.isVertical = true                              // upright, in a line to be turned a quarter clockwise

let small = AttributedText("かんじ", attributes: .init(font: Font(face: face, size: 8)))
attributes.ruby = Ruby(alignment: .center, texts: [.before: small.line()])

let line = AttributedText("漢字", attributes: attributes).line()
for run in line.runs {
    for glyph in run.glyphs { draw(glyph.id, in: run.font, at: run.origin(of: glyph)) }
    for ruby in run.rubies { draw(ruby.line, at: ruby.origin) }
}
```

A `Font` can have a matrix, line heights and tracking of its own, and a `FontFallback` can adjust the fonts it finds in the same way.

### Reading font files

The `SwiftTextFont` module is pure Swift and needs none of the C libraries. `SfntFont` reads a font's characters and outlines, and `FontTables` what else its file says:

```swift
import SwiftTextFont

let file = FontFile(FontData(bytes))!                     // or FontData(unsafeMemory:owner:), for a mapped file
let tables = FontTables(file: file, face: 0, variations: [FontFile.tag("wght"): 700])!
tables.fullName               // names, in the languages asked for
tables.metrics                // heights, in units; unitsPerEm of them make the font's size
tables.axes                   // and instances, the places on them that have names
tables.layoutFeatures         // the OpenType features it has
tables.verticalAdvance(12)    // and origins, for text that goes down
let colors = ColorGlyphs(glyphCount: tables.glyphCount) { tables.table($0) }
colors?.picture(12, pixelsPerEm: 40)                      // or layers(_:), for a glyph of several colors
```

### Finding fonts

The `SwiftTextCatalog` module lists the machine's fonts, which FontConfig finds, and those a program registers, and finds them by name, family and traits:

```swift
import SwiftTextCatalog

let catalog = FontCatalog.standard
try catalog.register(path: "Fonts/Inter.ttf")
let bold = catalog.face(ofFamily: "Inter", like: FontTraits(), setting: .bold, in: .bold)!
let face = FontLibrary.shared.face(at: bold.location)!    // a FontFace, opened once
```

What a system says of its fonts that their files don't can be given as `FontCatalogRules`.

### What it does with a text

1. Finds the direction of each paragraph and character, following [Annex 9](https://www.unicode.org/reports/tr9/) of Unicode, and splits the text where it changes.
2. Splits it where the style or script changes, following [Annex 24](https://www.unicode.org/reports/tr24/): spaces, punctuation and marks go with the script around them.
3. Finds a font for each character the style's font lacks, keeping marks with their bases. A font that was used just before is used again for all it has, so that Japanese text stays in one.
4. Shapes each part with HarfBuzz, which sees the text around it, so that Arabic letters join across a change of style.
5. Breaks lines where [Annex 14](https://www.unicode.org/reports/tr14/) allows, and puts each line's parts in order.
6. Makes a justified line as wide as asked, at its spaces first and then between letters. Arabic letters stay joined: tatweels fill the room between them, or what the font's `just` table says.

Line ends take a place in the text but no width. A tab has its width only in a line, where it goes to the next tab stop.

### Not yet

- Core Text gives each script a run of its own in a few fonts, such as Tahoma and STIX Two Text. Here, those of one font are always one run.
- In a shape, where text of several sizes or with tabs is beside a hole, or a gap is narrower than a character, some lines break at other places than Core Text's.
- A `Typesetter` sets vertical text turned on its side; only an `AttributedText` has upright characters.
- Where letters are made to run the other way, as with `Direction(isRightToLeft: true, isOverride: true)`, accents that a font has no whole letters for can be in another place than Core Text's, and so can ligatures of fonts that have both a `GSUB` and a `kern` table.
- Emoji and text presentation selectors don't affect which font is chosen.

## Testing

```sh
swift test --disable-xctest
```

Each text in `ShapingCases.swift` is shaped here and by Core Text with the same font file. Glyphs, fonts, string indexes and order must be equal, and positions within 0.01 points at 100 points. Those in `LineCases.swift` are also broken into lines at 21 widths, and their breaks, lines, carets and clicks compared, and those in `SettingCases.swift` are set with kerning, tab stops and boxes, cut and justified. Those in `FrameCases.swift` are set in frames with each paragraph setting, in shapes, around others and vertically, and their lines' places and heights, and the size they need, compared. The few things Core Text does that this doesn't follow are named there, with why. Elsewhere than on a Mac, Core Text's answers come from `Resources/CoreTextAnswers.json`. After changing the cases, save them again on a Mac:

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
