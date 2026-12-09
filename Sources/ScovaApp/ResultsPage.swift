import AppKit
import ScovaCore
import SwiftUI

/// A search tab: a header with the live progress or the summary, then the listings in groups.
struct ResultsPage: View {
    let model: AppModel
    let tab: BrowserTab
    @State private var sort: SortOrder = .relevance

    enum SortOrder: String, CaseIterable {
        case relevance = "Rilevanza", price = "Prezzo", recent = "Più recenti"
    }

    var body: some View {
        VStack(spacing: 0) {
            ResultsBar(model: model, tab: tab)
            Hairline()
            // One on top of the other, not one under the other: while the list fades in, the
            // waiting page must not take half the height and push it down.
            ZStack(alignment: .top) {
                if let outcome = tab.outcome {
                    ResultsList(outcome: outcome, query: tab.query, sort: sort, status: tab.status, model: model, tab: tab, sortBinding: $sort)
                        .equatable()
                        .transition(.opacity)
                } else {
                    VStack(spacing: 0) {
                    ResultsInfo(model: model, tab: tab, sort: $sort, status: tab.status)
                        .padding(.horizontal, 28)
                        .padding(.top, 14)
                    if tab.status == .stopped {
                        VStack(spacing: 12) {
                            Text("Ricerca fermata prima dei risultati")
                                .font(.system(size: TypeScale.body))
                                .foregroundStyle(Color.quiet)
                            QuietButton(title: "Cerca di nuovo") { model.search(tab.query, in: tab) }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.opacity)
                    } else {
                        VStack(spacing: 10) {
                            Text("Primi risultati in arrivo")
                                .font(.system(size: TypeScale.body))
                                .foregroundStyle(Color.quiet)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.opacity)
                    }
                    }
                    // Gone at once when the list arrives: its status line is the list's own, in
                    // the same place, and a fading copy of it stayed on top of the list.
                    .transition(.identity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .environment(tab)
        .environment(\.openDescription, OpenDescriptionAction { [weak tab] l in
            guard let tab else { return }
            withAnimation(Motion.standard) { tab.popup = l }
            AppModel.shared.taste.record(l, weight: 1, in: tab)
        })
        .animation(Motion.standard, value: tab.outcome != nil)
        .overlay {
            if let l = tab.popup {
                DescriptionPopup(model: model, tab: tab, listing: l, traits: tab.outcome?.traits[l.id] ?? []) {
                    withAnimation(Motion.standard) { tab.popup = nil }
                }
                .transition(.opacity)
            }
        }
    }
}

struct SortPicker: View {
    @Binding var sort: ResultsPage.SortOrder
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ResultsPage.SortOrder.allCases, id: \.self) { s in
                Button {
                    withAnimation(Motion.standard) { sort = s }
                } label: {
                    Text(s.rawValue)
                        .font(.system(size: TypeScale.small, weight: .medium))
                        .foregroundStyle(sort == s ? Color.strong : Color.quiet)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background {
                            if sort == s {
                                Color.clear.raised(Capsule())
                                    .matchedGeometryEffect(id: "sort", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(sort == s ? .isSelected : [])
            }
        }
    }
}

// MARK: Groups

/// What a card shows, worked out once per search (off the main thread) instead of at every
/// redraw of the card.
struct CardData: Identifiable, Equatable, Sendable {
    let listing: Listing
    let price: String
    let delta: String?
    let postedLabel: String
    let snippet: String?
    let meta: String
    let chips: [String]
    /// Problems first; the card shows the first four.
    let traits: [ListingTrait]
    let isNew: Bool
    var id: String { listing.id }

    static func == (a: CardData, b: CardData) -> Bool {
        a.listing.id == b.listing.id
            && a.isNew == b.isNew
            && a.price == b.price
            && a.delta == b.delta
            && a.postedLabel == b.postedLabel
            && a.listing.title == b.listing.title
            && a.listing.imageURLs.first == b.listing.imageURLs.first
            && a.snippet == b.snippet
            && a.meta == b.meta
            && a.chips == b.chips
            && a.traits == b.traits
    }

    init(_ l: Listing, outcome: SearchOutcome) {
        listing = l
        price = l.price?.formatted ?? "senza prezzo"
        if let m = outcome.medianPrice, m > 0, let p = l.price?.amount, l.match >= .variant {
            let pct = Int(((p - m) / m * 100).rounded())
            delta = abs(pct) < 5 ? nil : (pct > 0 ? "+\(pct)%" : "-\(-pct)%")
        } else {
            delta = nil
        }
        postedLabel = l.postedAt.map { l.site.displayName + " · " + DateText.when($0) } ?? l.site.displayName
        if let d = l.description?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
            // Two lines at most are shown: no need to carry the whole text into the layout.
            snippet = String(d.prefix(240)).replacingOccurrences(of: "\n", with: " ")
        } else {
            snippet = nil
        }
        var parts: [String] = []
        if let c = l.condition, !c.isEmpty { parts.append(c) }
        if let loc = l.location, !loc.isEmpty { parts.append(loc) }
        meta = parts.joined(separator: " · ")
        var chips: [String] = []
        if l.flags.contains(.accessoryWords) { chips.append("parole da accessorio") }
        if l.flags.contains(.multiModel) { chips.append("più modelli") }
        if l.flags.contains(.lowPrice) { chips.append("prezzo molto basso") }
        if l.match == .variant { chips.append("nome simile") }
        self.chips = chips
        traits = outcome.traits[l.id] ?? []
        isNew = outcome.newIDs.contains(l.id)
    }
}

struct ResultGroup: Identifiable, Sendable {
    let id: String
    let title: String
    let note: String
    let cards: [CardData]
    let collapsed: Bool
}

/// Equatable so the live progress of a refresh (a new page every second) does not rebuild the
/// grid: it only changes when the results or the order do.
struct ResultsList: View, Equatable {
    nonisolated static func == (a: ResultsList, b: ResultsList) -> Bool {
        a.outcome.date == b.outcome.date && a.query == b.query && a.sort == b.sort
            && a.outcome.listings.count == b.outcome.listings.count
            && a.outcome.cleanCount == b.outcome.cleanCount
            && a.outcome.failures.count == b.outcome.failures.count
            && a.status == b.status
    }

    let outcome: SearchOutcome
    let query: String
    let sort: ResultsPage.SortOrder
    /// For the summary row inside (see ResultsInfo.status); it changes rarely.
    let status: BrowserTab.Status
    /// For the summary row at the top of the list, which follows the tab on its own (it reads
    /// the tab's live state itself, so this list is not rebuilt for it).
    let model: AppModel
    let tab: BrowserTab
    let sortBinding: Binding<ResultsPage.SortOrder>
    @State private var open: Set<String> = Snapshots.openGroups ? ["acc", "desc", "weak"] : []
    /// Built off the main thread; while a new order is being prepared the old one stays.
    @State private var groups: [ResultGroup]?
    /// Drives only opacity on first appearance so the ScrollView's content height never animates
    /// (animating a ScrollView's document height shifts the list upward under the top bar).
    @State private var groupsVisible = false
    @State private var preparedQuery = ""
    /// Columns for the page's width, counted here (not by an adaptive grid) so a change in
    /// their number can glide the cards to their new places instead of jumping.
    @State private var columns = 4
    /// Group openings or closings still moving the list.
    @State private var settling = 0

    private struct PrepareKey: Equatable {
        let date: Date
        let query: String
        let count: Int
        let sort: ResultsPage.SortOrder
    }

    nonisolated static let cardMin: CGFloat = 196
    nonisolated static let cardMax: CGFloat = 280
    nonisolated static let gap: CGFloat = 22

    nonisolated static func columns(for width: CGFloat) -> Int {
        max(1, Int((width - 56 + gap) / (cardMin + gap)))
    }

    nonisolated static func prepareAsync(_ outcome: SearchOutcome, sort: ResultsPage.SortOrder,
                                         taste: TasteProfile? = nil, query: String = "") async -> [ResultGroup] {
        prepare(outcome, sort: sort, taste: taste, query: query)
    }

    nonisolated static func prepare(_ outcome: SearchOutcome, sort: ResultsPage.SortOrder,
                                    taste: TasteProfile? = nil, query: String = "") -> [ResultGroup] {
        // By relevance, listings like the ones the user saved or opened move up a little in their
        // group. Worked out only when the list is made, so cards never move while browsing.
        let liked = taste.map {
            $0.scorer(for: outcome.listings, queryTokens: Set(TextNormalizer.tokens(query)),
                      median: outcome.medianPrice, traits: outcome.traits)
        }
        var new: [Listing] = [], best: [Listing] = [], problems: [Listing] = [], low: [Listing] = []
        var acc: [Listing] = [], desc: [Listing] = [], weak: [Listing] = []
        for l in outcome.listings {
            if l.match >= .variant {
                if l.likelyAccessory { acc.append(l) }
                else if outcome.newIDs.contains(l.id) { new.append(l) }
                else if outcome.hasProblem(l) { problems.append(l) }
                else if l.flags.contains(.lowPrice) { low.append(l) }
                else { best.append(l) }
            } else if l.match == .description {
                desc.append(l)
            } else {
                weak.append(l)
            }
        }
        func cards(_ list: [Listing]) -> [CardData] {
            let sorted: [Listing] = switch sort {
            case .relevance:
                if let liked {
                    // A stable reorder: each listing keeps its place less up to a quarter of the group.
                    list.enumerated()
                        .map { ($0.element, Double($0.offset) - Double(list.count) * 0.08 * liked($0.element)) }
                        .enumerated()
                        .sorted { $0.element.1 != $1.element.1 ? $0.element.1 < $1.element.1 : $0.offset < $1.offset }
                        .map(\.element.0)
                } else { list }
            case .price: list.sorted { ($0.price?.amount ?? .infinity) < ($1.price?.amount ?? .infinity) }
            case .recent: list.sorted { ($0.postedAt ?? .distantPast) > ($1.postedAt ?? .distantPast) }
            }
            return sorted.map { CardData($0, outcome: outcome) }
        }
        let all: [ResultGroup] = [
            .init(id: "new", title: "Nuovi", note: "non c'erano alla ricerca precedente", cards: cards(new), collapsed: false),
            .init(id: "best", title: "Migliori", note: "il prodotto nel titolo, nessun segnale strano", cards: cards(best), collapsed: false),
            .init(id: "problems", title: "Con problemi", note: "per ricambi, guasti segnalati o non in vendita", cards: cards(problems), collapsed: false),
            .init(id: "low", title: "Prezzo sospetto", note: "sotto un quarto del prezzo mediano: guasto, ricambio o affare", cards: cards(low), collapsed: false),
            .init(id: "acc", title: "Probabili accessori", note: "parole da accessorio o più modelli nel titolo", cards: cards(acc), collapsed: true),
            .init(id: "desc", title: "Solo nella descrizione", note: "il modello compare nel testo, non nel titolo", cards: cards(desc), collapsed: true),
            .init(id: "weak", title: "Deboli", note: "il codice c'è ma il resto del nome no", cards: cards(weak), collapsed: true),
        ]
        return all.filter { !$0.cards.isEmpty }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ResultsInfo(model: model, tab: tab, sort: sortBinding, status: status)
                    .padding(.horizontal, 28)
                    .padding(.top, 14)
                    .overlayScroller()
                if let groups {
                    Group {
                        if groups.isEmpty {
                            Text("Nessun annuncio trovato")
                                .font(.system(size: TypeScale.large))
                                .foregroundStyle(Color.quiet)
                                .padding(.top, 80)
                                .frame(maxWidth: .infinity)
                        }
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(groups) { g in
                                let isOpen = g.collapsed ? open.contains(g.id) : !open.contains(g.id)
                                GroupHeader(group: g, isOpen: isOpen) {
                                    // While the list grows or shrinks, the cards passing under the
                                    // pointer take no hover or click: only once it has settled.
                                    settling += 1
                                    // A timer, not the animation's completion: in a long lazy list that one
                                    // can fail to arrive, and the cards stayed dead.
                                    withAnimation(Motion.standard) {
                                        if open.contains(g.id) { open.remove(g.id) } else { open.insert(g.id) }
                                    }
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { settling = max(0, settling - 1) }
                                }
                                if isOpen {
                                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 120, maximum: Self.cardMax),
                                                                                 spacing: Self.gap, alignment: .top), count: columns),
                                              alignment: .leading, spacing: 26) {
                                        ForEach(g.cards) { c in
                                            ListingCard(data: c).equatable()
                                        }
                                    }
                                    .padding(.bottom, 34)
                                    // Only the cards wait: the headers always take clicks.
                                    .allowsHitTesting(settling == 0)
                                    .transition(.opacity)
                                }
                            }
                        }
                        .padding(.horizontal, 28)
                        .padding(.top, 2)
                        .padding(.bottom, 40)
                    }
                    .opacity(groupsVisible ? 1 : 0)
                }
            }
        }
        .task(id: outcome.date) {
            // The photo check: runs off-main while preserving structured cancellation when the
            // tab closes or the search changes.
            let odd = await PhotoSmarts.oddOnes(outcome.listings)
            guard !Task.isCancelled else { return }
            withAnimation(Motion.standard) { tab.oddPhotos = odd }
        }
        .onGeometryChange(for: Int.self, of: { Self.columns(for: $0.size.width) }) { n in
            guard n != columns else { return }
            if groups == nil || Motion.reduceMotion { columns = n } else {
                withAnimation(.smooth(duration: 0.28)) { columns = n }
            }
        }
        .task(id: PrepareKey(date: outcome.date, query: query, count: outcome.listings.count, sort: sort)) {
            let outcome = outcome, sort = sort, query = query
            let taste = sort == .relevance ? model.taste.profile(for: query) : nil
            let prepared = await Self.prepareAsync(outcome, sort: sort, taste: taste, query: query)
            guard !Task.isCancelled else { return }
            let queryChanged = !preparedQuery.isEmpty && HistoryStore.key(preparedQuery) != HistoryStore.key(query)
            preparedQuery = query
            if queryChanged {
                open = Snapshots.openGroups ? ["acc", "desc", "weak"] : []
            }
            if groups == nil {
                groups = prepared
                withAnimation(Motion.standard) { groupsVisible = true }
            } else {
                groups = prepared
                groupsVisible = true
            }
        }
    }
}

