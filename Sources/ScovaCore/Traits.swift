import Foundation

/// Facts about a listing read from the site's own data and from the words of the ad, in the
/// languages Vinted brings in (it, en, fr, de, es, pt, nl, pl). Keyword rules only: the first
/// layer of the "catch" analysis; a local model can refine them later.
public enum ListingTrait: String, Codable, Sendable, CaseIterable {
    /// "Non è una vendita", "cerco ...", stolen item notices.
    case notForSale
    /// The site says it does not ship, or the seller writes pickup only.
    case noShipping
    /// Sold for spare parts.
    case forParts
    /// Not working, broken, to be repaired.
    case broken
    /// Something missing: no charger, no remote...
    case incomplete
    /// Shop or professional seller (the site says so).
    case business
    /// The seller accepts swaps.
    case swap
    /// Warranty, receipt or invoice included.
    case warranty
    /// Original box or packaging.
    case originalBox
    /// Never used, sealed.
    case unused
    /// Set by the app, not by words: the first photo looks unlike those of the other listings of
    /// the search (often an accessory, a box, a screenshot or a whole kit).
    case oddPhoto

    /// A problem with the item itself: listings with one of these leave "Migliori".
    public var isProblem: Bool { self == .notForSale || self == .forParts || self == .broken }
}

public enum TraitDetector {
    public static func traits(of l: Listing) -> [ListingTrait] {
        let title = TextNormalizer.tokens(l.title)
        let all = title + TextNormalizer.tokens(l.description ?? "")
        var out: [ListingTrait] = []
        func has(_ phrases: [[String]], in tokens: [String], negators: Set<String> = negators, after: Set<String> = []) -> Bool {
            phrases.contains { contains($0, in: tokens, negators: negators, after: after) }
        }

        if ["cerco", "compro", "acquisto", "cercasi", "suche", "cherche", "busco", "procuro", "wtb"].contains(title.first ?? "")
            || has(notForSale, in: all) {
            out.append(.notForSale)
        }
        // Vinted always ships through the site; Subito says it per ad.
        if l.shippable == false || (l.site != .vinted && has(noShipping, in: all, negators: [])) {
            out.append(.noShipping)
        }
        if has(forParts, in: all) { out.append(.forParts) }
        if has(broken, in: all) { out.append(.broken) }
        if has(incomplete, in: all) { out.append(.incomplete) }
        if l.isBusiness == true { out.append(.business) }
        // "Scambio a mano / di persona" is meeting in person, not a swap.
        if has(swap, in: all, after: ["a", "di", "in"]) { out.append(.swap) }
        if has(warranty, in: all, negators: negators.union(["fuori", "out", "ausser", "hors", "fuera", "fora"]),
               after: ["scaduta", "scaduto", "scadu", "expired", "abgelaufen", "expiree", "caducada", "vencida"]) {
            out.append(.warranty)
        }
        if has(originalBox, in: all) { out.append(.originalBox) }
        let condition = (l.condition ?? "").lowercased()
        // Title and the site's own condition only: descriptions say "tracolla mai usata" about
        // the accessories.
        // Vinted's "Nuovo senza cartellino" is used loosely for barely used electronics.
        let siteSaysNew = (condition.hasPrefix("nuovo") || condition.hasPrefix("new")) && !condition.contains("senza cartellino")
        if has(unused, in: title) || siteSaysNew {
            out.append(.unused)
        }
        return out
    }

    /// Development aid: for each trait, the words around the first phrase that triggered it.
    public static func explain(_ l: Listing) -> [String] {
        let all = TextNormalizer.tokens(l.title) + TextNormalizer.tokens(l.description ?? "")
        let lists: [(String, [[String]])] = [("notForSale", notForSale), ("noShipping", noShipping), ("forParts", forParts),
                                             ("broken", broken), ("incomplete", incomplete), ("swap", swap),
                                             ("warranty", warranty), ("originalBox", originalBox), ("unused", unused)]
        var out: [String] = []
        for (name, phrases) in lists {
            for ph in phrases where contains(ph, in: all, negators: negators, after: []) {
                if let i = (0...(all.count - ph.count)).first(where: { Array(all[$0..<($0 + ph.count)]) == ph }) {
                    out.append("\(name): …\(all[max(0, i - 4)..<min(all.count, i + ph.count + 3)].joined(separator: " "))…")
                }
                break
            }
        }
        if let c = l.condition { out.append("condizione: \(c)") }
        return out
    }

