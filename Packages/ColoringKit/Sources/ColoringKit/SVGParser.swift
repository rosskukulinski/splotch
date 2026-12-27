import CoreGraphics
import Foundation

public enum SVGError: Error, CustomStringConvertible, Equatable {
    case xml(String)
    case missingViewBox
    case pathData(String)
    case transform(String)

    public var description: String {
        switch self {
        case .xml(let message): return "XML error: \(message)"
        case .missingViewBox: return "the <svg> element needs a viewBox (or width and height)"
        case .pathData(let message): return "bad path data: \(message)"
        case .transform(let message): return "bad transform: \(message)"
        }
    }
}

/// Parses the small SVG subset Splotch pages are authored in:
///
/// - elements: `svg`, `g`, `path`, `circle`, `ellipse`, `rect`, `line`, `polyline`, `polygon`
/// - presentation attributes or inline `style`: `fill`, `stroke`, `stroke-width`,
///   `fill-rule`, `stroke-linecap`, `stroke-linejoin`, `display`, `visibility`
/// - `transform` lists (`matrix`, `translate`, `scale`, `rotate`, `skewX`, `skewY`)
/// - every path command, including elliptical arcs
///
/// Colors collapse to black or white ink (by luminance). Gradients, text, `<use>`,
/// clip paths and CSS stylesheets are ignored. It also reads `potrace -s` output, so
/// traced raster art converts cleanly.
public enum SVGLineArt {
    public static func parse(data: Data) throws -> LineArt {
        let delegate = SVGParserDelegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        let ok = parser.parse()
        if let failure = delegate.failure { throw failure }
        if !ok { throw SVGError.xml(parser.parserError?.localizedDescription ?? "unknown error") }
        guard let viewBox = delegate.viewBox else { throw SVGError.missingViewBox }
        return LineArt(viewBox: viewBox, elements: delegate.elements)
    }

    public static func parse(contentsOf url: URL) throws -> LineArt {
        try parse(data: Data(contentsOf: url))
    }

    public static func parse(string: String) throws -> LineArt {
        try parse(data: Data(string.utf8))
    }
}

final class SVGParserDelegate: NSObject, XMLParserDelegate {
    struct Style {
        var fill: LineArt.Ink? = .black  // SVG default fill is black
        var fillRule: CGPathFillRule = .winding
        var stroke: LineArt.Ink?  // SVG default stroke is none
        var strokeWidth: CGFloat = 1
        var lineCap: CGLineCap = .butt
        var lineJoin: CGLineJoin = .miter
        var transform: CGAffineTransform = .identity
        var hidden = false
    }

    private static let ignoredElements: Set<String> = [
        "defs", "clipPath", "mask", "symbol", "pattern", "linearGradient", "radialGradient",
        "style", "title", "desc", "metadata", "text", "filter", "marker", "use", "image",
    ]

    private var stack: [Style] = [Style()]
    private var skipDepth = 0
    private var sawRoot = false

