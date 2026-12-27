import CoreGraphics
import Foundation

/// Everything about a page that can be computed off the main thread before the
/// canvas opens: ink coverage, the region map and the line-art overlay image.
public struct PreparedPage: @unchecked Sendable {
    public let size: Int
    public let coverage: [UInt8]?
    public let regions: RegionMap?
    public let lineArtImage: CGImage?

    public var isBlank: Bool { coverage == nil }

    public init(size: Int, coverage: [UInt8]?, wallDilation: Int = 0) {
        self.size = size
        self.coverage = coverage
        if let coverage {
            regions = RegionMap.build(coverage: coverage, width: size, height: size, wallDilation: wallDilation)
            lineArtImage = ImageUtil.inkImage(coverage: coverage, size: size)
        } else {
            regions = nil
            lineArtImage = nil
        }
    }

    /// A blank sketchbook page (no line art; the fill bucket floods around the kid's own lines).
    public static func blank(size: Int = ColoringSession.defaultSize) -> PreparedPage {
        PreparedPage(size: size, coverage: nil)
    }

    public static func lineArt(_ art: LineArt, size: Int = ColoringSession.defaultSize) -> PreparedPage {
        PreparedPage(size: size, coverage: art.rasterizeCoverage(size: size))
    }

    /// Imported art (a printable, a scan, a photo of a drawing): converted to gray,
    /// lighting flattened so a shadowed corner reads as paper, levels stretched so paper
    /// turns white, and walls dilated a pixel to seal hairline gaps.
    public static func raster(_ image: CGImage, size: Int = ColoringSession.defaultSize) -> PreparedPage {
        let fit = CGFloat(size) * 0.96
        let scale = Swift.min(fit / CGFloat(image.width), fit / CGFloat(image.height))
        let width = Swift.max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = Swift.max(1, Int((CGFloat(image.height) * scale).rounded()))

        // 1. The picture alone, in gray (transparency becomes white paper).
        var gray = [UInt8](repeating: 255, count: width * height)
        gray.withUnsafeMutableBytes { buffer in
            guard
                let context = CGContext(
                    data: buffer.baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width,
                    space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue
                )
            else { return }
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }

        // 2. Even out the lighting before thresholding.
        flattenLighting(&gray, width: width, height: height)

        // 3. Center it on the square page and turn levels into ink coverage.
        var coverage = [UInt8](repeating: 0, count: size * size)
        let left = (size - width) / 2, top = (size - height) / 2
        for y in 0..<height {
            let row = (top + y) * size + left
            for x in 0..<width {
                let g = Int(gray[y * width + x])
                let ink: Int = g <= 96 ? 255 : (g >= 200 ? 0 : (200 - g) * 255 / 104)
                coverage[row + x] = UInt8(ink)
            }
        }
        return PreparedPage(size: size, coverage: coverage, wallDilation: 1)
    }

    /// Divides each pixel by the local paper brightness, estimated from block maxima
    /// (lines are thin, so every block contains some paper). A 3×3 max spread lets
    /// blocks inside a dark shape borrow nearby paper, and a floor of 55% of the
    /// brightest paper keeps large black fills black.
    static func flattenLighting(_ gray: inout [UInt8], width: Int, height: Int, block: Int = 32) {
        let columns = (width + block - 1) / block, rows = (height + block - 1) / block
        var maxima = [Int](repeating: 0, count: columns * rows)
        for y in 0..<height {
            let rowBase = (y / block) * columns
            for x in 0..<width {
                let b = rowBase + x / block
                let g = Int(gray[y * width + x])
                if g > maxima[b] { maxima[b] = g }
            }
        }
        var paper = [Double](repeating: 0, count: columns * rows)
        for by in 0..<rows {
            for bx in 0..<columns {
                var m = 0
                for dy in -1...1 {
                    for dx in -1...1 {
                        let yy = by + dy, xx = bx + dx
                        if yy >= 0, yy < rows, xx >= 0, xx < columns { m = Swift.max(m, maxima[yy * columns + xx]) }
                    }
                }
                paper[by * columns + bx] = Double(m)
            }
        }
        let brightest = paper.max() ?? 255
        let floor = Swift.max(48.0, brightest * 0.55)
        guard brightest > 0 else { return }

        for y in 0..<height {
            let fy = (Double(y) + 0.5) / Double(block) - 0.5
            let y0 = Swift.min(rows - 1, Swift.max(0, Int(fy.rounded(.down))))
            let y1 = Swift.min(rows - 1, y0 + 1)
            let ty = Swift.min(1, Swift.max(0, fy - Double(y0)))
            for x in 0..<width {
                let fx = (Double(x) + 0.5) / Double(block) - 0.5
                let x0 = Swift.min(columns - 1, Swift.max(0, Int(fx.rounded(.down))))
                let x1 = Swift.min(columns - 1, x0 + 1)
                let tx = Swift.min(1, Swift.max(0, fx - Double(x0)))
                let topRow: Double = paper[y0 * columns + x0] * (1 - tx) + paper[y0 * columns + x1] * tx
                let bottomRow: Double = paper[y1 * columns + x0] * (1 - tx) + paper[y1 * columns + x1] * tx
                let local: Double = Swift.max(floor, topRow * (1 - ty) + bottomRow * ty)
                let i = y * width + x
                let normalized: Double = Double(gray[i]) * 255 / local
                gray[i] = UInt8(Swift.min(255, normalized))
            }
        }
    }
}