struct GroupHeader: View {
    nonisolated static let titleCapHeight = NSFont.systemFont(ofSize: TypeScale.large, weight: .semibold).capHeight
    let group: ResultGroup
    let isOpen: Bool
    let toggle: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .foregroundStyle(Color.quiet)
                    .frame(width: 10)
                    // Centred on the title's capitals, not sat on its baseline (it looked low).
                    .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + Self.titleCapHeight / 2 }
                Text(group.title)
                    .font(.system(size: TypeScale.large, weight: .semibold))
                    .foregroundStyle(hover ? Color.strong : Color.soft)
                Text("\(group.cards.count)")
                    .font(.system(size: TypeScale.body).monospacedDigit())
                    .foregroundStyle(Color.listNumber)
                Text(group.note)
                    .font(.system(size: TypeScale.small))
                    .foregroundStyle(Color.quiet)
                    .lineLimit(1)
                    .opacity(hover || isOpen ? 1 : 0)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(group.title), \(group.cards.count) annunci")
        .accessibilityValue(isOpen ? "Aperta" : "Chiusa")
        .onHover { h in withAnimation(Motion.hover) { hover = h } }
    }
}

// MARK: Card

/// Opens the description popup of the tab the card is in.
struct OpenDescriptionAction: Sendable {
    let run: @MainActor @Sendable (Listing) -> Void
    @MainActor func callAsFunction(_ l: Listing) { run(l) }
}

