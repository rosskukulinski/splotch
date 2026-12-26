import CoreGraphics

/// An integer rectangle in canvas pixel space. Origin is top-left, y grows downward,
/// and `maxX` / `maxY` are exclusive.
public struct PixelRect: Hashable, Sendable, CustomStringConvertible {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// The smallest pixel rectangle that fully contains `rect`.
    public init(enclosing rect: CGRect) {
        guard !rect.isNull, !rect.isInfinite else {
            self = .zero
            return
        }
        let minX = Int(rect.minX.rounded(.down))
        let minY = Int(rect.minY.rounded(.down))
        let maxX = Int(rect.maxX.rounded(.up))
        let maxY = Int(rect.maxY.rounded(.up))
        self.init(x: minX, y: minY, width: Swift.max(0, maxX - minX), height: Swift.max(0, maxY - minY))
    }

    public static let zero = PixelRect(x: 0, y: 0, width: 0, height: 0)

    public static func square(_ size: Int) -> PixelRect {
        PixelRect(x: 0, y: 0, width: size, height: size)
    }

    public var isEmpty: Bool { width <= 0 || height <= 0 }
    public var maxX: Int { x + width }
    public var maxY: Int { y + height }
    public var area: Int { isEmpty ? 0 : width * height }
    public var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    public func union(_ other: PixelRect) -> PixelRect {
        if isEmpty { return other }
        if other.isEmpty { return self }
        let minX = Swift.min(x, other.x)
        let minY = Swift.min(y, other.y)
        let maxX = Swift.max(self.maxX, other.maxX)
        let maxY = Swift.max(self.maxY, other.maxY)
        return PixelRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    public func intersection(_ other: PixelRect) -> PixelRect {
        let minX = Swift.max(x, other.x)
        let minY = Swift.max(y, other.y)
        let maxX = Swift.min(self.maxX, other.maxX)
        let maxY = Swift.min(self.maxY, other.maxY)
        guard maxX > minX, maxY > minY else { return .zero }
        return PixelRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Grows (positive) or shrinks (negative) the rectangle on every side.
    public func expanded(by amount: Int) -> PixelRect {
        PixelRect(x: x - amount, y: y - amount, width: width + 2 * amount, height: height + 2 * amount)
    }

    public func clamped(width w: Int, height h: Int) -> PixelRect {
        intersection(PixelRect(x: 0, y: 0, width: w, height: h))
    }

    public func contains(x px: Int, y py: Int) -> Bool {
        px >= x && px < maxX && py >= y && py < maxY
    }

    public var description: String { "(\(x),\(y) \(width)x\(height))" }
}

/// One input sample in canvas pixel space.
public struct StrokePoint: Hashable, Sendable {
    public var x: CGFloat
    public var y: CGFloat
    /// Normalised pressure, 0...1. Fingers report 0.5.
    public var pressure: CGFloat

    public init(x: CGFloat, y: CGFloat, pressure: CGFloat = 0.5) {
        self.x = x
        self.y = y
        self.pressure = pressure
    }

    public init(_ point: CGPoint, pressure: CGFloat = 0.5) {
        self.init(x: point.x, y: point.y, pressure: pressure)
    }

    public var point: CGPoint { CGPoint(x: x, y: y) }
}

extension CGPoint {
    func midpoint(to other: CGPoint) -> CGPoint {
        CGPoint(x: (x + other.x) / 2, y: (y + other.y) / 2)
    }

    func distance(to other: CGPoint) -> CGFloat {
        hypot(other.x - x, other.y - y)
    }
}

extension CGRect {
    init(center: CGPoint, diameter: CGFloat) {
        self.init(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
    }
}
