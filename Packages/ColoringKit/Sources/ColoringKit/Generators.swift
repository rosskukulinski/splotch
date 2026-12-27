import CoreGraphics
import CoreText
import Foundation

/// Procedural "magic pages": unlimited, seed-reproducible coloring pages that ship no
/// assets. Every shape is closed by construction, so every area is fillable.
public enum PageGenerator: String, CaseIterable, Codable, Sendable, Identifiable {
    case mandala
    case stainedGlass
    case bubbles
    case nameArt

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .mandala: return "Mandala"
        case .stainedGlass: return "Stained Glass"
        case .bubbles: return "Bubbles"
        case .nameArt: return "My Name"
        }
    }

    public var needsText: Bool { self == .nameArt }

    public func makeLineArt(seed: UInt64, text: String? = nil) -> LineArt {
        switch self {
        case .mandala: return Generators.mandala(seed: seed)
        case .stainedGlass: return Generators.stainedGlass(seed: seed)
        case .bubbles: return Generators.bubbles(seed: seed)
        case .nameArt: return Generators.nameArt(text ?? "", seed: seed)
        }
    }
}

enum Generators {
    static let center = CGPoint(x: 500, y: 500)

    static func polar(_ radius: CGFloat, _ angle: CGFloat, around c: CGPoint = center) -> CGPoint {
        CGPoint(x: c.x + radius * cos(angle), y: c.y + radius * sin(angle))
    }

    static func circle(_ radius: CGFloat, at c: CGPoint = center) -> CGPath {
        CGPath(ellipseIn: CGRect(center: c, diameter: radius * 2), transform: nil)
    }

    // MARK: - Mandala

    static func mandala(seed: UInt64) -> LineArt {
        var random = SeededRandom(seed: seed)
        let line: CGFloat = 6
        let folds = random.pick([6, 8, 10, 12])
        var radii: [CGFloat] = [random.cgFloat(40...62)]
        while true {
            let next = radii[radii.count - 1] + random.cgFloat(52...90)
            if next > 400 { break }
            radii.append(next)
        }
        var elements: [LineArt.Element] = radii.map { .outline(circle($0), width: line) }
        elements.append(.outline(circle(radii[0] * 0.45), width: line))

        let twist = random.cgFloat(0...1) * 2 * .pi / CGFloat(folds)
        var lastMotif = -1
        for band in 0..<(radii.count - 1) {
            let inner = radii[band], outer = radii[band + 1]
            let count = inner > 150 ? folds * 2 : folds
            let offset = twist + (band % 2 == 0 ? 0 : .pi / CGFloat(count))
            var motif = random.int(0...4)
            if motif == lastMotif { motif = (motif + 1) % 5 }
            lastMotif = motif
            let paths: [CGPath]
            switch motif {
            case 0: paths = petals(inner: inner, outer: outer, count: count, offset: offset)
            case 1: paths = [scallops(inner: inner, outer: outer, count: count, offset: offset)]
            case 2: paths = dots(inner: inner, outer: outer, count: count, offset: offset)
            case 3: paths = [zigzag(inner: inner, outer: outer, count: count, offset: offset)]
            default: paths = [spokes(inner: inner, outer: outer, count: count, offset: offset)]
            }
            elements += paths.map { .outline($0, width: line) }
        }

        // Outer crown of petals, each with a smaller petal nested inside.
        let last = radii[radii.count - 1]
        let tip = Swift.min(488, last + random.cgFloat(62...96))
        let crownCount = last > 300 ? folds * 2 : folds
        let crownOffset = twist + .pi / CGFloat(crownCount)
        elements += petals(inner: last, outer: tip, count: crownCount, offset: crownOffset).map { .outline($0, width: line) }
        elements += petals(
            inner: last + (tip - last) * 0.24,
            outer: tip - (tip - last) * 0.2,
            count: crownCount,
            offset: crownOffset,
            widthScale: 0.45
        ).map { .outline($0, width: line) }
        return LineArt(elements: elements)
    }

    static func petals(inner: CGFloat, outer: CGFloat, count: Int, offset: CGFloat, widthScale: CGFloat = 1) -> [CGPath] {
        let middle = (inner + outer) / 2
        let halfWidth = Swift.min((outer - inner) * 0.42, .pi * middle / CGFloat(count) * 0.8) * widthScale
        return (0..<count).map { k in
            let angle = offset + CGFloat(k) * 2 * .pi / CGFloat(count)
            let start = polar(inner, angle), end = polar(outer, angle), mid = polar(middle, angle)
            let nx = -sin(angle), ny = cos(angle)
            let bulge = halfWidth * 1.9  // a quadratic's apex sits halfway to its control point
            let path = CGMutablePath()
            path.move(to: start)
            path.addQuadCurve(to: end, control: CGPoint(x: mid.x + nx * bulge, y: mid.y + ny * bulge))
            path.addQuadCurve(to: start, control: CGPoint(x: mid.x - nx * bulge, y: mid.y - ny * bulge))
            path.closeSubpath()
            return path
        }
    }