private struct OpenDescriptionKey: EnvironmentKey {
    static let defaultValue = OpenDescriptionAction { _ in }
}

extension EnvironmentValues {
    var openDescription: OpenDescriptionAction {
        get { self[OpenDescriptionKey.self] }
        set { self[OpenDescriptionKey.self] = newValue }
    }
}

struct ListingCard: View, Equatable {
    let data: CardData
    @State private var hover = false
    /// Every photo, once asked for (Subito has them already, Vinted reads its item page).
    @State private var photos: [URL]?
    @State private var index = 0
    @State private var loadingPhotos = false
    @State private var photoTask: Task<Void, Never>?
    @Environment(\.openDescription) private var openDescription

    nonisolated static func == (a: ListingCard, b: ListingCard) -> Bool { a.data == b.data }

    private var listing: Listing { data.listing }
    private var shownURL: URL? {
        if let photos, !photos.isEmpty { return photos[min(index, photos.count - 1)] }
        return listing.imageURLs.first
    }
    /// Vinted does not say how many photos there are until the item page is read.
    private var mayHaveMore: Bool {
        if let photos { return photos.count > 1 }
        return listing.site == .vinted || listing.imageURLs.count > 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            photo
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(data.price)
                    .font(.system(size: TypeScale.large, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.strong)
                if let delta = data.delta { Text(delta).font(.system(size: TypeScale.small).monospacedDigit()).foregroundStyle(Color.quiet) }
                Spacer(minLength: 4)
                Text(data.postedLabel)
                    .lineLimit(1)
                    .font(.system(size: TypeScale.small, weight: .medium))
                    .foregroundStyle(Color.quiet)
            }
            .padding(.top, 10)
            Text(listing.title)
                .font(.system(size: TypeScale.body))
                .foregroundStyle(hover ? Color.strong : Color.soft)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(.top, 3)
            if let d = data.snippet {
                Text(d)
                    .font(.system(size: TypeScale.small))
                    .foregroundStyle(Color.quiet)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .padding(.top, 4)
            }
            if !data.meta.isEmpty {
                Text(data.meta)
                    .font(.system(size: TypeScale.small))
                    .foregroundStyle(Color.quiet)
                    .lineLimit(1)
                    .padding(.top, 4)
            }
            if !data.chips.isEmpty {
                HStack(spacing: 4) {
                    ForEach(data.chips, id: \.self) { Chip(text: $0) }
                }
                .padding(.top, 6)
            }
        }
        .contentShape(Rectangle())
        // The arrows and the description button are buttons of their own: a click on them does
        // not reach this.
        .onTapGesture { openDescription(listing) }
        .onHover { h in withAnimation(Motion.hover) { hover = h } }
        .contextMenu {
            Button("Apri nel browser") {
                Browser.open([listing.url])
                if let tab = AppModel.shared.selected { AppModel.shared.taste.record(listing, weight: 2, in: tab) }
            }
            SaveMenuItem(listing: listing)
            Button("Copia link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(listing.url.absoluteString, forType: .string)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Apri anteprima") { openDescription(listing) }
        .onDisappear {
            photoTask?.cancel()
            photoTask = nil
        }
    }