/// The live state of one artwork: paint layers, the in-progress stroke and undo.
///
/// Layers, bottom to top: paper → **fill** (tap-to-fill color, always *under* crayon
/// marks) → **ink** (committed strokes and stamps) → live stroke → line art (drawn by
/// the host view). All coordinates are canvas pixels, origin top-left.
///
/// Not thread-safe: create a `PreparedPage` off the main thread, then use the session
/// from one thread.
public final class ColoringSession {
    public static let defaultSize = 2048

    public let size: Int
    public let page: PreparedPage
    /// Increments on every committed change; hosts use it to schedule autosave.
    public private(set) var changeCount = 0
    public var paper = RGBA8.white

    private let fillLayer: RGBABuffer
    private let inkLayer: RGBABuffer
    private let strokeLayer: RGBABuffer
    private let strokeContext: CGContext
    private let grain = GrainTexture()
    private let heavyGrain = GrainTexture.lookupTable(for: .heavy)
    private let lightGrain = GrainTexture.lookupTable(for: .light)
    private var active: ActiveStroke?
    private var history = UndoHistory()
    private var maskCache: [Int32: RegionMask] = [:]
    private var maskCacheOrder: [Int32] = []

    private struct ActiveStroke {
        var brush: BrushSettings
        var mask: RegionMask?
        var last: StrokePoint
        var previous: StrokePoint?
        var bounds: PixelRect
        var distance: CGFloat
        var random: SeededRandom
    }

    public init(page: PreparedPage) {
        size = page.size
        self.page = page
        fillLayer = RGBABuffer(width: page.size, height: page.size)
        inkLayer = RGBABuffer(width: page.size, height: page.size)
        let stroke = RGBABuffer(width: page.size, height: page.size)
        strokeLayer = stroke
        guard
            let context = CGContext(
                data: stroke.data,
                width: page.size,
                height: page.size,
                bitsPerComponent: 8,
                bytesPerRow: stroke.bytesPerRow,
                space: ImageUtil.sRGB,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            fatalError("ColoringSession: could not create the stroke context")
        }
        context.translateBy(x: 0, y: CGFloat(page.size))
        context.scaleBy(x: 1, y: -1)
        context.setShouldAntialias(true)
        strokeContext = context
    }

    public var lineArtImage: CGImage? { page.lineArtImage }
    public var hasLineArt: Bool { page.regions != nil }
    public var regionCount: Int { page.regions?.regionCount ?? 0 }
    public var isStroking: Bool { active != nil }
    public var canUndo: Bool { active == nil && history.canUndo }
    public var canRedo: Bool { active == nil && history.canRedo }
    /// True when nothing has been painted (scans both layers; call sparingly).
    public var isEmpty: Bool { fillLayer.isBlank && inkLayer.isBlank }

    // MARK: - Strokes

