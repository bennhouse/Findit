import AppKit
import ScovaCore
import SwiftUI

extension BrowserTab {
    func apply(_ event: SearchEvent) {
        switch event {
        case let .page(site, _, _, _, relevant, _):
            progress.sites[site, default: .init()].pages += 1
            progress.sites[site, default: .init()].found += relevant
        case let .learned(aliases, _, _):
            progress.phase = 2
            progress.aliases = aliases
        case .aliasChecked:
            break
        case let .siteFinished(site, _):
            progress.sites[site, default: .init()].finished = true
        case let .siteFailed(site, error):
            progress.sites[site, default: .init()].finished = true
            progress.sites[site, default: .init()].failed = error.description
            if case .needsVerification = error { progress.sites[site, default: .init()].needsVerification = true }
        }
    }
}

extension AppModel {
    /// Runs a search in a tab. A search already in the history is a refresh: listings that were
    /// not there last time are marked new.
    func search(_ raw: String, in tab: BrowserTab) {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !query.isEmpty else { return }
        tab.task?.cancel()

        let isSameQuery = tab.page == .results && HistoryStore.key(tab.query) == HistoryStore.key(query)
        let keepingOutcome = tab.outcome != nil && isSameQuery
        if !isSameQuery {
            tab.backStack.append(tab.snapshot())
            tab.forwardStack.removeAll()
        }
        let previousEntry = history.entry(for: query)
        withAnimation(Motion.standard) {
            tab.query = query
            tab.saved = savedLists.list(for: query)
            tab.page = .results
            tab.status = .running
            tab.progress = SearchProgress()
            tab.historyID = previousEntry?.id
        }

        let plan = QueryPlan(query)
        let sources: [any MarketplaceSource] = [SubitoSource(), VintedSource(browser: vinted)]
        let started = Date()
        let run = UUID()
        tab.runID = run
        if !keepingOutcome && previousEntry == nil {
            tab.outcome = nil
        }
        let historyStore = history
        let prevID = previousEntry?.id
        tab.task = Task { @MainActor [weak self, weak tab] in
            // Load any prior results off the main thread without blocking the search start.
            let previousTask: Task<SavedSearch?, Never>? = prevID.map { id in
                Task(priority: .userInitiated) { await historyStore.loadAsync(id) }
            }
            if !keepingOutcome, let previousTask {
                Task { @MainActor [weak tab] in
                    guard let previous = await previousTask.value, !Task.isCancelled else { return }
                    let o = await Self.makeOutcome(from: previous)
                    guard let tab, tab.runID == run, tab.status == .running, !Task.isCancelled else { return }
                    tab.outcome = o
                }
            }

            let result = await SearchEngine().run(plan, sources: sources) { event in
                Task { @MainActor in
                    guard let tab, tab.runID == run else { return }
                    tab.apply(event)
                }
            }
            guard let self, let tab, !Task.isCancelled else { return }

            let previous = await previousTask?.value
            guard !Task.isCancelled else { return }

            var listings = result.listings
            var failures: [Site: String] = [:]
            var verify: Set<Site> = []
            for (site, error) in result.failures {
                failures[site] = error.description
                if case .needsVerification = error { verify.insert(site) }
            }
            var newIDs: Set<String> = []
            if let previous {
                // A site that failed now keeps its last listings, so the next refresh does not
                // call them all new.
                let have = Set(listings.map(\.id))
                for site in result.failures.keys {
                    listings += previous.listings.filter { $0.site == site && !have.contains($0.id) }
                }
                // "New" only where both searches read the whole site.
                let unreliable = result.cappedSites
                    .union(previous.cappedSites.compactMap(Site.init(rawValue:)))
                    .union(result.failures.keys)
                let old = Set(previous.listings.map(\.id))
                newIDs = Set(listings.filter { !old.contains($0.id) && !unreliable.contains($0.site) && $0.match >= .variant }.map(\.id))
                listings.sort { a, b in
                    if a.rank != b.rank { return a.rank > b.rank }
                    return (a.price?.amount ?? .infinity) < (b.price?.amount ?? .infinity)
                }
            }

            let now = Date()
            // Reading every listing's words (the stickers) takes a while on hundreds of
            // listings: done off the main thread, while keeping structured cancellation.
            let medianPrice = result.medianPrice, ids = newIDs
            let outcome = await Self.buildOutcome(
                listings: listings, medianPrice: medianPrice, failures: failures,
                needsVerification: verify, date: now,
                seconds: Int(now.timeIntervalSince(started)), newIDs: ids
            )
            guard tab.runID == run, !Task.isCancelled else { return }
            // One change, not two in a row: views that read the status (the tab's spinner) missed
            // a second change made in the same instant as the list's arrival.
            let saved = savedLists.refresh(query, with: listings)
            withAnimation(Motion.standard) {
                tab.outcome = outcome
                tab.status = .done
                // Same ids, fresher data (prices, photos): the list itself does not change.
                if tab.saved.map(\.id) == saved.map(\.id) { tab.saved = saved }
            }
            let record = SavedSearch(listings: listings, medianPrice: result.medianPrice,
                                    failures: Dictionary(uniqueKeysWithValues: failures.map { ($0.key.rawValue, $0.value) }),
                                    date: now, cappedSites: result.cappedSites.map(\.rawValue), newIDs: Array(newIDs))
            tab.historyID = history.record(query: query, saved: record, newCount: newIDs.count, cleanCount: outcome.cleanCount)
            if let site = verify.first, tab.id == selectedID {
                verificationTab = tab.id
                verification = site
            }
        }
    }

