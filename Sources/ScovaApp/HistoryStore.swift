import Foundation
import Observation
import ScovaCore

struct HistoryEntry: Codable, Identifiable, Equatable {
    var id: UUID
    var query: String
    var date: Date
    /// All listings kept, and the clean title matches among them.
    var count: Int
    var cleanCount: Int
    /// New listings found by the last refresh.
    var newCount: Int
}

/// The results of one search, saved so "Apri" shows them without searching again.
struct SavedSearch: Codable {
    var version = 1
    var listings: [Listing]
    var medianPrice: Double?
    var failures: [String: String]
    var date: Date
    /// Sites whose search stopped at the per-site cap: their "new" listings are not reliable.
    var cappedSites: [String] = []
    /// Listings this search found that the one before it did not have.
    var newIDs: [String] = []

    init(listings: [Listing], medianPrice: Double?, failures: [String: String], date: Date, cappedSites: [String],
         newIDs: [String] = []) {
        self.listings = listings
        self.medianPrice = medianPrice
        self.failures = failures
        self.date = date
        self.cappedSites = cappedSites
        self.newIDs = newIDs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        listings = try c.decode([Listing].self, forKey: .listings)
        medianPrice = try c.decodeIfPresent(Double.self, forKey: .medianPrice)
        failures = try c.decodeIfPresent([String: String].self, forKey: .failures) ?? [:]
        date = try c.decode(Date.self, forKey: .date)
        cappedSites = try c.decodeIfPresent([String].self, forKey: .cappedSites) ?? []
        newIDs = try c.decodeIfPresent([String].self, forKey: .newIDs) ?? []
    }
}

/// Serializes background disk writes per destination file so rapid consecutive saves never
/// overwrite newer state with an older snapshot.
actor DiskWriter {
    static let shared = DiskWriter()

    func write(_ data: Data, to url: URL) {
        try? data.write(to: url, options: .atomic)
    }

    func encodeAndWrite<T: Encodable & Sendable>(_ value: T, to url: URL, iso8601: Bool = true) {
        let encoder = JSONEncoder()
        if iso8601 { encoder.dateEncodingStrategy = .iso8601 }
        if let data = try? encoder.encode(value) {
            try? data.write(to: url, options: .atomic)
        }
    }

    func removeItem(at url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Past searches: a small index (history.json) plus one results file per search.
@MainActor
@Observable
final class HistoryStore {
    private(set) var entries: [HistoryEntry] = []
    let directory: URL

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            // Still "Scova": the app was called so first, and its history stays where it was.
            .appendingPathComponent("Scova", isDirectory: true)
    }

    private var indexURL: URL { directory.appendingPathComponent("history.json") }
    private var resultsDirectory: URL { directory.appendingPathComponent("results", isDirectory: true) }
    private func resultsURL(_ id: UUID) -> URL {
        resultsDirectory.appendingPathComponent("\(id.uuidString).json")
    }

    init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: resultsDirectory, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL),
           let list = try? Self.decoder.decode([HistoryEntry].self, from: data) {
            entries = list
        }
    }

    static func key(_ query: String) -> String {
        query.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    func entry(for query: String) -> HistoryEntry? {
        let k = Self.key(query)
        return entries.first { Self.key($0.query) == k }
    }

    func entry(id: UUID) -> HistoryEntry? { entries.first { $0.id == id } }

    func load(_ id: UUID) -> SavedSearch? {
        guard let data = try? Data(contentsOf: resultsURL(id)) else { return nil }
        return try? Self.decoder.decode(SavedSearch.self, from: data)
    }

    nonisolated func loadAsync(_ id: UUID) async -> SavedSearch? {
        let url = directory.appendingPathComponent("results", isDirectory: true)
            .appendingPathComponent("\(id.uuidString).json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SavedSearch.self, from: data)
    }

    /// Saves a search's results and puts it at the top of the history. Returns its entry id.
    @discardableResult
    func record(query: String, saved: SavedSearch, newCount: Int, cleanCount: Int? = nil) -> UUID {
        let id = entry(for: query)?.id ?? UUID()
        let clean = cleanCount ?? saved.listings.filter {
            $0.match >= .variant && $0.flags.isEmpty && !TraitDetector.traits(of: $0).contains(where: \.isProblem)
        }.count
        let e = HistoryEntry(id: id, query: query, date: saved.date, count: saved.listings.count, cleanCount: clean, newCount: newCount)
        entries.removeAll { $0.id == id }
        entries.insert(e, at: 0)
        // Hundreds of listings: encoded and written off the main thread in order.
        let url = resultsURL(id)
        Task(priority: .utility) {
            await DiskWriter.shared.encodeAndWrite(saved, to: url)
        }
        saveIndex()
        return id
    }

    func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
        let url = resultsURL(id)
        Task(priority: .utility) { await DiskWriter.shared.removeItem(at: url) }
        saveIndex()
    }

    func clearAll() {
        let ids = entries.map(\.id)
        entries.removeAll()
        let dir = resultsDirectory
        Task(priority: .utility) {
            for id in ids {
                await DiskWriter.shared.removeItem(at: dir.appendingPathComponent("\(id.uuidString).json"))
            }
        }
        saveIndex()
    }

    private func saveIndex() {
        let snapshot = entries
        let url = indexURL
        Task(priority: .utility) {
            await DiskWriter.shared.encodeAndWrite(snapshot, to: url)
        }
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}

/// The listings put in the list ("+") for each search, by query (HistoryStore.key): a search
/// opened again from the history, refreshed or typed again finds its list as it was left.
@MainActor
final class SavedLists {
    private var lists: [String: [Listing]] = [:]
    private let file: URL

    init(directory: URL) {
        file = directory.appendingPathComponent("saved.json")
        if let data = try? Data(contentsOf: file),
           let l = try? HistoryStore.decoder.decode([String: [Listing]].self, from: data) {
            lists = l
        }
    }

    func list(for query: String) -> [Listing] { lists[HistoryStore.key(query)] ?? [] }

    func set(_ list: [Listing], for query: String) {
        let key = HistoryStore.key(query)
        guard !key.isEmpty else { return }
        lists[key] = list.isEmpty ? nil : list
        write()
    }

    /// After a search, the listings still on the sites take their fresh data (price, photos);
    /// the ones gone stay as they were.
    func refresh(_ query: String, with listings: [Listing]) -> [Listing] {
        let key = HistoryStore.key(query)
        guard let old = lists[key] else { return [] }
        let fresh = Dictionary(listings.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let updated = old.map { fresh[$0.id] ?? $0 }
        if updated != old {
            lists[key] = updated
            write()
        }
        return updated
    }

    func clearAll() {
        lists.removeAll()
        write()
    }

    private func write() {
        let all = lists, file = file
        Task(priority: .utility) {
            await DiskWriter.shared.encodeAndWrite(all, to: file)
        }
    }
}