    /// Starts a stroke. With `stayInLines`, paint is clipped to the region the stroke
    /// started in. Returns the canvas rect that needs redrawing.
    @discardableResult
    public func beginStroke(at point: StrokePoint, brush: BrushSettings, stayInLines: Bool) -> PixelRect {
        var refresh = PixelRect.zero
        if active != nil { refresh = cancelStroke() }
        let mask = stayInLines ? regionMask(near: point.point, searchRadius: 6) : nil
        var stroke = ActiveStroke(
            brush: brush,
            mask: mask,
            last: point,
            previous: nil,
            bounds: .zero,
            distance: 0,
            random: SeededRandom(seed: UInt64(changeCount) &* 0x9E37_79B9 &+ 17)
        )
        let width = brush.strokeWidth(pressure: point.pressure)
        setFill(strokeColor(stroke))
        strokeContext.fillEllipse(in: CGRect(center: point.point, diameter: width))
        var dirty = PixelRect(enclosing: CGRect(center: point.point, diameter: width + 4))
        if brush.kind == .glitter {
            dirty = dirty.union(sparkles(&stroke, from: point.point, to: point.point, width: width))
        }
        dirty = dirty.clamped(width: size, height: size)
        stroke.bounds = dirty
        active = stroke
        return dirty.union(refresh)
    }

    @discardableResult
    public func continueStroke(_ points: [StrokePoint]) -> PixelRect {
        guard var stroke = active else { return .zero }
        var dirty = PixelRect.zero
        for point in points {
            let dx = point.x - stroke.last.x, dy = point.y - stroke.last.y
            if dx * dx + dy * dy < 1 { continue }
            let pressure = (stroke.last.pressure + point.pressure) / 2
            let end = stroke.last.point.midpoint(to: point.point)
            if let previous = stroke.previous {
                let start = previous.point.midpoint(to: stroke.last.point)
                dirty = dirty.union(drawSegment(&stroke, from: start, control: stroke.last.point, to: end, pressure: pressure))
            } else {
                dirty = dirty.union(drawSegment(&stroke, from: stroke.last.point, control: nil, to: end, pressure: pressure))
            }
            stroke.previous = stroke.last
            stroke.last = point
        }
        dirty = dirty.clamped(width: size, height: size)
        stroke.bounds = stroke.bounds.union(dirty)
        active = stroke
        return dirty
    }

    /// Finishes the stroke, compositing it into the ink layer (or erasing).
    @discardableResult
    public func endStroke() -> PixelRect {
        guard var stroke = active else { return .zero }
        if let previous = stroke.previous {
            let start = previous.point.midpoint(to: stroke.last.point)
            let tail = drawSegment(&stroke, from: start, control: nil, to: stroke.last.point, pressure: stroke.last.pressure)
            stroke.bounds = stroke.bounds.union(tail.clamped(width: size, height: size))
        }
        commit(stroke)
        strokeLayer.clear(stroke.bounds)
        active = nil
        changeCount += 1
        return stroke.bounds
    }

    /// Discards the in-progress stroke (e.g. the touch became a pinch).
    @discardableResult
    public func cancelStroke() -> PixelRect {
        guard let stroke = active else { return .zero }
        strokeLayer.clear(stroke.bounds)
        active = nil
        return stroke.bounds
    }

    // MARK: - Fill and stamps

    /// Fills the region under `point`. On a page with line art the region comes from
    /// the precomputed map; on a blank page it is flood-filled around the ink layer.
    /// Fill paint sits *under* crayon marks, so filling never wipes out drawing.
    @discardableResult
    public func fill(at point: CGPoint, color: RGBA8) -> PixelRect? {
        guard active == nil else { return nil }
        let x = Int(point.x.rounded(.down)), y = Int(point.y.rounded(.down))
        guard x >= 0, y >= 0, x < size, y < size else { return nil }
        let mask: RegionMask?
        if page.regions != nil {
            mask = regionMask(near: point, searchRadius: 14)
        } else {
            let ink = inkLayer.data
            mask = FloodFill.mask(width: size, height: size, startX: x, startY: y) { ink[$0 &* 4 &+ 3] >= 128 }
        }
        guard let mask else { return nil }
        history.record([UndoHistory.patch(.fill, of: fillLayer, in: mask.rect)])
        let rect = mask.rect, size = self.size
        let r = color.r, g = color.g, b = color.b
        let data = fillLayer.data
        mask.alpha.withUnsafeBufferPointer { m in
            for yy in 0..<rect.height {
                let row = (rect.y + yy) * size + rect.x
                let local = yy * rect.width
                for xx in 0..<rect.width where m[local + xx] != 0 {
                    let i = (row + xx) * 4
                    data[i] = r
                    data[i + 1] = g
                    data[i + 2] = b
                    data[i + 3] = 255
                }
            }
        }
        changeCount += 1
        return rect
    }