    private var photo: some View {
        // The same view for every photo: replacing it would reset the hover under the pointer
        // and hide the arrows after each press.
        ListingImage(url: shownURL)
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.edge, lineWidth: 1))
            // The shadow belongs to a plain shape behind the photo: much cheaper than a
            // shadow of the photo itself, and it does not change on hover.
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.page).shadow(color: Color.shadow, radius: 2, y: 1))
            .overlay(alignment: .topLeading) {
                if data.isNew { Chip(text: "nuovo", strong: true).padding(8) }
            }
            .overlay(alignment: .bottomLeading) { TraitRow(listing: listing, traits: data.traits) }
            .overlay { if hover { photoControls.transition(.opacity) } }
            .overlay { SavedRing(listing: listing) }
            .overlay(alignment: .topTrailing) {
                SaveMark(listing: listing, cardHover: hover)
                    .padding([.top, .trailing], 8 - PhotoArrow.slop)
            }
            .scaleEffect(hover && !Motion.reduceMotion ? 1.015 : 1)
    }

    private var photoControls: some View {
        ZStack {
            if mayHaveMore {
                HStack {
                    PhotoArrow(symbol: "chevron.left", label: "Foto precedente", busy: false) { step(-1) }
                    Spacer()
                    PhotoArrow(symbol: "chevron.right", label: "Foto successiva", busy: loadingPhotos) { step(1) }
                }
                .padding(.horizontal, 8 - PhotoArrow.slop)
            }
            VStack {
                Spacer()
                if let photos, photos.count > 1 {
                    Text("\(index + 1)/\(photos.count)")
                        .font(.system(size: TypeScale.small, weight: .semibold).monospacedDigit())
                        .foregroundStyle(PhotoInk.color)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(PhotoChip(shape: Capsule()))
                        // Clear of the stickers on the left.
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(8)
        }
    }

    /// The next or previous photo; the full list is asked for at the first press.
    private func step(_ delta: Int) {
        if let photos {
            guard photos.count > 1 else { return }
            index = (index + delta + photos.count) % photos.count
            return
        }
        guard !loadingPhotos else { return }
        loadingPhotos = true
        photoTask?.cancel()
        photoTask = Task {
            do {
                let all = try await DetailsStore.shared.photos(listing, browser: AppModel.shared.vinted)
                guard !Task.isCancelled else { loadingPhotos = false; return }
                loadingPhotos = false
                photos = all
                if all.count > 1 { index = (delta + all.count) % all.count }
            } catch {
                // Not stored: the next press tries again. A human check goes to the user.
                loadingPhotos = false
                guard !Task.isCancelled else { return }
                if case .needsVerification? = error as? SiteError {
                    AppModel.shared.verificationTab = nil
                    AppModel.shared.verification = .vinted
                }
            }
        }
    }
}

/// Controls drawn on a photo: always a light chip with dark ink and a firm shadow, whatever the
/// photo and the appearance, so they read on dark and light pictures alike.
enum PhotoInk {
    static let color = Color(white: 0.13)
}

struct PhotoChip<S: InsettableShape>: View {
    let shape: S
    var strong = false

    var body: some View {
        shape.fill(Color(white: strong ? 1 : 0.97).opacity(0.96))
            .overlay(shape.strokeBorder(Color.black.opacity(0.10), lineWidth: 0.75))
            .shadow(color: .black.opacity(strong ? 0.45 : 0.35), radius: strong ? 4 : 3, y: 1)
    }
}

/// "+" on the photo puts the listing in this tab's list; it turns into an x (always visible
/// then), and pressing it again takes it out.
private struct SaveMark: View {
    let listing: Listing
    let cardHover: Bool
    @Environment(BrowserTab.self) private var tab
    @State private var hover = false

    var body: some View {
        let saved = tab.isSaved(listing.id)
        if saved || cardHover {
            Button { tab.toggleSaved(listing) } label: {
                // The same "+" turned a quarter: an x that takes it out again.
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
                    .rotationEffect(.degrees(saved ? 45 : 0))
                    .foregroundStyle(PhotoInk.color)
                    .frame(width: 24, height: 24)
                    .background(PhotoChip(shape: Circle(), strong: hover))
                    .padding(PhotoArrow.slop)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(saved ? "Togli dalla lista" : "Aggiungi alla lista")
            .accessibilityLabel(saved ? "Togli dalla lista" : "Aggiungi alla lista")
            .onHover { h in withAnimation(Motion.hover) { hover = h } }
            .transition(.opacity)
        }
    }
}

/// The stickers on a photo: those from the words, plus "foto diversa" once the tab's photo
/// check has found it (it comes later, so it is read from the tab, not from the card's data).
private struct TraitRow: View {
    let listing: Listing
    let traits: [ListingTrait]
    @Environment(BrowserTab.self) private var tab

    var body: some View {
        let shown = tab.oddPhotos.contains(listing.id) ? ListingTrait.withOddPhoto(traits) : traits
        if !shown.isEmpty {
            HStack(spacing: 4) {
                ForEach(shown.prefix(4), id: \.self) { TraitBadge(trait: $0) }
            }
            .padding(8)
            .transition(.opacity)
        }
    }
}

/// A listing in the tab's list has its photo framed in white.
private struct SavedRing: View {
    let listing: Listing
    @Environment(BrowserTab.self) private var tab

    var body: some View {
        if tab.isSaved(listing.id) {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.white, lineWidth: 3)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.25), radius: 2, y: 0.5)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }
}