    /// True when the phrase is in the tokens and the four words before it (and the one after,
    /// for `after`) do not negate it: "non è rotto", "senza garanzia", "garanzia scaduta".
    static func contains(_ phrase: [String], in tokens: [String], negators: Set<String>, after: Set<String>) -> Bool {
        guard !phrase.isEmpty, tokens.count >= phrase.count else { return false }
        var i = 0
        while i + phrase.count <= tokens.count {
            if tokens[i] == phrase[0], Array(tokens[i..<(i + phrase.count)]) == phrase {
                let before = tokens[max(0, i - 4)..<i]
                let next = i + phrase.count < tokens.count ? tokens[i + phrase.count] : ""
                if !before.contains(where: negators.contains) && !after.contains(next) { return true }
            }
            i += 1
        }
        return false
    }

    static let negators: Set<String> = ["non", "nessun", "nessuna", "nessuno", "senza", "mai", "no", "nicht", "kein", "keine",
                                        "ohne", "pas", "sans", "sin", "sem", "not", "never", "nie", "niet", "geen", "nulla", "niente"]

    private static func p(_ list: [String]) -> [[String]] { list.map { TextNormalizer.tokens($0) } }

    static let notForSale = p(["non è una vendita", "non e una vendita", "rubato", "rubata", "rubati",
                               "segnalazione furto", "stolen", "gestohlen", "vole", "robado", "roubado", "not for sale"])
    static let noShipping = p(["solo ritiro", "solo ritiro a mano", "ritiro solo a mano", "solo a mano", "solo consegna a mano",
                               "no spedizione", "no spedizioni", "non spedisco", "niente spedizione", "niente spedizioni",
                               "non effettuo spedizioni", "nessuna spedizione", "pickup only", "collection only",
                               "nur abholung", "nur selbstabholung", "kein versand", "pas d envoi", "pas d expedition",
                               "uniquement en main propre", "solo recogida", "sin envio", "so recolha", "sem envio"])
    static let forParts = p(["per ricambi", "per pezzi", "per parti", "solo ricambi", "solo pezzi", "recupero pezzi",
                             "recupero ricambi", "uso ricambi", "come ricambio", "for parts", "spares or repair", "spares repair",
                             "pour pieces", "pour pieces detachees", "fur bastler", "fuer bastler", "als ersatzteil",
                             "ersatzteilspender", "para piezas", "para repuestos", "para pecas", "pecas reparacao",
                             "voor onderdelen", "na czesci"])
    static let broken = p(["non funzionante", "non funziona", "non si accende", "non parte", "guasto", "guasta", "rotto", "rotta",
                           "difettoso", "difettosa", "da riparare", "not working", "broken", "faulty", "defekt", "kaputt",
                           "ne fonctionne pas", "ne s allume pas", "en panne", "defectueux", "no funciona", "averiado",
                           "estropeado", "nao funciona", "avariado", "uszkodzony", "kapot", "defect"])
    static let incomplete = p(["senza alimentatore", "senza caricatore", "senza caricabatterie", "senza telecomando", "senza batteria",
                               "senza lampada", "manca", "mancante", "mancanti",
                               "without charger", "no charger", "without remote", "missing", "ohne netzteil", "ohne ladegerat",
                               "ohne fernbedienung", "sans chargeur", "sans telecommande", "sin cargador", "sin mando",
                               "sem carregador", "brak"])
    /// Plain "scambio" is mostly the handover ("scambio a mano", "al momento dello scambio"), so
    /// only phrases that offer a swap count.
    static let swap = p(["scambio con", "scambi con", "scambiare con", "valuto scambi", "valuto scambio", "valuto anche scambi",
                         "accetto scambi", "accetto scambio", "eventuale scambio", "possibile scambio", "eventuali scambi",
                         "permuta", "permute", "tausch", "tausche", "echange", "intercambio", "troca", "swap"])
    static let warranty = p(["garanzia", "scontrino", "fattura", "ricevuta", "warranty", "receipt", "invoice", "garantie",
                             "rechnung", "quittung", "kaufbeleg", "facture", "garantia", "factura", "fatura", "gwarancja"])
    static let originalBox = p(["scatola originale", "imballo originale", "confezione originale", "box originale",
                                "imballaggio originale", "con scatola", "con imballo", "con confezione", "scatola e accessori",
                                "original box", "original packaging", "boxed", "originalverpackung", "ovp", "boite d origine",
                                "boite originale", "caja original", "caixa original", "embalagem original"])
    static let unused = p(["mai usato", "mai usata", "mai utilizzato", "mai utilizzata", "mai aperto", "mai aperta", "sigillato",
                           "sigillata", "ancora imballato", "never used", "brand new", "sealed", "unbenutzt", "originalverpackt",
                           "jamais utilise", "sous blister", "sin usar", "precintado", "nunca usado", "selado"])
}