    @discardableResult
    public func stamp(_ shape: StampShape, at point: CGPoint, diameter: CGFloat, color: RGBA8, stayInLines: Bool) -> PixelRect {
        var refresh = PixelRect.zero
        if active != nil { refresh = cancelStroke() }
        let mask = stayInLines ? regionMask(near: point, searchRadius: 6) : nil
        drawStamp(shape, center: point, diameter: diameter, color: color)
        let bounds = PixelRect(enclosing: CGRect(center: point, diameter: diameter + 4)).clamped(width: size, height: size)
        let stroke = ActiveStroke(
            brush: BrushSettings(kind: .paint, color: color, width: diameter),
            mask: mask,
            last: StrokePoint(point),
            previous: nil,
            bounds: bounds,
            distance: 0,
            random: SeededRandom(seed: 1)
        )
        commit(stroke)
        strokeLayer.clear(bounds)
        changeCount += 1
        return bounds.union(refresh)
    }

    // MARK: - History

    @discardableResult
    public func undo() -> PixelRect? {
        guard active == nil, let step = history.popUndo() else { return nil }
        let (inverse, rect) = swap(step)
        history.pushRedo(inverse)
        changeCount += 1
        return rect
    }

    @discardableResult
    public func redo() -> PixelRect? {
        guard active == nil, let step = history.popRedo() else { return nil }
        let (inverse, rect) = swap(step)
        history.pushUndo(inverse)
        changeCount += 1
        return rect
    }

    /// Wipes both paint layers (undoable).
    @discardableResult
    public func clearAll() -> PixelRect {
        if active != nil { cancelStroke() }
        let all = PixelRect.square(size)
        history.record([UndoHistory.patch(.fill, of: fillLayer, in: all), UndoHistory.patch(.ink, of: inkLayer, in: all)])
        fillLayer.clear()
        inkLayer.clear()
        changeCount += 1
        return all
    }

    private func swap(_ step: [LayerPatch]) -> ([LayerPatch], PixelRect) {
        var inverse: [LayerPatch] = []
        var rect = PixelRect.zero
        for patch in step {
            let buffer = patch.layer == .fill ? fillLayer : inkLayer
            inverse.append(UndoHistory.patch(patch.layer, of: buffer, in: patch.rect))
            buffer.write(UndoHistory.bytes(of: patch), in: patch.rect)
            rect = rect.union(patch.rect)
        }
        return (inverse, rect)
    }

    // MARK: - Output

