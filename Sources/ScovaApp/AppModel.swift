import AppKit
import Observation
import ScovaCore
import SwiftUI

/// One tab: the start page (search + history) or a search with its results.
@MainActor
@Observable
final class BrowserTab: Identifiable {
    enum Page { case start, results }
    enum Status: Equatable { case idle, running, done, stopped }

    let id = UUID()
    /// 0 while opening or closing, 1 when fully open: the tab strip sizes tabs by it.
    var presence: CGFloat = 0
    var closing = false
    var page: Page = .start
    var query = ""
    var status: Status = .idle
    var progress = SearchProgress()
    var outcome: SearchOutcome?
    /// The history entry this tab shows or updates.
    var historyID: UUID?
    var task: Task<Void, Never>?
    /// The search now running: events from an earlier, cancelled one are dropped.
    var runID = UUID()
    /// Bumped to put the keyboard focus in the start page's field.
    var focusRequest = 0
    /// Bumped by ⌘L to focus/edit the search box on a results tab.
    var editQueryRequest = 0
    /// The listing whose full description is open in the popup.
    var popup: Listing?
    /// The listings put aside with "+" for the search this tab shows, in the order they were
    /// added. Kept per search (SavedLists): the list comes back when the search does.
    var saved: [Listing] = [] {
        didSet { savedIDs = Set(saved.map(\.id)) }
    }
    /// O(1) membership index kept in sync with `saved`.
    private(set) var savedIDs: Set<String> = []
    /// Listings whose first photo looks unlike the others (PhotoSmarts), found after the list.
    var oddPhotos: Set<String> = []
    /// Per-tab browser history for back/forward navigation.
    var backStack: [TabSnapshot] = []
    var forwardStack: [TabSnapshot] = []

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    func snapshot() -> TabSnapshot {
        let settledStatus: Status = status == .running ? (outcome != nil ? .done : .stopped) : status
        return TabSnapshot(
            page: page,
            query: query,
            status: settledStatus,
            progress: SearchProgress(),
            outcome: outcome,
            historyID: historyID,
            oddPhotos: oddPhotos
        )
    }

    func isSaved(_ id: String) -> Bool { savedIDs.contains(id) }

    func toggleSaved(_ l: Listing) {
        withAnimation(Motion.standard) {
            if let i = saved.firstIndex(where: { $0.id == l.id }) { saved.remove(at: i) } else { saved.append(l) }
        }
        AppModel.shared.taste.record(l, weight: isSaved(l.id) ? 3 : 1, in: self, lowering: !isSaved(l.id))
        AppModel.shared.savedLists.set(saved, for: query)
    }

    var title: String {
        switch page {
        case .start: "Nuova scheda"
        case .results: query
        }
    }
}

/// One entry in a tab's back/forward navigation stack.
struct TabSnapshot {
    var page: BrowserTab.Page
    var query: String
    var status: BrowserTab.Status
    var progress: SearchProgress
    var outcome: SearchOutcome?
    var historyID: UUID?
    var oddPhotos: Set<String>

    var title: String {
        switch page {
        case .start: "Nuova scheda"
        case .results: query
        }
    }
}

/// Live state of a running search, from the engine's events.
struct SearchProgress: Equatable {
    struct Site: Equatable {
        var pages = 0
        var found = 0
        var failed: String?
        var needsVerification = false
        var finished = false
    }
    var sites: [ScovaCore.Site: Site] = [:]
    var phase = 1
    var aliases: [String] = []
}

/// What a finished (or reopened) search shows.
struct SearchOutcome {
    var listings: [Listing]
    var medianPrice: Double?
    var failures: [Site: String]
    var needsVerification: Set<Site>
    var date: Date
    var seconds: Int?
    /// Listings that were not there at the previous refresh.
    var newIDs: Set<String> = []
    /// True when this outcome was read from the history, not searched now.
    var fromHistory = false
    /// What the words of each listing say (TraitDetector), read once per outcome.
    let traits: [String: [ListingTrait]]
    /// Clean title matches (exact/variant, no flags, no problem traits), computed once off-main.
    let cleanCount: Int

