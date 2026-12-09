import AppKit
import WebKit

/// Vinted answers scripts with 403, so searches run inside a real WebKit view: the same engine as
/// Safari, with its own cookies kept between launches. The catalog page embeds its results in the
/// page data, which is read from inside the page once it has loaded.
///
/// If Vinted ever shows a human check, the search stops with `SiteError.needsVerification` and the
/// app shows `webView` so the user can solve it. Nothing here tries to get past it automatically.
@MainActor
public final class VintedBrowser: NSObject, WKNavigationDelegate {
    public let webView: WKWebView
    public var host = "www.vinted.it"

    private var pending: CheckedContinuation<Void, Error>?
    private var lastStatus = 0
    /// One page at a time: a second search waits here instead of taking over the view while
    /// the first one is still reading its page. Waiters support structured Task cancellation.
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Error>
    }
    private var busy = false
    private var waiters: [Waiter] = []

    private func acquire() async throws {
        try Task.checkCancellation()
        if !busy { busy = true; return }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    cont.resume(throwing: CancellationError())
                } else if !busy {
                    busy = true
                    cont.resume()
                } else {
                    waiters.append(Waiter(id: id, continuation: cont))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, let idx = self.waiters.firstIndex(where: { $0.id == id }) else { return }
                let w = self.waiters.remove(at: idx)
                w.continuation.resume(throwing: CancellationError())
            }
        }
    }

    private func release() {
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.continuation.resume()
        } else {
            busy = false
        }
    }

    /// While the user solves a check in the window, searches from other tabs wait instead of
    /// navigating the page away.
    public func holdForUser() async throws { try await acquire() }
    public func releaseFromUser() { release() }

    /// For tests of the verification sheet: the next search reports a human check.
    public var simulateVerification = false

    public override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 900), configuration: config)
        super.init()
        webView.navigationDelegate = self
        Task { await prepareLightRules() }
    }

    // MARK: Lighter pages

    /// The hidden browser only reads the page data: photos, fonts and video are not loaded.
    /// The rules compile in the background; until they are ready pages load in full.
    private var lightRules: WKContentRuleList?
    /// Off while the user looks at the page (the human check needs its images).
    public private(set) var light = true

    private func prepareLightRules() async {
        let json = #"[{"trigger":{"url-filter":".*","resource-type":["image","font","media"]},"action":{"type":"block"}}]"#
        guard let list = try? await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "scova-light", encodedContentRuleList: json) else { return }
        lightRules = list
        if light { webView.configuration.userContentController.add(list) }
    }

    /// Full pages for the user (verification), light pages for reading. Reloads the page when
    /// it turns full, so blocked images appear.
    public func setLight(_ on: Bool) {
        guard on != light else { return }
        light = on
        guard let list = lightRules else { return }
        if on {
            webView.configuration.userContentController.add(list)
        } else {
            webView.configuration.userContentController.remove(list)
            if webView.url != nil { webView.reload() }
        }
    }

    public func catalog(_ query: String, page: Int) async throws -> SearchPage {
        try await acquire()
        defer { release() }
        try Task.checkCancellation()
        if simulateVerification { throw SiteError.needsVerification(.vinted) }
        var c = URLComponents()
        c.scheme = "https"
        c.host = host
        c.path = "/catalog"
        c.queryItems = [.init(name: "search_text", value: query), .init(name: "order", value: "relevance")]
        if page > 0 { c.queryItems?.append(.init(name: "page", value: String(page + 1))) }
        guard let url = c.url else { throw SiteError.badResponse(.vinted, "URL catalogo non valido") }
        try await load(url)

        // The page data streams in; give it a few seconds to arrive.
        for _ in 0..<20 {
            if let page = try await extract() { return page }
            if try await showsVerification() { throw SiteError.needsVerification(.vinted) }
            try await Task.sleep(for: .milliseconds(400))
        }
        if lastStatus == 403 || lastStatus == 429 { throw SiteError.needsVerification(.vinted) }
        throw SiteError.badResponse(.vinted, "nessun dato nella pagina (HTTP \(lastStatus))")
    }

    // MARK: Navigation

    /// Loads a page; gives up after `timeout` seconds so a page that never finishes cannot hang
    /// the search. Cancelling the enclosing Task aborts the load immediately.
    private func load(_ url: URL, timeout: Double = 30) async throws {
        try Task.checkCancellation()
        let watchdog = Task { @MainActor [weak self] in
            try await Task.sleep(for: .seconds(timeout))
            self?.webView.stopLoading()
            self?.finish(SiteError.badResponse(.vinted, "pagina non caricata in \(Int(timeout)) s"))
        }
        defer { watchdog.cancel() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    cont.resume(throwing: CancellationError())
                    return
                }
                pending?.resume(throwing: CancellationError())
                pending = cont
                webView.load(URLRequest(url: url))
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.webView.stopLoading()
                self?.finish(CancellationError())
            }
        }
    }

    private func finish(_ error: Error?) {
        guard let cont = pending else { return }
        pending = nil
        if let error { cont.resume(throwing: error) } else { cont.resume() }
    }

    public func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if navigationResponse.isForMainFrame, let http = navigationResponse.response as? HTTPURLResponse {
            lastStatus = http.statusCode
        }
        return .allow
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(nil) }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        finish(error)
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        finish(error)
    }

    // MARK: Reading the page

    private func showsVerification() async throws -> Bool {
        let js = "return !!document.querySelector('iframe[src*=\"captcha\"], iframe[src*=\"challenge\"], #challenge-form')"
        return (try await webView.callAsyncJavaScript(js, contentWorld: .defaultClient) as? Bool) ?? false
    }

    /// What an item page adds to a catalog result: the full description and every photo. Read
    /// only when the user asks (the description popup or the photo arrows), one page at a time.
    public struct ItemDetails: Sendable {
        public var description: String?
        public var photos: [URL]
        public var isBusiness: Bool?
    }

    public func itemDetails(_ url: URL) async throws -> ItemDetails {
        guard url.isSafeWebURL else { throw SiteError.badResponse(.vinted, "URL annuncio non valido") }
        try await acquire()
        defer { release() }
        try Task.checkCancellation()
        try await load(url)
        for _ in 0..<20 {
            try Task.checkCancellation()
            if let json = try await webView.callAsyncJavaScript(Self.itemExtractor, contentWorld: .defaultClient) as? String,
               let data = json.data(using: .utf8) {
                struct Raw: Decodable { let description: String?; let photos: [String]; let business: Bool? }
                let raw = try JSONDecoder().decode(Raw.self, from: data)
                return ItemDetails(description: raw.description, photos: raw.photos.compactMap(URL.init(string:)).filter(\.isSafeWebURL),
                                   isBusiness: raw.business)
            }
            if try await showsVerification() { throw SiteError.needsVerification(.vinted) }
            try await Task.sleep(for: .milliseconds(400))
        }
        throw SiteError.badResponse(.vinted, "pagina dell'annuncio senza dati (HTTP \(lastStatus))")
    }

    private static let itemExtractor = #"""
    const parts = [];
    for (const s of document.querySelectorAll('script:not([src])')) {
      const t = s.textContent;
      if (!t.startsWith('self.__next_f.push(')) continue;
      try { const a = JSON.parse(t.slice(t.indexOf('(') + 1, t.lastIndexOf(')'))); if (typeof a[1] === 'string') parts.push(a[1]); } catch (e) {}
    }
    const txt = parts.join('');
    function grab(start) {
      let depth = 0, inStr = false, esc = false;
      for (let i = start; i < txt.length; i++) {
        const c = txt[i];
        if (inStr) { if (esc) esc = false; else if (c === '\\') esc = true; else if (c === '"') inStr = false; continue; }
        if (c === '"') { inStr = true; continue; }
        if (c === '[' || c === '{') depth++;
        else if (c === ']' || c === '}') { depth--; if (depth === 0) return txt.slice(start, i + 1); }
      }
      return null;
    }
    const li = txt.indexOf('"jsonLd":{');
    const pi = txt.indexOf('"photos":[{"dominant_color');
    if (li < 0 && pi < 0) return null;
    let description = null, photos = [], business = null;
    // Long texts come as a reference ("$15e") to a text chunk elsewhere in the stream:
    // "\n15e:T<length in bytes, hex>,<text>".
    function resolve(v) {
      if (typeof v !== 'string' || !/^\$[0-9a-f]+$/.test(v)) return v;
      const id = v.slice(1);
      const k = txt.indexOf('\n' + id + ':T');
      if (k < 0) return null;
      const start = k + id.length + 3, comma = txt.indexOf(',', start);
      const n = parseInt(txt.slice(start, comma), 16);
      if (!(n > 0)) return null;
      const bytes = new TextEncoder().encode(txt.slice(comma + 1, comma + 1 + n));
      return new TextDecoder().decode(bytes.slice(0, n));
    }
    try { const ld = JSON.parse(grab(li + 9)); if (typeof ld.description === 'string') description = resolve(ld.description); } catch (e) {}
    if (pi >= 0) {
      try {
        const arr = JSON.parse(grab(pi + 9));
        photos = arr.map(p => p.url || p.full_size_url || ((p.thumbnails || []).slice(-1)[0] || {}).url).filter(Boolean);
      } catch (e) {}
      const bi = txt.lastIndexOf('"business":', pi);
      if (bi >= 0 && pi - bi < 400) business = txt.startsWith('"business":true', bi);
    }
    return JSON.stringify({ description, photos, business });
    """#

    /// Development aid (`scova vinted-item`): the page data of one item around a key.
    public func rawItemPage(_ url: URL, around key: String) async throws -> String {
        guard url.isSafeWebURL else { throw SiteError.badResponse(.vinted, "URL annuncio non valido") }
        try await acquire()
        defer { release() }
        try await load(url)
        let js = """
        const parts = [];
        for (const s of document.querySelectorAll('script:not([src])')) {
          const t = s.textContent;
          if (!t.startsWith('self.__next_f.push(')) continue;
          try { const a = JSON.parse(t.slice(t.indexOf('(') + 1, t.lastIndexOf(')'))); if (typeof a[1] === 'string') parts.push(a[1]); } catch (e) {}
        }
        const txt = parts.join('');
        const out = [];
        let i = txt.indexOf(key);
        while (i >= 0 && out.length < 6) { out.push(txt.slice(Math.max(0, i - 200), i + 500)); i = txt.indexOf(key, i + 1); }
        const nl = String.fromCharCode(10);
        return 'len ' + txt.length + nl + out.join(nl + '-----' + nl);
        """
        for _ in 0..<15 {
            if let s = try await webView.callAsyncJavaScript(js, arguments: ["key": key], contentWorld: .defaultClient) as? String, !s.hasPrefix("len 0") { return s }
            try await Task.sleep(for: .milliseconds(400))
        }
        return "nessun dato"
    }

    /// Development aid (`scova vinted-raw`): the first catalog item exactly as the page has it,
    /// to see which fields Vinted sends.
    public func rawFirstItem(_ query: String) async throws -> String? {
        try await acquire()
        defer { release() }
        var c = URLComponents()
        c.scheme = "https"
        c.host = host
        c.path = "/catalog"
        c.queryItems = [.init(name: "search_text", value: query)]
        guard let url = c.url else { return nil }
        try await load(url)
        let js = Self.extractor.replacingOccurrences(of: "const items = JSON.parse(arr);",
                                                     with: "const items = JSON.parse(arr); return JSON.stringify(items[0], null, 1);")
        for _ in 0..<20 {
            if let s = try await webView.callAsyncJavaScript(js, contentWorld: .defaultClient) as? String { return s }
            try await Task.sleep(for: .milliseconds(400))
        }
        return nil
    }

    private func extract() async throws -> SearchPage? {
        guard let json = try await webView.callAsyncJavaScript(Self.extractor, contentWorld: .defaultClient) as? String,
              let data = json.data(using: .utf8) else { return nil }
        let raw = try JSONDecoder().decode(Raw.self, from: data)
        let baseURL = URL(string: "https://\(host)")
        let listings = raw.items.compactMap { item -> Listing? in
            guard let path = item.url, path.hasPrefix("/"), !path.hasPrefix("//"),
                  let url = URL(string: path, relativeTo: baseURL)?.absoluteURL,
                  url.isSafeWebURL, url.host?.lowercased() == host.lowercased() else { return nil }
            func money(_ m: Raw.Price?) -> Money? {
                guard let m, let v = Double(m.amount) else { return nil }
                return Money(amount: v, currency: m.currencyCode)
            }
            return Listing(id: "vinted:\(item.id)", site: .vinted, title: item.title ?? "",
                           price: money(item.price), totalPrice: money(item.total), url: url,
                           imageURLs: item.photos.compactMap(URL.init(string:)).filter(\.isSafeWebURL),
                           condition: item.condition, brand: item.brand, isBusiness: item.business)
        }
        let p = raw.pagination
        return SearchPage(listings: listings, totalCount: p.total_entries, hasMore: p.current_page < p.total_pages)
    }

    private struct Raw: Decodable {
        let pagination: Pagination
        let items: [Item]
        struct Pagination: Decodable { let current_page: Int; let total_pages: Int; let total_entries: Int }
        struct Price: Decodable { let amount: String; let currencyCode: String }
        struct Item: Decodable {
            let id: String
            let title: String?
            let url: String?
            let price: Price?
            let total: Price?
            let photos: [String]
            let brand: String?
            let condition: String?
            let business: Bool?
        }
    }

    /// Finds the catalog's `"items":[...]` array (the one right before `"pagination"`) in the
    /// Next.js page data and returns a trimmed copy as JSON, or null while it has not arrived.
    private static let extractor = #"""
    // Next.js swaps out self.__next_f once the page is live, so read the page-data scripts
    // themselves: each is `self.__next_f.push([1,"..."])`.
    const parts = [];
    for (const s of document.querySelectorAll('script:not([src])')) {
      const t = s.textContent;
      if (!t.startsWith('self.__next_f.push(')) continue;
      try { const a = JSON.parse(t.slice(t.indexOf('(') + 1, t.lastIndexOf(')'))); if (typeof a[1] === 'string') parts.push(a[1]); } catch (e) {}
    }
    const txt = parts.join('');
    const pi = txt.indexOf('"pagination":{"current_page"');
    if (pi < 0) return null;
    function grab(start) {
      let depth = 0, inStr = false, esc = false;
      for (let i = start; i < txt.length; i++) {
        const c = txt[i];
        if (inStr) { if (esc) esc = false; else if (c === '\\') esc = true; else if (c === '"') inStr = false; continue; }
        if (c === '"') { inStr = true; continue; }
        if (c === '[' || c === '{') depth++;
        else if (c === ']' || c === '}') { depth--; if (depth === 0) return txt.slice(start, i + 1); }
      }
      return null;
    }
    let idx = txt.lastIndexOf('"items":[', pi), arr = null;
    while (idx >= 0) {
      const g = grab(idx + 8);
      if (g && idx + 8 + g.length === pi - 1) { arr = g; break; }
      idx = txt.lastIndexOf('"items":[', idx - 1);
    }
    if (!arr) return null;
    const items = JSON.parse(arr);
    const pag = JSON.parse(grab(pi + 13));
    const str = v => (typeof v === 'string' && v !== '$undefined') ? v : null;
    return JSON.stringify({
      pagination: { current_page: pag.current_page, total_pages: pag.total_pages, total_entries: pag.total_entries },
      items: items.map(it => {
        const p = it.productItem || {}, box = p.itemBox || {};
        const price = v => (v && typeof v === 'object' && v.amount) ? { amount: String(v.amount), currencyCode: v.currencyCode || 'EUR' } : null;
        return { id: String(it.id), title: str(p.title), url: str(p.url), price: price(p.price), total: price(p.totalItemPrice),
                 photos: (p.photos || []).map(x => x && x.url).filter(Boolean), brand: str(box.firstLine), condition: str(box.secondLine),
                 business: !!(p.user && p.user.isBusiness) };
      })
    });
    """#
}

public struct VintedSource: MarketplaceSource {
    public let site = Site.vinted
    public let pageSize = 96
    let browser: VintedBrowser

    public init(browser: VintedBrowser) {
        self.browser = browser
    }

    public func search(_ variant: QueryVariant, page: Int) async throws -> SearchPage {
        try await browser.catalog(variant.text, page: page)
    }
}
