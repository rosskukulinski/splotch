import ColoringKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO

// pagetool: render, validate and preview Splotch coloring pages on a Mac.
// Uses the same ColoringKit code the iPad app runs, so what you see here is what a
// kid gets: the same rasterizer, the same region map, the same brushes.

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

func usage() -> Never {
    print(
        """
        usage: pagetool <command> [options]

          render <page> <out.png> [--size N] [--regions]
              Render one page. --regions paints every fillable region a different color,
              so a gap in a line (two areas sharing one color) is obvious.
          validate <page>... [--difficulty easy|medium|detailed]
              Parse pages and print region statistics. Exits 1 on errors.
          catalog <catalog.json>
              Validate every catalog entry (ids, files, parsing, region counts).
          sheet <out.png> <page>... [--size N] [--columns N] [--regions]
              Contact sheet for reviewing many pages at once.
          demo <page> <out.png>
              Exercise the engine (fills, every brush, stamps, undo/redo) and save the result.
          icon <out.png>
              Draw the 1024x1024 app icon.

        <page> is an .svg file or a generator spec: gen:mandala:42, gen:stainedGlass:7,
        gen:bubbles:3, gen:nameArt:5:Sam
        """)
    exit(2)
}

struct Options {
    var positional: [String] = []
    var values: [String: String] = [:]
    var switches: Set<String> = []

    init(_ arguments: ArraySlice<String>, valued: Set<String>) {
        var iterator = arguments.makeIterator()
        while let argument = iterator.next() {
            guard argument.hasPrefix("--") else {
                positional.append(argument)
                continue
            }
            let name = String(argument.dropFirst(2))
            if valued.contains(name) {
                guard let value = iterator.next() else { fail("--\(name) needs a value") }
                values[name] = value
            } else {
                switches.insert(name)
            }
        }
    }

    func int(_ name: String, default fallback: Int) -> Int {
        guard let raw = values[name] else { return fallback }
        guard let value = Int(raw), value > 0 else { fail("--\(name) must be a positive integer") }
        return value
    }
}

func loadArt(_ spec: String) -> LineArt {
    if spec.hasPrefix("gen:") {
        let parts = spec.split(separator: ":", maxSplits: 3).map(String.init)
        guard parts.count >= 3, let generator = PageGenerator(rawValue: parts[1]), let seed = UInt64(parts[2]) else {
            fail("bad generator spec '\(spec)' (try gen:mandala:42)")
        }
        return generator.makeLineArt(seed: seed, text: parts.count > 3 ? parts[3] : nil)
    }
    do {
        return try SVGLineArt.parse(contentsOf: URL(fileURLWithPath: spec))
    } catch {
        fail("\(spec): \(error)")
    }
}

func displayName(_ spec: String) -> String {
    spec.hasPrefix("gen:") ? spec : URL(fileURLWithPath: spec).deletingPathExtension().lastPathComponent
}

struct PageStats {
    var regions = 0
    /// Regions under 900 px at 2048 px (~15 pt across on an iPad): fiddly for small fingers.
    var small = 0
    var largestPercent = 100.0
    var inkPercent = 0.0
}

func stats(_ page: PreparedPage) -> PageStats {
    guard let regions = page.regions, let coverage = page.coverage else { return PageStats() }
    let areas = regions.areas.dropFirst()
    let total = Double(page.size * page.size)
    let ink = coverage.reduce(0) { $0 + ($1 >= 128 ? 1 : 0) }
    return PageStats(
        regions: regions.regionCount,
        small: areas.filter { $0 < 900 }.count,
        largestPercent: Double(areas.max() ?? 0) / total * 100,
        inkPercent: Double(ink) / total * 100
    )
}

func describe(_ s: PageStats) -> String {
    "regions=\(s.regions) small=\(s.small) largest=\(String(format: "%.1f", s.largestPercent))% ink=\(String(format: "%.1f", s.inkPercent))%"
}