private struct SaveMenuItem: View {
    let listing: Listing
    @Environment(BrowserTab.self) private var tab

    var body: some View {
        Button(tab.isSaved(listing.id) ? "Togli dalla lista" : "Aggiungi alla lista") { tab.toggleSaved(listing) }
    }
}

private struct PhotoArrow: View {
    static let slop: CGFloat = 8
    let symbol: String
    let label: String
    let busy: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            ZStack {
                if busy { Spinner(size: 10, color: PhotoInk.color) } else {
                    Image(systemName: symbol).font(.system(size: 10, weight: .bold))
                }
            }
            .foregroundStyle(PhotoInk.color.opacity(hover ? 1 : 0.8))
            .frame(width: 24, height: 24)
            .background(PhotoChip(shape: Circle(), strong: hover))
            // A 24 pt circle, a 40 pt target: a near miss must not open the listing.
            .padding(Self.slop)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .onHover { h in withAnimation(Motion.hover) { hover = h } }
    }
}

struct Chip: View {
    let text: String
    var strong = false

    var body: some View {
        Text(text)
            .font(.system(size: TypeScale.small, weight: .medium))
            .foregroundStyle(strong ? Color.window : Color.soft)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(strong ? Color.strong : Color.primary.opacity(0.08)))
    }
}
