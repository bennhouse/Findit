import Foundation

/// Signals that a listing is probably not the product itself (accessory, spare part, manual) or
/// that something is off. They lower a listing in the ranking; nothing is thrown away.
public enum ListingFlag: String, Codable, Sendable, Hashable {
    /// The title starts with an accessory word or "for ..." before the product name
    /// ("Lampada proiettore BenQ W1070", "Schutzglas für Sony A7 III").
    case accessoryWords
    /// The title lists several models of the same family ("80D/90D/6D"): a compatibility list.
    case multiModel
    /// Below a quarter of the median price of the matching listings: accessory, broken, or a catch.
    case lowPrice
}

/// Looks at a set of results as a whole: flags likely accessories, and learns other names for the
/// product and the Subito category for the second pass.
public struct Analyzer: Sendable {
    public let plan: QueryPlan

    public init(plan: QueryPlan) {
        self.plan = plan
    }

    // MARK: Flags

    /// Flags every listing and returns the median price used for `lowPrice` (nil when there are
    /// too few prices to trust).
    @discardableResult
    public func flag(_ listings: inout [Listing]) -> Double? {
        for i in listings.indices {
            var flags: [ListingFlag] = []
            let tokens = TextNormalizer.tokens(listings[i].title)
            if hasAccessoryWords(tokens, title: listings[i].title) { flags.append(.accessoryWords) }
            if namesSeveralModels(tokens) { flags.append(.multiModel) }
            listings[i].flags = flags
        }
        let median = medianPrice(listings)
        if let median {
            for i in listings.indices {
                if let p = listings[i].price, p.currency == "EUR", p.amount < median * 0.25 {
                    listings[i].flags.append(.lowPrice)
                }
            }
        }
        return median
    }

    /// Median of the prices of title matches that do not look like accessories.
    public func medianPrice(_ listings: [Listing]) -> Double? {
        let prices = listings
            .filter { $0.match >= .variant && !$0.flags.contains(.accessoryWords) && !$0.flags.contains(.multiModel) }
            .compactMap { $0.price?.currency == "EUR" ? $0.price?.amount : nil }
            .filter { $0 > 0 }
            .sorted()
        guard prices.count >= 6 else { return nil }
        let mid = prices.count / 2
        return prices.count % 2 == 0 ? (prices[mid - 1] + prices[mid]) / 2 : prices[mid]
    }

    func hasAccessoryWords(_ tokens: [String], title: String? = nil) -> Bool {
        guard let anchor = plan.anchor(in: tokens) else { return false }
        let before = tokens[..<anchor]
        if before.contains(where: Self.accessoryWords.contains) { return true }
        // "per Sony A7 III", "for BenQ", "compatibile con ..." right before the product name.
        if before.suffix(3).contains(where: Self.forWords.contains) { return true }
        // The accessory noun closes the title: "Sony A7 III cage", "Canon EOS 80D ... strap",
        // "iPhone 13 Pro scatola". Not when the title adds things to the product ("+ cage",
        // "con impugnatura", "2 batterie").
        guard let last = tokens.last, tokens.count - 1 > anchor, Self.accessoryWords.contains(last) else { return false }
        if tokens.count >= 2, tokens[tokens.count - 2].allSatisfy(\.isNumber) { return false }
        if let title, title.contains("+") || title.contains("&") { return false }
        return !tokens[anchor...].contains(where: Self.bundleWords.contains)
    }

    /// Words that add items to the product in a title.
    static let bundleWords: Set<String> = [
        "con", "with", "avec", "mit", "plus", "kit", "incluso", "inclusa", "inclusi", "incluse", "inclus", "inclut",
        "inklusive", "inkl", "include", "includes", "including", "incluye", "pack", "bundle", "set", "corpo", "body",
    ]

    func namesSeveralModels(_ tokens: [String]) -> Bool {
        guard let code = plan.modelCode else { return false }
        // An accepted alias, even with letters in front ("a7m3" for "7m3"), is the same model.
        let family = Set(Self.modelCodes(in: tokens).filter { c in
            (c == code || Self.isSibling(c, of: code)) && !plan.aliases.contains { c.hasSuffix($0) }
        })
        return family.count >= 2
    }