func preview(_ page: PreparedPage, showRegions: Bool) -> CGImage {
    let size = page.size
    var rgba = [UInt8](repeating: 255, count: size * size * 4)
    if showRegions, let regions = page.regions, regions.regionCount > 0 {
        var colors = [RGBA8](repeating: .white, count: regions.regionCount + 1)
        for label in 1...regions.regionCount {
            colors[label] = .hsv(Double(label) * 0.618_033_988_75, 0.45, 1)
        }
        for index in 0..<(size * size) {
            let label = Int(regions.labels[index])
            guard label != 0 else { continue }
            let color = colors[label]
            rgba[index * 4] = color.r
            rgba[index * 4 + 1] = color.g
            rgba[index * 4 + 2] = color.b
        }
    }
    if let coverage = page.coverage {
        for index in 0..<(size * size) {
            let keep = 255 - Int(coverage[index])
            for channel in 0..<3 {
                rgba[index * 4 + channel] = UInt8(Int(rgba[index * 4 + channel]) * keep / 255)
            }
        }
    }
    guard let image = ImageUtil.makeImage(rgba: rgba, width: size, height: size, opaque: true) else {
        fail("could not build preview image")
    }
    return image
}

func write(_ image: CGImage, to path: String) {
    guard let data = PNG.encode(image) else { fail("could not encode \(path)") }
    do {
        try data.write(to: URL(fileURLWithPath: path))
    } catch {
        fail("\(path): \(error)")
    }
}

func drawText(_ text: String, in context: CGContext, at point: CGPoint, size: CGFloat) {
    let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
    let attributed = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
    context.textPosition = point
    CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
}

func color(_ hex: String) -> CGColor {
    let c = RGBA8(hex: hex) ?? .black
    return CGColor(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: 1)
}

// MARK: - Commands

func render(_ arguments: ArraySlice<String>) {
    let options = Options(arguments, valued: ["size"])
    guard options.positional.count == 2 else { usage() }
    let page = PreparedPage.lineArt(loadArt(options.positional[0]))
    let image = preview(page, showRegions: options.switches.contains("regions"))
    let side = options.int("size", default: 1024)
    guard let scaled = ImageUtil.scaled(image, to: side) else { fail("could not scale") }
    write(scaled, to: options.positional[1])
    print("\(displayName(options.positional[0])): \(describe(stats(page)))")
}

func validate(_ arguments: ArraySlice<String>) {
    let options = Options(arguments, valued: ["difficulty"])
    guard !options.positional.isEmpty else { usage() }
    let difficulty = options.values["difficulty"].flatMap(PageCatalog.Difficulty.init(rawValue:))
    var errors = 0
    for spec in options.positional {
        let s = stats(PreparedPage.lineArt(loadArt(spec)))
        var notes: [String] = []
        if s.regions < 3 {
            notes.append("ERROR: fewer than 3 regions, shapes are probably not closed")
            errors += 1
        }
        if let difficulty, !difficulty.expectedRegions.contains(s.regions) {
            notes.append("warning: outside the \(difficulty.rawValue) range \(difficulty.expectedRegions)")
        }
        print("\(displayName(spec).padding(toLength: 24, withPad: " ", startingAt: 0)) \(describe(s)) \(notes.joined(separator: "; "))")
    }
    if errors > 0 { exit(1) }
}

func validateCatalog(_ arguments: ArraySlice<String>) {
    guard let path = arguments.first else { usage() }
    let url = URL(fileURLWithPath: path)
    let catalog: PageCatalog
    do {
        catalog = try PageCatalog.load(from: url)
    } catch {
        fail("\(path): \(error)")
    }
    let base = url.deletingLastPathComponent()
    var errors = catalog.problems(baseURL: base)
    var warnings: [String] = []
    for page in catalog.allPages {
        let file = base.appendingPathComponent(page.file)
        guard FileManager.default.fileExists(atPath: file.path) else { continue }
        do {
            let s = stats(PreparedPage.lineArt(try SVGLineArt.parse(contentsOf: file)))
            let id = page.id.padding(toLength: 22, withPad: " ", startingAt: 0)
            let level = page.difficulty.rawValue.padding(toLength: 9, withPad: " ", startingAt: 0)
            print("\(id) \(level) \(describe(s))")
            if s.regions < 3 { errors.append("\(page.id): only \(s.regions) regions, shapes are probably not closed") }
            if !page.difficulty.expectedRegions.contains(s.regions) {
                warnings.append(
                    "\(page.id): \(s.regions) regions is outside the \(page.difficulty.rawValue) range \(page.difficulty.expectedRegions)")
            }
        } catch {
            errors.append("\(page.id): \(error)")
        }
    }
    for warning in warnings { print("warning: \(warning)") }
    for error in errors { print("error: \(error)") }
    print("\(catalog.allPages.count) pages in \(catalog.categories.count) categories: \(errors.count) errors, \(warnings.count) warnings")
    if !errors.isEmpty { exit(1) }
}