    var viewBox: CGRect?
    var elements: [LineArt.Element] = []
    var failure: Error?

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes: [String: String] = [:]
    ) {
        guard failure == nil else { return }
        let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if skipDepth > 0 {
            skipDepth += 1
            return
        }
        if Self.ignoredElements.contains(name) {
            skipDepth = 1
            return
        }
        var style = stack[stack.count - 1]
        do {
            try apply(attributes, to: &style)
            stack.append(style)
            if name == "svg", !sawRoot {
                sawRoot = true
                viewBox = try Self.viewBox(from: attributes)
            }
            guard !style.hidden else { return }
            if let path = try Self.shape(named: name, attributes: attributes) {
                add(path, style: style)
            }
        } catch {
            failure = error
            parser.abortParsing()
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if skipDepth > 0 {
            skipDepth -= 1
            return
        }
        if stack.count > 1 { stack.removeLast() }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        if failure == nil { failure = SVGError.xml(parseError.localizedDescription) }
    }

    // MARK: - Styles

    private func apply(_ attributes: [String: String], to style: inout Style) throws {
        var properties: [String: String] = [:]
        for key in ["fill", "stroke", "stroke-width", "fill-rule", "stroke-linecap", "stroke-linejoin", "display", "visibility"] {
            if let value = attributes[key] { properties[key] = value }
        }
        if let css = attributes["style"] {
            for declaration in css.split(separator: ";") {
                let parts = declaration.split(separator: ":", maxSplits: 1)
                guard parts.count == 2 else { continue }
                let key = parts[0].trimmingCharacters(in: .whitespaces)
                properties[key] = parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        if let value = properties["fill"] { style.fill = Self.ink(value, inherited: style.fill) }
        if let value = properties["stroke"] { style.stroke = Self.ink(value, inherited: style.stroke) }
        if let value = properties["stroke-width"], let width = Self.length(value) { style.strokeWidth = width }
        if let value = properties["fill-rule"] { style.fillRule = value == "evenodd" ? .evenOdd : .winding }
        if let value = properties["stroke-linecap"] {
            style.lineCap = value == "round" ? .round : (value == "square" ? .square : .butt)
        }
        if let value = properties["stroke-linejoin"] {
            style.lineJoin = value == "round" ? .round : (value == "bevel" ? .bevel : .miter)
        }
        if properties["display"] == "none" || properties["visibility"] == "hidden" { style.hidden = true }
        if let transform = attributes["transform"] {
            // The element's own transform applies first, then its parent's.
            style.transform = try TransformList.parse(transform).concatenating(style.transform)
        }
    }

    private func add(_ path: CGPath, style: Style) {
        let strokes = style.stroke != nil && style.strokeWidth > 0
        guard style.fill != nil || strokes else { return }
        elements.append(
            LineArt.Element(
                path: path,
                transform: style.transform,
                fill: style.fill,
                fillRule: style.fillRule,
                stroke: strokes ? style.stroke : nil,
                strokeWidth: style.strokeWidth,
                lineCap: style.lineCap,
                lineJoin: style.lineJoin
            ))
    }

    static func ink(_ raw: String, inherited: LineArt.Ink?) -> LineArt.Ink? {
        let value = raw.trimmingCharacters(in: .whitespaces).lowercased()
        switch value {
        case "inherit": return inherited
        case "none", "transparent": return nil
        case "black", "currentcolor": return .black
        case "white": return .white
        default: break
        }
        if let color = RGBA8(hex: value) {
            return color.luminance >= 0.5 ? .white : .black
        }
        if value.hasPrefix("rgb(") {
            var scanner = NumberScanner(String(value.dropFirst(4).dropLast()))
            var channels: [CGFloat] = []
            while !scanner.atEnd, let number = try? scanner.number() {
                channels.append(number)
                scanner.skipPercent()
            }
            if channels.count >= 3 {
                let luminance = (0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2]) / 255
                return luminance >= 0.5 ? .white : .black
            }
        }
        return .black
    }

    static func length(_ raw: String) -> CGFloat? {
        var value = raw.trimmingCharacters(in: .whitespaces)
        if value.hasSuffix("px") { value.removeLast(2) }
        return Double(value).map { CGFloat($0) }
    }

    static func number(_ raw: String?, default fallback: CGFloat = 0) -> CGFloat {
        guard let raw, let value = length(raw) else { return fallback }
        return value
    }

    static func viewBox(from attributes: [String: String]) throws -> CGRect? {
        if let raw = attributes["viewBox"] {
            var scanner = NumberScanner(raw)
            var numbers: [CGFloat] = []
            while !scanner.atEnd { numbers.append(try scanner.number()) }
            guard numbers.count == 4, numbers[2] > 0, numbers[3] > 0 else { throw SVGError.missingViewBox }
            return CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
        }
        if let width = attributes["width"].flatMap(length), let height = attributes["height"].flatMap(length),
            width > 0, height > 0
        {
            return CGRect(x: 0, y: 0, width: width, height: height)
        }
        return nil
    }

    // MARK: - Shapes

    static func shape(named name: String, attributes a: [String: String]) throws -> CGPath? {
        switch name {
        case "path":
            guard let d = a["d"] else { return nil }
            return try PathData.parse(d)
        case "circle":
            let r = number(a["r"])
            guard r > 0 else { return nil }
            let cx = number(a["cx"]), cy = number(a["cy"])
            return CGPath(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r), transform: nil)
        case "ellipse":
            let rx = number(a["rx"]), ry = number(a["ry"])
            guard rx > 0, ry > 0 else { return nil }
            let cx = number(a["cx"]), cy = number(a["cy"])
            return CGPath(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: 2 * rx, height: 2 * ry), transform: nil)
        case "rect":
            let width = number(a["width"]), height = number(a["height"])
            guard width > 0, height > 0 else { return nil }
            let rect = CGRect(x: number(a["x"]), y: number(a["y"]), width: width, height: height)
            var rx = a["rx"].flatMap(length), ry = a["ry"].flatMap(length)
            if rx == nil { rx = ry }
            if ry == nil { ry = rx }
            let cornerX = Swift.min(rx ?? 0, width / 2), cornerY = Swift.min(ry ?? 0, height / 2)
            if cornerX > 0, cornerY > 0 {
                return CGPath(roundedRect: rect, cornerWidth: cornerX, cornerHeight: cornerY, transform: nil)
            }
            return CGPath(rect: rect, transform: nil)
        case "line":
            let path = CGMutablePath()
            path.move(to: CGPoint(x: number(a["x1"]), y: number(a["y1"])))
            path.addLine(to: CGPoint(x: number(a["x2"]), y: number(a["y2"])))
            return path
        case "polyline", "polygon":
            guard let raw = a["points"] else { return nil }
            var scanner = NumberScanner(raw)
            var numbers: [CGFloat] = []
            while !scanner.atEnd { numbers.append(try scanner.number()) }
            guard numbers.count >= 4 else { return nil }
            let path = CGMutablePath()
            path.move(to: CGPoint(x: numbers[0], y: numbers[1]))
            var index = 2
            while index + 1 < numbers.count {
                path.addLine(to: CGPoint(x: numbers[index], y: numbers[index + 1]))
                index += 2
            }
            if name == "polygon" { path.closeSubpath() }
            return path
        default:
            return nil
        }
    }
}

