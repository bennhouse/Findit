import Foundation

/// Offline checks for the query variants and the relevance filter. `scova selftest` runs them.
public enum SelfTest {
    struct Case { let query: String; let title: String; let body: String?; let expect: MatchKind? }

    static let cases: [Case] = [
        // Model code in any spelling.
        .init(query: "benq w1070", title: "Proiettore Benq w 1070", body: nil, expect: .exact),
        .init(query: "benq w1070", title: "benq W-1070 3D", body: nil, expect: .exact),
        .init(query: "BenQ W 1070", title: "BenQ W1070 full hd", body: nil, expect: .exact),
        .init(query: "benq w1070", title: "Proiettore Benq full HD 3d", body: "proiettore da Home Cinema benq w 1070 con 2000 ANSI", expect: .description),
        // Close relatives are kept but marked.
        .init(query: "benq w1070", title: "BenQ W1070+", body: nil, expect: .variant),
        .init(query: "benq w1070", title: "W1070ST proiettore benq", body: nil, expect: .variant),
        // Different products.
        .init(query: "benq w1070", title: "W10700", body: nil, expect: nil),
        .init(query: "benq w1070", title: "KW1070 lampada", body: nil, expect: nil),
        .init(query: "benq w1070", title: "Rotel RB-1070", body: nil, expect: nil),
        .init(query: "benq w1070", title: "Ray-Ban sport metal olympic w1070", body: nil, expect: .weak),
        // Plain words.
        .init(query: "sony a7 iii", title: "Sony Alpha 7 iii (A7iii)", body: nil, expect: .exact),
        .init(query: "sony a7 iii", title: "Sony A7 IV (10.604 scatti)", body: "meglio della a7 iii", expect: .weak),
        .init(query: "iphone 13 pro", title: "iphone 13", body: nil, expect: nil),
        // Codes next to series names, and generation suffixes.
        .init(query: "canon eos 80d", title: "Canon 80D corpo", body: nil, expect: .exact),
        .init(query: "canon eos 80d", title: "Canon EOS 800D", body: nil, expect: nil),
        .init(query: "canon eos r6", title: "Canon R6", body: nil, expect: .exact),
        .init(query: "canon eos r6", title: "Canon EOS R6 Mark II", body: nil, expect: .exact),
        .init(query: "sony a7 iii", title: "SONY Alpha a7 III + 2 battery", body: nil, expect: .exact),
        .init(query: "sony a7 iii", title: "Sony a7iii a73", body: nil, expect: .exact),
        .init(query: "sony a7 iii", title: "Sony A7 IV", body: nil, expect: nil),
        .init(query: "sony a7", title: "Sony A7 III", body: nil, expect: .variant),
        .init(query: "gtx 1080 ti", title: "Nvidia GTX 1080", body: nil, expect: nil),
        .init(query: "gtx 1080 ti", title: "MSI GTX1080Ti gaming", body: nil, expect: .exact),
        .init(query: "benq w1070", title: "BenQ W10700", body: "compatibile con w1070", expect: .weak),
        .init(query: "canon eos 80d", title: "Canon Speedlite 320EX", body: "usato su 80d", expect: .description),
    ]

    struct FlagCase { let query: String; let title: String; let expect: Set<ListingFlag> }

