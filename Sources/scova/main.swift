import AppKit
import Foundation
import ScovaCore

// Test front end for the search engine.
//   scova variants "benq w1070"
//   scova match "benq w1070" "Proiettore BenQ W 1070 full hd"
//   scova search "benq w1070" [--sites subito,vinted] [--json out.json] [--max N]

let args = Array(CommandLine.arguments.dropFirst())

func usage() -> Never {
    print("""
    uso:
      scova variants "<prodotto>"
      scova match "<prodotto>" "<titolo>" ["<descrizione>"]
      scova search "<prodotto>" [--sites subito,vinted] [--json file] [--max N] [--quiet]
    """)
    exit(64)
}

func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

if args.first == "selftest" {
    let failures = SelfTest.run()
    for f in failures { print("FALLITO:", f) }
    print(failures.isEmpty ? "selftest ok" : "\(failures.count) test falliti")
    exit(failures.isEmpty ? 0 : 1)
}

// scova traits <file.json>: how often each attribute shows up in saved results, with examples.
if args.first == "traits", args.count >= 2, let data = FileManager.default.contents(atPath: args[1]) {
    let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
    let listings = (try? dec.decode([Listing].self, from: data)) ?? []
    var byTrait: [ListingTrait: [Listing]] = [:]
    for l in listings { for t in TraitDetector.traits(of: l) { byTrait[t, default: []].append(l) } }
    print("\(listings.count) annunci")
    for t in ListingTrait.allCases {
        let list = byTrait[t] ?? []
        print("\(t.rawValue): \(list.count)")
        for l in list.prefix(Int(option("--n") ?? "4") ?? 4) {
            print("   ", l.title.prefix(50), "->", TraitDetector.explain(l).filter { $0.hasPrefix(t.rawValue) || ($0.hasPrefix("condizione") && t == .unused) }.joined(separator: " / "))
        }
    }
    exit(0)
}

guard args.count >= 2 else { usage() }
let plan = QueryPlan(args[1])

switch args[0] {
case "vinted-details":
    let detailBrowser = MainActor.assumeIsolated { VintedBrowser() }
    Task { @MainActor in
        do {
            let d = try await detailBrowser.itemDetails(URL(string: args[1])!)
            print("foto:", d.photos.count, d.photos.first?.absoluteString ?? "-")
            print("negozio:", d.isBusiness.map { "\($0)" } ?? "?")
            print("descrizione:", d.description ?? "-")
        } catch { print("errore:", error) }
        exit(0)
    }
    RunLoop.main.run()
case "vinted-item":
    // Development aid: prints the item page data around a key ("description", "photos"...).
    let itemBrowser = MainActor.assumeIsolated { VintedBrowser() }
    Task { @MainActor in
        do { print(try await itemBrowser.rawItemPage(URL(string: args[1])!, around: args.count > 2 ? args[2] : "description")) } catch { print("errore:", error) }
        exit(0)
    }
    RunLoop.main.run()
case "vinted-raw":
    // Development aid: prints one raw Vinted catalog item.
    let browser = MainActor.assumeIsolated { VintedBrowser() }
    Task { @MainActor in
        print((try? await browser.rawFirstItem(args[1])) ?? "nessun dato")
        exit(0)
    }
    RunLoop.main.run()
case "variants":
    print("codice modello:", plan.modelCode ?? "-")
    print("parole:", plan.words.joined(separator: ", "))
    for v in plan.variants { print(v.isBroad ? "  [ampia] " : "  ", v.text, separator: "") }
    exit(0)

case "match":
    guard args.count >= 3 else { usage() }
    let kind = plan.match(title: args[2], description: args.count > 3 ? args[3] : nil)
    print(kind.map(\.rawValue) ?? "no")
    exit(0)

case "search":
    break

default:
    usage()
}

