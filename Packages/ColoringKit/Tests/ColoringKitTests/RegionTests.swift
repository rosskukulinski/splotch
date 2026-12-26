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
}
