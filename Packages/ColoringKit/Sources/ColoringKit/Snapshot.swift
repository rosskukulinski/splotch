import CoreGraphics
import Foundation

/// Immutable copies of an artwork's layers. Safe to hand to a background task for
/// thumbnails, sharing and autosave while the kid keeps coloring.
public struct ArtworkSnapshot: @unchecked Sendable {
    public let size: Int
    public let paper: RGBA8
    public let fill: CGImage?
    public let ink: CGImage?
    public let lineArt: CGImage?

    public init(size: Int, paper: RGBA8, fill: CGImage?, ink: CGImage?, lineArt: CGImage?) {
        self.size = size
        self.paper = paper
        self.fill = fill
        self.ink = ink
        self.lineArt = lineArt
    }

    /// Flattens paper, paint and (optionally) line art into an opaque square image.
    public func render(side: Int? = nil, includeLineArt: Bool = true) -> CGImage? {
        let target = Swift.max(1, side ?? size)
        guard
            let context = CGContext(
                data: nil,
                width: target,
                height: target,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: ImageUtil.sRGB,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
        else { return nil }
        let rect = CGRect(x: 0, y: 0, width: target, height: target)
        context.setFillColor(
            red: CGFloat(paper.r) / 255,
            green: CGFloat(paper.g) / 255,
            blue: CGFloat(paper.b) / 255,
            alpha: 1
        )
        context.fill(rect)
        context.interpolationQuality = .high
        for layer in [fill, ink, includeLineArt ? lineArt : nil] {
            if let layer { context.draw(layer, in: rect) }
        }
        return context.makeImage()
    }
}

extension ColoringSession {
    /// Snapshot of the committed layers (an in-progress stroke is not included).
    public func snapshot() -> ArtworkSnapshot {
        let layers = layerImages()
        return ArtworkSnapshot(size: size, paper: paper, fill: layers.fill, ink: layers.ink, lineArt: lineArtImage)
    }
}
