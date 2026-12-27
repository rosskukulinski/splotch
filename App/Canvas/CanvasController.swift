import ColoringKit
import Observation
import SwiftUI
import UIKit

enum CanvasTool: Hashable {
    case fill
    case brush(BrushKind)
    case stamp

    var usesColor: Bool {
        switch self {
        case .fill, .stamp: return true
        case .brush(let kind): return kind != .rainbow && kind != .eraser
        }
    }
}

enum BrushSize: Int, CaseIterable, Identifiable {
    case small, medium, large, huge

    var id: Int { rawValue }
    /// Base width in canvas pixels (the canvas is 2048 px square).
    var strokeWidth: CGFloat { [12, 24, 44, 72][rawValue] }
    var stampDiameter: CGFloat { [100, 170, 260, 380][rawValue] }
    /// Dot size in the size picker, in points.
    var dotDiameter: CGFloat { [9, 14, 20, 27][rawValue] }
}

/// The canvas view implements this so the controller can ask for redraws.
@MainActor
protocol CanvasSurface: AnyObject {
    func sessionDidLoad()
    func refresh(_ rect: PixelRect)
    func zoomToFit()
}

enum CanvasError: LocalizedError {
    case missingPage(String)
    case missingImport

    var errorDescription: String? {
        switch self {
        case .missingPage: return "This page isn't in Splotch anymore."
        case .missingImport: return "The picture for this page couldn't be opened."
        }
    }
}

/// Owns one coloring session: tool state, undo, and autosave.
@MainActor
@Observable
final class CanvasController: Identifiable {
    enum Phase {
        case loading
        case ready
        case failed(String)
    }

    let request: CanvasRequest
    private(set) var phase: Phase = .loading
    var tool: CanvasTool = .brush(.crayon)
    var stamp: StampShape = .star
    var palette: Palette = Palettes.rainbow
    var color: RGBA8 = Palettes.rainbow.colors[0].color
    var size: BrushSize = .medium
    var stayInLines: Bool
    private(set) var canUndo = false
    private(set) var canRedo = false
    private(set) var hasLineArt = false

    @ObservationIgnored private(set) var session: ColoringSession?
    @ObservationIgnored weak var surface: CanvasSurface?
    @ObservationIgnored private let store: ArtworkStore
    @ObservationIgnored private let saver: ArtworkSaver
    @ObservationIgnored private let catalog: PageCatalog
    @ObservationIgnored private let contentURL: URL
    @ObservationIgnored private var meta: ArtworkMeta?
    @ObservationIgnored private var savedChangeCount = 0
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var saveChain: Task<Void, Never>?
    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    init(request: CanvasRequest, store: ArtworkStore, catalog: PageCatalog, contentURL: URL, stayInLines: Bool) {
        self.request = request
        self.store = store
        self.saver = ArtworkSaver(store: store)
        self.catalog = catalog
        self.contentURL = contentURL
        self.stayInLines = stayInLines
        self.meta = request.artwork
    }

    var title: String { meta?.title ?? request.title }

    // MARK: - Loading

    private struct Loaded: @unchecked Sendable {
        var page: PreparedPage
        var fill: CGImage?
        var ink: CGImage?
    }

    func load() async {
        guard session == nil else { return }
        let request = self.request, store = self.store, catalog = self.catalog, contentURL = self.contentURL
        let result = await Task.detached(priority: .userInitiated) { () -> Result<Loaded, Error> in
            do {
                let page = try CanvasController.preparePage(request, store: store, catalog: catalog, contentURL: contentURL)
                var loaded = Loaded(page: page)
                if let id = request.artwork?.id {
                    let layers = store.layers(for: id)
                    loaded.fill = layers.fill.flatMap(PNG.decode)
                    loaded.ink = layers.ink.flatMap(PNG.decode)
                }
                return .success(loaded)
            } catch {
                return .failure(error)
            }
        }.value

        switch result {
        case .success(let loaded):
            let session = ColoringSession(page: loaded.page)
            session.restoreLayers(fill: loaded.fill, ink: loaded.ink)
            self.session = session
            savedChangeCount = session.changeCount
            hasLineArt = session.hasLineArt
            phase = .ready
            surface?.sessionDidLoad()
        case .failure(let error):
            phase = .failed(error.localizedDescription)
        }
    }

    nonisolated private static func preparePage(
        _ request: CanvasRequest,
        store: ArtworkStore,
        catalog: PageCatalog,
        contentURL: URL
    ) throws -> PreparedPage {
        switch request.source {
        case .blank:
            return .blank()
        case .page(let id):
            guard let page = catalog.page(withID: id) else { throw CanvasError.missingPage(id) }
            return .lineArt(try SVGLineArt.parse(contentsOf: contentURL.appendingPathComponent(page.file)))
        case .generated(let name, let seed, let text):
            guard let generator = PageGenerator(rawValue: name) else { throw CanvasError.missingPage(name) }
            return .lineArt(generator.makeLineArt(seed: seed, text: text))
        case .imported:
            if let data = request.importedImage, let image = PNG.decode(data) {
                return .raster(image)
            }
            if let id = request.artwork?.id, let image = PNG.load(store.lineArtURL(for: id)) {
                return .raster(image)
            }
            throw CanvasError.missingImport
        }
    }

