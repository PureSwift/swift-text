import SwiftTextFont
import Testing

@Suite struct OutlineBoundsTests {
    @Test func nothingDrawnHasNoBox() { #expect([GlyphOutline.Element]().bounds == nil) }

    @Test func linesReachTheirPoints() {
        let outline = [GlyphOutline.Element]([.move(to: .init(x: 1, y: 2)), .line(to: .init(x: -3, y: 8)), .line(to: .init(x: 5, y: 4)), .close])
        #expect(outline.bounds == GlyphBounds(left: -3, bottom: 2, right: 5, top: 8))
    }

    /// A curve's box is where it goes, not where its controls are.
    @Test func curvesStopShortOfTheirControls() throws {
        let quadratic = [GlyphOutline.Element]([.move(to: .init(x: 0, y: 0)), .quadCurve(to: .init(x: 10, y: 0), control: .init(x: 5, y: 10)), .close])
        let cubic = [GlyphOutline.Element]([.move(to: .init(x: 0, y: 0)),
                                            .curve(to: .init(x: 10, y: 0), control1: .init(x: 0, y: 8), control2: .init(x: 10, y: 8)), .close])
        #expect(abs(try #require(quadratic.bounds).top - 5) < 1e-9)
        #expect(abs(try #require(cubic.bounds).top - 6) < 1e-9)
    }
}