func sheet(_ arguments: ArraySlice<String>) {
    let options = Options(arguments, valued: ["size", "columns"])
    guard options.positional.count >= 2 else { usage() }
    let out = options.positional[0]
    let specs = Array(options.positional.dropFirst())
    let cell = options.int("size", default: 360)
    let columns = Swift.min(options.int("columns", default: 5), specs.count)
    let labelHeight = 26
    let rows = (specs.count + columns - 1) / columns
    let width = columns * cell, height = rows * (cell + labelHeight)
    guard
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: ImageUtil.sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )
    else { fail("could not create sheet") }
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.interpolationQuality = .high
    for (index, spec) in specs.enumerated() {
        let page = PreparedPage.lineArt(loadArt(spec))
        let s = stats(page)
        let column = index % columns, row = index / columns
        let top = row * (cell + labelHeight)
        let frame = CGRect(x: column * cell, y: height - top - cell, width: cell, height: cell)
        context.draw(preview(page, showRegions: options.switches.contains("regions")), in: frame.insetBy(dx: 6, dy: 6))
        context.setStrokeColor(gray: 0.8, alpha: 1)
        context.setLineWidth(2)
        context.stroke(frame.insetBy(dx: 3, dy: 3))
        drawText(
            "\(displayName(spec))  r=\(s.regions) small=\(s.small)", in: context,
            at: CGPoint(x: frame.minX + 8, y: frame.minY - 18), size: 15)
    }
    guard let image = context.makeImage() else { fail("could not render sheet") }
    write(image, to: out)
    print("wrote \(specs.count) pages to \(out)")
}

func demo(_ arguments: ArraySlice<String>) {
    guard arguments.count == 2 else { usage() }
    let spec = arguments[arguments.startIndex], out = arguments[arguments.startIndex + 1]
    let page = PreparedPage.lineArt(loadArt(spec))
    guard let regions = page.regions, regions.regionCount > 0 else { fail("page has no regions") }
    let session = ColoringSession(page: page)
    let palette = Palettes.rainbow.colors.map(\.color)

    // Tap-fill the biggest regions, tapping each near the middle of its box.
    let biggest = (1...regions.regionCount).sorted { regions.areas[$0] > regions.areas[$1] }.prefix(8)
    for (k, label) in biggest.enumerated() {
        let box = regions.bounds[label]
        var tap: CGPoint?
        let midX = box.x + box.width / 2, midY = box.y + box.height / 2
        if regions.label(x: midX, y: midY) == Int32(label) {
            tap = CGPoint(x: midX, y: midY)
        } else {
            scan: for y in box.y..<box.maxY {
                for x in box.x..<box.maxX where regions.label(x: x, y: y) == Int32(label) {
                    tap = CGPoint(x: x, y: y)
                    break scan
                }
            }
        }
        if let tap { session.fill(at: tap, color: palette[(k * 3) % palette.count]) }
    }

    // One wavy stroke per brush; the crayon one stays inside the lines.
    for (k, kind) in BrushKind.allCases.enumerated() {
        let y = 180 + CGFloat(k) * 240
        let brush = BrushSettings(kind: kind, color: palette[(k * 2 + 1) % palette.count], width: 40)
        session.beginStroke(at: StrokePoint(x: 150, y: y, pressure: 0.3), brush: brush, stayInLines: kind == .crayon)
        let points = stride(from: CGFloat(150), through: 1900, by: 6).map { x in
            StrokePoint(x: x, y: y + 60 * sin(x / 120), pressure: 0.3 + 0.6 * x / 1900)
        }
        session.continueStroke(points)
        session.endStroke()
    }
    for (k, shape) in StampShape.allCases.enumerated() {
        session.stamp(
            shape, at: CGPoint(x: 260 + CGFloat(k) * 380, y: 1880), diameter: 170, color: palette[(k * 2) % palette.count],
            stayInLines: false)
    }

    guard let before = session.compositeImage() else { fail("composite failed") }
    session.undo()
    let undone = session.compositeImage()
    session.redo()
    guard let after = session.compositeImage() else { fail("composite failed") }
    let same = before.dataProvider?.data as Data? == after.dataProvider?.data as Data?
    let changed = before.dataProvider?.data as Data? != undone?.dataProvider?.data as Data?
    write(after, to: out)
    print("demo: \(regions.regionCount) regions; undo changed pixels: \(changed); redo restored exactly: \(same)")
    if !same || !changed { exit(1) }
}

