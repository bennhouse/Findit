import Foundation

public enum Site: String, Codable, CaseIterable, Sendable {
    case subito, vinted, ebay

    public var displayName: String {
        switch self {
        case .subito: "Subito"
        case .vinted: "Vinted"
        case .ebay: "eBay"
        }
    }
}

/// How well a listing's text matches the product the user asked for.
public enum MatchKind: String, Codable, Sendable, Comparable {
    /// The model code is there but none of the other query words (often a different product that
    /// shares the code, like "Ray-Ban W1070" for "benq w1070"). Kept, ranked last.
    case weak
    /// The model code appears only in the description, not in the title: sometimes the product
    /// (a vague title), often a shop listing everything it sells. Kept, below the title matches.
    case description
    /// Text contains a near relative of the model code, e.g. "w1070+" or "w1070st" for "w1070".
    case variant
    /// The title contains the model code (in any spelling) or every query word.
    case exact

    private var rank: Int {
        switch self {
        case .weak: 0
        case .description: 1
        case .variant: 2
        case .exact: 3
        }
    }
    public static func < (a: MatchKind, b: MatchKind) -> Bool { a.rank < b.rank }
}

public struct Money: Codable, Hashable, Sendable {
    public var amount: Double
    public var currency: String

    public init(amount: Double, currency: String = "EUR") {
        self.amount = amount
        self.currency = currency
    }

    public var formatted: String {
        let style = FloatingPointFormatStyle<Double>.Currency(code: currency, locale: Locale(identifier: "it_IT"))
            .precision(.fractionLength(amount.rounded() == amount ? 0 : 2))
        return amount.formatted(style)
    }
}

public struct Listing: Codable, Hashable, Identifiable, Sendable {
    /// "<site>:<site id>", unique across sites.
    public var id: String
    public var site: Site
    public var title: String
    /// Full text when the site gives it in search results (Subito does, Vinted does not).
    public var description: String?
    public var price: Money?
    /// Price including the buyer fee, when the site states it (Vinted buyer protection).
    public var totalPrice: Money?
    public var url: URL
    public var imageURLs: [URL]
    public var condition: String?
    public var brand: String?
    /// Town / province for Subito, country for the others when known.
    public var location: String?
    /// ISO 3166 alpha-2 code, when known.
    public var countryCode: String?
    public var shippable: Bool?
    /// Shop or professional seller, when the site says (Subito "company", Vinted "isBusiness").
    public var isBusiness: Bool?
    public var postedAt: Date?
    /// Site category id (Subito category key), when the site gives one.
    public var categoryId: String?

    /// Filled in by the engine.
    public var match: MatchKind = .exact
    /// The query variants that returned this listing.
    public var foundBy: [String] = []
    /// Accessory and price signals, filled in by `Analyzer`.
    public var flags: [ListingFlag] = []

    /// Title matches with no warning first, then low prices, then likely accessories, then
    /// description-only and weak matches. Higher is better.
    public var rank: Int {
        switch match {
        case .exact, .variant:
            let base = match == .exact ? 1 : 0
            if flags.contains(.accessoryWords) || flags.contains(.multiModel) { return 4 + base }
            if flags.contains(.lowPrice) { return 6 + base }
            return 8 + base
        case .description: return 2
        case .weak: return 0
        }
    }

    public var likelyAccessory: Bool { flags.contains(.accessoryWords) || flags.contains(.multiModel) }

    public init(id: String, site: Site, title: String, description: String? = nil, price: Money? = nil,
                totalPrice: Money? = nil, url: URL, imageURLs: [URL] = [], condition: String? = nil,
                brand: String? = nil, location: String? = nil, countryCode: String? = nil,
                shippable: Bool? = nil, isBusiness: Bool? = nil, postedAt: Date? = nil, categoryId: String? = nil) {
        self.id = id
        self.site = site
        self.title = title
        self.description = description
        self.price = price
        self.totalPrice = totalPrice
        self.url = url
        self.imageURLs = imageURLs
        self.condition = condition
        self.brand = brand
        self.location = location
        self.countryCode = countryCode
        self.shippable = shippable
        self.isBusiness = isBusiness
        self.postedAt = postedAt
        self.categoryId = categoryId
    }

    /// Tolerant decoding: fields added later (match, flags, ...) may be missing in older saved
    /// results, and an unknown flag from a newer version is skipped rather than failing the file.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        site = try c.decode(Site.self, forKey: .site)
        title = try c.decode(String.self, forKey: .title)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        price = try c.decodeIfPresent(Money.self, forKey: .price)
        totalPrice = try c.decodeIfPresent(Money.self, forKey: .totalPrice)
        url = try c.decode(URL.self, forKey: .url)
        imageURLs = try c.decodeIfPresent([URL].self, forKey: .imageURLs) ?? []
        condition = try c.decodeIfPresent(String.self, forKey: .condition)
        brand = try c.decodeIfPresent(String.self, forKey: .brand)
        location = try c.decodeIfPresent(String.self, forKey: .location)
        countryCode = try c.decodeIfPresent(String.self, forKey: .countryCode)
        shippable = try c.decodeIfPresent(Bool.self, forKey: .shippable)
        isBusiness = try? c.decodeIfPresent(Bool.self, forKey: .isBusiness)
        postedAt = try? c.decodeIfPresent(Date.self, forKey: .postedAt)
        categoryId = try c.decodeIfPresent(String.self, forKey: .categoryId)
        match = (try? c.decodeIfPresent(MatchKind.self, forKey: .match)) ?? .exact
        foundBy = (try? c.decodeIfPresent([String].self, forKey: .foundBy)) ?? []
        let rawFlags = (try? c.decodeIfPresent([String].self, forKey: .flags)) ?? []
        flags = rawFlags.compactMap(ListingFlag.init(rawValue:))
    }
}

/// One page of results from a site.
public struct SearchPage: Sendable {
    public var listings: [Listing]
    /// Total results the site reports for the query, when it says.
    public var totalCount: Int?
    public var hasMore: Bool

    public init(listings: [Listing], totalCount: Int?, hasMore: Bool) {
        self.listings = listings
        self.totalCount = totalCount
        self.hasMore = hasMore
    }
}

public enum SiteError: Error, CustomStringConvertible, Sendable {
    /// The site shows a human check (captcha). The user has to open the window and solve it.
    case needsVerification(Site)
    case blocked(Site, status: Int)
    case badResponse(Site, String)
    case notConfigured(Site, String)

    public var description: String {
        switch self {
        case .needsVerification(let s): "\(s.displayName): serve una verifica"
        case .blocked(let s, let status): "\(s.displayName): bloccato (HTTP \(status))"
        case .badResponse(let s, let why): "\(s.displayName): risposta non valida (\(why))"
        case .notConfigured(let s, let why): "\(s.displayName): \(why)"
        }
    }
}

/// A marketplace the engine can query.
public protocol MarketplaceSource: Sendable {
    var site: Site { get }
    /// Results per page this source asks for.
    var pageSize: Int { get }
    /// `page` starts at 0.
    func search(_ variant: QueryVariant, page: Int) async throws -> SearchPage
}

public extension URL {
    /// True only for http/https URLs with a non-empty host.
    var isSafeWebURL: Bool {
        guard let scheme = scheme?.lowercased(), (scheme == "https" || scheme == "http"),
              let host = host, !host.isEmpty else { return false }
        return true
    }
}