    static func scallops(inner: CGFloat, outer: CGFloat, count: Int, offset: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let step = 2 * CGFloat.pi / CGFloat(count)
        let apex = inner + (outer - inner) * 0.72
        let controlRadius = 2 * apex - inner * cos(step / 2)
        for k in 0..<count {
            let a0 = offset + CGFloat(k) * step
            path.move(to: polar(inner, a0))
            path.addQuadCurve(to: polar(inner, a0 + step), control: polar(controlRadius, a0 + step / 2))
        }
        return path
    }

    static func dots(inner: CGFloat, outer: CGFloat, count: Int, offset: CGFloat) -> [CGPath] {
        let middle = (inner + outer) / 2
        let radius = Swift.min((outer - inner) * 0.34, .pi * middle / CGFloat(count) * 0.7)
        return (0..<count).map { k in
            circle(radius, at: polar(middle, offset + CGFloat(k) * 2 * .pi / CGFloat(count)))
        }
    }

    static func zigzag(inner: CGFloat, outer: CGFloat, count: Int, offset: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let step = 2 * CGFloat.pi / CGFloat(count)
        for k in 0..<count {
            let a = offset + CGFloat(k) * step
            let low = polar(inner, a)
            if k == 0 { path.move(to: low) } else { path.addLine(to: low) }
            path.addLine(to: polar(outer, a + step / 2))
        }
        path.closeSubpath()
        return path
    }

    static func spokes(inner: CGFloat, outer: CGFloat, count: Int, offset: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for k in 0..<count {
            let a = offset + CGFloat(k) * 2 * .pi / CGFloat(count)
            path.move(to: polar(inner, a))
            path.addLine(to: polar(outer, a))
        }
        return path
    }

    // MARK: - Stained glass