    // MARK: Learning for the second pass

    /// Model codes that keep turning up in the matching titles and might be other names for the
    /// product ("7m3" next to "A7 III"). Each comes with the way it is usually written, for
    /// searching ("ilce 7m3"). They still have to pass the engine's check.
    public func aliasCandidates(_ listings: [Listing], limit: Int = 3) -> [(alias: String, search: String)] {
        guard let code = plan.modelCode else { return [] }
        let pool = listings.filter { $0.match >= .variant && !$0.flags.contains(.accessoryWords) }
        guard pool.count >= 10 else { return [] }
        var counts: [String: Int] = [:]
        var forms: [String: [String: Int]] = [:]
        let queryTokens = Set(plan.words)
        for l in pool {
            let tokens = TextNormalizer.tokens(l.title)
            var seen = Set<String>()
            for (i, c) in Self.modelCodesWithPosition(in: tokens) where seen.insert(c).inserted {
                guard c != code, !code.hasPrefix(c), !c.hasPrefix(code), !queryTokens.contains(c) else { continue }
                counts[c, default: 0] += 1
                // Written form: keep a short letter group just before ("ilce" in "ILCE-7M3").
                var form = c
                if i > 0, tokens[i - 1].count <= 4, tokens[i - 1].allSatisfy(\.isLetter),
                   !queryTokens.contains(tokens[i - 1]), !Self.forWords.contains(tokens[i - 1]),
                   !QueryPlan.stopwords.contains(tokens[i - 1]), !QueryPlan.suffixes.contains(tokens[i - 1]),
                   !code.contains(tokens[i - 1]) {
                    form = tokens[i - 1] + " " + c
                }
                forms[c, default: [:]][form, default: 0] += 1
            }
        }
        let minCount = max(3, Int((Double(pool.count) * 0.01).rounded(.up)))
        let brand = plan.words.joined(separator: " ")
        return counts.filter { $0.value >= minCount }
            .sorted { $0.value > $1.value }
            .prefix(limit)
            .map { c, _ in
                let form = forms[c]?.max { $0.value < $1.value }?.key ?? c
                return (c, brand.isEmpty ? form : brand + " " + form)
            }
    }

    /// The Subito category most matching listings are in, if one clearly dominates.
    public func subitoCategory(_ listings: [Listing]) -> String? {
        let cats = listings
            .filter { $0.site == .subito && $0.match >= .variant && $0.flags.isEmpty }
            .compactMap(\.categoryId)
        guard !cats.isEmpty else { return nil }
        let counts = Dictionary(grouping: cats, by: { $0 }).mapValues(\.count)
        guard let (best, n) = counts.max(by: { $0.value < $1.value }), Double(n) / Double(cats.count) >= 0.6 else { return nil }
        return best
    }

    // MARK: Model codes in text

    static func modelCodes(in tokens: [String]) -> [String] {
        modelCodesWithPosition(in: tokens).map(\.1)
    }

    /// Letter+number tokens that look like model names, with the same gluing as the query
    /// ("w 1070" -> "w1070", "a7 iii" -> "a7iii"). Units ("70mm", "128gb", "f2") are left out.
    static func modelCodesWithPosition(in tokens: [String]) -> [(Int, String)] {
        var out: [(Int, String)] = []
        var i = 0
        while i < tokens.count {
            let start = i
            var t = tokens[i]
            // Glue only a number of 3+ digits ("w 1070", "gtx 1080"), so "kit 28-70mm" stays apart.
            if i + 1 < tokens.count, t.count <= 3, t.allSatisfy(\.isLetter), !QueryPlan.stopwords.contains(t),
               !forWords.contains(t), tokens[i + 1].count >= 3, tokens[i + 1].allSatisfy(\.isNumber) {
                t += tokens[i + 1]
                i += 1
            }
            if TextNormalizer.hasLetter(t), TextNormalizer.hasDigit(t), !isUnit(t) {
                if i + 1 < tokens.count, QueryPlan.suffixes.contains(tokens[i + 1]) {
                    t += tokens[i + 1]
                    i += 1
                }
                out.append((start, t))
            }
            i += 1
        }
        return out
    }

