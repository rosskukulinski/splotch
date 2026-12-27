import CoreGraphics
import Foundation
import Testing

@testable import ColoringKit

@Suite("Regions")
struct RegionTests {
    @Test func closedSquareHasInsideAndOutside() throws {
        let regions = try #require(PreparedPage.lineArt(squareArt(), size: 200).regions)
        #expect(regions.regionCount == 2)
        let inside = regions.label(x: 100, y: 100), outside = regions.label(x: 5, y: 5)
        #expect(inside != 0 && outside != 0 && inside != outside)
        #expect(regions.touchesEdge[Int(outside)])
        #expect(!regions.touchesEdge[Int(inside)])
    }

    @Test func aGapMergesTheRegions() throws {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 330, y: 250))
        path.addLine(to: CGPoint(x: 750, y: 250))
        path.addLine(to: CGPoint(x: 750, y: 750))
        path.addLine(to: CGPoint(x: 250, y: 750))
        path.addLine(to: CGPoint(x: 250, y: 330))
        let page = PreparedPage.lineArt(LineArt(elements: [.outline(path, width: 20)]), size: 200)
        #expect(page.regions?.regionCount == 1)
    }

    @Test func crossMakesFourQuadrants() throws {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 500, y: -10))
        path.addLine(to: CGPoint(x: 500, y: 1010))
        path.move(to: CGPoint(x: -10, y: 500))
        path.addLine(to: CGPoint(x: 1010, y: 500))
        let page = PreparedPage.lineArt(LineArt(elements: [.outline(path, width: 16)]), size: 256)
        #expect(page.regions?.regionCount == 4)
    }

    @Test func specksBecomeWalls() throws {
        var art = squareArt()
        art.elements.append(.outline(CGPath(ellipseIn: CGRect(x: 488, y: 488, width: 24, height: 24), transform: nil), width: 8))
        let regions = try #require(PreparedPage.lineArt(art, size: 200).regions)
        #expect(regions.regionCount == 2)
    }

    @Test func tappingALineFindsTheNearestRegion() throws {
        let regions = try #require(PreparedPage.lineArt(squareArt(), size: 200).regions)
        // x = 50 is the middle of the left wall (250 / 1000 * 200).
        #expect(regions.label(x: 50, y: 100) == 0)
        #expect(regions.nearestLabel(x: 50, y: 100, searchRadius: 6) != 0)
    }

    @Test func masksGrowUnderLinesButNeverIntoNeighbours() throws {
        let regions = try #require(PreparedPage.lineArt(squareArt(), size: 200).regions)
        let inside = regions.label(x: 100, y: 100)
        let mask = try #require(regions.mask(for: inside, dilation: 3))
        #expect(mask.pixelCount > regions.areas[Int(inside)])
        for y in 0..<200 {
            for x in 0..<200 where mask.value(x: x, y: y) != 0 {
                let label = regions.label(x: x, y: y)
                #expect(label == inside || label == 0)
            }
        }
    }

    @Test func importedRasterArtIsLevelledAndSealed() throws {
        // Gray "pencil" outline with a one-pixel gap: the dilation should seal it.
        let side = 120
        var gray = [UInt8](repeating: 250, count: side * side)
        for i in 20..<100 {
            gray[20 * side + i] = 60
            gray[99 * side + i] = 60
            gray[i * side + 99] = 60
            if i != 60 { gray[i * side + 20] = 60 }
        }
        let provider = CGDataProvider(data: Data(gray) as CFData)!
        let image = CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )!
        let page = PreparedPage.raster(image, size: 240)
        #expect(page.regions?.regionCount == 2)
    }

    /// A gray image from a per-pixel function (0 = black, 255 = white).
    func grayImage(_ side: Int, _ value: (Int, Int) -> UInt8) -> CGImage {
        var pixels = [UInt8](repeating: 255, count: side * side)
        for y in 0..<side { for x in 0..<side { pixels[y * side + x] = value(x, y) } }
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
            provider: CGDataProvider(data: Data(pixels) as CFData)!, decode: nil,
            shouldInterpolate: false, intent: .defaultIntent
        )!
    }

    @Test func photosWithUnevenLightingStayPaper() throws {
        // Paper fades from bright (left) to a dim 140 (right); the outline is 30% of local paper.
        let image = grayImage(400) { x, y in
            let paper = 250 - 110 * x / 399
            let onLine =
                (y >= 100 && y < 108 || y >= 292 && y < 300) && x >= 100 && x < 300
                || (x >= 100 && x < 108 || x >= 292 && x < 300) && y >= 100 && y < 300
            return UInt8(onLine ? paper * 3 / 10 : paper)
        }
        let page = PreparedPage.raster(image, size: 400)
        #expect(page.regions?.regionCount == 2)
        let coverage = try #require(page.coverage)
        // Dim paper near the right edge must not turn into gray "ink".
        #expect(coverage[200 * 400 + 380] < 32)
        #expect(coverage[200 * 400 + 250] < 32)
    }

    @Test func bigBlackShapesStayInk() throws {
        let image = grayImage(400) { x, y in (x >= 100 && x < 300 && y >= 100 && y < 300) ? 20 : 245 }
        let page = PreparedPage.raster(image, size: 400)
        let coverage = try #require(page.coverage)
        #expect(coverage[200 * 400 + 200] > 200)
        #expect(page.regions?.regionCount == 1)
    }
}