func icon(_ arguments: ArraySlice<String>) {
    guard let out = arguments.first else { usage() }
    let side = 1024
    guard
        let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: ImageUtil.sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )
    else { fail("could not create icon context") }
    context.translateBy(x: 0, y: CGFloat(side))
    context.scaleBy(x: 1, y: -1)  // y-down, like the pages

    let background = CGGradient(colorsSpace: ImageUtil.sRGB, colors: [color("#FFF3B0"), color("#FFC2D6")] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(background, start: .zero, end: CGPoint(x: 0, y: side), options: [])

    let center = CGPoint(x: 512, y: 548)
    let blob = CGMutablePath()
    for step in 0...240 {
        let angle = CGFloat(step) / 240 * 2 * .pi
        let radius = 300 + 34 * sin(5 * angle + 0.6) + 18 * sin(9 * angle + 1.7)
        let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        if step == 0 { blob.move(to: point) } else { blob.addLine(to: point) }
    }
    blob.closeSubpath()

    let bands = ["#FF595E", "#FF924C", "#FFCA3A", "#8AC926", "#1982C4", "#6A4C93"]
    context.saveGState()
    context.addPath(blob)
    context.clip()
    let top = center.y - 360, bandHeight: CGFloat = 120
    for (k, hex) in bands.enumerated() {
        context.setFillColor(color(hex))
        context.fill(CGRect(x: 0, y: top + CGFloat(k) * bandHeight, width: CGFloat(side), height: bandHeight + 1))
    }
    context.restoreGState()

    let outline = color("#2B2D42")
    context.setStrokeColor(outline)
    context.setLineWidth(20)
    context.setLineJoin(.round)
    context.setLineCap(.round)
    context.addPath(blob)
    context.strokePath()

    let drops: [(CGPoint, CGFloat, String)] = [
        (CGPoint(x: 170, y: 230), 50, "#FF595E"), (CGPoint(x: 862, y: 206), 36, "#1982C4"),
        (CGPoint(x: 880, y: 862), 44, "#8AC926"), (CGPoint(x: 150, y: 850), 30, "#FFCA3A"),
    ]
    for (point, radius, hex) in drops {
        let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
        context.setFillColor(color(hex))
        context.fillEllipse(in: rect)
        context.setLineWidth(14)
        context.strokeEllipse(in: rect)
    }

    for dx: CGFloat in [-100, 100] {
        let eye = CGRect(x: 512 + dx - 50, y: 420, width: 100, height: 124)
        context.setFillColor(gray: 1, alpha: 1)
        context.fillEllipse(in: eye)
        context.setLineWidth(14)
        context.strokeEllipse(in: eye)
        context.setFillColor(outline)
        context.fillEllipse(in: CGRect(x: 512 + dx - 22, y: 470, width: 46, height: 52))
        context.setFillColor(gray: 1, alpha: 1)
        context.fillEllipse(in: CGRect(x: 512 + dx - 6, y: 478, width: 16, height: 16))
    }
    let smile = CGMutablePath()
    smile.move(to: CGPoint(x: 420, y: 618))
    smile.addQuadCurve(to: CGPoint(x: 604, y: 618), control: CGPoint(x: 512, y: 720))
    context.setStrokeColor(outline)
    context.setLineWidth(20)
    context.addPath(smile)
    context.strokePath()

    guard let image = context.makeImage() else { fail("could not render icon") }
    write(image, to: out)
    print("wrote \(out)")
}

// MARK: - Main

let arguments = CommandLine.arguments.dropFirst()
guard let command = arguments.first else { usage() }
let rest = arguments.dropFirst()
switch command {
case "render": render(rest)
case "validate": validate(rest)
case "catalog": validateCatalog(rest)
case "sheet": sheet(rest)
case "demo": demo(rest)
case "icon": icon(rest)
default: usage()
}