    static func isUnit(_ t: String) -> Bool {
        if ["3d", "2d", "4k", "8k", "5g", "4g", "3g", "2k"].contains(t) { return true }
        let digits = t.prefix { $0.isNumber }
        if !digits.isEmpty {
            let rest = t.dropFirst(digits.count)
            return units.contains(String(rest))
        }
        // f2, f4 (apertures), x2, x10 (zoom, quantities)
        if let first = t.first, "fx".contains(first), t.dropFirst().allSatisfy(\.isNumber) { return true }
        return false
    }

    static let units: Set<String> = [
        "mm", "cm", "m", "km", "gb", "tb", "mb", "kb", "mah", "mp", "w", "kw", "v", "hz", "khz", "ghz", "mhz",
        "kg", "g", "x", "k", "p", "fps", "h", "pz", "pcs", "bit", "ah", "wh", "l", "ml", "in", "st", "nd", "rd", "th",
        "pezzi", "anni", "ore", "min", "lm", "db", "a", "ma", "ms", "s",
    ]

    /// "a7riii" is a sibling of "a7iii" (same leading letters), "90d" of "80d" (same trailing
    /// letters after a number).
    static func isSibling(_ c: String, of code: String) -> Bool {
        guard c != code else { return false }
        let la = code.prefix { $0.isLetter }, lb = c.prefix { $0.isLetter }
        if !la.isEmpty { return la == lb }
        let ta = code.reversed().prefix { $0.isLetter }, tb = c.reversed().prefix { $0.isLetter }
        return lb.isEmpty && !ta.isEmpty && String(ta) == String(tb)
    }

    /// Prepositions that turn a title into "accessory for X".
    static let forWords: Set<String> = [
        "per", "for", "pour", "fur", "para", "compatibile", "compatibili", "compatible", "compatibles", "kompatibel", "fits",
    ]

    /// Accessory and spare-part nouns in Italian, English, French, German and Spanish, accent-free
    /// and lowercased like the tokens.
    static let accessoryWords: Set<String> = [
        // it
        "batteria", "batterie", "caricabatterie", "caricabatteria", "caricatore", "alimentatore", "cover", "custodia",
        "borsa", "pellicola", "vetro", "protezione", "manuale", "libro", "guida", "lampada", "lampadina", "telecomando",
        "gabbia", "grip", "impugnatura", "staffa", "supporto", "tracolla", "cinghia", "oculare", "portachiavi",
        "adattatore", "cavo", "ricambio", "ricambi", "tappo", "paraluce", "filtro", "scatola", "copertura", "schermo",
        "libretto", "scheda", "display", "vetrino", "pellicole", "vetri",
        // en
        "battery", "batteries", "charger", "adapter", "case", "bag", "strap", "protector", "tempered", "manual", "book",
        "lamp", "bulb", "remote", "cage", "cable", "replacement", "spare", "cap", "hood", "filter", "box", "keychain",
        "sticker", "skin", "decal", "screen", "board", "motherboard", "lcd", "housing",
        // fr
        "chargeur", "adaptateur", "etui", "housse", "sacoche", "coque", "protection", "verre", "manuel", "livre", "lampe",
        "ampoule", "telecommande", "poignee", "sangle", "oeilleton", "œilleton", "piece", "pieces", "bouchon", "filtre",
        "boite", "ecran", "caisson",
        // de
        "akku", "ladegerat", "netzteil", "hulle", "tasche", "schutzglas", "panzerglas", "schutzfolie", "handbuch",
        "anleitung", "buch", "praxisbuch", "birne", "fernbedienung", "kafig", "griff", "gurt", "kabel", "ersatz",
        "ersatzteil", "deckel", "karton", "schlusselanhanger", "handyhulle", "schutzhulle", "handbuch",
        // es
        "bateria", "baterias", "cargador", "adaptador", "funda", "estuche", "bolsa", "cristal", "lampara", "bombilla",
        "mando", "jaula", "empunadura", "correa", "repuesto", "tapa", "caja", "llavero", "pantalla",
    ]
}
