import ColoringKit
import SwiftUI
import UIKit

enum Theme {
    /// Warm paper color behind the menus.
    static let background = Color(red: 1.0, green: 0.972, blue: 0.93)
    /// Cool gray around the page while coloring, so the white page stands out.
    static let workspace = Color(red: 0.91, green: 0.925, blue: 0.955)
    static let ink = Color(red: 0.17, green: 0.16, blue: 0.26)
    /// Secondary text. Explicit, because `.secondary` inside a button label
    /// resolves against the button tint and nearly vanishes.
    static let subtle = Color(red: 0.17, green: 0.16, blue: 0.26).opacity(0.58)
    static let accent = Color(red: 0.96, green: 0.33, blue: 0.47)

    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

extension Color {
    init(_ rgba: RGBA8) {
        self.init(
            .sRGB,
            red: Double(rgba.r) / 255,
            green: Double(rgba.g) / 255,
            blue: Double(rgba.b) / 255,
            opacity: Double(rgba.a) / 255
        )
    }

    init(hex: String) {
        self.init(RGBA8(hex: hex) ?? .black)
    }
}

extension RGBA8 {
    /// Converts any SwiftUI color (including wide-gamut picks) to clamped sRGB.
    init(_ color: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> UInt8 { UInt8(clamping: Int((min(1, max(0, v)) * 255).rounded())) }
        self.init(r: byte(r), g: byte(g), b: byte(b))
    }
}

/// Buttons that squish a little when pressed.
struct SquishyButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.65), value: configuration.isPressed)
    }
}

extension View {
    func card(cornerRadius: CGFloat = 24) -> some View {
        background(Color.white, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(color: .black.opacity(0.08), radius: 10, x: 0, y: 4)
    }
}

/// Draws a stamp exactly as the canvas will.
struct StampGlyph: Shape {
    let shape: StampShape

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        return Path(shape.path(center: CGPoint(x: rect.midX, y: rect.midY), diameter: side))
    }
}