// MARK: - Number scanning

struct NumberScanner {
    private let bytes: [UInt8]
    private(set) var index = 0

    init(_ string: String) {
        bytes = Array(string.utf8)
    }

    var atEnd: Bool {
        mutating get {
            skipSeparators()
            return index >= bytes.count
        }
    }

    mutating func skipSeparators() {
        while index < bytes.count {
            switch bytes[index] {
            case 0x20, 0x09, 0x0A, 0x0D, 0x2C: index += 1  // space, tab, LF, CR, comma
            default: return
            }
        }
    }

    mutating func skipPercent() {
        if index < bytes.count, bytes[index] == UInt8(ascii: "%") { index += 1 }
    }

    /// Returns the next byte if it is a path command letter, consuming it.
    mutating func command() -> UInt8? {
        skipSeparators()
        guard index < bytes.count else { return nil }
        let byte = bytes[index]
        guard PathData.commands.contains(byte) else { return nil }
        index += 1
        return byte
    }

    mutating func number() throws -> CGFloat {
        skipSeparators()
        let start = index
        if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") { index += 1 }
        var digits = 0
        while index < bytes.count, Self.isDigit(bytes[index]) {
            index += 1
            digits += 1
        }
        if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
            index += 1
            while index < bytes.count, Self.isDigit(bytes[index]) {
                index += 1
                digits += 1
            }
        }
        guard digits > 0 else {
            index = start
            throw SVGError.pathData("expected a number at offset \(start)")
        }
        if index < bytes.count, bytes[index] == UInt8(ascii: "e") || bytes[index] == UInt8(ascii: "E") {
            var lookahead = index + 1
            if lookahead < bytes.count, bytes[lookahead] == UInt8(ascii: "+") || bytes[lookahead] == UInt8(ascii: "-") {
                lookahead += 1
            }
            if lookahead < bytes.count, Self.isDigit(bytes[lookahead]) {
                index = lookahead
                while index < bytes.count, Self.isDigit(bytes[index]) { index += 1 }
            }
        }
        let text = String(decoding: bytes[start..<index], as: UTF8.self)
        guard let value = Double(text) else { throw SVGError.pathData("bad number '\(text)'") }
        return CGFloat(value)
    }

    /// Arc flags may be packed without separators ("a10 10 0 1110 10").
    mutating func flag() throws -> Bool {
        skipSeparators()
        guard index < bytes.count else { throw SVGError.pathData("expected an arc flag") }
        switch bytes[index] {
        case UInt8(ascii: "0"):
            index += 1
            return false
        case UInt8(ascii: "1"):
            index += 1
            return true
        default: throw SVGError.pathData("expected an arc flag at offset \(index)")
        }
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9")
    }
}

// MARK: - Path data

enum PathData {
    static let commands: Set<UInt8> = Set("MmZzLlHhVvCcSsQqTtAa".utf8)

