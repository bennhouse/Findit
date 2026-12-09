import Foundation
import ScovaCore

/// What the user likes in one search, learnt from what they do with the listings: a listing
/// opened in the popup counts 1, opened in the browser 2, put in the list 3. Only on this Mac
/// (taste.json beside the history), per search, no model: a count of the listings' features.
struct TasteProfile: Codable, Sendable {
    /// Weight of the liked listings that have each feature.
    var pos: [String: Double] = [:]
    /// The weight counted for each listing, so opening the same one twice does not count twice.
    var seen: [String: Double] = [:]
    var total: Double = 0

    /// Enough to go by: a few actions on at least two listings.
    var active: Bool { total >= 4 && seen.count >= 2 }

    /// The features a listing is judged by: the words of its title other than the search's,
    /// its site, condition, price against the median, and its stickers.
    static func features(of l: Listing, queryTokens: Set<String>, median: Double?, traits: [ListingTrait]) -> Set<String> {
        var f = Set<String>()
        for t in TextNormalizer.tokens(l.title)
        where t.count >= 3 && !queryTokens.contains(t) && !stopwords.contains(t) && !t.allSatisfy(\.isNumber) {
            f.insert("w:" + t)
        }
        f.insert("s:" + l.site.rawValue)
        if let c = l.condition?.lowercased(), !c.isEmpty { f.insert("c:" + c) }
        if let p = l.price?.amount, let m = median, m > 0 {
            f.insert(p < m * 0.8 ? "p:low" : p > m * 1.2 ? "p:high" : "p:mid")
        }
        for t in traits { f.insert("t:" + t.rawValue) }
        return f
    }

    private static let stopwords: Set<String> = [
        "con", "per", "del", "della", "dei", "delle", "come", "and", "the", "for", "with", "und", "mit",
        "pour", "avec", "vendo", "vende", "solo", "più", "piu",
    ]

    /// How much a listing looks like the liked ones, 0...3: for each feature seen in at least two
    /// liked listings' worth of weight, how much more common it is among them than in this search.
    func scorer(for listings: [Listing], queryTokens: Set<String>, median: Double?,
                traits: [String: [ListingTrait]]) -> (Listing) -> Double {
        let feats = Dictionary(uniqueKeysWithValues: listings.map {
            ($0.id, Self.features(of: $0, queryTokens: queryTokens, median: median, traits: traits[$0.id] ?? []))
        })
        var count: [String: Int] = [:]
        for f in feats.values { for x in f { count[x, default: 0] += 1 } }
        let n = Double(listings.count)
        let pos = pos, total = total
        return { l in
            var s = 0.0
            for x in feats[l.id] ?? [] {
                guard let p = pos[x], p >= 2 else { continue }
                let liked = p / total
                let base = (Double(count[x] ?? 0) + 1) / (n + 2)
                s += log(liked / base)
            }
            return min(3, max(0, s))
        }
    }
}

/// The profiles, one per search (HistoryStore.key), in taste.json.
@MainActor
final class TasteStore {
    private var profiles: [String: TasteProfile] = [:]
    private let file: URL

    init(directory: URL) {
        file = directory.appendingPathComponent("taste.json")
        if let data = try? Data(contentsOf: file),
           let p = try? JSONDecoder().decode([String: TasteProfile].self, from: data) {
            profiles = p
        }
    }

    func profile(for query: String) -> TasteProfile? {
        profiles[HistoryStore.key(query)].flatMap { $0.active ? $0 : nil }
    }

    /// Sets what a listing is worth now: the highest action so far, or less when it leaves the
    /// list (it stays a listing that was looked at).
    func record(_ l: Listing, weight: Double, in tab: BrowserTab, lowering: Bool = false) {
        guard !tab.query.isEmpty, let outcome = tab.outcome else { return }
        let key = HistoryStore.key(tab.query)
        var p = profiles[key] ?? TasteProfile()
        let old = p.seen[l.id] ?? 0
        let new = lowering ? min(old, weight) : max(old, weight)
        guard new != old else { return }
        let feats = TasteProfile.features(of: l, queryTokens: Set(TextNormalizer.tokens(tab.query)),
                                          median: outcome.medianPrice, traits: outcome.traits[l.id] ?? [])
        let delta = new - old
        for f in feats {
            let v = (p.pos[f] ?? 0) + delta
            p.pos[f] = v > 0.001 ? v : nil
        }
        p.total += delta
        p.seen[l.id] = new
        profiles[key] = p
        let all = profiles, file = file
        Task(priority: .utility) {
            await DiskWriter.shared.encodeAndWrite(all, to: file, iso8601: false)
        }
    }

    func clearAll() {
        profiles.removeAll()
        let file = file
        Task(priority: .utility) {
            await DiskWriter.shared.removeItem(at: file)
        }
    }
}