// search: Vinted needs a WebKit view, which needs the main run loop of an app.
let siteNames = (option("--sites") ?? "subito,vinted").split(separator: ",").map(String.init)
let jsonPath = option("--json")
let quiet = args.contains("--quiet")
var options = SearchOptions()
if let max = option("--max").flatMap(Int.init) { options.maxListingsPerSite = max }

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

Task { @MainActor in
    var sources: [any MarketplaceSource] = []
    for name in siteNames {
        switch name {
        case "subito": sources.append(SubitoSource())
        case "vinted": sources.append(VintedSource(browser: VintedBrowser()))
        default: print("sito sconosciuto:", name); exit(64)
        }
    }

    print("Ricerca: \(plan.original)  (codice: \(plan.modelCode ?? "-"))")
    let started = Date()
    let result = await SearchEngine(options: options).run(plan, sources: sources) { event in
        switch event {
        case let .page(site, variant, page, received, relevant, total):
            print(String(format: "  %-7@ p%-2d %-24@ ricevuti %3d  pertinenti %3d  totale sito %@",
                         site.displayName, page + 1, "\"\(variant)\"", received, relevant, total.map(String.init) ?? "?"))
        case let .learned(aliases, category, median):
            print("  -- imparato: nomi alternativi \(aliases.isEmpty ? "nessuno" : aliases.joined(separator: ", ")), categoria Subito \(category ?? "-"), mediana \(median.map { "\(Int($0)) €" } ?? "-")")
        case let .aliasChecked(site, alias, accepted, share, samples):
            print("  \(site.displayName): nome alternativo \"\(alias)\" \(accepted ? "ACCETTATO" : "scartato") (\(Int(share * 100))% di \(samples) titoli)")
        case let .siteFinished(site, n):
            print("  \(site.displayName): finito, \(n) annunci pertinenti")
        case let .siteFailed(site, error):
            print("  \(site.displayName): ERRORE \(error)")
        }
    }

    let secs = Int(Date().timeIntervalSince(started))
    for site in Site.allCases {
        let xs = result.listings.filter { $0.site == site }
        guard !xs.isEmpty else { continue }
        let n = { (k: MatchKind) in xs.filter { $0.match == k }.count }
        print("\(site.displayName): \(n(.exact)) esatti, \(n(.variant)) varianti, \(n(.description)) solo descrizione, \(n(.weak)) deboli")
        let titled = xs.filter { $0.match >= .variant }
        let acc = titled.filter(\.likelyAccessory).count
        let low = titled.filter { !$0.likelyAccessory && $0.flags.contains(.lowPrice) }.count
        print("        tra i match nel titolo: \(titled.count - acc - low) puliti, \(acc) probabili accessori, \(low) prezzo anomalo")
    }
    if let m = result.medianPrice { print("Prezzo mediano: \(Int(m)) €") }
    print("\n\(result.listings.count) annunci in \(secs) s")
    print("Nuovi annunci portati da ogni variante:")
    for (k, v) in result.perVariant.sorted(by: { $0.value > $1.value }) { print("  \(v)\t\"\(k)\"") }

    if !quiet {
        print("")
        for l in result.listings {
            let price = l.price?.formatted ?? "-"
            var tag = [MatchKind.variant: " [variante]", .description: " [solo descrizione]", .weak: " [debole]"][l.match] ?? ""
            if l.flags.contains(.accessoryWords) { tag += " [accessorio?]" }
            if l.flags.contains(.multiModel) { tag += " [più modelli]" }
            if l.flags.contains(.lowPrice) { tag += " [prezzo basso]" }
            print("\(l.site.displayName.padding(toLength: 7, withPad: " ", startingAt: 0)) \(price.padding(toLength: 9, withPad: " ", startingAt: 0)) \(l.title)\(tag)")
            print("        \(l.url.absoluteString)   via: \(l.foundBy.joined(separator: " | "))")
        }
    }

    if let jsonPath {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        try? enc.encode(result.listings).write(to: URL(fileURLWithPath: jsonPath))
        print("JSON scritto in \(jsonPath)")
    }
    exit(0)
}

app.run()