    // MARK: - Touches (canvas pixel coordinates)

    private var brush: BrushSettings? {
        guard case .brush(let kind) = tool else { return nil }
        return BrushSettings(kind: kind, color: color, width: size.strokeWidth)
    }

    func touchBegan(at point: CGPoint, pressure: CGFloat) {
        guard let session, let brush else { return }
        let rect = session.beginStroke(
            at: StrokePoint(point, pressure: pressure),
            brush: brush,
            stayInLines: stayInLines && hasLineArt
        )
        surface?.refresh(rect)
    }

    func touchMoved(_ points: [StrokePoint]) {
        guard let session, session.isStroking, !points.isEmpty else { return }
        surface?.refresh(session.continueStroke(points))
    }

    /// `isTap` is true when the finger barely moved — fills and stamps only fire on taps.
    func touchEnded(at point: CGPoint, isTap: Bool) {
        guard let session else { return }
        // Commit a live stroke even if a second finger switched tools mid-stroke.
        if session.isStroking {
            surface?.refresh(session.endStroke())
            didChange()
            return
        }
        switch tool {
        case .brush:
            return
        case .fill:
            guard isTap else { return }
            if let rect = session.fill(at: point, color: color) {
                surface?.refresh(rect)
                didChange()
            }
        case .stamp:
            guard isTap else { return }
            let rect = session.stamp(
                stamp,
                at: point,
                diameter: size.stampDiameter,
                color: color,
                stayInLines: stayInLines && hasLineArt
            )
            surface?.refresh(rect)
            didChange()
        }
    }

    func touchCancelled() {
        guard let session, session.isStroking else { return }
        surface?.refresh(session.cancelStroke())
    }

    // MARK: - Commands

    func undo() {
        guard let session, let rect = session.undo() else { return }
        surface?.refresh(rect)
        didChange()
    }

    func redo() {
        guard let session, let rect = session.redo() else { return }
        surface?.refresh(rect)
        didChange()
    }

    func clearAll() {
        guard let session else { return }
        surface?.refresh(session.clearAll())
        didChange()
    }

    func zoomToFit() {
        surface?.zoomToFit()
    }

    func select(_ tool: CanvasTool) {
        self.tool = tool
    }

    func select(color: RGBA8) {
        self.color = color
        if !tool.usesColor { tool = .brush(.crayon) }
    }

    private func didChange() {
        guard let session else { return }
        canUndo = session.canUndo
        canRedo = session.canRedo
        scheduleSave()
    }

    // MARK: - Sharing

    func renderForSharing() async -> UIImage? {
        guard let snapshot = session?.snapshot() else { return nil }
        let image = await Task.detached(priority: .userInitiated) { snapshot.render() }.value
        return image.map { UIImage(cgImage: $0) }
    }

    // MARK: - Autosave

    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            await self?.saveNow()
        }
    }

    /// Writes the artwork if anything changed since the last save. Nothing is stored
    /// until the first mark, so browsing pages doesn't fill the gallery with blanks.
    /// Saves run one after another, so the first one's new record is reused.
    func saveNow() async {
        pendingSave?.cancel()
        let previous = saveChain
        let task = Task { [weak self] in
            await previous?.value
            await self?.performSave()
        }
        saveChain = task
        await task.value
    }

    private func performSave() async {
        guard let session, session.changeCount != savedChangeCount else { return }
        let changeCount = session.changeCount
        let snapshot = session.snapshot()
        do {
            meta = try await saver.save(snapshot: snapshot, meta: meta, request: request)
            savedChangeCount = changeCount
        } catch {
            // Keep the unsaved state; the next change or close retries.
        }
    }

    /// Called when the app leaves the foreground: finish the save even if iOS suspends us.
    func saveBeforeSuspending() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Save artwork") { [weak self] in
            self?.endBackgroundTask()
        }
        Task { [weak self] in
            await self?.saveNow()
            self?.endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}

/// Serializes saves so PNG encoding (slow) happens off the main thread, in order.
actor ArtworkSaver {
    private let store: ArtworkStore

    init(store: ArtworkStore) {
        self.store = store
    }

    func save(snapshot: ArtworkSnapshot, meta: ArtworkMeta?, request: CanvasRequest) throws -> ArtworkMeta {
        let fill = snapshot.fill.flatMap(PNG.encode)
        let ink = snapshot.ink.flatMap(PNG.encode)
        let thumbnail = snapshot.render(side: 512).flatMap(PNG.encode)
        guard let meta else {
            return try store.create(
                title: request.title,
                source: request.source,
                importedLineArt: request.importedImage,
                fill: fill,
                ink: ink,
                thumbnail: thumbnail
            )
        }
        try store.save(meta, fill: fill, ink: ink, thumbnail: thumbnail)
        return store.meta(for: meta.id) ?? meta
    }
}
