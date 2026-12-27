import Foundation

/// Where an artwork's line art came from, so it can be rebuilt on reopen.
public enum ArtworkSource: Codable, Sendable, Hashable {
    case blank
    case page(id: String)
    case generated(generator: String, seed: UInt64, text: String?)
    /// Imported art; the image lives in the artwork folder as `lineart.png`.
    case imported
}

public struct ArtworkMeta: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var title: String
    public var source: ArtworkSource
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: UUID = UUID(), title: String, source: ArtworkSource, createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.id = id
        self.title = title
        self.source = source
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// One folder per artwork:
///
///     <root>/<uuid>/meta.json
///                  /fill.png     tap-fill layer
///                  /ink.png      crayon/marker layer
///                  /thumb.png    gallery thumbnail
///                  /lineart.png  imported pages only
///
/// Kept in Application Support, which iCloud device backups include.
public final class ArtworkStore: Sendable {
    public let root: URL
    private let write: @Sendable (Data, URL) throws -> Void

    public convenience init(root: URL) throws {
        try self.init(root: root) { data, url in try data.write(to: url, options: .atomic) }
    }

    /// Tests pass their own `write` to make chosen files fail, as on a full iPad.
    init(root: URL, write: @escaping @Sendable (Data, URL) throws -> Void) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        self.root = root
        self.write = write
    }

    public func folder(for id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    public func thumbnailURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("thumb.png") }
    public func lineArtURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("lineart.png") }
    private func metaURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("meta.json") }
    private func fillURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("fill.png") }
    private func inkURL(for id: UUID) -> URL { folder(for: id).appendingPathComponent("ink.png") }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// All artworks, most recently changed first.
    public func list() -> [ArtworkMeta] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("meta.json")) else { return nil }
            return try? Self.decoder().decode(ArtworkMeta.self, from: data)
        }
        .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Stores a new artwork with its first layers, or nothing at all: if a write fails, the
    /// folder is removed so a retry can't leave an empty duplicate. `meta.json` goes last
    /// because `list()` skips folders without one, even if the app is killed partway.
    @discardableResult
    public func create(
        title: String,
        source: ArtworkSource,
        importedLineArt: Data? = nil,
        fill: Data? = nil,
        ink: Data? = nil,
        thumbnail: Data? = nil
    ) throws -> ArtworkMeta {
        let meta = ArtworkMeta(title: title, source: source)
        do {
            try FileManager.default.createDirectory(at: folder(for: meta.id), withIntermediateDirectories: true)
            if let importedLineArt { try write(importedLineArt, lineArtURL(for: meta.id)) }
            try writeLayers(for: meta.id, fill: fill, ink: ink, thumbnail: thumbnail)
            try writeMeta(meta)
        } catch {
            try? delete(meta.id)
            throw error
        }
        return meta
    }

    public func meta(for id: UUID) -> ArtworkMeta? {
        guard let data = try? Data(contentsOf: metaURL(for: id)) else { return nil }
        return try? Self.decoder().decode(ArtworkMeta.self, from: data)
    }

    /// Writes whichever pieces are provided and bumps `updatedAt`.
    public func save(_ meta: ArtworkMeta, fill: Data?, ink: Data?, thumbnail: Data?) throws {
        var updated = meta
        updated.updatedAt = Date()
        try FileManager.default.createDirectory(at: folder(for: meta.id), withIntermediateDirectories: true)
        try writeLayers(for: meta.id, fill: fill, ink: ink, thumbnail: thumbnail)
        try writeMeta(updated)
    }

    public func layers(for id: UUID) -> (fill: Data?, ink: Data?) {
        (try? Data(contentsOf: fillURL(for: id)), try? Data(contentsOf: inkURL(for: id)))
    }

    public func delete(_ id: UUID) throws {
        try FileManager.default.removeItem(at: folder(for: id))
    }

    /// Copies an artwork (layers included) so a finished page can be colored again.
    @discardableResult
    public func duplicate(_ id: UUID) throws -> ArtworkMeta {
        guard let original = meta(for: id) else { throw CocoaError(.fileNoSuchFile) }
        let copy = ArtworkMeta(title: original.title, source: original.source)
        try FileManager.default.copyItem(at: folder(for: id), to: folder(for: copy.id))
        try writeMeta(copy)
        return copy
    }

    private func writeLayers(for id: UUID, fill: Data?, ink: Data?, thumbnail: Data?) throws {
        if let fill { try write(fill, fillURL(for: id)) }
        if let ink { try write(ink, inkURL(for: id)) }
        if let thumbnail { try write(thumbnail, thumbnailURL(for: id)) }
    }

    private func writeMeta(_ meta: ArtworkMeta) throws {
        try write(Self.encoder().encode(meta), metaURL(for: meta.id))
    }
}