    static func parse(_ d: String) throws -> CGPath {
        var scanner = NumberScanner(d)
        let path = CGMutablePath()
        var current = CGPoint.zero
        var subpathStart = CGPoint.zero
        var lastControl: CGPoint?
        var previous: UInt8 = 0  // uppercase letter of the previous segment
        var command: UInt8 = 0
        var needsMove = true

        func ensureMove() {
            if needsMove {
                path.move(to: current)
                needsMove = false
            }
        }

        while !scanner.atEnd {
            if let next = scanner.command() {
                command = next
            } else {
                // Implicit repetition of the previous command.
                switch command {
                case 0: throw SVGError.pathData("path data must start with a command")
                case UInt8(ascii: "M"): command = UInt8(ascii: "L")
                case UInt8(ascii: "m"): command = UInt8(ascii: "l")
                case UInt8(ascii: "Z"), UInt8(ascii: "z"): throw SVGError.pathData("numbers after Z")
                default: break
                }
            }
            let relative = command >= UInt8(ascii: "a")
            let upper = relative ? command - 32 : command
            let base = current

            func point() throws -> CGPoint {
                let x = try scanner.number()
                let y = try scanner.number()
                return relative ? CGPoint(x: base.x + x, y: base.y + y) : CGPoint(x: x, y: y)
            }

            switch upper {
            case UInt8(ascii: "M"):
                let p = try point()
                path.move(to: p)
                current = p
                subpathStart = p
                needsMove = false
                lastControl = nil
            case UInt8(ascii: "L"):
                let p = try point()
                ensureMove()
                path.addLine(to: p)
                current = p
                lastControl = nil
            case UInt8(ascii: "H"):
                let x = try scanner.number()
                let p = CGPoint(x: relative ? base.x + x : x, y: base.y)
                ensureMove()
                path.addLine(to: p)
                current = p
                lastControl = nil
            case UInt8(ascii: "V"):
                let y = try scanner.number()
                let p = CGPoint(x: base.x, y: relative ? base.y + y : y)
                ensureMove()
                path.addLine(to: p)
                current = p
                lastControl = nil
            case UInt8(ascii: "C"):
                let c1 = try point(), c2 = try point(), p = try point()
                ensureMove()
                path.addCurve(to: p, control1: c1, control2: c2)
                lastControl = c2
                current = p
            case UInt8(ascii: "S"):
                let c1 = (previous == UInt8(ascii: "C") || previous == UInt8(ascii: "S")) ? reflect(lastControl, about: base) : base
                let c2 = try point(), p = try point()
                ensureMove()
                path.addCurve(to: p, control1: c1, control2: c2)
                lastControl = c2
                current = p
            case UInt8(ascii: "Q"):
                let c = try point(), p = try point()
                ensureMove()
                path.addQuadCurve(to: p, control: c)
                lastControl = c
                current = p
            case UInt8(ascii: "T"):
                let c = (previous == UInt8(ascii: "Q") || previous == UInt8(ascii: "T")) ? reflect(lastControl, about: base) : base
                let p = try point()
                ensureMove()
                path.addQuadCurve(to: p, control: c)
                lastControl = c
                current = p
            case UInt8(ascii: "A"):
                let rx = try scanner.number(), ry = try scanner.number()
                let rotation = try scanner.number()
                let largeArc = try scanner.flag(), sweep = try scanner.flag()
                let p = try point()
                ensureMove()
                try addArc(to: path, from: base, to: p, rx: rx, ry: ry, rotationDegrees: rotation, largeArc: largeArc, sweep: sweep)
                current = p
                lastControl = nil
            case UInt8(ascii: "Z"):
                path.closeSubpath()
                current = subpathStart
                needsMove = true
                lastControl = nil
            default:
                throw SVGError.pathData("unsupported command '\(Character(UnicodeScalar(command)))'")
            }
            previous = upper
        }
        return path
    }

    private static func reflect(_ control: CGPoint?, about point: CGPoint) -> CGPoint {
        guard let control else { return point }
        return CGPoint(x: 2 * point.x - control.x, y: 2 * point.y - control.y)
    }

