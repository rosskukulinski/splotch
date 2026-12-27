import CoreGraphics
import Foundation
import Testing

@testable import ColoringKit

@Suite("Path data")
struct PathDataTests {
    @Test func absoluteAndRelativeLines() throws {
        let path = try PathData.parse("M10 10 L110 10 l0 100 h-100 z")
        #expect(path.boundingBoxOfPath == CGRect(x: 10, y: 10, width: 100, height: 100))
    }

    @Test func packedNumbersAndFlags() throws {
        // "1.5.5" is 1.5 then .5; "-1-2" is -1 then -2; arc flags may be packed ("11").
        let path = try PathData.parse("M0 0L1.5.5l-1-2M50 50a10 10 0 1110 10")
        #expect(!path.isEmpty)
    }

    @Test func twoHalfArcsMakeACircle() throws {
        let path = try PathData.parse("M100 200 A100 100 0 1 0 300 200 A100 100 0 1 0 100 200 Z")
        let box = path.boundingBoxOfPath
        #expect(abs(box.minX - 100) < 0.5 && abs(box.maxX - 300) < 0.5)
        #expect(abs(box.minY - 100) < 0.5 && abs(box.maxY - 300) < 0.5)
    }

    @Test func smoothCurvesReflectTheirControlPoint() throws {
        let path = try PathData.parse("M0 0 C 0 100 100 100 100 0 S 200 -100 200 0")
        let box = path.boundingBoxOfPath
        #expect(box.maxY > 70 && box.minY < -70)
    }

    @Test func truncatedDataThrows() {
        #expect(throws: SVGError.self) { try PathData.parse("M10 10 L") }
    }
}

@Suite("SVG subset")
struct SVGTests {
    @Test func stylesInheritanceAndIgnoredElements() throws {
        let svg = """
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100">
              <g stroke="#000" fill="none" stroke-width="4" transform="translate(10 0)">
                <rect x="0" y="0" width="50" height="50"/>
                <circle cx="100" cy="50" r="20" style="fill:#fff;stroke-width:2"/>
              </g>
              <defs><circle cx="1" cy="1" r="1"/></defs>
              <text x="0" y="0">ignored</text>
            </svg>
            """
        let art = try SVGLineArt.parse(string: svg)
        #expect(art.viewBox == CGRect(x: 0, y: 0, width: 200, height: 100))
        #expect(art.elements.count == 2)
        #expect(art.elements[0].fill == nil)
        #expect(art.elements[0].stroke == .black)
        #expect(art.elements[0].strokeWidth == 4)
        #expect(art.elements[0].transform.tx == 10)
        #expect(art.elements[1].fill == .white)
        #expect(art.elements[1].strokeWidth == 2)
    }

    @Test func defaultFillIsBlackLikeRealSVG() throws {
        let art = try SVGLineArt.parse(string: #"<svg viewBox="0 0 10 10"><rect width="5" height="5"/></svg>"#)
        #expect(art.elements.first?.fill == .black)
        #expect(art.elements.first?.stroke == nil)
    }

    @Test func colorsCollapseByLuminance() {
        #expect(SVGParserDelegate.ink("#222", inherited: nil) == .black)
        #expect(SVGParserDelegate.ink("#EEE", inherited: nil) == .white)
        #expect(SVGParserDelegate.ink("rgb(250, 250, 250)", inherited: nil) == .white)
        #expect(SVGParserDelegate.ink("none", inherited: .black) == nil)
        #expect(SVGParserDelegate.ink("inherit", inherited: .white) == .white)
    }

    @Test func transformListAppliesRightToLeft() throws {
        let transform = try TransformList.parse("translate(10,0) scale(2)")
        #expect(CGPoint(x: 1, y: 0).applying(transform) == CGPoint(x: 12, y: 0))
    }

    @Test func rotateAboutACenter() throws {
        let transform = try TransformList.parse("rotate(90 50 50)")
        let p = CGPoint(x: 100, y: 50).applying(transform)
        #expect(abs(p.x - 50) < 0.001 && abs(p.y - 100) < 0.001)
    }

    @Test func missingViewBoxThrows() {
        #expect(throws: SVGError.missingViewBox) {
            try SVGLineArt.parse(string: "<svg><rect width='1' height='1'/></svg>")
        }
    }

    @Test func readsPotraceStyleOutput() throws {
        // potrace -s emits a flipped, scaled group of filled relative paths.
        let svg = """
            <svg version="1.0" xmlns="http://www.w3.org/2000/svg" width="100pt" height="100pt" viewBox="0 0 100 100">
            <g transform="translate(0,100) scale(0.1,-0.1)" fill="#000000" stroke="none">
            <path d="M100 100 l800 0 0 800 -800 0 z m100 100 l0 600 600 0 0 -600 -600 0 z"/>
            </g>
            </svg>
            """
        let art = try SVGLineArt.parse(string: svg)
        let page = PreparedPage.lineArt(art, size: 200)
        // A thick square ring: inside + outside.
        #expect(page.regions?.regionCount == 2)
    }
}
