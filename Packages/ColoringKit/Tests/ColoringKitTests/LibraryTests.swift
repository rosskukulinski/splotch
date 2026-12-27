import CoreGraphics
import Foundation
import Testing

@testable import ColoringKit

@Suite("Generators")
struct GeneratorTests {
    @Test(arguments: PageGenerator.allCases)
    func everyGeneratorMakesAColorablePage(_ generator: PageGenerator) throws {
        for seed: UInt64 in [1, 2, 3, 42] {
            let page = PreparedPage.lineArt(generator.makeLineArt(seed: seed, text: "Sam"), size: 512)
            let regions = try #require(page.regions)
            #expect(regions.regionCount >= 5, "\(generator) seed \(seed)")
            let largest = try #require(regions.areas.dropFirst().max())
            #expect(Double(largest) / Double(512 * 512) < 0.9, "\(generator) seed \(seed) is mostly one region")
        }
    }

    @Test func sameSeedSamePage() {
        let a = PageGenerator.mandala.makeLineArt(seed: 7).rasterizeCoverage(size: 256)
        let b = PageGenerator.mandala.makeLineArt(seed: 7).rasterizeCoverage(size: 256)
        let c = PageGenerator.mandala.makeLineArt(seed: 8).rasterizeCoverage(size: 256)
        #expect(a == b)
        #expect(a != c)
    }

    @Test func longNamesWrapOntoTwoLines() {
        #expect(Generators.splitIntoLines("Sam") == ["Sam"])
        #expect(Generators.splitIntoLines("Rainbow Unicorn") == ["Rainbow", "Unicorn"])
    }
}

@Suite("Catalog and storage")
struct LibraryTests {
    @Test func catalogDecodes() throws {
        let json = """
            {"version": 1, "categories": [{"id": "ocean", "title": "Under the Sea", "symbol": "fish", "color": "#4CC9F0",
              "pages": [{"id": "fish", "title": "Friendly Fish", "file": "pages/fish.svg", "difficulty": "easy"}]}]}
            """
        let catalog = try JSONDecoder().decode(PageCatalog.self, from: Data(json.utf8))
        #expect(catalog.allPages.map(\.id) == ["fish"])
        #expect(catalog.page(withID: "fish")?.difficulty == .easy)
        #expect(catalog.allPages.first?.tags == nil)
    }

    @Test func bundledCatalogIsValid() throws {
        let url = repositoryRoot.appendingPathComponent("Content/catalog.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let catalog = try PageCatalog.load(from: url)
        let base = url.deletingLastPathComponent()
        #expect(catalog.problems(baseURL: base).isEmpty)
        for page in catalog.allPages {
            let art = try SVGLineArt.parse(contentsOf: base.appendingPathComponent(page.file))
            let regions = PreparedPage.lineArt(art, size: 512).regions?.regionCount ?? 0
            #expect(regions >= 3, "\(page.id) has \(regions) regions")
        }
    }

    @Test func artworkStoreRoundTrip() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("splotch-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try ArtworkStore(root: root)
        let meta = try store.create(title: "Fish", source: .page(id: "fish"))
        try store.save(meta, fill: Data([1, 2, 3]), ink: nil, thumbnail: Data([4]))
        #expect(store.list().map(\.id) == [meta.id])
        #expect(store.layers(for: meta.id).fill == Data([1, 2, 3]))
        #expect(store.meta(for: meta.id)?.source == .page(id: "fish"))

        let copy = try store.duplicate(meta.id)
        #expect(store.list().count == 2)
        #expect(store.layers(for: copy.id).fill == Data([1, 2, 3]))

        try store.delete(meta.id)
        #expect(store.list().map(\.id) == [copy.id])

        let generated = try store.create(title: "Mandala", source: .generated(generator: "mandala", seed: 4_000_000_000, text: nil))
        #expect(store.meta(for: generated.id)?.source == .generated(generator: "mandala", seed: 4_000_000_000, text: nil))
    }

    /// The first save writes five files; whichever one fails, nothing may stay behind.
    @Test(arguments: ["lineart.png", "fill.png", "ink.png", "thumb.png", "meta.json"])
    func failedFirstSaveLeavesNothingBehind(_ failingFile: String) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("splotch-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let fullDisk = try ArtworkStore(root: root) { data, url in
            if url.lastPathComponent == failingFile { throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: url, options: .atomic)
        }
        #expect(throws: CocoaError.self) { try createDrawing(in: fullDisk) }
        #expect(fullDisk.list().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)

        // The retry, once there is space again.
        let store = try ArtworkStore(root: root)
        let meta = try createDrawing(in: store)
        #expect(store.list().map(\.id) == [meta.id])
        #expect(store.layers(for: meta.id).fill == Data([2]))
        #expect(store.layers(for: meta.id).ink == Data([3]))
        #expect(try Data(contentsOf: store.lineArtURL(for: meta.id)) == Data([1]))
        #expect(try Data(contentsOf: store.thumbnailURL(for: meta.id)) == Data([4]))
    }

    /// If the app is killed during the first save there is no cleanup, so the artwork
    /// must not be listed before all of it is there.
    @Test func newArtworkIsListedOnlyOnceComplete() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("splotch-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let reader = try ArtworkStore(root: root)
        let store = try ArtworkStore(root: root) { data, url in
            #expect(reader.list().isEmpty, "listed before \(url.lastPathComponent) was written")
            try data.write(to: url, options: .atomic)
        }
        let meta = try createDrawing(in: store)
        #expect(reader.list().map(\.id) == [meta.id])
    }

    @discardableResult
    private func createDrawing(in store: ArtworkStore) throws -> ArtworkMeta {
        try store.create(
            title: "Drawing",
            source: .imported,
            importedLineArt: Data([1]),
            fill: Data([2]),
            ink: Data([3]),
            thumbnail: Data([4])
        )
    }
}
