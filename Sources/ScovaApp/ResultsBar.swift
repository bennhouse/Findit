import AppKit
import ScovaCore
import SwiftUI

/// The bar under the tabs: the search's name in a box on the left half, the
/// listings saved in this tab on the right half.
struct ResultsBar: View {
    let model: AppModel
    let tab: BrowserTab

    var body: some View {
        HStack(spacing: 20) {
            HStack(spacing: 8) {
                NavButtons(model: model, tab: tab)
                SearchNameBox(query: tab.query, editRequest: tab.editQueryRequest) { model.search($0, in: tab) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SavedTray(tab: tab)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: SavedTile.height)
        .padding(.horizontal, 28)
        .padding(.vertical, 12)
        .animation(Motion.standard, value: tab.status)
    }
}

/// Browser-style back and forward buttons to the left of the search bar.
struct NavButtons: View {
    let model: AppModel
    let tab: BrowserTab

    private var backLabel: String {
        if let prev = tab.backStack.last { return "Indietro: \(prev.title)" }
        return "Indietro"
    }

    private var forwardLabel: String {
        if let next = tab.forwardStack.last { return "Avanti: \(next.title)" }
        return "Avanti"
    }

    var body: some View {
        HStack(spacing: 2) {
            NavButton(symbol: "chevron.left", label: backLabel, enabled: tab.canGoBack) {
                model.goBack(in: tab)
            }
            NavButton(symbol: "chevron.right", label: forwardLabel, enabled: tab.canGoForward) {
                model.goForward(in: tab)
            }
        }
        .padding(.leading, -6)
    }
}

private struct NavButton: View {
    let symbol: String
    let label: String
    let enabled: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(enabled ? (hover ? Color.strong : Color.soft) : Color.primary.opacity(0.22))
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.primary.opacity(enabled && hover ? 0.10 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(label)
        .accessibilityLabel(label)
        .onHover { h in withAnimation(Motion.hover) { hover = h } }
    }
}

/// The search's name in a raised box like the start page's field: click to change it, Return
/// searches the new name in this tab, Esc or a click elsewhere leaves it as it was.
struct SearchNameBox: View {
    let query: String
    let editRequest: Int
    let submit: (String) -> Void
    @State private var editing = false
    @State private var text = ""
    @State private var hover = false

    private let font = Font.system(size: TypeScale.large, weight: .semibold)

    var body: some View {
        HStack(spacing: 9) {
            // Always the magnifier: the tab and the status line already show the search running.
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.quiet)
                .frame(width: 16)
            if editing {
                EndCursorTextField(
                    text: $text,
                    placeholder: "Cosa cerchi",
                    onSubmit: {
                        let new = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        editing = false
                        if !new.isEmpty && new != query { submit(new) }
                    },
                    onCancel: { editing = false }
                )
            } else {
                Text(query)
                    .font(font)
                    .foregroundStyle(Color.strong)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "pencil")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.quiet)
                    .opacity(hover ? 1 : 0)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .frame(maxWidth: .infinity, alignment: .leading)
        .raised(RoundedRectangle(cornerRadius: 10), strong: editing)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(editing ? 0.14 : 0), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture {
            guard !editing else { return }
            text = query
            editing = true
        }
        .onChange(of: query) { _, _ in
            if editing { editing = false }
        }
        .onChange(of: editRequest) { _, _ in
            text = query
            editing = true
        }
        .onHover { h in withAnimation(Motion.hover) { hover = h } }
        .help("Modifica la ricerca (⌘L)")
        .accessibilityLabel("Ricerca: \(query)")
        .accessibilityAction(named: "Modifica la ricerca") {
            text = query
            editing = true
        }
    }
}

/// AppKit text field that takes focus on mount with the insertion point at the end of the text
/// instead of selecting the entire word (AppKit's default on becomeFirstResponder).
private struct EndCursorTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onSubmit: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.stringValue = text
        field.placeholderString = placeholder
        field.font = NSFont.systemFont(ofSize: TypeScale.large, weight: .semibold)
        field.textColor = .labelColor
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text, field.currentEditor() == nil {
            field.stringValue = text
        }
    }

    final class Field: NSTextField {
        private var didFocus = false

        override var intrinsicContentSize: NSSize {
            var size = super.intrinsicContentSize
            size.width = NSView.noIntrinsicMetric
            return size
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, !didFocus else { return }
            didFocus = true
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window else { return }
                if window.makeFirstResponder(self), let editor = self.currentEditor() as? NSTextView {
                    let end = (editor.string as NSString).length
                    editor.selectedRange = NSRange(location: end, length: 0)
                }
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: EndCursorTextField
        private var ended = false

        init(_ parent: EndCursorTextField) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                ended = true
                parent.onSubmit()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                ended = true
                parent.onCancel()
                return true
            }
            return false
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard !ended else { return }
            ended = true
            DispatchQueue.main.async { self.parent.onCancel() }
        }
    }
}

