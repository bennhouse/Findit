import Foundation

/// Lowercased, accent-free alphanumeric tokens. A "+" right after a name becomes the token "plus"
/// so "W1070+" stays distinguishable from "W1070".
public enum TextNormalizer {
    public static func tokens(_ text: String) -> [String] {
        let folded = text
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        var out: [String] = []
        var current = ""
        var previous: Character = " "
        for ch in folded {
            if ch.isLetter || ch.isNumber {
                current.append(ch)
            } else {
                if !current.isEmpty { out.append(current); current = "" }
                // Only a "+" stuck to a name is part of it ("W1070+"); "a7 III + 2 batterie" is not.
                if ch == "+", previous.isLetter || previous.isNumber { out.append("plus") }
            }
            previous = ch
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    static func hasLetter(_ s: String) -> Bool { s.contains { $0.isLetter } }
    static func hasDigit(_ s: String) -> Bool { s.contains { $0.isNumber } }
}

public struct QueryVariant: Hashable, Sendable {
    public var text: String
    /// A wide search (brand or words without the model code) whose results are mostly filtered
    /// out locally. Sources page through it only while the total stays small.
    public var isBroad: Bool
    /// Site category to search in (Subito category key), learned from the first pass.
    public var category: String?
    /// Set when this variant tries another name for the product, learned from the first pass
    /// ("7m3" for the Sony A7 III). The engine checks it before trusting it.
    public var alias: String?

    public init(text: String, isBroad: Bool = false, category: String? = nil, alias: String? = nil) {
        self.text = text
        self.isBroad = isBroad
        self.category = category
        self.alias = alias
    }
}

/// What the user asked for, broken down so the engine can search several spellings and then keep
/// only listings that really are that product.
public struct QueryPlan: Sendable {
    public let original: String
    /// Model code in compact form ("w1070"), if the query has one.
    public let modelCode: String?
    /// Other meaningful words ("benq", "proiettore").
    public let words: [String]
    public let variants: [QueryVariant]
    /// Other names for the model code, compact ("7m3"), accepted after checking. A title with
    /// one of them counts like a title with the code.
    public var aliases: [String] = []

    /// Words that continue a model code: generations and "ti".
    static let suffixes: Set<String> = ["ii", "iii", "iv", "v", "vi", "vii", "ti"]

    static let stopwords: Set<String> = ["di", "da", "del", "della", "il", "la", "lo", "le", "per", "con", "e", "the", "for", "and", "de", "a"]

    public init(_ query: String) {
        original = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")

        // Rebuild tokens, gluing a short letter group to the plain number that follows it
        // ("w 1070", "rx-580", "gtx 1080") so they read as one model code. "eos 80d" stays apart:
        // "80d" is already a code on its own.
        let raw = TextNormalizer.tokens(original).filter { $0 != "plus" }
        var merged: [String] = []
        var i = 0
        while i < raw.count {
            let t = raw[i]
            if i + 1 < raw.count, t.count <= 3, t.allSatisfy(\.isLetter), raw[i + 1].allSatisfy(\.isNumber) {
                merged.append(t + raw[i + 1])
                i += 2
            } else {
                merged.append(t)
                i += 1
            }
        }

        // The code takes a generation suffix with it ("a7 iii", "gtx 1080 ti"), so an A7 IV or a
        // plain GTX 1080 is a different product.
        var code: String?
        if let at = merged.firstIndex(where: { TextNormalizer.hasLetter($0) && TextNormalizer.hasDigit($0) }) {
            var c = merged[at]
            if at + 1 < merged.count, Self.suffixes.contains(merged[at + 1]) {
                c += merged[at + 1]
                merged.remove(at: at + 1)
            }
            merged.remove(at: at)
            code = c
        }
        modelCode = code
        words = merged.filter { !Self.stopwords.contains($0) }

        var list: [QueryVariant] = []
        func add(_ s: String, broad: Bool = false) {
            let t = s.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty, !list.contains(where: { $0.text.lowercased() == t.lowercased() }) else { return }
            list.append(QueryVariant(text: t, isBroad: broad))
        }

        add(original)
        if let code {
            let spellings = Self.spellings(of: code)
            let prefix = words.joined(separator: " ")
            // Brand + each spelling first: the most precise searches.
            for s in spellings { add(prefix.isEmpty ? s : prefix + " " + s) }
            // The code alone catches listings that never name the brand. Short codes ("s21")
            // alone would flood the results, so only distinctive ones.
            let digits = code.filter(\.isNumber).count
            if !words.isEmpty, code.count >= 4, digits >= 3 {
                for s in spellings { add(s) }
            }
            // Brand alone: the model may only be named in the description.
            if !words.isEmpty { add(prefix, broad: true) }
        }
        variants = list
    }

    /// The ways people write a code. A letter-to-number gap is spaced when the number has 3+
    /// digits ("w 1070", "ms 512h"), a number-to-letter gap when the letters are 2+ ("a7 iii").
    /// "w1070" -> ["w1070", "w 1070", "w-1070"]; "a7iii" -> ["a7iii", "a7 iii"]; "80d" -> ["80d"].
    static func spellings(of code: String) -> [String] {
        let chars = Array(code)
        var cuts: [Int] = []
        var hyphenAt: Int?
        for i in 1..<chars.count {
            let a = chars[i - 1], b = chars[i]
            if a.isLetter && b.isNumber {
                let digits = chars[i...].prefix { $0.isNumber }.count
                if digits >= 3 { cuts.append(i); if hyphenAt == nil { hyphenAt = i } }
            } else if a.isNumber && b.isLetter {
                let letters = chars[i...].prefix { $0.isLetter }.count
                if letters >= 2 { cuts.append(i) }
            }
        }
        func join(_ at: [Int], _ sep: String) -> String {
            var s = ""
            for (i, c) in chars.enumerated() {
                if at.contains(i) { s += sep }
                s.append(c)
            }
            return s
        }
        var out = [code]
        for c in cuts { out.append(join([c], " ")) }
        if cuts.count > 1 { out.append(join(cuts, " ")) }
        if let h = hyphenAt { out.append(join([h], "-")) }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    /// Whether a listing's text is the product asked for, and how closely.
    public func match(title: String, description: String?, brand: String? = nil) -> MatchKind? {
        let titleTokens = TextNormalizer.tokens(title)
        let bodyTokens = description.map(TextNormalizer.tokens) ?? []

        if let code = modelCode {
            let a = Self.find(code: code, in: titleTokens) ?? aliases.lazy.compactMap { Self.find(code: $0, in: titleTokens) }.first
            let b = Self.find(code: code, in: bodyTokens)
            var kind: MatchKind
            switch (a, b) {
            case (.exact?, _): kind = .exact
            case (.variant?, _): kind = .variant
            case (nil, _?):
                // Only in the description. If the title names a sibling model ("Sony A7 IV",
                // text mentions the A7 III) it is probably not the product at all.
                kind = Self.titleNamesSibling(of: code, titleTokens) ? .weak : .description
            default: return nil
            }
            // With other words in the query (usually the brand), at least one must appear too.
            if !words.isEmpty {
                let have = Set(titleTokens).union(bodyTokens).union(brand.map(TextNormalizer.tokens) ?? [])
                if have.isDisjoint(with: words) { return .weak }
            }
            return kind
        }

        // No model code: every word in the title is a match; words found only with the
        // description's help are weak (a Sony A7 IV whose text mentions the A7 III, a lens
        // "for Sony A7 III").
        guard !words.isEmpty else { return nil }
        let brandTokens = brand.map(TextNormalizer.tokens) ?? []
        if hasAllWords(in: Self.grams(titleTokens + brandTokens)) { return .exact }
        if hasAllWords(in: Self.grams(titleTokens + brandTokens).union(Self.grams(bodyTokens))) { return .weak }
        return nil
    }

    /// True when the title holds something that starts like the code ("a7", "w10700") but is not it.
    static func titleNamesSibling(of code: String, _ tokens: [String]) -> Bool {
        // Stem: the code up to the end of its first number ("a7iii" -> "a7", "80d" -> "80").
        var stem = ""
        var sawDigit = false
        for ch in code {
            if ch.isNumber { sawDigit = true } else if sawDigit { break }
            stem.append(ch)
        }
        return grams(tokens).contains { $0.hasPrefix(stem) && $0 != code }
    }

    /// Tokens plus the joins of 2 and 3 neighbours, so "a7iii" answers for "a7" + "iii".
    static func grams(_ tokens: [String]) -> Set<String> {
        var out = Set(tokens)
        for i in tokens.indices {
            if i + 1 < tokens.count { out.insert(tokens[i] + tokens[i + 1]) }
            if i + 2 < tokens.count { out.insert(tokens[i] + tokens[i + 1] + tokens[i + 2]) }
        }
        return out
    }

    /// A query word counts if it is there on its own or written together with a neighbouring
    /// query word ("a7iii" for "a7 iii").
    func hasAllWords(in grams: Set<String>) -> Bool {
        for (i, w) in words.enumerated() {
            if grams.contains(w) { continue }
            if i > 0, grams.contains(words[i - 1] + w) { continue }
            if i + 1 < words.count, grams.contains(w + words[i + 1]) { continue }
            return false
        }
        return true
    }

    /// Looks for the code as one token or split across up to three neighbouring tokens.
    /// "w1070" matches "w1070", "w 1070", "w-1070"; "w1070st" and "w1070+" count as variants;
    /// "w10700" and "kw1070" do not match.
    static func find(code: String, in tokens: [String]) -> MatchKind? {
        locate(code: code, in: tokens)?.kind
    }

    /// Where the product is named in a title: the token where the code (or an alias) starts, or
    /// where the first query word is. Words before it describe what is being sold.
    func anchor(in tokens: [String]) -> Int? {
        var spots: [Int] = []
        if let code = modelCode {
            for c in [code] + aliases { if let at = Self.locate(code: c, in: tokens)?.index { spots.append(at) } }
        }
        if let first = words.first, let at = tokens.firstIndex(where: { $0 == first || $0.hasPrefix(first) }) { spots.append(at) }
        return spots.min()
    }

    static func locate(code: String, in tokens: [String]) -> (kind: MatchKind, index: Int)? {
        var best: (kind: MatchKind, index: Int)?
        for i in tokens.indices {
            guard code.hasPrefix(String(tokens[i].prefix(code.count))) || tokens[i].hasPrefix(code) else { continue }
            var joined = ""
            for j in i..<min(i + 3, tokens.count) {
                joined += tokens[j]
                if joined == code {
                    let next = j + 1 < tokens.count ? tokens[j + 1] : nil
                    if let next, next == "plus" || Self.suffixes.contains(next) {
                        if best == nil { best = (.variant, i) }
                    } else {
                        return (.exact, i)
                    }
                    break
                }
                if joined.hasPrefix(code) {
                    let rest = joined.dropFirst(code.count)
                    if rest.count <= 3, rest.allSatisfy(\.isLetter), best == nil { best = (.variant, i) }
                    break
                }
                if !code.hasPrefix(joined) { break }
            }
        }
        return best
    }
}
