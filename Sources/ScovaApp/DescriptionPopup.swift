import AppKit
import NaturalLanguage
import ScovaCore
import SwiftUI
import Translation

/// The full text of a listing over a dimmed page. Closed by the x at the top left, a click
/// outside, or Esc. Vinted's text is read from its item page the first time.
struct DescriptionPopup: View {
    let model: AppModel
    let tab: BrowserTab
    let listing: Listing
    let traits: [ListingTrait]
    let close: () -> Void

    enum Load { case loading, done(String?), failed(SiteError?) }
    @State private var state: Load = .loading
    @State private var attempt = 0
    /// On request only: the text in Italian, by macOS's own on-device translation.
    @State private var translated: String?
    @State private var showTranslation = false
    @State private var translating = false
    @State private var translationNote: String?
    @State private var translation: TranslationSession.Configuration?
    /// Precomputed once when the text arrives (never re-run NLLanguageRecognizer/TraitDetector in body).
    @State private var canTranslate = false
    @State private var resolvedTraits: [ListingTrait]?

    /// Available height of the overlay container so the panel never overflows a minimum-height window.
    @State private var containerHeight: CGFloat = 700

    var body: some View {
        ZStack {
            // An AppKit view: it takes the click that closes, and the scroll wheel too, so the
            // list behind stays still without being told (telling it rebuilt the grid).
            DimLayer(onClick: close)
                .accessibilityLabel("Chiudi")
            panel
                .frame(maxWidth: 620)
                .padding(.horizontal, 48)
                .padding(.vertical, 32)
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { h in
            containerHeight = h
        }
        .task(id: attempt) { await load() }
        .translationTask(translation) { session in
            guard case let .done(text?) = state else { translating = false; return }
            nonisolated(unsafe) let session = session
            do {
                let r = try await session.translate(text)
                translated = r.targetText
                withAnimation(Motion.standard) { showTranslation = true }
                translationNote = nil
            } catch {
                translationNote = "Traduzione non disponibile per questa lingua"
            }
            translating = false
        }
    }

    /// The user's first preferred language: the one translations go to.
    static var userLanguage: Locale.Language {
        Locale.Language(identifier: Locale.preferredLanguages.first ?? "it")
    }

    static var userLanguageName: String {
        let code = userLanguage.languageCode?.identifier ?? "it"
        return Locale.current.localizedString(forLanguageCode: code) ?? code
    }

    /// Translation is offered only for a text that is clearly in another language.
    static func needsTranslation(_ text: String) -> Bool {
        let r = NLLanguageRecognizer()
        r.processString(text)
        guard let lang = r.dominantLanguage, lang != .undetermined else { return false }
        let mine = userLanguage.languageCode?.identifier ?? "it"
        return lang.rawValue.prefix(2) != mine.prefix(2)
    }

    private func toggleTranslation() {
        if translated != nil {
            withAnimation(Motion.standard) { showTranslation.toggle() }
            return
        }
        guard !translating else { return }
        translating = true
        translationNote = nil
        if translation == nil {
            translation = TranslationSession.Configuration(target: Self.userLanguage)
        } else {
            translation?.invalidate()
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                IconButton(symbol: "xmark", size: 26, symbolSize: 11, weight: .bold, label: "Chiudi", action: close)
                    .keyboardShortcut(.cancelAction)
                    .padding(.leading, -6)
                    .padding(.top, -4)
                Spacer()
                Text(listing.site.displayName)
                    .font(.system(size: TypeScale.small, weight: .medium))
                    .foregroundStyle(Color.quiet)
            }
            Text(listing.title)
                .font(.system(size: TypeScale.large + 2, weight: .semibold))
                .foregroundStyle(Color.strong)
                .textSelection(.enabled)
                .padding(.top, 6)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(listing.price?.formatted ?? "senza prezzo")
                    .font(.system(size: TypeScale.large, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.strong)
                if !meta.isEmpty {
                    Text(meta)
                        .font(.system(size: TypeScale.small))
                        .foregroundStyle(Color.quiet)
                        .lineLimit(1)
                }
            }
            .padding(.top, 4)
            if !shownTraits.isEmpty {
                FlowLayout(spacing: 5) {
                    ForEach(shownTraits, id: \.self) { TraitLabel(trait: $0) }
                }
                .padding(.top, 10)
            }
            Hairline().padding(.top, 14)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
            Hairline()
            HStack(spacing: 6) {
                if canTranslate {
                    if translating {
                        Spinner().frame(width: 30, height: 30)
                    } else {
                        IconButton(symbol: "translate", size: 30, symbolSize: 14,
                                   label: showTranslation ? "Mostra originale" : "Traduci in \(Self.userLanguageName)") { toggleTranslation() }
                            .background(Circle().fill(Color.primary.opacity(showTranslation ? 0.12 : 0)))
                    }
                    if let note = translationNote {
                        Text(note).font(.system(size: TypeScale.small)).foregroundStyle(Color.quiet)
                    }
                }
                Spacer()
                IconButton(symbol: "plus", size: 30, symbolSize: 14,
                           rotation: tab.isSaved(listing.id) ? 45 : 0,
                           label: tab.isSaved(listing.id) ? "Togli dalla lista" : "Aggiungi alla lista") { tab.toggleSaved(listing) }
                LightCircleButton(symbol: "arrow.up.right", size: 30, label: "Apri l'annuncio nel browser") {
                    Browser.open([listing.url])
                    model.taste.record(listing, weight: 2, in: tab)
                }
            }
            .padding(.top, 10)
            .padding(.leading, -6)
        }
        .padding(.horizontal, 22)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.page)
                .shadow(color: .black.opacity(0.28), radius: 24, y: 8)
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.edge, lineWidth: 1))
        )
        .fixedSize(horizontal: false, vertical: true)
        // Clicks on the panel stay on the panel.
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .onTapGesture {}
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .loading:
            HStack(spacing: 8) {
                Spinner()
                Text(listing.site == .vinted ? "Leggo la descrizione su Vinted" : "Carico")
                    .font(.system(size: TypeScale.body))
                    .foregroundStyle(Color.quiet)
            }
            .padding(.vertical, 24)
        case let .done(text):
            if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ScrollView {
                    Text(((showTranslation ? translated : nil) ?? text).trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(.system(size: TypeScale.body))
                        .foregroundStyle(Color.soft)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 14)
                        .overlayScroller()
                }
                .frame(maxHeight: max(72, min(520, containerHeight - 64 - (shownTraits.isEmpty ? 195 : 235) - (listing.title.count > 60 ? 28 : 0))))
                .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("L'annuncio non ha una descrizione")
                    .font(.system(size: TypeScale.body))
                    .foregroundStyle(Color.quiet)
                    .padding(.vertical, 24)
            }
        case let .failed(error):
            VStack(alignment: .leading, spacing: 8) {
                if case .needsVerification? = error {
                    Text("Vinted chiede di confermare che sei una persona")
                        .font(.system(size: TypeScale.body))
                        .foregroundStyle(Color.soft)
                    HStack(spacing: 4) {
                        QuietButton(title: "Apri la verifica") {
                            model.verificationTab = nil
                            model.verification = .vinted
                        }
                        QuietButton(title: "Riprova") { attempt += 1 }
                    }
                    .padding(.leading, -8)
                } else {
                    Text("Non sono riuscito a leggere la descrizione")
                        .font(.system(size: TypeScale.body))
                        .foregroundStyle(Color.soft)
                    QuietButton(title: "Riprova") { attempt += 1 }
                        .padding(.leading, -8)
                }
            }
            .padding(.vertical, 18)
        }
    }

    /// Once Vinted's full text is in, the stickers are read once in `applyLoadedText` (not in body).
    private var shownTraits: [ListingTrait] {
        let base = resolvedTraits ?? traits
        return tab.oddPhotos.contains(listing.id) ? ListingTrait.withOddPhoto(base) : base
    }

    private func applyLoadedText(_ text: String?) {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        canTranslate = !trimmed.isEmpty && Self.needsTranslation(trimmed)
        if listing.site == .vinted, let text {
            var full = listing
            full.description = text
            resolvedTraits = TraitDetector.traits(of: full).sorted { $0.order < $1.order }
        }
    }

    private var meta: String {
        var parts: [String] = []
        if let c = listing.condition, !c.isEmpty { parts.append(c) }
        if let l = listing.location, !l.isEmpty { parts.append(l) }
        if let d = listing.postedAt { parts.append("caricato " + DateText.when(d)) }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        if listing.site != .vinted {
            applyLoadedText(listing.description)
            state = .done(listing.description)
            return
        }
        if let d = DetailsStore.shared.cached(listing) {
            let text = d.description ?? listing.description
            applyLoadedText(text)
            state = .done(text)
            return
        }
        withAnimation(Motion.standard) { state = .loading }
        do {
            let text = try await DetailsStore.shared.fullDescription(listing, browser: model.vinted)
            applyLoadedText(text)
            withAnimation(Motion.standard) { state = .done(text) }
        } catch {
            withAnimation(Motion.standard) { state = .failed(error as? SiteError) }
        }
    }
}

/// Lays its children out in rows, wrapping to the next row when one is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for (i, v) in subviews.enumerated() {
            let size = v.sizeThatFits(.unspecified)
            if !rows[rows.count - 1].items.isEmpty && rows[rows.count - 1].width + spacing + size.width > width {
                rows.append(Row())
            }
            var r = rows[rows.count - 1]
            r.width += (r.items.isEmpty ? 0 : spacing) + size.width
            r.height = max(r.height, size.height)
            r.items.append(i)
            rows[rows.count - 1] = r
        }
        return rows.filter { !$0.items.isEmpty }
    }
}

/// The dimmed page behind the popup.
struct DimLayer: NSViewRepresentable {
    let onClick: () -> Void

    func makeNSView(context: Context) -> DimView {
        let v = DimView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.32).cgColor
        v.onClick = onClick
        return v
    }

    func updateNSView(_ v: DimView, context: Context) { v.onClick = onClick }

    final class DimView: NSView {
        var onClick: (() -> Void)?
        override func mouseDown(with event: NSEvent) {}
        override func mouseUp(with event: NSEvent) { onClick?() }
        override func scrollWheel(with event: NSEvent) {}
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}