// MARK: Saved listings

/// The listings put aside with "+": numbered tiles with photo, price and site; empty slots
/// say how to fill them. "Apri tutti" opens each one in its own browser tab.
struct SavedTray: View {
    let tab: BrowserTab
    /// Boxes shown when the list is short: two, empty ones dashed.
    private let slots = 2
    private let spacing: CGFloat = 8
    private let button: CGFloat = 30
    private let gap: CGFloat = 8
    @State private var width: CGFloat = 0

    private var idealEmptyWidth: CGFloat { CGFloat(slots) * (SavedTile.width + spacing) - spacing }
    private var emptyWellWidth: CGFloat { width > 0 ? min(idealEmptyWidth, max(0, width - 4)) : idealEmptyWidth }
    /// Empty: one wide well. Otherwise the tiles and always one free place after them.
    private var boxes: Int { tab.saved.isEmpty ? slots : tab.saved.count + 1 }
    /// Where the open-all button sits: right after the last box, until it reaches the end of
    /// the tray; from there on it stays put over the list, which scrolls under it.
    private var buttonX: CGFloat {
        let afterLast = 2 + CGFloat(boxes) * (SavedTile.width + spacing) - spacing + gap
        return max(0, min(afterLast, width - button))
    }
    private var overflows: Bool {
        guard !tab.saved.isEmpty else { return false }
        return buttonX < 2 + CGFloat(boxes) * (SavedTile.width + spacing) - spacing + gap
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: spacing) {
                ForEach(Array(tab.saved.enumerated()), id: \.element.id) { i, l in
                    SavedTile(number: i + 1, listing: l, tab: tab)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
                if tab.saved.isEmpty {
                    // One quiet well across both places, saying where the listings come from.
                    HStack(spacing: 0) {
                        Text("Salva qui gli annunci con il + sulle foto")
                            .font(.system(size: TypeScale.small, weight: .medium))
                            .foregroundStyle(Color.quiet)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .frame(width: emptyWellWidth, height: SavedTile.height)
                    .background(EmptyWell())
                    .transition(.opacity)
                } else {
                    EmptyWell().frame(width: SavedTile.width, height: SavedTile.height)
                }
            }
            .padding(.vertical, 3)
            .padding(.leading, 2)
            // Room for the button: scrolled to the end, the last tile sits left of it.
            .padding(.trailing, tab.saved.isEmpty ? 2 : gap + button + 2)
        }
        .scrollDisabled(!overflows)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.9),
                                     .init(color: .black.opacity(overflows ? 0 : 1), location: 1)],
                             startPoint: .leading, endPoint: .trailing))
        .overlay(alignment: .leading) {
            if !tab.saved.isEmpty {
                LightCircleButton(symbol: "arrow.up.right", size: button, label: "Apri tutti gli annunci della lista nel browser") {
                    Browser.open(tab.saved.map(\.url))
                }
                    .offset(x: buttonX)
                    .transition(.opacity)
            }
        }
        .animation(Motion.standard, value: tab.saved.count)
    }
}

/// An empty place in the list: a faint sunken fill, no outline.
private struct EmptyWell: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(Color.primary.opacity(0.035))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.05), lineWidth: 1))
    }
}

