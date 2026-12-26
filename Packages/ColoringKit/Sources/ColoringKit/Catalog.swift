import Foundation

/// The bundled page library (`Content/catalog.json`).
public struct PageCatalog: Codable, Sendable {
    public enum Difficulty: String, Codable, Sendable, CaseIterable, Comparable {
        case easy
        case medium
        case detailed

        public static func < (lhs: Difficulty, rhs: Difficulty) -> Bool {
            allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
        }

        /// Region-count range a page of this difficulty should land in (warning only).
        public var expectedRegions: ClosedRange<Int> {
            switch self {
            case .easy: return 3...60
            case .medium: return 10...160
            case .detailed: return 30...900
            }
        }
    }

    public struct Page: Codable, Sendable, Identifiable, Hashable {
        public var id: String
        public var title: String
        /// Path relative to the catalog file, e.g. `pages/fish.svg`.
        public var file: String
        public var difficulty: Difficulty
        public var tags: [String]?

        public init(id: String, title: String, file: String, difficulty: Difficulty, tags: [String]? = nil) {
            self.id = id
            self.title = title
            self.file = file
            self.difficulty = difficulty
            self.tags = tags
        }
    }

    public struct Category: Codable, Sendable, Identifiable, Hashable {
        public var id: String
        public var title: String
        /// SF Symbol name for the category tile.
        public var symbol: String
        /// Tile color, `#RRGGBB`.
        public var color: String
        public var pages: [Page]
    }

    public var version: Int
    public var categories: [Category]

    public init(version: Int = 1, categories: [Category] = []) {
        self.version = version
        self.categories = categories
    }

    public static func load(from url: URL) throws -> PageCatalog {
        try JSONDecoder().decode(PageCatalog.self, from: Data(contentsOf: url))
    }

    public var allPages: [Page] { categories.flatMap(\.pages) }

    public func page(withID id: String) -> Page? {
        allPages.first { $0.id == id }
    }

    /// Problems that would break the app (duplicate ids, missing files).
    public func problems(baseURL: URL) -> [String] {
        var problems: [String] = []
        var seen = Set<String>()
        for page in allPages {
            if !seen.insert(page.id).inserted { problems.append("duplicate page id '\(page.id)'") }
            let url = baseURL.appendingPathComponent(page.file)
            if !FileManager.default.fileExists(atPath: url.path) { problems.append("missing file \(page.file)") }
        }
        if Set(categories.map(\.id)).count != categories.count {
            problems.append("duplicate category id")
        }
        return problems
    }
}
