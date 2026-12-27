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
}