/// A light round button for "open in the browser" (one listing or all of them): the same
/// light as the tiles' numbers, so it reads over tiles and in either appearance.
struct LightCircleButton: View {
    let symbol: String
    var size: CGFloat = 30
    let label: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(Color(white: 0.15))
                .frame(width: size, height: size)
                .background(Circle().fill(Color(white: hover ? 1 : 0.97))
                    .shadow(color: .black.opacity(hover ? 0.38 : 0.3), radius: hover ? 3 : 2, y: 0.5))
                .overlay(Circle().strokeBorder(Color.black.opacity(0.1), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(Motion.hover) { hover = h } }
        .help(label)
        .accessibilityLabel(label)
    }
}

struct SavedTile: View {
    static let width: CGFloat = 146
    static let height: CGFloat = 46
    let number: Int
    let listing: Listing
    let tab: BrowserTab
    @State private var hover = false
    @Environment(\.openDescription) private var openDescription

    var body: some View {
        HStack(spacing: 8) {
            ListingImage(url: listing.imageURLs.first)
                .frame(width: Self.height - 8, height: Self.height - 8)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(alignment: .topLeading) {
                    Text("\(number)")
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .foregroundStyle(Color(white: 0.15))
                        .frame(minWidth: 15, minHeight: 15)
                        .background(Circle().fill(Color(white: 0.97)).shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5))
                        .padding(-3)
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(listing.price?.formatted ?? "senza prezzo")
                    .font(.system(size: TypeScale.body, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.strong)
                    .lineLimit(1)
                Text(listing.site.displayName)
                    .font(.system(size: TypeScale.small))
                    .foregroundStyle(Color.quiet)
            }
            Spacer(minLength: 0)
        }
        .padding(4)
        .frame(width: Self.width, height: Self.height)
        .raised(RoundedRectangle(cornerRadius: 10), strong: hover)
        .overlay(alignment: .topTrailing) {
            if hover {
                Button { tab.toggleSaved(listing) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(Color.soft)
                        .frame(width: 16, height: 16)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(4)
                .help("Togli dalla lista")
                .accessibilityLabel("Togli dalla lista")
                .transition(.opacity)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture { openDescription(listing) }
        .onHover { h in withAnimation(Motion.hover) { hover = h } }
        .contextMenu {
            Button("Apri nel browser") { Browser.open([listing.url]) }
            Button("Togli dalla lista") { tab.toggleSaved(listing) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(number). \(listing.title), \(listing.price?.formatted ?? "senza prezzo"), \(listing.site.displayName)")
        .accessibilityAction(named: "Apri anteprima") { openDescription(listing) }
        .accessibilityAction(named: "Togli dalla lista") { tab.toggleSaved(listing) }
        .help(listing.title)
    }
}

// MARK: Summary row

/// The search's summary on the left and the order on the right: the first row of the list, so
/// it scrolls away with it. While a search runs, the live count per site.
struct ResultsInfo: View {
    let model: AppModel
    let tab: BrowserTab
    @Binding var sort: ResultsPage.SortOrder
    /// Given, not read from the tab: inside the list, a status set in the same instant as the
    /// list arrived did not reach this view (it stayed on the progress line).
    let status: BrowserTab.Status

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                statusLine
                    .frame(maxWidth: .infinity, alignment: .leading)
                if tab.outcome != nil {
                    SortPicker(sort: $sort)
                }
            }
            if let site = verificationSite {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.shield")
                        .font(.system(size: TypeScale.body))
                    Text("\(site.displayName) chiede di confermare che sei una persona")
                        .font(.system(size: TypeScale.body))
                    QuietButton(title: "Apri la verifica") {
                        model.verificationTab = tab.id
                        model.verification = site
                    }
                }
                .foregroundStyle(Color.soft)
                .transition(.opacity)
            }
            if status != .running, let failures = nonVerificationFailures, !failures.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: TypeScale.small))
                    Text(failures.joined(separator: " · "))
                        .font(.system(size: TypeScale.small))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Color.soft)
                .help(failures.joined(separator: "\n"))
                .transition(.opacity)
            }
        }
        .animation(Motion.standard, value: status)
    }

    private var verificationSite: Site? {
        let sites = status == .running
            ? Set(tab.progress.sites.filter(\.value.needsVerification).keys)
            : (tab.outcome?.needsVerification ?? [])
        return sites.sorted(by: { $0.rawValue < $1.rawValue }).first
    }

    private var nonVerificationFailures: [String]? {
        guard let o = tab.outcome else { return nil }
        return o.failures
            .sorted(by: { $0.key.rawValue < $1.key.rawValue })
            .filter { !o.needsVerification.contains($0.key) }
            .map(\.value)
    }

    @ViewBuilder private var statusLine: some View {
        switch status {
        case .running:
            HStack(spacing: 14) {
                RefreshButton(running: true) { model.stop(tab) }
                ForEach(Site.allCases.filter { tab.progress.sites[$0] != nil }, id: \.self) { site in
                    if let s = tab.progress.sites[site] {
                        Text("\(site.displayName) \(s.found)\(s.finished ? "" : "…")")
                            .lineLimit(1)
                            .foregroundStyle(s.failed == nil ? Color.soft : Color.quiet)
                            .contentTransition(.numericText())
                    }
                }
                if tab.progress.phase == 2 {
                    Text(tab.progress.aliases.isEmpty ? "seconda passata" : "seconda passata, anche \(tab.progress.aliases.joined(separator: ", "))")
                        .foregroundStyle(Color.quiet)
                        .lineLimit(1)
                }
            }
            .font(.system(size: TypeScale.body).monospacedDigit())
            .animation(Motion.standard, value: tab.progress)
        default:
            HStack(spacing: 14) {
                RefreshButton(running: false) { model.search(tab.query, in: tab) }
                if let o = tab.outcome {
                    summary(o)
                } else if status == .stopped {
                    Text("Ricerca fermata").font(.system(size: TypeScale.body)).foregroundStyle(Color.quiet)
                }
            }
        }
    }

    private func summary(_ o: SearchOutcome) -> some View {
        var parts: [String] = []
        // "Clean": the product itself, no accessory, odd price or declared problem.
        parts.append("\(o.listings.count) annunci, \(o.cleanCount) senza segnali strani")
        if let m = o.medianPrice { parts.append("prezzo mediano \(Money(amount: m, currency: "EUR").formatted)") }
        if o.fromHistory {
            parts.append("salvata \(HistoryRow.when(o.date))")
        } else if let s = o.seconds {
            parts.append("\(s) s")
        }
        if status == .stopped { parts.append("fermata") }
        return Text(parts.joined(separator: " · "))
            .font(.system(size: TypeScale.body).monospacedDigit())
            .foregroundStyle(Color.quiet)
            .lineLimit(1)
            .help("Senza segnali strani: il prodotto cercato, non un accessorio, con un prezzo normale e nessun problema dichiarato")
    }
}

