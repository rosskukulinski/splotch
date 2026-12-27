import CoreGraphics

/// A per-pixel map of the closed areas ("regions") of a page, computed once when
/// a page opens. Tap-to-fill and "stay inside the lines" both read from it, so
/// neither needs a flood fill at interaction time.
///
/// Label 0 marks wall pixels (ink, plus specks too small to color).
public struct RegionMap: Sendable {
    public let width: Int
    public let height: Int
    public let labels: [Int32]
    /// Number of regions; valid labels are `1...regionCount`.
    public let regionCount: Int
    /// Pixel area per label (index 0 unused).
    public let areas: [Int]
    /// Bounding box per label (index 0 unused).
    public let bounds: [PixelRect]
    /// Whether the region touches the canvas edge, i.e. is "background".
    public let touchesEdge: [Bool]

    /// Labels the 4-connected areas of non-wall pixels with a two-pass union-find.
    ///
    /// - Parameters:
    ///   - coverage: ink coverage (255 = black line), row-major, top row first.
    ///   - threshold: pixels with coverage at or above this are walls.
    ///   - wallDilation: grow walls by this many pixels first; closes hairline gaps
    ///     in imported (traced or photographed) art.
    ///   - minRegionArea: smaller areas become walls, so specks can't be tapped.
    public static func build(
        coverage: [UInt8],
        width: Int,
        height: Int,
        threshold: UInt8 = 128,
        wallDilation: Int = 0,
        minRegionArea: Int = 24
    ) -> RegionMap {
        precondition(coverage.count == width * height, "coverage size mismatch")
        let count = width * height
        var wall = [UInt8](repeating: 0, count: count)
        wall.withUnsafeMutableBufferPointer { w in
            coverage.withUnsafeBufferPointer { c in
                for index in 0..<count { w[index] = c[index] >= threshold ? 1 : 0 }
            }
        }
        for _ in 0..<Swift.max(0, wallDilation) {
            wall = dilate(wall, width: width, height: height)
        }

        var labels = [Int32](repeating: 0, count: count)
        var parent: [Int32] = [0]
        parent.reserveCapacity(4096)

        func find(_ value: Int32) -> Int32 {
            var x = Int(value)
            while Int(parent[x]) != x {
                let grand = parent[Int(parent[x])]
                parent[x] = grand
                x = Int(grand)
            }
            return Int32(x)
        }

        // Pass 1: provisional labels, recording equivalences.
        labels.withUnsafeMutableBufferPointer { l in
            wall.withUnsafeBufferPointer { w in
                for y in 0..<height {
                    let row = y * width
                    for x in 0..<width {
                        let index = row + x
                        if w[index] != 0 { continue }
                        let left: Int32 = x > 0 ? l[index - 1] : 0
                        let up: Int32 = y > 0 ? l[index - width] : 0
                        if left == 0 {
                            if up == 0 {
                                let fresh = Int32(parent.count)
                                parent.append(fresh)
                                l[index] = fresh
                            } else {
                                l[index] = up
                            }
                        } else if up == 0 || up == left {
                            l[index] = left
                        } else {
                            let a = find(left), b = find(up)
                            if a == b {
                                l[index] = a
                            } else if a < b {
                                parent[Int(b)] = a
                                l[index] = a
                            } else {
                                parent[Int(a)] = b
                                l[index] = b
                            }
                        }
                    }
                }
            }
        }

        // Resolve equivalences into compact labels. Roots are always the smallest
        // member of their set, so a root is visited before any of its members.
        let provisional = parent.count
        var compact = [Int32](repeating: 0, count: provisional)
        var next: Int32 = 1
        if provisional > 1 {
            for k in 1..<provisional {
                let root = Int(find(Int32(k)))
                if root == k {
                    compact[k] = next
                    next += 1
                } else {
                    compact[k] = compact[root]
                }
            }
        }
        var regionCount = Int(next) - 1

        // Pass 2: relabel and gather stats.
        var areas = [Int](repeating: 0, count: regionCount + 1)
        var minX = [Int](repeating: Int.max, count: regionCount + 1)
        var minY = [Int](repeating: Int.max, count: regionCount + 1)
        var maxX = [Int](repeating: -1, count: regionCount + 1)
        var maxY = [Int](repeating: -1, count: regionCount + 1)
        var edge = [Bool](repeating: false, count: regionCount + 1)
        labels.withUnsafeMutableBufferPointer { l in
            for y in 0..<height {
                let row = y * width
                let edgeRow = y == 0 || y == height - 1
                for x in 0..<width {
                    let index = row + x
                    let provisionalLabel = l[index]
                    if provisionalLabel == 0 { continue }
                    let label = compact[Int(provisionalLabel)]
                    l[index] = label
                    let r = Int(label)
                    areas[r] += 1
                    if x < minX[r] { minX[r] = x }
                    if x > maxX[r] { maxX[r] = x }
                    if y < minY[r] { minY[r] = y }
                    if y > maxY[r] { maxY[r] = y }
                    if edgeRow || x == 0 || x == width - 1 { edge[r] = true }
                }
            }
        }
        var bounds = [PixelRect](repeating: .zero, count: regionCount + 1)
        if regionCount > 0 {
            for r in 1...regionCount {
                bounds[r] = PixelRect(x: minX[r], y: minY[r], width: maxX[r] - minX[r] + 1, height: maxY[r] - minY[r] + 1)
            }
        }

        // Pass 3 (only if needed): turn specks into walls and compact again.
        if regionCount > 0, areas.dropFirst().contains(where: { $0 < minRegionArea }) {
            var remap = [Int32](repeating: 0, count: regionCount + 1)
            var keptAreas = [0], keptBounds = [PixelRect.zero], keptEdge = [false]
            for r in 1...regionCount where areas[r] >= minRegionArea {
                keptAreas.append(areas[r])
                keptBounds.append(bounds[r])
                keptEdge.append(edge[r])
                remap[r] = Int32(keptAreas.count - 1)
            }
            labels.withUnsafeMutableBufferPointer { l in
                for index in 0..<count where l[index] != 0 {
                    l[index] = remap[Int(l[index])]
                }
            }
            areas = keptAreas
            bounds = keptBounds
            edge = keptEdge
            regionCount = keptAreas.count - 1
        }

        return RegionMap(
            width: width,
            height: height,
            labels: labels,
            regionCount: regionCount,
            areas: areas,
            bounds: bounds,
            touchesEdge: edge
        )
    }