    func stop(_ tab: BrowserTab) {
        tab.task?.cancel()
        tab.task = nil
        tab.runID = UUID()
        withAnimation(Motion.standard) { tab.status = .stopped }
    }

    /// "Apri" in the history: shows the saved results in the current start tab or a new one.
    func open(_ entry: HistoryEntry, refresh: Bool = false) {
        let tab: BrowserTab
        if let current = selected, current.page == .start, current.status == .idle {
            tab = current
        } else {
            tab = newTab()
        }
        if refresh {
            search(entry.query, in: tab)
            return
        }
        tab.task?.cancel()
        tab.backStack.append(tab.snapshot())
        tab.forwardStack.removeAll()
        withAnimation(Motion.standard) {
            tab.query = entry.query
            tab.saved = savedLists.list(for: entry.query)
            tab.page = .results
            tab.status = .done
            tab.outcome = nil
            tab.historyID = entry.id
        }
        let run = UUID()
        tab.runID = run
        let historyStore = history
        tab.task = Task { @MainActor [weak self, weak tab] in
            guard let saved = await historyStore.loadAsync(entry.id) else {
                guard let self, let tab, tab.runID == run, !Task.isCancelled else { return }
                self.search(entry.query, in: tab)
                return
            }
            let outcome = await Self.makeOutcome(from: saved)
            guard let tab, tab.runID == run, !Task.isCancelled else { return }
            tab.outcome = outcome
        }
    }

    #if DEBUG
    /// SCOVA_OPEN: the end of a search, as `search` does it, for timing the list's arrival.
    func finishForTest(_ tab: BrowserTab, listings: [Listing], median: Double?) {
        let run = UUID()
        tab.runID = run
        Task {
            let now = Date()
            let outcome = await Self.buildOutcome(
                listings: listings, medianPrice: median, failures: [:], needsVerification: [],
                date: now, seconds: 31, newIDs: []
            )
            guard tab.runID == run else { return }
            withAnimation(Motion.standard) {
                tab.outcome = outcome
                tab.status = .done
            }
            let saved = SavedSearch(listings: listings, medianPrice: median, failures: [:], date: now, cappedSites: [])
            tab.historyID = history.record(query: tab.query, saved: saved, newCount: 0, cleanCount: outcome.cleanCount)
        }
    }
    #endif

    nonisolated static func buildOutcome(listings: [Listing], medianPrice: Double?, failures: [Site: String],
                                         needsVerification: Set<Site>, date: Date, seconds: Int?,
                                         newIDs: Set<String>) async -> SearchOutcome {
        SearchOutcome(listings: listings, medianPrice: medianPrice, failures: failures,
                      needsVerification: needsVerification, date: date, seconds: seconds, newIDs: newIDs)
    }

    nonisolated static func makeOutcome(from saved: SavedSearch) async -> SearchOutcome {
        outcome(from: saved)
    }

    nonisolated static func outcome(from saved: SavedSearch) -> SearchOutcome {
        var verify: Set<Site> = []
        var failures: [Site: String] = [:]
        for (k, v) in saved.failures {
            guard let site = Site(rawValue: k) else { continue }
            failures[site] = v
            if v.contains("verifica") { verify.insert(site) }
        }
        return SearchOutcome(listings: saved.listings, medianPrice: saved.medianPrice, failures: failures,
                             needsVerification: verify, date: saved.date, seconds: nil,
                             newIDs: Set(saved.newIDs), fromHistory: true)
    }

    /// After the user solved the check in the sheet: search again in the tab that needed it.
    func verificationDone() {
        let tabID = verificationTab
        releaseVerificationHold()
        verification = nil
        verificationTab = nil
        if let tab = tabs.first(where: { $0.id == tabID }) { search(tab.query, in: tab) }
    }

    /// The sheet keeps the Vinted page for the user until it closes.
    func holdForVerification() {
        guard !verificationHeld else { return }
        verificationHeld = true
        // Full pages (the check needs its images) only once the browser is ours: reloading
        // before would cut another tab's page short.
        verificationHoldTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await vinted.holdForUser()
                guard verificationHeld else {
                    vinted.releaseFromUser()
                    return
                }
                verificationAcquired = true
                vinted.setLight(false)
            } catch {
                // Cancelled before acquiring the lock: nothing to release.
            }
        }
    }

    func releaseVerificationHold() {
        guard verificationHeld else { return }
        verificationHeld = false
        verificationHoldTask?.cancel()
        verificationHoldTask = nil
        vinted.setLight(true)
        if verificationAcquired {
            verificationAcquired = false
            vinted.releaseFromUser()
        }
    }
}