    /// Opaque composite of paper, fill, ink and the live stroke for `rect` — what the
    /// host view shows under the line-art overlay. Tiles of 256 px keep this cheap.
    public func composeTile(_ rect: PixelRect) -> CGImage? {
        let r = rect.clamped(width: size, height: size)
        guard !r.isEmpty else { return nil }
        var out = [UInt8](repeating: 255, count: r.area * 4)
        let pr = Int(paper.r), pg = Int(paper.g), pb = Int(paper.b)
        let size = self.size
        let fill = fillLayer.data, ink = inkLayer.data, source = strokeLayer.data

        var live = PixelRect.zero
        var opacity = 0, erasing = false, hasMask = false
        var maskRect = PixelRect.zero
        var maskAlpha: [UInt8] = []
        var lut: [UInt8] = []
        if let stroke = active {
            live = stroke.bounds
            if let mask = stroke.mask {
                live = live.intersection(mask.rect)
                hasMask = true
                maskRect = mask.rect
                maskAlpha = mask.alpha
            }
            opacity = Int((stroke.brush.kind.opacity * 255).rounded())
            erasing = stroke.brush.kind == .eraser
            lut = lookupTable(for: stroke.brush.kind.grain)
        }

        out.withUnsafeMutableBufferPointer { o in
            maskAlpha.withUnsafeBufferPointer { m in
                lut.withUnsafeBufferPointer { g in
                    grain.values.withUnsafeBufferPointer { grainValues in
                        for yy in 0..<r.height {
                            let y = r.y + yy
                            for xx in 0..<r.width {
                                let x = r.x + xx
                                let i = (y * size + x) * 4
                                var cr = pr, cg = pg, cb = pb
                                let fa = Int(fill[i + 3])
                                if fa != 0 {
                                    let ia = 255 - fa
                                    cr = Int(fill[i]) + (cr * ia + 127) / 255
                                    cg = Int(fill[i + 1]) + (cg * ia + 127) / 255
                                    cb = Int(fill[i + 2]) + (cb * ia + 127) / 255
                                }
                                let ka = Int(ink[i + 3])
                                if ka != 0 {
                                    let ia = 255 - ka
                                    cr = Int(ink[i]) + (cr * ia + 127) / 255
                                    cg = Int(ink[i + 1]) + (cg * ia + 127) / 255
                                    cb = Int(ink[i + 2]) + (cb * ia + 127) / 255
                                }
                                if live.contains(x: x, y: y) {
                                    let sa = Int(source[i + 3])
                                    if sa != 0 {
                                        var f = opacity
                                        if hasMask {
                                            f = f * Int(m[(y - maskRect.y) * maskRect.width + (x - maskRect.x)]) / 255
                                        }
                                        if !g.isEmpty {
                                            f = f * Int(g[Int(grainValues[((y & 255) << 8) | (x & 255)])]) / 255
                                        }
                                        if f != 0 {
                                            if erasing {
                                                let cover = sa * f / 255, keep = 255 - cover
                                                cr = (pr * cover + cr * keep + 127) / 255
                                                cg = (pg * cover + cg * keep + 127) / 255
                                                cb = (pb * cover + cb * keep + 127) / 255
                                            } else {
                                                let ia = 255 - sa * f / 255
                                                cr = Int(source[i]) * f / 255 + (cr * ia + 127) / 255
                                                cg = Int(source[i + 1]) * f / 255 + (cg * ia + 127) / 255
                                                cb = Int(source[i + 2]) * f / 255 + (cb * ia + 127) / 255
                                            }
                                        }
                                    }
                                }
                                let o4 = (yy * r.width + xx) * 4
                                o[o4] = UInt8(clamping: cr)
                                o[o4 + 1] = UInt8(clamping: cg)
                                o[o4 + 2] = UInt8(clamping: cb)
                            }
                        }
                    }
                }
            }
        }
        return ImageUtil.makeImage(rgba: out, width: r.width, height: r.height, opaque: true)
    }

    /// The finished picture (paint + line art), optionally scaled to `side` pixels.
    public func compositeImage(includeLineArt: Bool = true, side: Int? = nil) -> CGImage? {
        guard let base = composeTile(PixelRect.square(size)) else { return nil }
        let target = side ?? size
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
        context.interpolationQuality = .high
        let rect = CGRect(x: 0, y: 0, width: target, height: target)
        context.draw(base, in: rect)
        if includeLineArt, let art = page.lineArtImage {
            context.draw(art, in: rect)
        }
        return context.makeImage()
    }

    /// Immutable snapshots of the paint layers. `CGImage` is thread-safe, so hosts can
    /// PNG-encode these off the main thread.
    public func layerImages() -> (fill: CGImage?, ink: CGImage?) {
        (fillLayer.makeImage(), inkLayer.makeImage())
    }

    /// Restores saved layers and resets history.
    public func restoreLayers(fill: CGImage?, ink: CGImage?) {
        if let fill { fillLayer.load(fill) }
        if let ink { inkLayer.load(ink) }
        history = UndoHistory()
        maskCache.removeAll()
        maskCacheOrder.removeAll()
    }

    // MARK: - Internals

    private func lookupTable(for grain: Grain) -> [UInt8] {
        switch grain {
        case .none: return []
        case .light: return lightGrain
        case .heavy: return heavyGrain
        }
    }

    private func regionMask(near point: CGPoint, searchRadius: Int) -> RegionMask? {
        guard let regions = page.regions else { return nil }
        let label = regions.nearestLabel(x: Int(point.x.rounded(.down)), y: Int(point.y.rounded(.down)), searchRadius: searchRadius)
        guard label != 0 else { return nil }
        if let cached = maskCache[label] { return cached }
        guard let mask = regions.mask(for: label, dilation: 3) else { return nil }
        maskCache[label] = mask
        maskCacheOrder.append(label)
        if maskCacheOrder.count > 12 {
            maskCache[maskCacheOrder.removeFirst()] = nil
        }
        return mask
    }

