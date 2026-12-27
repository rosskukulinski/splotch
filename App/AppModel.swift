import ColoringKit
import Observation
import SwiftUI
import UIKit

enum SettingsKey {
    static let pencilOnly = "pencilOnly"
    static let magicLines = "magicLinesByDefault"
}

/// What the canvas should open: a new page, or a saved artwork to keep coloring.
struct CanvasRequest: Sendable {
    var title: String
    var source: ArtworkSource
    /// Set when reopening a saved artwork.
    var artwork: ArtworkMeta?
    /// PNG of a freshly imported drawing; stored with the artwork on first save.
    var importedImage: Data?
}

@MainActor
@Observable
final class AppModel {
    let catalog: PageCatalog
    let contentURL: URL
    let store: ArtworkStore
    private(set) var artworks: [ArtworkMeta] = []
    var activeCanvas: CanvasController?

    @ObservationIgnored let thumbnails = ThumbnailCache()

    init() {
        let content =
            Bundle.main.url(forResource: "Content", withExtension: nil)
            ?? Bundle.main.bundleURL.appendingPathComponent("Content", isDirectory: true)
        contentURL = content
        catalog = (try? PageCatalog.load(from: content.appendingPathComponent("catalog.json"))) ?? PageCatalog()

        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let root = support.appendingPathComponent("Artworks", isDirectory: true)
        if let store = try? ArtworkStore(root: root) {
            self.store = store
        } else {
            // Application Support should always be writable; fall back to tmp rather than crash.
            // swiftlint:disable:next force_try
            self.store = try! ArtworkStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("Artworks"))
        }
        reloadArtworks()
    }

    func reloadArtworks() {
        artworks = store.list()
    }

    // MARK: - Opening the canvas

    func open(page: PageCatalog.Page) {
        present(CanvasRequest(title: page.title, source: .page(id: page.id)))
    }

    func openGenerated(_ generator: PageGenerator, text: String? = nil) {
        let seed = UInt64.random(in: 1...UInt64(UInt32.max))
        let title = text.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 } ?? generator.title
        present(CanvasRequest(title: title, source: .generated(generator: generator.rawValue, seed: seed, text: text)))
    }

    func openBlank() {
        present(CanvasRequest(title: "My Drawing", source: .blank))
    }

    func openImported(png: Data) {
        present(CanvasRequest(title: "My Page", source: .imported, importedImage: png))
    }

    func open(artwork: ArtworkMeta) {
        present(CanvasRequest(title: artwork.title, source: artwork.source, artwork: artwork))
    }

    private func present(_ request: CanvasRequest) {
        let magicLines = UserDefaults.standard.object(forKey: SettingsKey.magicLines) as? Bool ?? true
        activeCanvas = CanvasController(
            request: request,
            store: store,
            catalog: catalog,
            contentURL: contentURL,
            stayInLines: magicLines
        )
    }

    func closeCanvas() {
        activeCanvas = nil
        reloadArtworks()
    }

    // MARK: - Gallery

    func duplicate(_ artwork: ArtworkMeta) {
        _ = try? store.duplicate(artwork.id)
        reloadArtworks()
    }

    func delete(_ artwork: ArtworkMeta) {
        try? store.delete(artwork.id)
        reloadArtworks()
    }

    // MARK: - Thumbnails

    func thumbnail(for page: PageCatalog.Page) -> Thumbnail {
        Thumbnail(key: "page-\(catalog.version)-\(page.id)", source: .svg(contentURL.appendingPathComponent(page.file)))
    }

    func thumbnail(for artwork: ArtworkMeta) -> Thumbnail {
        Thumbnail(
            key: "art-\(artwork.id.uuidString)-\(artwork.updatedAt.timeIntervalSince1970)",
            source: .png(store.thumbnailURL(for: artwork.id))
        )
    }

    func thumbnail(for generator: PageGenerator) -> Thumbnail {
        Thumbnail(key: "generator-\(generator.rawValue)", source: .generator(generator))
    }
}