    public func label(x: Int, y: Int) -> Int32 {
        guard x >= 0, y >= 0, x < width, y < height else { return 0 }
        return labels[y * width + x]
    }

    /// The region under (x, y), or the closest one within `searchRadius` pixels when
    /// the point is on a line. Returns 0 when nothing is found.
    public func nearestLabel(x: Int, y: Int, searchRadius: Int) -> Int32 {
        let direct = label(x: x, y: y)
        if direct != 0 || searchRadius <= 0 { return direct }
        for radius in 1...searchRadius {
            var best: Int32 = 0
            var bestDistance = Int.max
            func consider(_ px: Int, _ py: Int) {
                let candidate = label(x: px, y: py)
                guard candidate != 0 else { return }
                let distance = (px - x) * (px - x) + (py - y) * (py - y)
                if distance < bestDistance {
                    bestDistance = distance
                    best = candidate
                }
            }
            for dx in -radius...radius {
                consider(x + dx, y - radius)
                consider(x + dx, y + radius)
            }
            if radius > 1 {
                for dy in (-radius + 1)...(radius - 1) {
                    consider(x - radius, y + dy)
                    consider(x + radius, y + dy)
                }
            } else {
                consider(x - 1, y)
                consider(x + 1, y)
            }
            if best != 0 { return best }
        }
        return 0
    }

    /// A mask covering `label`, grown `dilation` pixels into the surrounding *wall*
    /// pixels only. Paint therefore tucks under the anti-aliased edge of the line art
    /// (no white halos) but can never leak into a neighbouring region.
    public func mask(for label: Int32, dilation: Int) -> RegionMask? {
        guard label > 0, Int(label) <= regionCount else { return nil }
        let rect = bounds[Int(label)].expanded(by: dilation).clamped(width: width, height: height)
        guard !rect.isEmpty else { return nil }
        var alpha = [UInt8](repeating: 0, count: rect.area)
        let rw = rect.width
        labels.withUnsafeBufferPointer { l in
            alpha.withUnsafeMutableBufferPointer { a in
                for yy in 0..<rect.height {
                    let globalRow = (rect.y + yy) * width + rect.x
                    let localRow = yy * rw
                    for xx in 0..<rw where l[globalRow + xx] == label {
                        a[localRow + xx] = 255
                    }
                }
            }
            for _ in 0..<Swift.max(0, dilation) {
                let previous = alpha
                previous.withUnsafeBufferPointer { p in
                    alpha.withUnsafeMutableBufferPointer { a in
                        for yy in 0..<rect.height {
                            let globalRow = (rect.y + yy) * width + rect.x
                            let localRow = yy * rw
                            for xx in 0..<rw {
                                let local = localRow + xx
                                if p[local] != 0 || l[globalRow + xx] != 0 { continue }
                                if (xx > 0 && p[local - 1] != 0)
                                    || (xx < rw - 1 && p[local + 1] != 0)
                                    || (yy > 0 && p[local - rw] != 0)
                                    || (yy < rect.height - 1 && p[local + rw] != 0)
                                {
                                    a[local] = 255
                                }
                            }
                        }
                    }
                }
            }
        }
        return RegionMask(rect: rect, alpha: alpha)
    }

