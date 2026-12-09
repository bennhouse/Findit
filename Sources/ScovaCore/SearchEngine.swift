import Foundation

public struct SearchOptions: Sendable {
    /// Pages per query variant, per site.
    public var maxPages: [Site: Int] = [.subito: 10, .vinted: 4, .ebay: 5]
    /// A broad variant (brand alone) is paged through only while the site's total stays below this.
    public var broadMaxTotal: [Site: Int] = [.subito: 600, .vinted: 300, .ebay: 1000]
    /// Stop a variant when fewer than this share of a page is the right product (after page 1).
    /// Only title matches (exact, variant) count here and toward the per-site cap.
    public var minRelevantShare = 0.05
    /// Enough is enough: stop a site once it has this many matching listings (the iPhone case).
    public var maxListingsPerSite = 400
    /// Pause between two requests to the same site, in seconds. Sites run in parallel.
    public var pause: [Site: ClosedRange<Double>] = [.subito: 0.8...1.6, .vinted: 2.0...3.5, .ebay: 0.3...0.6]
    /// Measured Dec 2026: "w-1070" gave nearly the same results as "w 1070" on Subito (22 vs 24)
    /// and exactly the same on Vinted, and found nothing new.
    public var skipHyphenVariants: Set<Site> = [.subito, .vinted]
    /// Second pass: try other names for the product learned from the first pass.
    public var learnAliases = true
    /// An alias is trusted when at least this share of the titles carrying it also name the
    /// product (and are not accessories), over at least `aliasMinSamples` titles.
    public var aliasMinShare = 0.25
    public var aliasMinSamples = 3

    public init() {}
}

public enum SearchEvent: Sendable {
    case page(site: Site, variant: String, page: Int, received: Int, relevant: Int, total: Int?)
    /// What the first pass taught: candidate aliases, the Subito category, the median price.
    case learned(aliases: [String], subitoCategory: String?, medianPrice: Double?)
    case aliasChecked(site: Site, alias: String, accepted: Bool, share: Double, samples: Int)
    case siteFinished(Site, listings: Int)
    case siteFailed(Site, SiteError)
}

public struct SearchResult: Sendable {
    /// Best first (see `Listing.rank`), then cheapest first.
    public var listings: [Listing]
    public var failures: [Site: SiteError]
    /// New exact or variant listings found by each variant (all sites together), for tuning.
    public var perVariant: [String: Int]
    public var medianPrice: Double?
    public var acceptedAliases: [Site: [String]]
    public var subitoCategory: String?
    /// Sites not read entirely: stopped at `maxListingsPerSite`, or a precise spelling still had
    /// pages after the page limit. Listings "new" on such a site may just have been unread before.
    public var cappedSites: Set<Site>
}

/// Spaces out requests to each site across every search running in the app, so two tabs
/// searching at once still send one request at a time per site, with a pause in between.
public actor SitePacer {
    public static let shared = SitePacer()
    private var nextSlot: [Site: Date] = [:]

    /// Waits for this site's next free slot and books the one after it.
    public func wait(_ site: Site, pause: ClosedRange<Double>) async {
        let now = Date()
        let slot = max(now, nextSlot[site] ?? now)
        nextSlot[site] = slot.addingTimeInterval(Double.random(in: pause))
        let delay = slot.timeIntervalSince(now)
        if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
    }
}

public typealias SearchEventSink = @Sendable (SearchEvent) -> Void

/// Runs every query variant on every site, keeps only listings that really are the product, and
/// merges duplicates (the same ad found by several spellings).
///
/// Two passes: the precise spellings first; then, with what those results teach (other names for
/// the product, the Subito category), the alias searches and the broad brand search.
public struct SearchEngine: Sendable {
    public var options: SearchOptions

    public init(options: SearchOptions = .init()) {
        self.options = options
    }

