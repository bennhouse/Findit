import Foundation

/// Subito's own search API (the one its website uses). Plain HTTPS answers without any bot check,
/// and every result carries the full description and photos.
public struct SubitoSource: MarketplaceSource {
    public let site = Site.subito
    public let pageSize = 100
    let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func search(_ variant: QueryVariant, page: Int) async throws -> SearchPage {
        var c = URLComponents(string: "https://hades.subito.it/v1/search/items")!
        c.queryItems = [
            .init(name: "q", value: variant.text),
            .init(name: "t", value: "s"), // only "for sale" ads, not "looking for"
            .init(name: "lim", value: String(pageSize)),
            .init(name: "start", value: String(page * pageSize)),
        ]
        if let cat = variant.category { c.queryItems?.append(.init(name: "c", value: cat)) }
        guard let url = c.url else { throw SiteError.badResponse(.subito, "URL di ricerca non valido") }
        var req = URLRequest(url: url)
        req.setValue(Browser.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("it-IT,it;q=0.9", forHTTPHeaderField: "Accept-Language")

        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            if status == 403 || status == 429 { throw SiteError.blocked(.subito, status: status) }
            throw SiteError.badResponse(.subito, "HTTP \(status)")
        }
        let decoded: Response
        do {
            decoded = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw SiteError.badResponse(.subito, "\(error)")
        }
        let listings = decoded.ads.compactMap(Self.listing)
        let total = decoded.count_all
        return SearchPage(listings: listings, totalCount: total,
                          hasMore: decoded.ads.count == pageSize && (page + 1) * pageSize < total)
    }

    static func listing(_ ad: Ad) -> Listing? {
        guard let urlString = ad.urls["default"], let url = URL(string: urlString), url.isSafeWebURL else { return nil }
        // The numeric id at the end of the page URL is stable; the urn carries it too.
        let id = urlString.split(separator: "-").last.map { $0.replacingOccurrences(of: ".htm", with: "") } ?? ad.urn
        func feature(_ uri: String) -> Ad.Feature.Value? {
            ad.features?.first { $0.uri == uri }?.values.first
        }
        let price = feature("/price").flatMap { Double($0.key) }.map { Money(amount: $0) }
        let images = (ad.images ?? []).compactMap { URL(string: $0.cdn_base_url + "?rule=gallery-desktop-1x-auto") }.filter(\.isSafeWebURL)
        var place: String?
        if let town = ad.geo?.town?.value {
            place = town
            if let prov = ad.geo?.city?.short_name, prov != town { place = "\(town) (\(prov))" }
        }
        let date = ad.dates?.display_iso8601.flatMap { ISO8601DateFormatter.subito.date(from: $0) }
        return Listing(
            id: "subito:\(id)", site: .subito, title: ad.subject,
            description: ad.body?.trimmingCharacters(in: .whitespacesAndNewlines),
            price: price, url: url, imageURLs: images,
            condition: feature("/item_condition")?.value,
            location: place, countryCode: "IT",
            shippable: feature("/item_shippable").map { $0.key == "1" },
            isBusiness: ad.advertiser?.company,
            postedAt: date, categoryId: ad.category?.key)
    }

    struct Response: Decodable {
        let count_all: Int
        let ads: [Ad]
    }

    struct Ad: Decodable {
        let urn: String
        let subject: String
        let body: String?
        let urls: [String: String]
        let images: [Image]?
        let features: [Feature]?
        let geo: Geo?
        let dates: Dates?
        let category: Category?
        let advertiser: Advertiser?
        struct Advertiser: Decodable { let company: Bool? }

        struct Image: Decodable { let cdn_base_url: String }
        struct Feature: Decodable {
            let uri: String
            let values: [Value]
            struct Value: Decodable { let key: String; let value: String }
        }
        struct Geo: Decodable {
            let city: Place?
            let town: Place?
            struct Place: Decodable { let value: String; let short_name: String? }
        }
        struct Dates: Decodable { let display_iso8601: String? }
        struct Category: Decodable { let key: String }
    }
}

extension ISO8601DateFormatter {
    /// Subito writes "2026-10-26T17:58:41.721+0100" (no colon in the offset).
    static let subito: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSZ"
        return f
    }()
}

enum Browser {
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
}
