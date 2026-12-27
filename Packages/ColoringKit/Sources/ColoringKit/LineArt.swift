import CoreGraphics
import Foundation

/// Vector line art: an ordered list of filled and/or stroked paths in a viewBox
/// coordinate space (origin top-left, y down). This is the in-memory form of a
/// coloring page; `SVGLineArt` parses the small SVG subset pages are authored in.
///
/// Elements are painted in order (painter's algorithm), so a white-filled shape hides
/// the lines underneath it — the main trick for authoring overlapping shapes.
public struct LineArt: @unchecked Sendable {
    public enum Ink: Sendable, Hashable {
        case black
        case white

        var gray: CGFloat { self == .black ? 0 : 1 }
    }

    public struct Element: @unchecked Sendable {
        public var path: CGPath
        /// Maps the path's own coordinates into viewBox coordinates.
        public var transform: CGAffineTransform
        public var fill: Ink?
        public var fillRule: CGPathFillRule
        public var stroke: Ink?
        /// Stroke width in the path's own coordinates (scaled by `transform`).
        public var strokeWidth: CGFloat
        public var lineCap: CGLineCap
        public var lineJoin: CGLineJoin

        public init(
            path: CGPath,
            transform: CGAffineTransform = .identity,
            fill: Ink? = nil,
            fillRule: CGPathFillRule = .winding,
            stroke: Ink? = .black,
            strokeWidth: CGFloat = 8,
            lineCap: CGLineCap = .round,
            lineJoin: CGLineJoin = .round
        ) {
            self.path = path
            self.transform = transform
            self.fill = fill
            self.fillRule = fillRule
            self.stroke = stroke
            self.strokeWidth = strokeWidth
            self.lineCap = lineCap
            self.lineJoin = lineJoin
        }

        /// A black outline, the common case for generated pages.
        public static func outline(_ path: CGPath, width: CGFloat) -> Element {
            Element(path: path, fill: nil, stroke: .black, strokeWidth: width)
        }

        /// A filled shape with no outline.
        public static func solid(_ path: CGPath, ink: Ink = .black, rule: CGPathFillRule = .winding) -> Element {
            Element(path: path, fill: ink, fillRule: rule, stroke: nil, strokeWidth: 0)
        }
    }

    /// The square authoring space every built-in page and generator uses.
    public static let standardViewBox = CGRect(x: 0, y: 0, width: 1000, height: 1000)

    public var viewBox: CGRect
    public var elements: [Element]

    public init(viewBox: CGRect = LineArt.standardViewBox, elements: [Element] = []) {
        self.viewBox = viewBox
        self.elements = elements
    }
}

extension LineArt {
    /// Maps viewBox coordinates onto a square canvas of `size` pixels (y down),
    /// preserving aspect ratio and centering (SVG's `xMidYMid meet`).
    public func canvasTransform(size: Int) -> CGAffineTransform {
        let side = CGFloat(size)
        guard viewBox.width > 0, viewBox.height > 0 else { return .identity }
        let scale = Swift.min(side / viewBox.width, side / viewBox.height)
        let tx = (side - viewBox.width * scale) / 2 - viewBox.minX * scale
        let ty = (side - viewBox.height * scale) / 2 - viewBox.minY * scale
        return CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: tx, ty: ty)
    }

    /// Paints the line art into `context`, which must already use y-down canvas coordinates.
    public func draw(in context: CGContext, canvasSize size: Int) {
        let base = canvasTransform(size: size)
        for element in elements {
            context.saveGState()
            context.concatenate(element.transform.concatenating(base))
            if let fill = element.fill {
                context.setFillColor(gray: fill.gray, alpha: 1)
                context.addPath(element.path)
                context.fillPath(using: element.fillRule)
            }
            if let stroke = element.stroke, element.strokeWidth > 0 {
                context.setStrokeColor(gray: stroke.gray, alpha: 1)
                context.setLineWidth(element.strokeWidth)
                context.setLineCap(element.lineCap)
                context.setLineJoin(element.lineJoin)
                context.addPath(element.path)
                context.strokePath()
            }
            context.restoreGState()
        }
    }

    /// Ink coverage for a `size`×`size` canvas: 255 where the page is fully black,
    /// 0 where it is paper. Row 0 is the top of the page.
    public func rasterizeCoverage(size: Int) -> [UInt8] {
        var gray = [UInt8](repeating: 255, count: size * size)
        gray.withUnsafeMutableBytes { buffer in
            guard
                let context = CGContext(
                    data: buffer.baseAddress,
                    width: size,
                    height: size,
                    bitsPerComponent: 8,
                    bytesPerRow: size,
                    space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue
                )
            else { return }
            context.translateBy(x: 0, y: CGFloat(size))
            context.scaleBy(x: 1, y: -1)
            context.setShouldAntialias(true)
            draw(in: context, canvasSize: size)
        }
        for index in gray.indices {
            gray[index] = 255 &- gray[index]
        }
        return gray
    }
}