    private func strokeColor(_ stroke: ActiveStroke) -> RGBA8 {
        switch stroke.brush.kind {
        case .rainbow: return .hsv(Double(stroke.distance / 640), 0.82, 0.97)
        case .eraser: return .black
        default: return stroke.brush.color
        }
    }

    private func setFill(_ color: RGBA8) {
        strokeContext.setFillColor(red: CGFloat(color.r) / 255, green: CGFloat(color.g) / 255, blue: CGFloat(color.b) / 255, alpha: 1)
    }

    private func drawSegment(_ stroke: inout ActiveStroke, from a: CGPoint, control: CGPoint?, to b: CGPoint, pressure: CGFloat)
        -> PixelRect
    {
        let width = stroke.brush.strokeWidth(pressure: pressure)
        let color = strokeColor(stroke)
        strokeContext.setStrokeColor(red: CGFloat(color.r) / 255, green: CGFloat(color.g) / 255, blue: CGFloat(color.b) / 255, alpha: 1)
        strokeContext.setLineWidth(width)
        strokeContext.setLineCap(.round)
        strokeContext.setLineJoin(.round)
        strokeContext.beginPath()
        strokeContext.move(to: a)
        if let control {
            strokeContext.addQuadCurve(to: b, control: control)
        } else {
            strokeContext.addLine(to: b)
        }
        strokeContext.strokePath()
        var box = CGRect(x: Swift.min(a.x, b.x), y: Swift.min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        if let control { box = box.union(CGRect(origin: control, size: .zero)) }
        var dirty = PixelRect(enclosing: box.insetBy(dx: -width / 2 - 2, dy: -width / 2 - 2))
        if stroke.brush.kind == .glitter {
            dirty = dirty.union(sparkles(&stroke, from: a, to: b, width: width))
        }
        stroke.distance += a.distance(to: b)
        return dirty
    }

    private func sparkles(_ stroke: inout ActiveStroke, from a: CGPoint, to b: CGPoint, width: CGFloat) -> PixelRect {
        let length = Swift.max(a.distance(to: b), 1)
        let expected = Double(length / Swift.max(width * 0.35, 4))
        var count = Int(expected)
        if stroke.random.nextDouble() < expected - Double(count) { count += 1 }
        guard count > 0 else { return .zero }
        let nx = -(b.y - a.y) / length, ny = (b.x - a.x) / length
        var dirty = PixelRect.zero
        for _ in 0..<count {
            let t = CGFloat(stroke.random.nextDouble())
            let offset = CGFloat(stroke.random.nextDouble() * 2 - 1) * width * 0.45
            let p = CGPoint(x: a.x + (b.x - a.x) * t + nx * offset, y: a.y + (b.y - a.y) * t + ny * offset)
            let radius = width * CGFloat(0.12 + stroke.random.nextDouble() * 0.22)
            let tint =
                stroke.random.nextDouble() < 0.8
                ? stroke.brush.color.mixed(with: .white, amount: 0.55 + stroke.random.nextDouble() * 0.4)
                : stroke.brush.color.mixed(with: .black, amount: 0.25)
            setFill(tint)
            strokeContext.addPath(StampShape.sparkle.path(center: p, diameter: radius * 2))
            strokeContext.fillPath()
            dirty = dirty.union(PixelRect(enclosing: CGRect(center: p, diameter: radius * 2 + 2)))
        }
        return dirty
    }

    private func drawStamp(_ shape: StampShape, center: CGPoint, diameter: CGFloat, color: RGBA8) {
        setFill(color)
        strokeContext.addPath(shape.path(center: center, diameter: diameter))
        strokeContext.fillPath()
        if shape == .flower {
            setFill(color.mixed(with: .white, amount: 0.6))
            strokeContext.fillEllipse(in: CGRect(center: center, diameter: diameter * 0.3))
        }
    }

    /// Composites the stroke layer into ink (or erases fill + ink) inside the stroke's
    /// bounds, honouring opacity, the region mask and paper grain.
    private func commit(_ stroke: ActiveStroke) {
        var rect = stroke.bounds
        if let mask = stroke.mask { rect = rect.intersection(mask.rect) }
        rect = rect.clamped(width: size, height: size)
        guard !rect.isEmpty else { return }
        let erasing = stroke.brush.kind == .eraser
        var patches = [UndoHistory.patch(.ink, of: inkLayer, in: rect)]
        if erasing { patches.append(UndoHistory.patch(.fill, of: fillLayer, in: rect)) }
        history.record(patches)

        let opacity = Int((stroke.brush.kind.opacity * 255).rounded())
        let lut = lookupTable(for: stroke.brush.kind.grain)
        let size = self.size
        let ink = inkLayer.data, fill = fillLayer.data, source = strokeLayer.data
        let hasMask = stroke.mask != nil
        let maskRect = stroke.mask?.rect ?? .zero
        let maskAlpha = stroke.mask?.alpha ?? []
        maskAlpha.withUnsafeBufferPointer { m in
            lut.withUnsafeBufferPointer { g in
                grain.values.withUnsafeBufferPointer { grainValues in
                    for y in rect.y..<rect.maxY {
                        for x in rect.x..<rect.maxX {
                            let i = (y * size + x) * 4
                            let sa = Int(source[i + 3])
                            if sa == 0 { continue }
                            var f = opacity
                            if hasMask {
                                f = f * Int(m[(y - maskRect.y) * maskRect.width + (x - maskRect.x)]) / 255
                            }
                            if !g.isEmpty {
                                f = f * Int(g[Int(grainValues[((y & 255) << 8) | (x & 255)])]) / 255
                            }
                            if f == 0 { continue }
                            if erasing {
                                let keep = 255 - sa * f / 255
                                for c in 0..<4 {
                                    fill[i + c] = UInt8((Int(fill[i + c]) * keep + 127) / 255)
                                    ink[i + c] = UInt8((Int(ink[i + c]) * keep + 127) / 255)
                                }
                            } else {
                                let inverse = 255 - sa * f / 255
                                for c in 0..<4 {
                                    let value = Int(source[i + c]) * f / 255 + (Int(ink[i + c]) * inverse + 127) / 255
                                    ink[i + c] = UInt8(Swift.min(255, value))
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Undo

struct LayerPatch {
    enum Layer {
        case fill
        case ink
    }

    let layer: Layer
    let rect: PixelRect
    let payload: Data
    let compressed: Bool
}

/// Undo keeps "before" pixels for the changed rect only, LZ4-compressed (fills
/// compress to almost nothing). Undo/redo swap those bytes with the live layer.
struct UndoHistory {
    private(set) var undoSteps: [[LayerPatch]] = []
    private(set) var redoSteps: [[LayerPatch]] = []
    var maxSteps = 40
    var maxBytes = 128 * 1024 * 1024

    var canUndo: Bool { !undoSteps.isEmpty }
    var canRedo: Bool { !redoSteps.isEmpty }

    static func patch(_ layer: LayerPatch.Layer, of buffer: RGBABuffer, in rect: PixelRect) -> LayerPatch {
        let raw = Data(buffer.copyBytes(in: rect))
        if let packed = try? (raw as NSData).compressed(using: .lz4) {
            return LayerPatch(layer: layer, rect: rect, payload: packed as Data, compressed: true)
        }
        return LayerPatch(layer: layer, rect: rect, payload: raw, compressed: false)
    }

    static func bytes(of patch: LayerPatch) -> [UInt8] {
        if patch.compressed, let raw = try? (patch.payload as NSData).decompressed(using: .lz4) {
            return [UInt8](raw as Data)
        }
        return [UInt8](patch.payload)
    }

    mutating func record(_ step: [LayerPatch]) {
        undoSteps.append(step)
        redoSteps.removeAll()
        trim()
    }

    mutating func popUndo() -> [LayerPatch]? { undoSteps.popLast() }
    mutating func popRedo() -> [LayerPatch]? { redoSteps.popLast() }

    mutating func pushUndo(_ step: [LayerPatch]) {
        undoSteps.append(step)
        trim()
    }

    mutating func pushRedo(_ step: [LayerPatch]) {
        redoSteps.append(step)
    }

    private mutating func trim() {
        func cost(_ step: [LayerPatch]) -> Int { step.reduce(0) { $0 + $1.payload.count } }
        var total = undoSteps.reduce(0) { $0 + cost($1) } + redoSteps.reduce(0) { $0 + cost($1) }
        while undoSteps.count > 1, undoSteps.count > maxSteps || total > maxBytes {
            total -= cost(undoSteps.removeFirst())
        }
    }
}