    public func run(_ plan: QueryPlan, sources: [any MarketplaceSource],
                    onEvent: @escaping SearchEventSink = { _ in }) async -> SearchResult {
        var states = Dictionary(uniqueKeysWithValues: sources.map { ($0.site, SiteState(site: $0.site)) })

        // Pass 1: the precise spellings.
        let precise = plan.variants.filter { !$0.isBroad }
        states = await pass(plan, sources, states, onEvent) { _ in precise }

        // Learn from what came back.
        var firstPass = states.values.flatMap(\.listings)
        let analyzer = Analyzer(plan: plan)
        let median = analyzer.flag(&firstPass)
        let candidates = options.learnAliases ? analyzer.aliasCandidates(firstPass) : []
        let category = analyzer.subitoCategory(firstPass)
        onEvent(.learned(aliases: candidates.map(\.alias), subitoCategory: category, medianPrice: median))

        // Pass 2: alias checks, then the broad search (in the learned category on Subito).
        let aliasVariants = candidates.map { QueryVariant(text: $0.search, alias: $0.alias) }
        let broad = plan.variants.filter(\.isBroad)
        states = await pass(plan, sources, states, onEvent) { site in
            aliasVariants + broad.map { var v = $0; if site == .subito { v.category = category }; return v }
        }

        // Final flags with every accepted alias known.
        var finalPlan = plan
        finalPlan.aliases = Array(Set(states.values.flatMap(\.aliases))).sorted()
        var all = states.values.flatMap(\.listings)
        let finalMedian = Analyzer(plan: finalPlan).flag(&all)
        all.sort { a, b in
            if a.rank != b.rank { return a.rank > b.rank }
            return (a.price?.amount ?? .infinity) < (b.price?.amount ?? .infinity)
        }

        for state in states.values.sorted(by: { $0.site.rawValue < $1.site.rawValue }) {
            if let f = state.failure { onEvent(.siteFailed(state.site, f)) } else { onEvent(.siteFinished(state.site, listings: state.strong)) }
        }
        var perVariant: [String: Int] = [:]
        for s in states.values { for (k, v) in s.perVariant { perVariant[k, default: 0] += v } }
        return SearchResult(
            listings: all,
            failures: states.compactMapValues(\.failure),
            perVariant: perVariant,
            medianPrice: finalMedian,
            acceptedAliases: states.compactMapValues { $0.aliases.isEmpty ? nil : $0.aliases },
            subitoCategory: category,
            cappedSites: Set(states.values.filter { $0.strong >= options.maxListingsPerSite || $0.truncated }.map(\.site)))
    }

    // MARK: Per site

    struct SiteState: Sendable {
        var site: Site
        var found: [String: Listing] = [:]
        var order: [String] = []
        /// Title matches so far (exact or variant).
        var strong = 0
        var requests = 0
        var perVariant: [String: Int] = [:]
        var failure: SiteError?
        /// Aliases this site's results confirmed.
        var aliases: [String] = []
        /// A precise spelling still had pages left when the page limit stopped it: the site was
        /// not read entirely, so a later search can show listings that were there already.
        var truncated = false

        var listings: [Listing] { order.compactMap { found[$0] } }
    }

    private func pass(_ plan: QueryPlan, _ sources: [any MarketplaceSource], _ states: [Site: SiteState],
                      _ onEvent: @escaping SearchEventSink,
                      variants: @escaping @Sendable (Site) -> [QueryVariant]) async -> [Site: SiteState] {
        await withTaskGroup(of: SiteState.self) { group in
            for source in sources {
                guard let state = states[source.site], state.failure == nil else { continue }
                group.addTask {
                    await runSite(plan, source, state, variants(source.site), onEvent)
                }
            }
            var out = states
            for await s in group { out[s.site] = s }
            return out
        }
    }

