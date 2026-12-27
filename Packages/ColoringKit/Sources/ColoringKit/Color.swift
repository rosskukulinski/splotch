import Foundation

/// An 8-bit sRGB color with straight (non-premultiplied) alpha.
public struct RGBA8: Hashable, Sendable, Codable {
    public var r: UInt8
    public var g: UInt8
    public var b: UInt8
    public var a: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    /// Parses `#RGB`, `#RRGGBB` or `#RRGGBBAA`; the leading `#` is optional.
    public init?(hex: String) {
        var digits = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if digits.hasPrefix("#") { digits.removeFirst() }
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6 || digits.count == 8, let value = UInt32(digits, radix: 16) else { return nil }
        if digits.count == 6 {
            self.init(
                r: UInt8(truncatingIfNeeded: value >> 16),
                g: UInt8(truncatingIfNeeded: value >> 8),
                b: UInt8(truncatingIfNeeded: value)
            )
        } else {
            self.init(
                r: UInt8(truncatingIfNeeded: value >> 24),
                g: UInt8(truncatingIfNeeded: value >> 16),
                b: UInt8(truncatingIfNeeded: value >> 8),
                a: UInt8(truncatingIfNeeded: value)
            )
        }
    }

    public static let black = RGBA8(r: 0, g: 0, b: 0)
    public static let white = RGBA8(r: 255, g: 255, b: 255)

    public var hex: String { String(format: "#%02X%02X%02X", r, g, b) }

    /// Approximate relative luminance, 0...1.
    public var luminance: Double {
        (0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b)) / 255
    }

    /// Linear blend toward `other`; `amount` 0 returns self, 1 returns other.
    public func mixed(with other: RGBA8, amount: Double) -> RGBA8 {
        let t = Swift.min(1, Swift.max(0, amount))
        func mix(_ x: UInt8, _ y: UInt8) -> UInt8 {
            UInt8((Double(x) * (1 - t) + Double(y) * t).rounded())
        }
        return RGBA8(r: mix(r, other.r), g: mix(g, other.g), b: mix(b, other.b), a: mix(a, other.a))
    }

    /// HSV → RGB. `hue` wraps (any real number), `saturation`/`value` are 0...1.
    public static func hsv(_ hue: Double, _ saturation: Double, _ value: Double) -> RGBA8 {
        let h = (hue - hue.rounded(.down)) * 6
        let sector = Int(h) % 6
        let f = h - h.rounded(.down)
        let v = value, s = saturation
        let p = v * (1 - s)
        let q = v * (1 - s * f)
        let t = v * (1 - s * (1 - f))
        let (r, g, b): (Double, Double, Double)
        switch sector {
        case 0: (r, g, b) = (v, t, p)
        case 1: (r, g, b) = (q, v, p)
        case 2: (r, g, b) = (p, v, t)
        case 3: (r, g, b) = (p, q, v)
        case 4: (r, g, b) = (t, p, v)
        default: (r, g, b) = (v, p, q)
        }
        return RGBA8(r: UInt8((r * 255).rounded()), g: UInt8((g * 255).rounded()), b: UInt8((b * 255).rounded()))
    }
}

/// A color with a kid-friendly name (used for VoiceOver and, later, spoken color names).
public struct NamedColor: Hashable, Sendable, Identifiable {
    public let name: String
    public let color: RGBA8
    public var id: String { name + color.hex }

    public init(_ name: String, _ hex: String) {
        self.name = name
        self.color = RGBA8(hex: hex) ?? .black
    }
}

public struct Palette: Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let colors: [NamedColor]
}

/// The built-in palettes. Order matters: the first palette is the default.
public enum Palettes {
    public static let rainbow = Palette(
        id: "rainbow", name: "Rainbow",
        colors: [
            NamedColor("Cherry Red", "#E63946"),
            NamedColor("Tangerine", "#F77F00"),
            NamedColor("Sunshine", "#FFD60A"),
            NamedColor("Lime", "#8AC926"),
            NamedColor("Grass", "#2A9D3F"),
            NamedColor("Teal", "#2EC4B6"),
            NamedColor("Sky", "#4CC9F0"),
            NamedColor("Ocean", "#1D4ED8"),
            NamedColor("Grape", "#7B2CBF"),
            NamedColor("Bubblegum", "#FF70A6"),
            NamedColor("Chocolate", "#7F4F24"),
            NamedColor("Charcoal", "#343A40"),
            NamedColor("Silver", "#ADB5BD"),
            NamedColor("Snow", "#FFFFFF"),
        ])

    public static let pastel = Palette(
        id: "pastel", name: "Pastel",
        colors: [
            NamedColor("Blush", "#FFC8DD"),
            NamedColor("Rose", "#F4ACB7"),
            NamedColor("Peach", "#FFD6A5"),
            NamedColor("Butter", "#FDFFB6"),
            NamedColor("Mint", "#B9FBC0"),
            NamedColor("Pistachio", "#D8F3DC"),
            NamedColor("Seafoam", "#98F5E1"),
            NamedColor("Baby Blue", "#A2D2FF"),
            NamedColor("Powder", "#BDE0FE"),
            NamedColor("Lilac", "#CDB4DB"),
            NamedColor("Lavender", "#E4C1F9"),
            NamedColor("Cream", "#FFF1E6"),
        ])

    public static let skin = Palette(
        id: "skin", name: "Skin Tones",
        colors: [
            NamedColor("Porcelain", "#FFE8D6"),
            NamedColor("Peach Cream", "#FFDBC0"),
            NamedColor("Sand", "#F1C7A1"),
            NamedColor("Honey", "#E0AC7E"),
            NamedColor("Caramel", "#C68A5A"),
            NamedColor("Cinnamon", "#A86B43"),
            NamedColor("Chestnut", "#8A5434"),
            NamedColor("Cocoa", "#6B3F26"),
            NamedColor("Espresso", "#4A2B1A"),
            NamedColor("Strawberry Blonde", "#E8A87C"),
            NamedColor("Golden Hair", "#F2C14E"),
            NamedColor("Auburn", "#A0522D"),
        ])

    public static let nature = Palette(
        id: "nature", name: "Nature",
        colors: [
            NamedColor("Leaf", "#52B788"),
            NamedColor("Forest", "#2D6A4F"),
            NamedColor("Moss", "#6A994E"),
            NamedColor("Spring", "#A7C957"),
            NamedColor("Bark", "#6F4E37"),
            NamedColor("Beach Sand", "#E9C46A"),
            NamedColor("Clay", "#E76F51"),
            NamedColor("Sunflower", "#FFB703"),
            NamedColor("Berry", "#9D0208"),
            NamedColor("Morning Sky", "#8ECAE6"),
            NamedColor("Lake", "#219EBC"),
            NamedColor("Stone", "#8D99AE"),
        ])

    public static let neon = Palette(
        id: "neon", name: "Neon",
        colors: [
            NamedColor("Neon Pink", "#FF2E93"),
            NamedColor("Fuchsia", "#FF00CC"),
            NamedColor("Laser Purple", "#B400FF"),
            NamedColor("Electric Blue", "#0066FF"),
            NamedColor("Cyber Cyan", "#00E5FF"),
            NamedColor("Neon Green", "#39FF14"),
            NamedColor("Electric Lime", "#CCFF00"),
            NamedColor("Highlighter", "#FFF200"),
            NamedColor("Neon Orange", "#FF6B00"),
            NamedColor("Hot Red", "#FF1744"),
        ])

    public static let all: [Palette] = [rainbow, pastel, skin, nature, neon]
}
