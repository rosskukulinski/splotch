import ColoringKit
import CoreGraphics
import Foundation
import Testing
@testable import Splotch

/// Autosave, driven the way the canvas view drives it: `load()`, touches, `saveNow()`.
/// The tests never wait for the 1.5 s autosave timer; `saveNow()` cancels it.
///
/// Serialized because each canvas is 2048 px square, which is a lot to encode at once.
@MainActor
@Suite(.serialized)
final class CanvasControllerTests {
    private let root: URL
    private let store: ArtworkStore
    private let surface = StubSurface()

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CanvasControllerTests-\(UUID().uuidString)", isDirectory: true)
        store = try ArtworkStore(root: root)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    @Test func savingWithoutDrawingStoresNothing() async throws {
        let controller = try await openCanvas()

        await controller.saveNow()

        // Look at the folder itself: `list()` would skip a half-written artwork.
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test func drawingThenSavingStoresOneArtwork() async throws {
        let controller = try await openCanvas()
        drawLine(on: controller, y: 600)

        await controller.saveNow()

        let artworks = store.list()
        #expect(artworks.count == 1)
        let artwork = try #require(artworks.first)
        #expect(artwork.title == "Test Drawing")
        #expect(artwork.source == .blank)
        #expect(store.layers(for: artwork.id).ink != nil)
        #expect(FileManager.default.fileExists(atPath: store.thumbnailURL(for: artwork.id).path))
    }

    @Test func overlappingSavesStoreOneArtwork() async throws {
        let controller = try await openCanvas()
        drawLine(on: controller, y: 600)

        // All three are queued before the first one can finish encoding.
        let saves = (0..<3).map { _ in Task { await controller.saveNow() } }
        for save in saves { await save.value }

        #expect(store.list().count == 1)
    }

    @Test func savingAgainWithoutChangesWritesNothing() async throws {
        let controller = try await openCanvas()
        drawLine(on: controller, y: 600)
        await controller.saveNow()
        let before = try fileDates()
        #expect(!before.isEmpty)

        await controller.saveNow()

        #expect(try fileDates() == before)
    }

    @Test func reopeningBringsTheDrawingBack() async throws {
        let first = try await openCanvas()
        drawLine(on: first, y: 600)
        await first.saveNow()
        let artwork = try #require(store.list().first)

        let reopened = try await openCanvas(artwork)
        #expect(try color(on: reopened, y: 600) == Self.ink)
        #expect(try color(on: reopened, y: 1400) == .white)

        // More drawing goes into the same artwork, on top of what was there.
        drawLine(on: reopened, y: 1400)
        await reopened.saveNow()
        #expect(store.list().map(\.id) == [artwork.id])
        let again = try await openCanvas(artwork)
        #expect(try color(on: again, y: 600) == Self.ink)
        #expect(try color(on: again, y: 1400) == Self.ink)
    }

    @Test func savingRecoversAfterAFailedSave() async throws {
        let controller = try await openCanvas()
        drawLine(on: controller, y: 600)

        // A plain file where the artworks folder belongs makes every write fail.
        try FileManager.default.removeItem(at: root)
        try Data().write(to: root)
        await controller.saveNow()
        #expect(store.list().isEmpty)

        // Once storage works again, saving retries without needing another mark.
        try FileManager.default.removeItem(at: root)
        await controller.saveNow()
        #expect(store.list().count == 1)
        let artwork = try #require(store.list().first)
        #expect(try color(on: try await openCanvas(artwork), y: 600) == Self.ink)
    }

    // MARK: - Helpers

    private static let ink = RGBA8(r: 230, g: 20, b: 30)

    /// Opens a blank page, or a saved artwork, and waits until it is ready to draw on.
    private func openCanvas(_ artwork: ArtworkMeta? = nil) async throws -> CanvasController {
        let controller = CanvasController(
            request: CanvasRequest(title: "Test Drawing", source: .blank, artwork: artwork),
            store: store,
            catalog: PageCatalog(),
            contentURL: root,
            stayInLines: false
        )
        // Without a surface the controller skips `surface?.refresh(session.endStroke())`
        // entirely, so strokes would never be committed.
        controller.surface = surface
        await controller.load()
        _ = try #require(controller.session)
        // Opaque and without grain, so its pixels can be compared exactly.
        controller.tool = .brush(.paint)
        controller.color = Self.ink
        return controller
    }

    /// One horizontal stroke through x = 1000.
    private func drawLine(on controller: CanvasController, y: CGFloat) {
        controller.touchBegan(at: CGPoint(x: 800, y: y), pressure: 0.5)
        controller.touchMoved([StrokePoint(x: 1000, y: y), StrokePoint(x: 1200, y: y)])
        controller.touchEnded(at: CGPoint(x: 1200, y: y), isTap: false)
    }

    /// The canvas color at x = 1000.
    private func color(on controller: CanvasController, y: Int) throws -> RGBA8 {
        let session = try #require(controller.session)
        let tile = try #require(session.composeTile(PixelRect(x: 1000, y: y, width: 1, height: 1)))
        let bytes = try #require(tile.dataProvider?.data as Data?)
        return RGBA8(r: bytes[0], g: bytes[1], b: bytes[2])
    }

    /// Modification date of every file in the store. Saves replace files, so any save shows up here.
    private func fileDates() throws -> [String: Date] {
        var dates: [String: Date] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: root.path) {
            let attributes = try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent(path).path)
            dates[path] = attributes[.modificationDate] as? Date
        }
        return dates
    }
}

/// Stands in for the canvas view. The controller only holds it weakly.
private final class StubSurface: CanvasSurface {
    func sessionDidLoad() {}
    func refresh(_ rect: PixelRect) {}
    func zoomToFit() {}
}