    static let flagCases: [FlagCase] = [
        .init(query: "benq w1070", title: "Lampada proiettore BenQ 5J.J7L05.001 W1070 W1080ST HT1075 TH681", expect: [.accessoryWords, .multiModel]),
        .init(query: "canon eos 80d", title: "Œilleton Canon Eos 80d/90d/6d", expect: [.accessoryWords, .multiModel]),
        .init(query: "sony a7 iii", title: "Schutzglas für Sony a7 iii", expect: [.accessoryWords]),
        .init(query: "sony a7 iii", title: "Batteria per Sony A7 III", expect: [.accessoryWords]),
        .init(query: "sony a7 iii", title: "Protection Écran Verre Trempé Sony A7III / A7II / A7RIII", expect: [.accessoryWords, .multiModel]),
        .init(query: "iphone 13 pro", title: "Cover iPhone 13 Pro trasparente", expect: [.accessoryWords]),
        // The product with accessories included is not an accessory.
        .init(query: "sony a7 iii", title: "Sony A7 III + 2 batterie + caricabatterie", expect: []),
        .init(query: "canon eos 80d", title: "Canon EOS 80D + 18-55mm + Battery Grip", expect: []),
        .init(query: "sony a7 iii", title: "Sony A7 III (ILCE-7M3) corpo 12k scatti", expect: []),
        .init(query: "benq w1070", title: "Proiettore BenQ W1070 full HD 3D", expect: []),
        .init(query: "sony a7 iii", title: "Smallrig Sony A7 III cage", expect: [.accessoryWords]),
        .init(query: "canon eos 80d", title: "Canon EOS 80D camera neck and shoulder strap", expect: [.accessoryWords]),
        .init(query: "sony a7 iii", title: "Sony a7III + Cage Smallrig", expect: []),
        .init(query: "sony a7 iii", title: "Sony A7 III corpo, 2 batterie", expect: []),
        .init(query: "sony a7 iii", title: "Sony Alpha A7 III con impugnatura per batteria", expect: []),
        .init(query: "iphone 13 pro", title: "Scheda logica madre apple iphone 13 pro max 128", expect: [.accessoryWords]),
    ]

    struct TraitCase {
        let title: String; var body: String? = nil; var site: Site = .subito; var shippable: Bool? = true
        let expect: Set<ListingTrait>
    }

    static let traitCases: [TraitCase] = [
        .init(title: "Sony Alpha a7 III (Corpo) - Peças / Reparação", site: .vinted, shippable: nil, expect: [.forParts]),
        .init(title: "Sony A7 iii", body: "*NON È UNA VENDITA* *SONY A7 iii RUBATA* in data 11/06/26", expect: [.notForSale]),
        .init(title: "Cerco Sony A7 III", expect: [.notForSale]),
        .init(title: "BenQ W1070", body: "Funziona perfettamente, non è rotto. Solo ritiro a mano zona Milano.", expect: [.noShipping]),
        .init(title: "BenQ W1070", body: "Ritiro a mano o spedizione", expect: []),
        .init(title: "BenQ W1070", body: "Vendo", shippable: false, expect: [.noShipping]),
        .init(title: "Proiettore BenQ W1070 non si accende", expect: [.broken]),
        .init(title: "Canon EOS 80D", body: "Senza caricabatterie. Garanzia scaduta. Non accetto scambi.", expect: [.incomplete]),
        .init(title: "Canon EOS 80D", body: "Con scatola originale e scontrino, ancora in garanzia. Non manca nulla.", expect: [.originalBox, .warranty]),
        .init(title: "iPhone 13 Pro sigillato", body: "Valuto permute", expect: [.unused, .swap]),
        .init(title: "Lampada di ricambio per BenQ W1070", expect: []),
        .init(title: "Sony A7 III", body: "Preferisco lo scambio a mano. Non sono interessato a permute. Corpo privo di graffi, tracolla mai usata.", expect: []),
        .init(title: "Sony A7 III + 55mm", body: "Non vendo separatamente.", expect: []),
    ]

