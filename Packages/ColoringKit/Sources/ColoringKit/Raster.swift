import CoreGraphics
import Foundation
import ImageIO

/// A premultiplied RGBA8 pixel buffer with stable memory, so a `CGContext` can draw
/// straight into it. Row 0 is the top of the image.
public final class RGBABuffer {
    public let width: Int
    public let height: Int
    public let data: UnsafeMutablePointer<UInt8>

    public var bytesPerRow: Int { width * 4 }
    public var bounds: PixelRect { PixelRect(x: 0, y: 0, width: width, height: height) }

    public init(width: Int, height: Int) {
        precondition(width > 0 && height > 0)
        self.width = width
        self.height = height
        data = .allocate(capacity: width * height * 4)
        data.initialize(repeating: 0, count: width * height * 4)
    }

    deinit {
        data.deallocate()
    }

    /// Clears `rect` (or everything) to transparent.
    public func clear(_ rect: PixelRect? = nil) {
        let r = (rect ?? bounds).clamped(width: width, height: height)
        guard !r.isEmpty else { return }
        for row in r.y..<r.maxY {
            (data + (row * width + r.x) * 4).update(repeating: 0, count: r.width * 4)
        }
    }

    public func copyBytes(in rect: PixelRect) -> [UInt8] {
        let r = rect.clamped(width: width, height: height)
        guard !r.isEmpty else { return [] }
        var out = [UInt8](repeating: 0, count: r.area * 4)
        out.withUnsafeMutableBufferPointer { destination in
            guard let base = destination.baseAddress else { return }
            for row in 0..<r.height {
                let source = data + ((r.y + row) * width + r.x) * 4
                (base + row * r.width * 4).update(from: source, count: r.width * 4)
            }
        }
        return out
    }

    public func write(_ bytes: [UInt8], in rect: PixelRect) {
        let r = rect.clamped(width: width, height: height)
        guard !r.isEmpty, bytes.count == r.area * 4 else { return }
        bytes.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return }
            for row in 0..<r.height {
                (data + ((r.y + row) * width + r.x) * 4).update(from: base + row * r.width * 4, count: r.width * 4)
            }
        }
    }

    /// An unflipped (y-up) context over the buffer's memory; images drawn with
    /// `draw(_:in:)` land upright.
    public func withContext<T>(_ body: (CGContext) throws -> T) rethrows -> T? {
        guard
            let context = CGContext(
                data: data,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: ImageUtil.sRGB,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return nil }
        return try body(context)
    }

    /// Replaces the contents with `image`, scaled to fill the buffer.
    public func load(_ image: CGImage) {
        clear()
        _ = withContext { context in
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    public func makeImage(_ rect: PixelRect? = nil) -> CGImage? {
        let r = (rect ?? bounds).clamped(width: width, height: height)
        guard !r.isEmpty else { return nil }
        return ImageUtil.makeImage(rgba: copyBytes(in: r), width: r.width, height: r.height, opaque: false)
    }

    /// True when every pixel is fully transparent.
    public var isBlank: Bool {
        for index in stride(from: 3, to: width * height * 4, by: 4) where data[index] != 0 {
            return false
        }
        return true
    }
}

public enum ImageUtil {
    public static var sRGB: CGColorSpace {
        CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    }

    /// Wraps tightly packed RGBA8 bytes (premultiplied, or opaque with ignored alpha).
    public static func makeImage(rgba: [UInt8], width: Int, height: Int, opaque: Bool) -> CGImage? {
        guard width > 0, height > 0, rgba.count == width * height * 4,
            let provider = CGDataProvider(data: Data(rgba) as CFData)
        else { return nil }
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: sRGB,
            bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    /// Black ink with alpha = coverage, for drawing line art over the paint layers.
    public static func inkImage(coverage: [UInt8], size: Int) -> CGImage? {
        var rgba = [UInt8](repeating: 0, count: size * size * 4)
        rgba.withUnsafeMutableBufferPointer { out in
            coverage.withUnsafeBufferPointer { cov in
                for index in 0..<(size * size) {
                    out[index * 4 + 3] = cov[index]
                }
            }
        }
        return makeImage(rgba: rgba, width: size, height: size, opaque: false)
    }

    /// Draws `image` scaled into a new square image (used for thumbnails).
    public static func scaled(_ image: CGImage, to side: Int, opaque: Bool = true) -> CGImage? {
        guard
            let context = CGContext(
                data: nil,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: sRGB,
                bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue
            )
        else { return nil }
        context.interpolationQuality = .high
        if opaque {
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()
    }
}

public enum PNG {
    public static func encode(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    public static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    public static func load(_ url: URL) -> CGImage? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return decode(data)
    }
}
