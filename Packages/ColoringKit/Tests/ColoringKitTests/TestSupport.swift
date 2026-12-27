import CoreGraphics
import Foundation

@testable import ColoringKit

/// A 500×500 square outline centred on the standard 1000-unit page.
func squareArt(lineWidth: CGFloat = 20) -> LineArt {
    let path = CGMutablePath()
    path.addRect(CGRect(x: 250, y: 250, width: 500, height: 500))
    return LineArt(elements: [.outline(path, width: lineWidth)])
}

/// Reads every pixel (row 0 = top) of any image as sRGB bytes: R, G, B, A, premultiplied.
func pixels(_ image: CGImage) -> [UInt8] {
    let width = image.width, height = image.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    bytes.withUnsafeMutableBytes { buffer in
        let context = CGContext(
            data: buffer.baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    return bytes
}

/// Reads one pixel (row 0 = top) of any image as straight sRGB.
func pixel(_ image: CGImage, x: Int, y: Int) -> RGBA8 {
    let bytes = pixels(image)
    let index = (y * image.width + x) * 4
    return RGBA8(r: bytes[index], g: bytes[index + 1], b: bytes[index + 2], a: bytes[index + 3])
}

let red = RGBA8(r: 230, g: 20, b: 30)
let blue = RGBA8(r: 20, g: 60, b: 230)

/// Repository root, found relative to this source file.
let repositoryRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // ColoringKitTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // ColoringKit
    .deletingLastPathComponent()  // Packages
    .deletingLastPathComponent()  // repo root
