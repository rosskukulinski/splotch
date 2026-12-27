import CoreGraphics
import Foundation
import Testing

@testable import ColoringKit

@Suite("Coloring session")
struct SessionTests {
    func session() -> ColoringSession {
        ColoringSession(page: PreparedPage.lineArt(squareArt(), size: 200))
    }

    @Test func fillColorsOnlyTheTappedRegion() throws {
        let session = session()
        #expect(session.fill(at: CGPoint(x: 100, y: 100), color: red) != nil)
        let image = try #require(session.compositeImage(includeLineArt: false))
        #expect(pixel(image, x: 100, y: 100) == red)
        #expect(pixel(image, x: 5, y: 5) == .white)
    }

    @Test func undoAndRedoRestoreExactly() throws {
        let session = session()
        session.fill(at: CGPoint(x: 100, y: 100), color: red)
        #expect(session.canUndo)
        session.undo()
        #expect(pixel(try #require(session.compositeImage(includeLineArt: false)), x: 100, y: 100) == .white)
        #expect(session.canRedo)
        session.redo()
        #expect(pixel(try #require(session.compositeImage(includeLineArt: false)), x: 100, y: 100) == red)
    }

    @Test func newEditsClearRedo() {
        let session = session()
        session.fill(at: CGPoint(x: 100, y: 100), color: red)
        session.undo()
        session.fill(at: CGPoint(x: 5, y: 5), color: blue)
        #expect(!session.canRedo)
    }

    @Test(arguments: [true, false])
    func stayInsideTheLines(_ stayInLines: Bool) throws {
        let session = session()
        let brush = BrushSettings(kind: .paint, color: blue, width: 10)
        session.beginStroke(at: StrokePoint(x: 100, y: 100), brush: brush, stayInLines: stayInLines)
        session.continueStroke(stride(from: 100, through: 4, by: -2).map { StrokePoint(x: CGFloat($0), y: 100) })
        session.endStroke()
        let image = try #require(session.compositeImage(includeLineArt: false))
        #expect(pixel(image, x: 100, y: 100) == blue)
        #expect((pixel(image, x: 10, y: 100) == .white) == stayInLines)
    }

    @Test func fillSitsUnderCrayonMarks() throws {
        let session = session()
        let brush = BrushSettings(kind: .paint, color: blue, width: 12)
        session.beginStroke(at: StrokePoint(x: 80, y: 100), brush: brush, stayInLines: true)
        session.continueStroke([StrokePoint(x: 120, y: 100)])
        session.endStroke()
        session.fill(at: CGPoint(x: 100, y: 70), color: red)
        let image = try #require(session.compositeImage(includeLineArt: false))
        #expect(pixel(image, x: 100, y: 100) == blue)
        #expect(pixel(image, x: 100, y: 70) == red)
    }

    @Test func eraserClearsFillAndInk() throws {
        let session = session()
        session.fill(at: CGPoint(x: 100, y: 100), color: red)
        let eraser = BrushSettings(kind: .eraser, color: .black, width: 16)
        session.beginStroke(at: StrokePoint(x: 90, y: 100), brush: eraser, stayInLines: false)
        session.continueStroke([StrokePoint(x: 110, y: 100)])
        session.endStroke()
        let image = try #require(session.compositeImage(includeLineArt: false))
        #expect(pixel(image, x: 100, y: 100) == .white)
        #expect(pixel(image, x: 100, y: 75) == red)
    }

    @Test func cancelledStrokesLeaveNoTrace() throws {
        let session = session()
        session.beginStroke(
            at: StrokePoint(x: 100, y: 100), brush: BrushSettings(kind: .marker, color: blue, width: 20), stayInLines: false)
        session.continueStroke([StrokePoint(x: 140, y: 100)])
        session.cancelStroke()
        #expect(session.isEmpty)
        #expect(!session.canUndo)
    }

    @Test func blankPagesFloodFillAroundTheKidsOwnLines() throws {
        let session = ColoringSession(page: .blank(size: 200))
        let brush = BrushSettings(kind: .paint, color: .black, width: 6)
        let ring = stride(from: 0.0, through: 2 * Double.pi + 0.2, by: 0.05).map {
            StrokePoint(x: 100 + 50 * CGFloat(cos($0)), y: 100 + 50 * CGFloat(sin($0)))
        }
        session.beginStroke(at: ring[0], brush: brush, stayInLines: false)
        session.continueStroke(Array(ring.dropFirst()))
        session.endStroke()
        session.fill(at: CGPoint(x: 100, y: 100), color: red)
        let image = try #require(session.compositeImage(includeLineArt: false))
        #expect(pixel(image, x: 100, y: 100) == red)
        #expect(pixel(image, x: 10, y: 10) == .white)
    }

