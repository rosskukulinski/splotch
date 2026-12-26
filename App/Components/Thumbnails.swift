import ColoringKit
import SwiftUI
import UIKit

/// What to draw in a thumbnail. A plain value, so rendering can hop threads safely.
struct Thumbnail: Hashable, Sendable {
    enum Source: Hashable, Sendable {
        case svg(URL)
        case generator(PageGenerator)
        case png(URL)
    }

    let key: String
    let source: Source

    func render() -> CGImage? {
        switch source {
        case .svg(let url):
            return (try? SVGLineArt.parse(contentsOf: url)).flatMap { Thumbnails.render($0) }
        case .generator(let generator):
            return Thumbnails.render(generator.makeLineArt(seed: 7, text: "Your Name"))
        case .png(let url):
            return PNG.load(url)
        }
    }
}

enum Thumbnails {
    static let side = 480

    /// Black line art on white paper, for page pickers.
    static func render(_ art: LineArt, side: Int = Thumbnails.side) -> CGImage? {
        let coverage = art.rasterizeCoverage(size: side)
        let ink = ImageUtil.inkImage(coverage: coverage, size: side)
        return ArtworkSnapshot(size: side, paper: .white, fill: nil, ink: nil, lineArt: ink).render()
    }
}

/// In-memory thumbnail cache. Rendering happens off the main thread; identical
/// requests in flight share one render.
@MainActor
final class ThumbnailCache {
    private let cache = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    init() {
        cache.countLimit = 300
    }

    func image(for thumbnail: Thumbnail) async -> UIImage? {
        let key = thumbnail.key
        if let hit = cache.object(forKey: key as NSString) { return hit }
        if let pending = inFlight[key] { return await pending.value }
        let task = Task.detached(priority: .utility) { () -> UIImage? in
            thumbnail.render().map { UIImage(cgImage: $0) }
        }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil
        if let image { cache.setObject(image, forKey: key as NSString) }
        return image
    }
}

/// A square thumbnail that renders itself on first appearance.
struct ThumbnailView: View {
    let thumbnail: Thumbnail
    @Environment(AppModel.self) private var model
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.white
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                ProgressView()
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .task(id: thumbnail.key) {
            image = await model.thumbnails.image(for: thumbnail)
        }
    }
}