    /// Returns the failures, empty when everything passes.
    public static func run() -> [String] {
        var failures: [String] = []
        for c in flagCases {
            let plan = QueryPlan(c.query)
            var l = [Listing(id: "t", site: .subito, title: c.title, url: URL(string: "https://example.com")!)]
            Analyzer(plan: plan).flag(&l)
            let got = Set(l[0].flags)
            if got != c.expect {
                failures.append("flag \"\(c.title)\": attesi \(c.expect.map(\.rawValue).sorted()), ottenuti \(got.map(\.rawValue).sorted())")
            }
        }
        // An accepted alias written with letters in front is not a second model.
        var aliased = QueryPlan("sony a7 iii")
        aliased.aliases = ["7m3"]
        var al = [Listing(id: "m", site: .vinted, title: "Sony A7 III / A7M3 Full Frame + Sony FE 28-70mm", url: URL(string: "https://example.com")!)]
        Analyzer(plan: aliased).flag(&al)
        if !al[0].flags.isEmpty { failures.append("A7M3 con alias 7m3 segnato: \(al[0].flags)") }
        // Low price: below a quarter of the median of the clean title matches.
        let plan = QueryPlan("sony a7 iii")
        var priced = [900.0, 850, 1000, 950, 1100, 800, 40].enumerated().map { i, p in
            Listing(id: "p\(i)", site: .vinted, title: "Sony A7 III", price: Money(amount: p), url: URL(string: "https://example.com")!)
        }
        let median = Analyzer(plan: plan).flag(&priced)
        if median != 900 { failures.append("mediana: attesa 900, ottenuta \(median.map { "\($0)" } ?? "nil")") }
        if !priced[6].flags.contains(.lowPrice) || priced[0].flags.contains(.lowPrice) { failures.append("prezzo basso non segnato bene") }
        // Alias candidates: codes that keep turning up next to the product.
        var pool = (0..<12).map { i in
            Listing(id: "a\(i)", site: .subito, title: i < 5 ? "Sony A7 III ILCE-7M3 corpo" : "Sony A7 III kit 28-70mm", url: URL(string: "https://example.com")!)
        }
        Analyzer(plan: plan).flag(&pool)
        let aliases = Analyzer(plan: plan).aliasCandidates(pool)
        if aliases.first?.alias != "7m3" || aliases.first?.search != "sony ilce 7m3" {
            failures.append("nomi alternativi: \(aliases)")
        }
        for c in traitCases {
            var l = Listing(id: "t", site: c.site, title: c.title, description: c.body, url: URL(string: "https://example.com")!)
            l.shippable = c.shippable
            let got = Set(TraitDetector.traits(of: l))
            if got != c.expect {
                failures.append("attributi \"\(c.title)\": attesi \(c.expect.map(\.rawValue).sorted()), ottenuti \(got.map(\.rawValue).sorted())")
            }
        }
        for c in cases {
            let got = QueryPlan(c.query).match(title: c.title, description: c.body)
            if got != c.expect {
                failures.append("\"\(c.query)\" vs \"\(c.title)\": atteso \(c.expect?.rawValue ?? "no"), ottenuto \(got?.rawValue ?? "no")")
            }
        }
        let spell = QueryPlan.spellings(of: "w1070")
        if spell != ["w1070", "w 1070", "w-1070"] { failures.append("grafie di w1070: \(spell)") }
        let v = QueryPlan("benq w 1070").variants.map(\.text)
        if !v.contains("benq w1070") || !v.contains("w 1070") { failures.append("varianti di \"benq w 1070\": \(v)") }
        // URL safety and currency formatting checks.
        if !(URL(string: "https://www.subito.it/item.htm")?.isSafeWebURL ?? false) { failures.append("URL https valido rifiutato") }
        if URL(string: "file:///etc/passwd")?.isSafeWebURL ?? true { failures.append("URL file:// accettato") }
        if URL(string: "javascript:alert(1)")?.isSafeWebURL ?? true { failures.append("URL javascript: accettato") }
        let formattedInt = Money(amount: 120).formatted
        let formattedDec = Money(amount: 120.5).formatted
        if !formattedInt.contains("120") || formattedInt.contains(",00") { failures.append("Money intero: \(formattedInt)") }
        if !formattedDec.contains("120,50") { failures.append("Money decimale: \(formattedDec)") }
        return failures
    }
}