/// Opens listings in the site's installed app or web app (Safari Web App, Chromium PWA, or
/// native Universal Link handler) when present on the Mac, falling back to the default browser.
/// Only http/https URLs are opened; app discovery runs off the main thread and is cached.
enum Browser {
    private enum Target: Hashable {
        case app(URL)
        case system
    }

    private struct WebApp: Sendable {
        let host: String
        let app: URL
    }

    private actor WebAppCache {
        static let shared = WebAppCache()
        private var cached: [WebApp] = []
        private var lastScan: Date = .distantPast
        private let ttl: TimeInterval = 60

        func webApps() -> [WebApp] {
            let now = Date()
            if now.timeIntervalSince(lastScan) < ttl { return cached }
            cached = Browser.scanInstalledWebApps()
            lastScan = now
            return cached
        }
    }

    static func open(_ urls: [URL]) {
        let safeURLs = urls.filter(\.isSafeWebURL)
        guard !safeURLs.isEmpty else { return }
        Task(priority: .userInitiated) {
            let webApps = await WebAppCache.shared.webApps()
            await MainActor.run {
                openResolved(safeURLs, webApps: webApps)
            }
        }
    }

    @MainActor
    private static func openResolved(_ urls: [URL], webApps: [WebApp]) {
        let defaultBrowser = URL(string: "https://example.com").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }

        var order: [Target] = []
        var groups: [Target: [URL]] = [:]
        for url in urls {
            let target = resolveTarget(for: url, webApps: webApps, defaultBrowser: defaultBrowser)
            if groups[target] == nil { order.append(target) }
            groups[target, default: []].append(url)
        }

        for target in order {
            guard let batch = groups[target], !batch.isEmpty else { continue }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            switch target {
            case let .app(appURL):
                NSWorkspace.shared.open(batch, withApplicationAt: appURL, configuration: config)
            case .system:
                for url in batch {
                    NSWorkspace.shared.open(url, configuration: config)
                }
            }
        }
    }

    private static func resolveTarget(for url: URL, webApps: [WebApp], defaultBrowser: URL?) -> Target {
        if let host = url.host.map(normalizeHost),
           let match = webApps.first(where: { host == $0.host || host.hasSuffix("." + $0.host) }) {
            return .app(match.app)
        }
        if let handler = NSWorkspace.shared.urlForApplication(toOpen: url),
           handler != defaultBrowser {
            return .app(handler)
        }
        return .system
    }

    private static func normalizeHost(_ host: String) -> String {
        var h = host.lowercased()
        for prefix in ["www.", "m."] where h.hasPrefix(prefix) {
            h.removeFirst(prefix.count)
        }
        return h
    }

    /// Finds installed Safari Web Apps and Chromium/Chrome/Edge/Brave PWAs on this Mac.
    private static func scanInstalledWebApps() -> [WebApp] {
        let fm = FileManager.default
        let homeApps = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        var searchDirs: [URL] = [
            homeApps,
            homeApps.appendingPathComponent("Web Apps", isDirectory: true),
            URL(fileURLWithPath: "/Applications", isDirectory: true),
        ]
        // Include browser PWA subfolders such as "~/Applications/Chrome Apps.localized".
        if let entries = try? fm.contentsOfDirectory(at: homeApps, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for dir in entries where dir.pathExtension.isEmpty && dir.lastPathComponent.contains("Apps") {
                searchDirs.append(dir)
            }
        }

        var result: [WebApp] = []
        var seen = Set<String>()
        for dir in searchDirs {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for item in items where item.pathExtension == "app" {
                let path = item.standardizedFileURL.path
                guard seen.insert(path).inserted else { continue }
                guard let host = webAppHost(for: item) else { continue }
                result.append(WebApp(host: host, app: item))
            }
        }
        return result
    }

    private static func webAppHost(for appURL: URL) -> String? {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let dict = NSDictionary(contentsOf: plistURL) as? [String: Any] else { return nil }

        // Safari Web App (macOS Sonoma+ "Add to Dock"): Manifest.start_url or WKPushBundleMetadata.manifestId.
        if let manifest = dict["Manifest"] as? [String: Any],
           let start = manifest["start_url"] as? String,
           let host = URL(string: start)?.host {
            return normalizeHost(host)
        }
        if let push = dict["WKPushBundleMetadata"] as? [String: Any],
           let manifestId = push["manifestId"] as? String,
           let host = URL(string: manifestId)?.host {
            return normalizeHost(host)
        }
        // Chrome / Chromium / Brave / Edge / Vivaldi PWA shortcut app.
        if let shortcut = dict["CrAppModeShortcutURL"] as? String,
           let host = URL(string: shortcut)?.host {
            return normalizeHost(host)
        }
        return nil
    }
}

/// Refresh, beside the summary. While the search runs it is the spinner, and a click stops it
/// (the spinner turns into a stop sign under the pointer).
struct RefreshButton: View {
    let running: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            ZStack {
                if running {
                    if hover {
                        Image(systemName: "stop.fill").font(.system(size: 9, weight: .bold))
                    } else {
                        Spinner()
                    }
                } else {
                    Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .semibold))
                }
            }
            .foregroundStyle(hover ? Color.strong : Color.soft)
            .frame(width: 26, height: 26)
            .background(Circle().fill(Color.primary.opacity(hover ? 0.12 : 0)))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(.leading, -6)
        .onHover { h in withAnimation(Motion.hover) { hover = h } }
        .help(running ? "Ferma la ricerca" : "Aggiorna la ricerca")
        .accessibilityLabel(running ? "Ferma" : "Aggiorna")
    }
}
