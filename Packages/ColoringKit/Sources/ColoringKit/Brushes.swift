import CoreGraphics
import Foundation

/// Paper texture that crayon and pencil strokes are modulated by.
public enum Grain: Hashable, Sendable {
    case none
    case light
    case heavy
}

public enum BrushKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case crayon
    case marker
    case pencil
    case paint
    case rainbow
    case glitter
    case eraser

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .crayon: return "Crayon"
        case .marker: return "Marker"
        case .pencil: return "Pencil"
        case .paint: return "Paint"
        case .rainbow: return "Rainbow"
        case .glitter: return "Glitter"
        case .eraser: return "Eraser"
        }
    }

    /// Applied when the stroke is composited, so overlapping segments inside one
    /// stroke never darken ("beading").
    public var opacity: CGFloat {
        switch self {
        case .crayon: return 0.95
        case .marker: return 0.82
        case .pencil: return 0.9
        case .paint, .rainbow, .glitter, .eraser: return 1
        }
    }

    /// Multiplier on the size preset.
    public var widthScale: CGFloat {
        switch self {
        case .pencil: return 0.35
        case .crayon: return 0.9
        case .marker, .rainbow, .glitter: return 1
        case .paint: return 1.3
        case .eraser: return 1.6
        }
    }

    /// How strongly pressure changes the width (0 = not at all).
    public var pressureResponse: CGFloat {
        switch self {
        case .crayon: return 0.5
        case .pencil: return 0.6
        case .paint: return 0.8
        case .marker, .rainbow, .glitter, .eraser: return 0.1
        }
    }

    public var grain: Grain {
        switch self {
        case .crayon: return .heavy
        case .pencil: return .light
        default: return .none
        }
    }
}

public struct BrushSettings: Hashable, Sendable {
    public var kind: BrushKind
    public var color: RGBA8
    /// Base width in canvas pixels, before `widthScale` and pressure.
    public var width: CGFloat

    public init(kind: BrushKind, color: RGBA8, width: CGFloat) {
        self.kind = kind
        self.color = color
        self.width = width
    }

    public func strokeWidth(pressure: CGFloat) -> CGFloat {
        let p = Swift.min(1, Swift.max(0, pressure))
        let factor = 1 + kind.pressureResponse * (p - 0.5) * 1.6
        return Swift.max(1.5, width * kind.widthScale * factor)
    }
}

public enum StampShape: String, CaseIterable, Codable, Sendable, Identifiable {
    case star
    case heart
    case flower
    case sparkle
    case paw

    public var id: String { rawValue }

    public var displayName: String { rawValue.capitalized }