    @Test func stampsLandAndUndo() throws {
        let session = session()
        session.stamp(.star, at: CGPoint(x: 100, y: 100), diameter: 40, color: red, stayInLines: true)
        #expect(pixel(try #require(session.compositeImage(includeLineArt: false)), x: 100, y: 100) == red)
        session.undo()
        #expect(session.isEmpty)
    }

    @Test func snapshotsMatchTheLiveComposite() throws {
        let session = session()
        session.fill(at: CGPoint(x: 100, y: 100), color: red)
        session.beginStroke(at: StrokePoint(x: 60, y: 60), brush: BrushSettings(kind: .marker, color: blue, width: 10), stayInLines: false)
        session.continueStroke([StrokePoint(x: 140, y: 60)])
        session.endStroke()
        let live = try #require(session.compositeImage())
        let snapshot = try #require(session.snapshot().render())
        for (x, y) in [(100, 100), (100, 60), (5, 5), (50, 100)] {
            let a = pixel(live, x: x, y: y), b = pixel(snapshot, x: x, y: y)
            #expect(
                abs(Int(a.r) - Int(b.r)) <= 2 && abs(Int(a.g) - Int(b.g)) <= 2 && abs(Int(a.b) - Int(b.b)) <= 2, "(\(x),\(y)) \(a) vs \(b)")
        }
        let thumb = try #require(session.snapshot().render(side: 50))
        #expect(thumb.width == 50 && thumb.height == 50)
    }

    @Test func layersRoundTripThroughPNG() throws {
        let session = session()
        session.fill(at: CGPoint(x: 100, y: 100), color: red)
        let layers = session.layerImages()
        let fillPNG = try #require(layers.fill.flatMap(PNG.encode))
        let restored = ColoringSession(page: PreparedPage.lineArt(squareArt(), size: 200))
        restored.restoreLayers(fill: PNG.decode(fillPNG), ink: nil)
        #expect(pixel(try #require(restored.compositeImage(includeLineArt: false)), x: 100, y: 100) == red)
        #expect(!restored.canUndo)
    }

    // MARK: - Every brush, whole images

    /// A page with something under the stroke: a filled square, and an ink band on bare paper left of it.
    /// The band is not on the fill because the eraser's soft edge really does change there on lift:
    /// `commit` fades fill and ink separately, while `composeTile` fades the two blended together.
    func paintedSession() -> ColoringSession {
        let session = session()
        session.fill(at: CGPoint(x: 100, y: 100), color: red)
        session.beginStroke(
            at: StrokePoint(x: 36, y: 60), brush: BrushSettings(kind: .paint, color: blue, width: 8), stayInLines: false)
        session.continueStroke([StrokePoint(x: 36, y: 140)])
        session.endStroke()
        return session
    }

    /// A wavy stroke that starts inside the square, crosses its left edge and the ink band,
    /// and ends near the page edge, with changing pressure.
    let wavyStroke: [StrokePoint] = stride(from: 130, through: 8, by: -4).map { (x: Int) -> StrokePoint in
        let phase = Double(x) / 12
        let y: Double = 100 + 12 * sin(phase)
        let pressure: Double = 0.55 + 0.3 * cos(phase)
        return StrokePoint(x: CGFloat(x), y: CGFloat(y), pressure: CGFloat(pressure))
    }

    func testBrush(_ kind: BrushKind) -> BrushSettings {
        BrushSettings(kind: kind, color: RGBA8(r: 40, g: 170, b: 90), width: 10)
    }

    func drawWavyStroke(in session: ColoringSession, kind: BrushKind, stayInLines: Bool) {
        session.beginStroke(at: wavyStroke[0], brush: testBrush(kind), stayInLines: stayInLines)
        session.continueStroke(Array(wavyStroke.dropFirst()))
    }

    func layerPixels(_ session: ColoringSession) throws -> [UInt8] {
        let layers = session.layerImages()
        return pixels(try #require(layers.fill)) + pixels(try #require(layers.ink))
    }

    /// How many bytes differ by more than `tolerance`. Tests expect a count of 0 rather than comparing
    /// the arrays, because a failed `#expect` would print both images.
    func differences(_ a: [UInt8], _ b: [UInt8], tolerance: Int = 0) -> Int {
        guard a.count == b.count else { return Swift.max(a.count, b.count) }
        var count = 0
        for i in a.indices where a[i] != b[i] {
            let difference: Int = abs(Int(a[i]) - Int(b[i]))
            if difference > tolerance { count += 1 }
        }
        return count
    }

    /// `endStroke()` draws one more segment, from the last midpoint to the last point: this is
    /// that segment plus the brush width (glitter's sparkles reach past the stroke's edge).
    func tailArea(_ kind: BrushKind, in page: PixelRect) -> PixelRect {
        let last = wavyStroke[wavyStroke.count - 1], previous = wavyStroke[wavyStroke.count - 2]
        let start = previous.point.midpoint(to: last.point)
        let segment = CGRect(origin: start, size: .zero).union(CGRect(origin: last.point, size: .zero))
        let width = testBrush(kind).strokeWidth(pressure: last.pressure)
        return PixelRect(enclosing: segment.insetBy(dx: -width, dy: -width)).clamped(width: page.width, height: page.height)
    }

    func blank(_ rect: PixelRect, in image: inout [UInt8], width: Int) {
        for y in rect.y..<rect.maxY {
            for i in (y * width + rect.x) * 4..<(y * width + rect.maxX) * 4 { image[i] = 0 }
        }
    }

    /// `composeTile` blends the live stroke and `commit` blends it into the ink layer with separate
    /// copies of the same math; if they drift apart, a stroke visibly changes when the child lifts.
    @Test(arguments: BrushKind.allCases, [true, false])
    func liveStrokeMatchesCommittedStroke(_ kind: BrushKind, stayInLines: Bool) throws {
        let session = paintedSession()
        let page = PixelRect.square(session.size)
        var before = pixels(try #require(session.composeTile(page)))
        drawWavyStroke(in: session, kind: kind, stayInLines: stayInLines)
        var live = pixels(try #require(session.composeTile(page)))
        session.endStroke()
        var committed = pixels(try #require(session.composeTile(page)))

        // A clipped stroke ends outside its region, so its tail is invisible and everything is compared.
        if !stayInLines {
            let tail = tailArea(kind, in: page)
            blank(tail, in: &before, width: page.width)
            blank(tail, in: &live, width: page.width)
            blank(tail, in: &committed, width: page.width)
        }
        #expect(differences(before, live) > 1000)
        // Unclipped strokes cross the ink band, whose antialiased edges round one step differently
        // when the stroke is merged into the ink before the paper shows through.
        #expect(differences(live, committed, tolerance: stayInLines ? 0 : 1) == 0)
    }

    /// The region mask is the third factor both copies apply. A stroke from inside the square can't check
    /// it: that mask is solid across almost its whole bounding box, which both copies clip to anyway.
    /// Outside the square, the box is the whole page and only the mask keeps paint out of the square.
    @Test(arguments: BrushKind.allCases)
    func liveStrokeMatchesCommittedStrokeAcrossAMaskedHole(_ kind: BrushKind) throws {
        let session = paintedSession()
        let page = PixelRect.square(session.size)
        let before = pixels(try #require(session.composeTile(page)))
        // From the paper left of the square, over the ink band and the square's left edge, to well inside it.
        session.beginStroke(at: StrokePoint(x: 12, y: 60), brush: testBrush(kind), stayInLines: true)
        session.continueStroke([StrokePoint(x: 48, y: 70), StrokePoint(x: 84, y: 80), StrokePoint(x: 120, y: 90)])
        let live = pixels(try #require(session.composeTile(page)))
        session.endStroke()
        let committed = pixels(try #require(session.composeTile(page)))

        // Only the part left of the square shows, and the eraser shows only on the ink band.
        #expect(differences(before, live) > 300)
        // The tail is inside the square, so it is masked out and the whole page is compared.
        // The ink band's edges may round one step differently, as above.
        #expect(differences(live, committed, tolerance: 1) == 0)
    }

    @Test(arguments: BrushKind.allCases)
    func undoAndRedoAreExactForEveryBrush(_ kind: BrushKind) throws {
        let session = paintedSession()
        let before = try layerPixels(session)
        drawWavyStroke(in: session, kind: kind, stayInLines: false)
        session.endStroke()
        let after = try layerPixels(session)
        #expect(differences(before, after) > 1000)
        session.undo()
        #expect(differences(try layerPixels(session), before) == 0)
        session.redo()
        #expect(differences(try layerPixels(session), after) == 0)
    }

    @Test func startOverEmptiesBothLayersAndUndoes() throws {
        let session = paintedSession()
        let before = try layerPixels(session)
        let layers = session.layerImages()
        for layer in [layers.fill, layers.ink] {
            #expect(pixels(try #require(layer)).contains { $0 != 0 })
        }
        session.clearAll()
        #expect(session.isEmpty)
        session.undo()
        #expect(differences(try layerPixels(session), before) == 0)
    }
}