    init(listings: [Listing], medianPrice: Double?, failures: [Site: String], needsVerification: Set<Site>,
         date: Date, seconds: Int?, newIDs: Set<String> = [], fromHistory: Bool = false) {
        self.listings = listings
        self.medianPrice = medianPrice
        self.failures = failures
        self.needsVerification = needsVerification
        self.date = date
        self.seconds = seconds
        self.newIDs = newIDs
        self.fromHistory = fromHistory
        var traits: [String: [ListingTrait]] = [:]
        var clean = 0
        for l in listings {
            let t = TraitDetector.traits(of: l)
            if !t.isEmpty { traits[l.id] = t.sorted { $0.order < $1.order } }
            if l.match >= .variant && l.flags.isEmpty && !t.contains(where: \.isProblem) {
                clean += 1
            }
        }
        self.traits = traits
        self.cleanCount = clean
    }

    func hasProblem(_ l: Listing) -> Bool { traits[l.id]?.contains(where: \.isProblem) ?? false }
}

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    var tabs: [BrowserTab] = []
    var selectedID: UUID?
    /// While the pointer stays in the strip after closing a tab, tabs keep their width (as in
    /// Chrome) so the next close button lands under the pointer.
    var frozenSlot: CGFloat?
    @ObservationIgnored var lastSlot: CGFloat = 200
    let history: HistoryStore
    /// What the user likes per search, for the order by relevance.
    let taste: TasteStore
    /// The "+" list of each search, kept on disk.
    let savedLists: SavedLists
    let vinted = VintedBrowser()
    /// Shown in a sheet when a site asks for a human check.
    var verification: Site?
    /// The tab whose search hit the check, searched again once it is solved.
    var verificationTab: UUID?
    @ObservationIgnored var verificationHeld = false
    @ObservationIgnored var verificationAcquired = false
    @ObservationIgnored var verificationHoldTask: Task<Void, Never>?
    /// Confirmation alert for clearing history, taste and caches.
    var confirmClearData = false
    /// In full screen the traffic lights are hidden and the tabs start at the left edge.
    var fullScreen = false

    init() {
        history = HistoryStore(directory: Snapshots.historyDirectory ?? HistoryStore.defaultDirectory)
        taste = TasteStore(directory: history.directory)
        savedLists = SavedLists(directory: history.directory)
        let first = BrowserTab()
        first.presence = 1
        tabs = [first]
        selectedID = first.id
    }

    var selected: BrowserTab? { tabs.first { $0.id == selectedID } }

    // MARK: Tabs

    @discardableResult
    func newTab(select: Bool = true) -> BrowserTab {
        let tab = BrowserTab()
        tabs.append(tab)
        if select {
            // Selected at once, as in Chrome: the new tab grows already selected instead of the
            // selection sliding over every tab to reach it.
            selectedID = tab.id
            tab.focusRequest += 1
        }
        // TabButton animates tab.presence 0 -> 1 once the first zero-width frame has appeared.
        return tab
    }

    func animateOpen(_ tab: BrowserTab) {
        guard tab.presence == 0, !tab.closing else { return }
        let reduce = Motion.reduceMotion
        withAnimation(Motion.tabMotion(reduce: reduce)) {
            frozenSlot = nil
            tab.presence = 1
        }
    }

    func select(_ id: UUID) {
        guard selectedID != id else { return }
        withAnimation(Motion.tabMotion(reduce: Motion.reduceMotion)) { selectedID = id }
    }

    func selectIndex(_ i: Int) {
        let open = tabs.filter { !$0.closing }
        guard !open.isEmpty else { return }
        select(open[min(max(i, 0), open.count - 1)].id)
    }

    func selectNeighbour(_ step: Int) {
        let open = tabs.filter { !$0.closing }
        guard let i = open.firstIndex(where: { $0.id == selectedID }), open.count > 1 else { return }
        select(open[(i + step + open.count) % open.count].id)
    }

    /// Closing the last tab closes the window; the app stays open (⌘T or the menu opens a new
    /// one, ⌘Q quits).
    func close(_ id: UUID, keepWidth: Bool = false) {
        guard let tab = tabs.first(where: { $0.id == id }), !tab.closing else { return }
        let open = tabs.filter { !$0.closing }
        if open.count == 1 {
            WindowChrome.mainWindow?.performClose(nil)
            return
        }
        tab.task?.cancel()
        if keepWidth { frozenSlot = lastSlot }
        if selectedID == id, let i = open.firstIndex(where: { $0.id == id }) {
            let next = i + 1 < open.count ? open[i + 1] : open[i - 1]
            withAnimation(Motion.tabMotion(reduce: Motion.reduceMotion)) { selectedID = next.id }
        }
        tab.closing = true
        withAnimation(Motion.tabMotion(reduce: Motion.reduceMotion), completionCriteria: .logicallyComplete) {
            tab.presence = 0
        } completion: { [weak self] in
            self?.tabs.removeAll { $0.id == id }
        }
    }

    /// Moves a tab dragged in the strip to `destination` (its index once moved).
    func moveTab(_ id: UUID, to destination: Int) {
        guard let from = tabs.firstIndex(where: { $0.id == id }) else { return }
        let tab = tabs.remove(at: from)
        tabs.insert(tab, at: min(max(destination, 0), tabs.count))
    }

    /// The window was closed (last tab, ⌘W or the close button): its searches stop, and the
    /// next window opens on a fresh start page.
    func windowClosed() {
        for t in tabs { t.task?.cancel() }
        releaseVerificationHold()
        let fresh = BrowserTab()
        fresh.presence = 1
        tabs = [fresh]
        selectedID = fresh.id
        frozenSlot = nil
        verification = nil
        verificationTab = nil
        fullScreen = false
    }

    func closeSelected() {
        if let id = selectedID { close(id) }
    }

    func releaseFrozenWidth() {
        guard frozenSlot != nil else { return }
        withAnimation(Motion.tabMotion(reduce: Motion.reduceMotion)) { frozenSlot = nil }
    }

    // MARK: Navigation

    func goBack(in tab: BrowserTab) {
        guard let prev = tab.backStack.popLast() else { return }
        tab.task?.cancel()
        tab.task = nil
        tab.runID = UUID()
        tab.forwardStack.append(tab.snapshot())
        restore(prev, in: tab)
    }

    func goForward(in tab: BrowserTab) {
        guard let next = tab.forwardStack.popLast() else { return }
        tab.task?.cancel()
        tab.task = nil
        tab.runID = UUID()
        tab.backStack.append(tab.snapshot())
        restore(next, in: tab)
    }

    func goBack() {
        if let tab = selected { goBack(in: tab) }
    }

    func goForward() {
        if let tab = selected { goForward(in: tab) }
    }

    func focusSearch() {
        guard let tab = selected else { return }
        switch tab.page {
        case .start: tab.focusRequest += 1
        case .results: tab.editQueryRequest += 1
        }
    }

    func refreshSelected() {
        guard let tab = selected, tab.page == .results, !tab.query.isEmpty, tab.status != .running else { return }
        search(tab.query, in: tab)
    }

    func clearAllData() {
        history.clearAll()
        taste.clearAll()
        savedLists.clearAll()
        ThumbnailCache.shared.clearCache()
        PrintCache.shared.clearCache()
        DetailsStore.shared.clearCache()
        for tab in tabs {
            tab.saved = []
            tab.oddPhotos = []
        }
    }

    private func restore(_ snap: TabSnapshot, in tab: BrowserTab) {
        withAnimation(Motion.standard) {
            tab.popup = nil
            tab.page = snap.page
            tab.query = snap.query
            tab.status = snap.status
            tab.progress = snap.progress
            tab.outcome = snap.outcome
            tab.historyID = snap.historyID
            tab.saved = snap.page == .results ? savedLists.list(for: snap.query) : []
            tab.oddPhotos = snap.oddPhotos
        }
    }
}