    /// Outline centred on `center`, `diameter` across, in y-down coordinates.
    public func path(center c: CGPoint, diameter d: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let r = d / 2
        switch self {
        case .star:
            for k in 0..<10 {
                let angle = -CGFloat.pi / 2 + CGFloat(k) * .pi / 5
                let radius = k % 2 == 0 ? r : r * 0.45
                let p = CGPoint(x: c.x + radius * cos(angle), y: c.y + radius * sin(angle))
                if k == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            path.closeSubpath()
        case .heart:
            let w = d, h = d * 0.92
            let top = CGPoint(x: c.x, y: c.y - h * 0.22)
            let tip = CGPoint(x: c.x, y: c.y + h * 0.5)
            path.move(to: tip)
            path.addCurve(to: CGPoint(x: c.x - w * 0.5, y: c.y - h * 0.12),
                          control1: CGPoint(x: c.x - w * 0.12, y: c.y + h * 0.3),
                          control2: CGPoint(x: c.x - w * 0.5, y: c.y + h * 0.1))
            path.addCurve(to: top,
                          control1: CGPoint(x: c.x - w * 0.5, y: c.y - h * 0.5),
                          control2: CGPoint(x: c.x - w * 0.06, y: c.y - h * 0.52))
            path.addCurve(to: CGPoint(x: c.x + w * 0.5, y: c.y - h * 0.12),
                          control1: CGPoint(x: c.x + w * 0.06, y: c.y - h * 0.52),
                          control2: CGPoint(x: c.x + w * 0.5, y: c.y - h * 0.5))
            path.addCurve(to: tip,
                          control1: CGPoint(x: c.x + w * 0.5, y: c.y + h * 0.1),
                          control2: CGPoint(x: c.x + w * 0.12, y: c.y + h * 0.3))
            path.closeSubpath()
        case .flower:
            for k in 0..<6 {
                let angle = CGFloat(k) * .pi / 3 - .pi / 2
                let center = CGPoint(x: c.x + r * 0.52 * cos(angle), y: c.y + r * 0.52 * sin(angle))
                path.addEllipse(in: CGRect(center: center, diameter: r * 0.96))
            }
            path.addEllipse(in: CGRect(center: c, diameter: r * 0.9))
        case .sparkle:
            let inner = r * 0.22
            for k in 0..<8 {
                let angle = -CGFloat.pi / 2 + CGFloat(k) * .pi / 4
                let radius = k % 2 == 0 ? r : inner
                let p = CGPoint(x: c.x + radius * cos(angle), y: c.y + radius * sin(angle))
                if k == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            path.closeSubpath()
        case .paw:
            path.addEllipse(in: CGRect(x: c.x - r * 0.55, y: c.y - r * 0.02, width: r * 1.1, height: r * 0.95))
            let toes: [(CGFloat, CGFloat)] = [(-0.62, -0.28), (-0.22, -0.62), (0.22, -0.62), (0.62, -0.28)]
            for (dx, dy) in toes {
                path.addEllipse(in: CGRect(center: CGPoint(x: c.x + dx * r, y: c.y + dy * r), diameter: r * 0.42))
            }
        }
        return path
    }
}

/// A tileable 256×256 paper-grain texture (value noise plus fine speckle).
public struct GrainTexture: Sendable {
    public static let side = 256
    public let values: [UInt8]

    public init(seed: UInt64 = 0x5EED) {
        var random = SeededRandom(seed: seed)
        let lattice = 32           // coarse noise cells, 8 px apart, wrapping
        let cell = GrainTexture.side / lattice
        let coarse = (0..<(lattice * lattice)).map { _ in random.nextDouble() }
        var out = [UInt8](repeating: 0, count: GrainTexture.side * GrainTexture.side)
        for y in 0..<GrainTexture.side {
            for x in 0..<GrainTexture.side {
                let fx = Double(x) / Double(cell), fy = Double(y) / Double(cell)
                let x0 = Int(fx) % lattice, y0 = Int(fy) % lattice
                let x1 = (x0 + 1) % lattice, y1 = (y0 + 1) % lattice
                let tx = fx - fx.rounded(.down), ty = fy - fy.rounded(.down)
                let top = coarse[y0 * lattice + x0] * (1 - tx) + coarse[y0 * lattice + x1] * tx
                let bottom = coarse[y1 * lattice + x0] * (1 - tx) + coarse[y1 * lattice + x1] * tx
                let smooth = top * (1 - ty) + bottom * ty
                let value = 0.6 * smooth + 0.4 * random.nextDouble()
                out[y * GrainTexture.side + x] = UInt8(Swift.min(255, Swift.max(0, value * 255)))
            }
        }
        values = out
    }

    @inline(__always)
    public func value(x: Int, y: Int) -> UInt8 {
        values[((y & 255) << 8) | (x & 255)]
    }

    /// Maps grain values to stroke coverage multipliers (0...255).
    public static func lookupTable(for grain: Grain) -> [UInt8] {
        switch grain {
        case .none:
            return []
        case .heavy:
            // Paper "valleys" (low grain) keep ~18% coverage; peaks take full color.
            var table = [UInt8](repeating: 0, count: 256)
            for g in 0..<256 {
                let level: Int = g < 64 ? 46 : Swift.min(255, 46 + (g - 64) * 2)
                table[g] = UInt8(level)
            }
            return table
        case .light:
            var table = [UInt8](repeating: 0, count: 256)
            for g in 0..<256 {
                let level: Int = Swift.min(255, 150 + g / 2)
                table[g] = UInt8(level)
            }
            return table
        }
    }
}

/// SplitMix64: tiny, fast and deterministic, so a generator seed always rebuilds
/// the same page.
public struct SeededRandom: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in [0, 1).
    public mutating func nextDouble() -> Double {
        Double(next() >> 11) * (1.0 / 9_007_199_254_740_992.0)
    }

    public mutating func cgFloat(_ range: ClosedRange<CGFloat>) -> CGFloat {
        range.lowerBound + CGFloat(nextDouble()) * (range.upperBound - range.lowerBound)
    }

    public mutating func int(_ range: ClosedRange<Int>) -> Int {
        Int.random(in: range, using: &self)
    }

    public mutating func pick<T>(_ items: [T]) -> T {
        items[Int.random(in: 0..<items.count, using: &self)]
    }
}