    /// Elliptical arc via endpoint → center parameterization (SVG 1.1 implementation
    /// notes F.6.5), approximated with one cubic Bézier per ≤90° slice. Throws if the
    /// numbers are too extreme for the arc to have a finite center and sweep.
    static func addArc(
        to path: CGMutablePath,
        from start: CGPoint,
        to end: CGPoint,
        rx rawRX: CGFloat,
        ry rawRY: CGFloat,
        rotationDegrees: CGFloat,
        largeArc: Bool,
        sweep: Bool
    ) throws {
        if start == end { return }
        var rx = abs(rawRX), ry = abs(rawRY)
        if rx == 0 || ry == 0 {
            path.addLine(to: end)
            return
        }
        let phi = rotationDegrees * .pi / 180
        let cosPhi = cos(phi), sinPhi = sin(phi)
        let dx2 = (start.x - end.x) / 2, dy2 = (start.y - end.y) / 2
        let x1p = cosPhi * dx2 + sinPhi * dy2
        let y1p = -sinPhi * dx2 + cosPhi * dy2

        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1 {
            let scale = sqrt(lambda)
            rx *= scale
            ry *= scale
        }
        let rx2 = rx * rx, ry2 = ry * ry
        let numerator = Swift.max(0, rx2 * ry2 - rx2 * y1p * y1p - ry2 * x1p * x1p)
        let denominator = rx2 * y1p * y1p + ry2 * x1p * x1p
        var coefficient = denominator > 0 ? sqrt(numerator / denominator) : 0
        if largeArc == sweep { coefficient = -coefficient }
        let cxp = coefficient * (rx * y1p / ry)
        let cyp = coefficient * (-ry * x1p / rx)
        let cx = cosPhi * cxp - sinPhi * cyp + (start.x + end.x) / 2
        let cy = sinPhi * cxp + cosPhi * cyp + (start.y + end.y) / 2

        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        }
        let theta1 = angle(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
        var delta = angle((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
        if !sweep, delta > 0 { delta -= 2 * .pi }
        if sweep, delta < 0 { delta += 2 * .pi }

        // Checked here rather than on the inputs: 1e200 is finite, but its square isn't.
        let geometry: [CGFloat] = [rx, ry, cx, cy, theta1, delta]
        guard geometry.allSatisfy(\.isFinite) else {
            throw SVGError.pathData("arc from (\(start.x), \(start.y)) to (\(end.x), \(end.y)) is out of range")
        }

        let segments = Swift.max(1, Int((abs(delta) / (.pi / 2) - 0.000_001).rounded(.up)))
        let step = delta / CGFloat(segments)
        let k = 4.0 / 3.0 * tan(step / 4)

        func map(_ ux: CGFloat, _ uy: CGFloat) -> CGPoint {
            CGPoint(
                x: cx + rx * ux * cosPhi - ry * uy * sinPhi,
                y: cy + rx * ux * sinPhi + ry * uy * cosPhi
            )
        }
        var theta = theta1
        for index in 0..<segments {
            let cos1 = cos(theta), sin1 = sin(theta)
            let cos2 = cos(theta + step), sin2 = sin(theta + step)
            let control1 = map(cos1 - k * sin1, sin1 + k * cos1)
            let control2 = map(cos2 + k * sin2, sin2 - k * cos2)
            let target = index == segments - 1 ? end : map(cos2, sin2)
            path.addCurve(to: target, control1: control1, control2: control2)
            theta += step
        }
    }
}

// MARK: - Transforms

enum TransformList {
    static func parse(_ string: String) throws -> CGAffineTransform {
        var result = CGAffineTransform.identity
        var rest = Substring(string)
        while true {
            rest = rest.drop(while: { $0.isWhitespace || $0 == "," })
            if rest.isEmpty { break }
            guard let open = rest.firstIndex(of: "("), let close = rest[open...].firstIndex(of: ")") else {
                throw SVGError.transform(string)
            }
            let name = rest[..<open].trimmingCharacters(in: .whitespaces)
            var scanner = NumberScanner(String(rest[rest.index(after: open)..<close]))
            var args: [CGFloat] = []
            while !scanner.atEnd { args.append(try scanner.number()) }
            // In a list "A B" the right-most transform applies to points first.
            result = try make(name, args).concatenating(result)
            rest = rest[rest.index(after: close)...]
        }
        return result
    }

    private static func make(_ name: String, _ args: [CGFloat]) throws -> CGAffineTransform {
        func require(_ counts: Set<Int>) throws {
            guard counts.contains(args.count) else { throw SVGError.transform("\(name) takes \(counts.sorted()) arguments") }
        }
        switch name {
        case "matrix":
            try require([6])
            return CGAffineTransform(a: args[0], b: args[1], c: args[2], d: args[3], tx: args[4], ty: args[5])
        case "translate":
            try require([1, 2])
            return CGAffineTransform(translationX: args[0], y: args.count > 1 ? args[1] : 0)
        case "scale":
            try require([1, 2])
            return CGAffineTransform(scaleX: args[0], y: args.count > 1 ? args[1] : args[0])
        case "rotate":
            try require([1, 3])
            let rotation = CGAffineTransform(rotationAngle: args[0] * .pi / 180)
            guard args.count == 3 else { return rotation }
            return CGAffineTransform(translationX: -args[1], y: -args[2])
                .concatenating(rotation)
                .concatenating(CGAffineTransform(translationX: args[1], y: args[2]))
        case "skewX":
            try require([1])
            return CGAffineTransform(a: 1, b: 0, c: tan(args[0] * .pi / 180), d: 1, tx: 0, ty: 0)
        case "skewY":
            try require([1])
            return CGAffineTransform(a: 1, b: tan(args[0] * .pi / 180), c: 0, d: 1, tx: 0, ty: 0)
        default:
            throw SVGError.transform("unknown transform '\(name)'")
        }
    }
}