    static func stainedGlass(seed: UInt64) -> LineArt {
        var random = SeededRandom(seed: seed)
        let frame: CGPath
        switch random.int(0...3) {
        case 0: frame = circle(440)
        case 1: frame = StampShape.heart.path(center: CGPoint(x: 500, y: 520), diameter: 900)
        case 2: frame = StampShape.star.path(center: CGPoint(x: 500, y: 535), diameter: 960)
        default:
            frame = CGPath(roundedRect: CGRect(x: 70, y: 70, width: 860, height: 860), cornerWidth: 90, cornerHeight: 90, transform: nil)
        }
        var chords: [(angle: CGFloat, offset: CGFloat)] = []
        let target = random.int(7...10)
        var attempts = 0
        while chords.count < target, attempts < 300 {
            attempts += 1
            let angle = random.cgFloat(0...CGFloat.pi)
            let offset = random.cgFloat(-330...330)
            // Near-parallel, near-coincident chords make slivers too thin to color.
            if chords.contains(where: { abs(angleDifference($0.angle, angle)) < 0.22 && abs($0.offset - offset) < 90 }) {
                continue
            }
            chords.append((angle, offset))
        }
        var elements: [LineArt.Element] = chords.map { chord in
            let direction = CGPoint(x: cos(chord.angle), y: sin(chord.angle))
            let base = CGPoint(x: 500 - direction.y * chord.offset, y: 500 + direction.x * chord.offset)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: base.x - direction.x * 1500, y: base.y - direction.y * 1500))
            path.addLine(to: CGPoint(x: base.x + direction.x * 1500, y: base.y + direction.y * 1500))
            return .outline(path, width: 6)
        }
        // White out everything outside the frame, then draw the frame itself.
        let outside = CGMutablePath()
        outside.addRect(CGRect(x: -100, y: -100, width: 1200, height: 1200))
        outside.addPath(frame)
        elements.append(.solid(outside, ink: .white, rule: .evenOdd))
        elements.append(.outline(frame, width: 9))
        return LineArt(elements: elements)
    }

    /// Difference between two undirected line angles, in -π/2...π/2.
    static func angleDifference(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
        var d = (a - b).truncatingRemainder(dividingBy: .pi)
        if d > .pi / 2 { d -= .pi } else if d < -.pi / 2 { d += .pi }
        return d
    }

    // MARK: - Bubbles

    static func bubbles(seed: UInt64) -> LineArt {
        var random = SeededRandom(seed: seed)
        var circles: [(center: CGPoint, radius: CGFloat)] = []
        let target = random.int(12...17)
        var attempts = 0
        while circles.count < target, attempts < 600 {
            attempts += 1
            let radius = random.cgFloat(48...175)
            let c = CGPoint(x: random.cgFloat((radius + 30)...(970 - radius)), y: random.cgFloat((radius + 30)...(970 - radius)))
            // Near-tangent circles make slivers; skip them.
            let awkward = circles.contains { other in
                let d = c.distance(to: other.center)
                return abs(d - (radius + other.radius)) < 22 || abs(d - abs(radius - other.radius)) < 22 || d < 30
            }
            if !awkward { circles.append((c, radius)) }
        }
        return LineArt(elements: circles.map { .outline(circle($0.radius, at: $0.center), width: 6) })
    }

    // MARK: - Name art

    static func nameArt(_ text: String, seed: UInt64) -> LineArt {
        var random = SeededRandom(seed: seed)
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = splitIntoLines(cleaned.isEmpty ? "Hello" : String(cleaned.prefix(24)))
        let font = CTFontCreateWithName("ArialRoundedMTBold" as CFString, 200, nil)
        var elements: [LineArt.Element] = []
        var occupied: [CGRect] = []
        let bandTop: CGFloat = lines.count == 1 ? 320 : 230
        let bandHeight: CGFloat = lines.count == 1 ? 360 : 540
        let lineHeight = bandHeight / CGFloat(lines.count)
        for (index, line) in lines.enumerated() {
            let path = glyphOutline(line, font: font)
            let box = path.boundingBoxOfPath
            guard box.width > 0, box.height > 0 else { continue }
            let scale = Swift.min(880 / box.width, lineHeight * 0.86 / box.height)
            let target = CGPoint(x: 500, y: bandTop + lineHeight * (CGFloat(index) + 0.5))
            // Glyph outlines are y-up; flip them into the page's y-down space.
            let transform = CGAffineTransform(translationX: -box.midX, y: -box.midY)
                .concatenating(CGAffineTransform(scaleX: scale, y: -scale))
                .concatenating(CGAffineTransform(translationX: target.x, y: target.y))
            elements.append(LineArt.Element(path: path, transform: transform, fill: nil, stroke: .black, strokeWidth: 7 / scale))
            occupied.append(
                CGRect(
                    x: target.x - box.width * scale / 2,
                    y: target.y - box.height * scale / 2,
                    width: box.width * scale,
                    height: box.height * scale
                ).insetBy(dx: -24, dy: -24))
        }
        let shapes: [StampShape] = [.star, .heart, .sparkle]
        var placed = 0, attempts = 0
        while placed < 9, attempts < 400 {
            attempts += 1
            let diameter = random.cgFloat(70...120)
            let c = CGPoint(x: random.cgFloat(70...930), y: random.cgFloat(70...930))
            let box = CGRect(center: c, diameter: diameter + 26)
            if occupied.contains(where: { $0.intersects(box) }) { continue }
            occupied.append(box)
            elements.append(.outline(random.pick(shapes).path(center: c, diameter: diameter), width: 6))
            placed += 1
        }
        return LineArt(elements: elements)
    }

    static func splitIntoLines(_ text: String) -> [String] {
        guard text.count > 9 else { return [text] }
        let spaces = text.indices.filter { text[$0] == " " }
        let middle = text.count / 2
        guard
            let best = spaces.min(by: {
                abs(text.distance(from: text.startIndex, to: $0) - middle) < abs(text.distance(from: text.startIndex, to: $1) - middle)
            })
        else { return [text] }
        let first = text[..<best].trimmingCharacters(in: .whitespaces)
        let second = text[text.index(after: best)...].trimmingCharacters(in: .whitespaces)
        return [first, second].filter { !$0.isEmpty }
    }

    static func glyphOutline(_ string: String, font: CTFont) -> CGPath {
        let attributed = NSAttributedString(string: string, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let line = CTLineCreateWithAttributedString(attributed)
        let path = CGMutablePath()
        let runs = CTLineGetGlyphRuns(line) as! [CTRun]
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
            // Characters the main font lacks arrive in a fallback font.
            let attributes = CTRunGetAttributes(run) as NSDictionary
            let runFont = attributes[kCTFontAttributeName as String].map { $0 as! CTFont } ?? font
            for index in 0..<count {
                if let glyph = CTFontCreatePathForGlyph(runFont, glyphs[index], nil) {
                    path.addPath(glyph, transform: CGAffineTransform(translationX: positions[index].x, y: positions[index].y))
                }
            }
        }
        return path
    }
}