    static func dilate(_ wall: [UInt8], width: Int, height: Int) -> [UInt8] {
        var out = wall
        wall.withUnsafeBufferPointer { w in
            out.withUnsafeMutableBufferPointer { o in
                for y in 0..<height {
                    let row = y * width
                    for x in 0..<width where w[row + x] == 0 {
                        let index = row + x
                        if (x > 0 && w[index - 1] != 0)
                            || (x < width - 1 && w[index + 1] != 0)
                            || (y > 0 && w[index - width] != 0)
                            || (y < height - 1 && w[index + width] != 0)
                        {
                            o[index] = 1
                        }
                    }
                }
            }
        }
        return out
    }
}

/// A binary mask (0 or 255) over a sub-rectangle of the canvas.
public struct RegionMask: Sendable {
    public let rect: PixelRect
    public let alpha: [UInt8]

    public init(rect: PixelRect, alpha: [UInt8]) {
        precondition(alpha.count == rect.area)
        self.rect = rect
        self.alpha = alpha
    }

    /// Mask value at canvas coordinates; 0 outside `rect`.
    public func value(x: Int, y: Int) -> UInt8 {
        guard rect.contains(x: x, y: y) else { return 0 }
        return alpha[(y - rect.y) * rect.width + (x - rect.x)]
    }

    public var pixelCount: Int { alpha.reduce(0) { $0 + ($1 != 0 ? 1 : 0) } }
}

/// Scanline flood fill, used on blank "Draw" pages where the kid's own strokes are
/// the walls.
public enum FloodFill {
    public static func mask(
        width: Int,
        height: Int,
        startX: Int,
        startY: Int,
        searchRadius: Int = 10,
        dilation: Int = 2,
        isWall: (Int) -> Bool
    ) -> RegionMask? {
        guard startX >= 0, startY >= 0, startX < width, startY < height else { return nil }
        var seed: (Int, Int)?
        if !isWall(startY * width + startX) {
            seed = (startX, startY)
        } else {
            search: for radius in 1...Swift.max(1, searchRadius) {
                for dy in -radius...radius {
                    for dx in -radius...radius where abs(dx) == radius || abs(dy) == radius {
                        let x = startX + dx, y = startY + dy
                        if x >= 0, y >= 0, x < width, y < height, !isWall(y * width + x) {
                            seed = (x, y)
                            break search
                        }
                    }
                }
            }
        }
        guard let (sx, sy) = seed else { return nil }

        var filled = [UInt8](repeating: 0, count: width * height)
        var minX = sx, maxX = sx, minY = sy, maxY = sy
        var stack: [(Int, Int)] = [(sx, sy)]
        while let (x, y) = stack.popLast() {
            let row = y * width
            if filled[row + x] != 0 || isWall(row + x) { continue }
            var left = x
            while left > 0, filled[row + left - 1] == 0, !isWall(row + left - 1) { left -= 1 }
            var right = x
            while right < width - 1, filled[row + right + 1] == 0, !isWall(row + right + 1) { right += 1 }
            for px in left...right { filled[row + px] = 1 }
            minX = Swift.min(minX, left)
            maxX = Swift.max(maxX, right)
            minY = Swift.min(minY, y)
            maxY = Swift.max(maxY, y)
            for ny in [y - 1, y + 1] where ny >= 0 && ny < height {
                let nrow = ny * width
                var px = left
                while px <= right {
                    if filled[nrow + px] == 0, !isWall(nrow + px) {
                        stack.append((px, ny))
                        while px <= right, filled[nrow + px] == 0, !isWall(nrow + px) { px += 1 }
                    } else {
                        px += 1
                    }
                }
            }
        }

        let rect = PixelRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
            .expanded(by: dilation)
            .clamped(width: width, height: height)
        var alpha = [UInt8](repeating: 0, count: rect.area)
        for yy in 0..<rect.height {
            for xx in 0..<rect.width where filled[(rect.y + yy) * width + rect.x + xx] != 0 {
                alpha[yy * rect.width + xx] = 255
            }
        }
        for _ in 0..<Swift.max(0, dilation) {
            let previous = alpha
            for yy in 0..<rect.height {
                for xx in 0..<rect.width {
                    let local = yy * rect.width + xx
                    guard previous[local] == 0, isWall((rect.y + yy) * width + rect.x + xx) else { continue }
                    if (xx > 0 && previous[local - 1] != 0)
                        || (xx < rect.width - 1 && previous[local + 1] != 0)
                        || (yy > 0 && previous[local - rect.width] != 0)
                        || (yy < rect.height - 1 && previous[local + rect.width] != 0)
                    {
                        alpha[local] = 255
                    }
                }
            }
        }
        return RegionMask(rect: rect, alpha: alpha)
    }
}