    private func runSite(_ plan: QueryPlan, _ source: any MarketplaceSource, _ start: SiteState,
                         _ variants: [QueryVariant], _ onEvent: SearchEventSink) async -> SiteState {
        var state = start
        let site = source.site

        func pause() async {
            guard let range = options.pause[site] else { return }
            await SitePacer.shared.wait(site, pause: range)
        }

        let list = variants.filter { !(options.skipHyphenVariants.contains(site) && $0.text.contains("-")) }
        do {
            variantLoop: for variant in list {
                guard state.strong < options.maxListingsPerSite else { break }
                for page in 0..<(options.maxPages[site] ?? 3) {
                    try Task.checkCancellation()
                    await pause()
                    try Task.checkCancellation()
                    state.requests += 1
                    let result = try await source.search(variant, page: page)

                    var sitePlan = plan
                    sitePlan.aliases = state.aliases

                    // An alias earns trust on its first page: enough titles carrying it must also
                    // name the product. If not, its results are only used the normal way.
                    if let alias = variant.alias, page == 0 {
                        let (share, samples) = aliasShare(alias, plan: plan, in: result.listings)
                        let ok = samples >= options.aliasMinSamples && share >= options.aliasMinShare
                        onEvent(.aliasChecked(site: site, alias: alias, accepted: ok, share: share, samples: samples))
                        if ok {
                            state.aliases.append(alias)
                            sitePlan.aliases = state.aliases
                        }
                    }

                    var relevant = 0
                    for var listing in result.listings {
                        guard let kind = sitePlan.match(title: listing.title, description: listing.description, brand: listing.brand) else { continue }
                        let titled = kind >= .variant
                        if titled { relevant += 1 }
                        if var known = state.found[listing.id] {
                            if !known.foundBy.contains(variant.text) { known.foundBy.append(variant.text) }
                            if known.match < .variant, titled { state.strong += 1 }
                            known.match = max(known.match, kind)
                            state.found[listing.id] = known
                        } else {
                            listing.match = kind
                            listing.foundBy = [variant.text]
                            state.found[listing.id] = listing
                            state.order.append(listing.id)
                            if titled { state.strong += 1; state.perVariant[variant.text, default: 0] += 1 }
                        }
                    }
                    onEvent(.page(site: site, variant: variant.text, page: page,
                                  received: result.listings.count, relevant: relevant, total: result.totalCount))

                    if state.strong >= options.maxListingsPerSite { break variantLoop }
                    guard result.hasMore else { break }
                    if page == (options.maxPages[site] ?? 3) - 1, !variant.isBroad, variant.alias == nil {
                        state.truncated = true
                    }
                    if let alias = variant.alias, !state.aliases.contains(alias) { break }
                    if variant.isBroad, (result.totalCount ?? .max) > (options.broadMaxTotal[site] ?? 0) { break }
                    if !variant.isBroad, page > 0, !result.listings.isEmpty,
                       Double(relevant) / Double(result.listings.count) < options.minRelevantShare { break }
                }
            }
        } catch let error as SiteError {
            state.failure = error
        } catch is CancellationError {
        } catch let error as URLError {
            let reason: String = switch error.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: "nessuna connessione a Internet"
            case .timedOut: "tempo scaduto"
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed: "server non raggiungibile"
            default: error.localizedDescription
            }
            state.failure = SiteError.badResponse(site, reason)
        } catch {
            state.failure = SiteError.badResponse(site, error.localizedDescription)
        }
        return state
    }

    /// Among results whose title carries the alias, the share that also names the product by its
    /// code and does not look like an accessory.
    private func aliasShare(_ alias: String, plan: QueryPlan, in listings: [Listing]) -> (Double, Int) {
        let analyzer = Analyzer(plan: plan)
        var samples = 0, good = 0
        for l in listings {
            let tokens = TextNormalizer.tokens(l.title)
            guard QueryPlan.find(code: alias, in: tokens) != nil else { continue }
            samples += 1
            if (plan.match(title: l.title, description: nil, brand: l.brand) ?? .weak) >= .variant,
               !analyzer.hasAccessoryWords(tokens) {
                good += 1
            }
        }
        return (samples == 0 ? 0 : Double(good) / Double(samples), samples)
    }
}
