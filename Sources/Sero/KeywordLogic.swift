import Foundation
import NaturalLanguage

// Sero 1.5: the Marketing panel's Keyword tab, the part that needs no page
// and no network, so the tests can hold it to account (KeywordTests).
//
// A keyword is typed ("homeopathy doctor in lohegaon"); the page in front is
// read once (KeywordPage, from the panel's script or, in the tests, from
// HTML) and judged three ways:
//
// - Where it appears: title, description, H1, H2/H3, the first 100 words,
//   the address, image alt text, internal link text and structured data,
//   each Good, Partly or Missing.
// - How it's used: how often per 1,000 words, how it spreads through the
//   page, and whether it is stuffed. No "density %" target: there isn't one.
// - Against Google's top 10 (only when Compare with Google is pressed): the
//   length they run to, the topics most of them cover, the sections they
//   have, and what kind of page Google shows for the keyword.
//
// Matching is by meaning-preserving word forms, not exact strings: Apple's
// NaturalLanguage lemmas plus a light stem, case and accents folded, and
// little words ("in", "the", "for") ignored, so "homeopathic doctors in
// Lohegaon" counts for "homeopathy doctor lohegaon" as a close variant.

// MARK: - words

/// One word of a text, as the matching sees it.
struct KWToken: Equatable, Sendable {
    /// The word as written, lower case, accents folded.
    let surface: String
    /// A light stem of it: "doctors" → "doctor", "clinics" → "clinic".
    let key: String
    /// NaturalLanguage's lemma, when it has one ("children" → "child").
    let lemma: String
    /// A little word: "in", "the", "for".
    let stop: Bool
    /// NaturalLanguage's word class: "Noun", "Adjective"… ("" untagged).
    var kind = ""
    /// A line, a sentence's end or a separator (| ·) since the word
    /// before: a keyword isn't matched across it.
    var breakBefore = false
}

enum KeywordText {
    static let stopWords: Set<String> = [
        "a", "an", "the", "and", "or", "but", "nor", "of", "in", "on", "at", "to", "for", "from", "by", "with", "about",
        "into", "near", "me", "my", "our", "your", "their", "its", "his", "her", "is", "are", "was", "were", "be", "been",
        "being", "it", "this", "that", "these", "those", "as", "than", "then", "so", "if", "do", "does", "did", "can",
        "will", "would", "should", "could", "may", "might", "must", "has", "have", "had", "not", "no", "we", "you", "they",
        "i", "he", "she", "them", "us", "what", "which", "who", "whom", "how", "when", "where", "why", "all", "any", "some",
        "each", "every", "both", "more", "most", "other", "such", "own", "same", "too", "very", "just", "also", "here",
        "there", "up", "down", "out", "over", "under", "again", "via", "per", "&",
    ]

    /// Lower case, accents and curly quotes folded.
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en"))
            .replacingOccurrences(of: "’", with: "'")
    }

    /// A light English stem: plurals and possessives off, nothing cleverer,
    /// so a stem is still a word someone would recognise.
    static func stem(_ word: String) -> String {
        var w = word
        if w.hasSuffix("'s") { w.removeLast(2) }
        if w.hasSuffix("'") { w.removeLast() }
        guard w.count > 3 else { return w }
        if w.hasSuffix("ies"), w.count > 4 { return String(w.dropLast(3)) + "y" }
        if w.hasSuffix("sses") || w.hasSuffix("xes") || w.hasSuffix("ches") || w.hasSuffix("shes") || w.hasSuffix("zes") {
            return String(w.dropLast(2))
        }
        if w.hasSuffix("s"), !w.hasSuffix("ss"), !w.hasSuffix("us"), !w.hasSuffix("is") { return String(w.dropLast()) }
        return w
    }

    /// The text's words in order, tagged when `tagging` (lemmas and word
    /// classes; a little slower, so the long texts of the top 10 ask only
    /// when they need the classes).
    static func tokens(_ text: String, tagging: Bool = true) -> [KWToken] {
        guard !text.isEmpty else { return [] }
        var out: [KWToken] = []
        let range = text.startIndex..<text.endIndex
        var last = text.startIndex
        func add(_ r: Range<String.Index>, lemma: String?, kind: String) {
            guard var token = make(String(text[r]), lemma: lemma, kind: kind) else { return }
            token.breakBefore = !out.isEmpty && last <= r.lowerBound
                && text[last..<r.lowerBound].contains { "\n.!?|·•;:\u{2014}".contains($0) }
            out.append(token)
            last = r.upperBound
        }
        if !tagging {
            let tokenizer = NLTokenizer(unit: .word)
            tokenizer.string = text
            tokenizer.enumerateTokens(in: range) { r, _ in
                add(r, lemma: nil, kind: "")
                return true
            }
            return out
        }
        let tagger = NLTagger(tagSchemes: [.lemma, .lexicalClass])
        tagger.string = text
        tagger.setLanguage(english(text) ? .english : (NLLanguageRecognizer.dominantLanguage(for: text) ?? .english), range: range)
        tagger.enumerateTags(in: range, unit: .word, scheme: .lexicalClass, options: [.omitPunctuation, .omitWhitespace]) { tag, r in
            add(r, lemma: tagger.tag(at: r.lowerBound, unit: .word, scheme: .lemma).0?.rawValue, kind: tag?.rawValue ?? "")
            return true
        }
        return out
    }

    /// Short texts are too short for language detection: English unless
    /// clearly something else.
    private static func english(_ text: String) -> Bool {
        guard text.count > 80 else { return true }
        let found = NLLanguageRecognizer.dominantLanguage(for: String(text.prefix(2_000)))
        return found == nil || found == .english || found == .undetermined
    }

    private static func make(_ raw: String, lemma: String?, kind: String) -> KWToken? {
        let folded = fold(raw)
        // The "'s" NaturalLanguage splits off "Lohegaon's" isn't a word.
        if folded == "'s" || folded == "'" { return nil }
        let word = folded.trimmingCharacters(in: CharacterSet.alphanumerics.inverted.subtracting(CharacterSet(charactersIn: "&")))
        guard !word.isEmpty, word.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) || word == "&" else {
            return nil
        }
        let key = stem(word)
        var lem = lemma.map(fold) ?? key
        // NaturalLanguage's "best" is "good", "better" "well": right for
        // grammar, wrong for keywords, where the word itself matters.
        if lem.isEmpty || ["good", "well", "bad"].contains(lem) && lem != word { lem = key }
        return KWToken(surface: word, key: key, lemma: lem, stop: stopWords.contains(word), kind: kind)
    }

    /// Whether two words are the same word for a keyword's purposes: the
    /// same stem or lemma, or close forms of one ("homeopathy",
    /// "homeopathic"), sharing all but the last few letters.
    static func close(_ a: KWToken, _ b: KWToken) -> Bool {
        if a.key == b.key || a.lemma == b.lemma || a.key == b.lemma || a.lemma == b.key { return true }
        let x = Array(a.key), y = Array(b.key)
        let shorter = min(x.count, y.count)
        guard shorter >= 6 else { return false }
        var common = 0
        while common < shorter, x[common] == y[common] { common += 1 }
        return common >= 6 && Double(common) >= 0.75 * Double(shorter) && abs(x.count - y.count) <= 3
    }

    /// A word count as a person writes it: 1,240.
    static func number(_ value: Int) -> String {
        let format = NumberFormatter()
        format.numberStyle = .decimal
        format.locale = Locale(identifier: "en_US")
        return format.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// Words joined as a sentence would: "a", "a and b", "a, b and c".
    static func list(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
    }
}

// MARK: - the keyword

struct KeywordQuery: Equatable, Sendable {
    /// As typed, spaces tidied.
    let phrase: String
    /// Every word, little ones too, for exact matches.
    let all: [KWToken]
    /// The words that matter.
    let terms: [KWToken]
    /// The words as typed, by position in `terms`, for what the panel says.
    let shown: [String]

    init(_ phrase: String) {
        let tidy = phrase.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        self.phrase = tidy
        all = KeywordText.tokens(tidy)
        var terms = all.filter { !$0.stop }
        if terms.isEmpty { terms = all }
        self.terms = terms
        shown = terms.map(\.surface)
    }

    var isEmpty: Bool { terms.isEmpty }
}

/// One place a keyword was found in a text, by word position.
struct KWHit: Equatable, Sendable {
    let start: Int
    let end: Int
    /// Word for word, as typed (case and accents aside).
    let exact: Bool
    /// The words found, lower case: "homeopathic doctors in lohegaon".
    let text: String
}

/// What a piece of text has of the keyword.
struct KWCoverage: Equatable, Sendable {
    var found: [Int] = []
    var missing: [Int] = []
    var exact = false
    var hits: [KWHit] = []
    var full: Bool { missing.isEmpty && !found.isEmpty }
    var some: Bool { !found.isEmpty }
}

enum KeywordMatch {
    /// Every place the keyword appears in `tokens`: word for word (exact),
    /// or all its words in close forms within a few words of each other,
    /// in any order (a variant). One hit doesn't overlap the next.
    /// `partial`: for a keyword of three words or more, all but one of them
    /// together counts too ("homeopathic doctor" for "homeopathy doctor in
    /// lohegaon"), as the close variants a reader would recognise.
    static func hits(_ query: KeywordQuery, in tokens: [KWToken], partial: Bool = false) -> [KWHit] {
        guard !query.terms.isEmpty, !tokens.isEmpty else { return [] }
        var out: [KWHit] = []
        let n = query.all.count
        func exact(at i: Int) -> Bool {
            i + n <= tokens.count && (0..<n).allSatisfy { tokens[i + $0].surface == query.all[$0].surface && ($0 == 0 || !tokens[i + $0].breakBefore) }
        }
        var i = 0
        while i < tokens.count {
            if exact(at: i) {
                out.append(KWHit(start: i, end: i + n - 1, exact: true, text: tokens[i..<(i + n)].map(\.surface).joined(separator: " ")))
                i += n
                continue
            }
            let token = tokens[i]
            guard !token.stop || query.terms.allSatisfy(\.stop), query.terms.contains(where: { KeywordText.close($0, token) }) else {
                i += 1
                continue
            }
            // The window: as many words as the keyword has, and two more.
            var covered = Set<Int>()
            var content = 0
            var j = i
            var end: Int?
            var run = i
            var gap = false
            while j < tokens.count, content < query.terms.count + 2, j == i || !tokens[j].breakBefore {
                let word = tokens[j]
                if !word.stop || query.terms.allSatisfy(\.stop) {
                    content += 1
                    var matched = false
                    for (index, term) in query.terms.enumerated() where !covered.contains(index) && KeywordText.close(term, word) {
                        covered.insert(index)
                        matched = true
                        break
                    }
                    if matched, !gap { run = j } else if !matched { gap = true }
                }
                if covered.count == query.terms.count { end = j; break }
                j += 1
            }
            // All but one of the words, side by side.
            if end == nil, partial, query.terms.count >= 3 {
                let together = tokens[i...run].filter { !$0.stop }.count
                if together >= query.terms.count - 1 { end = run }
            }
            // The words word for word a little further on: that's the match.
            if let end, end > i, let later = (i + 1...end).first(where: exact(at:)) {
                i = later
                continue
            }
            if let end {
                out.append(KWHit(start: i, end: end, exact: false, text: tokens[i...end].map(\.surface).joined(separator: " ")))
                i = end + 1
            } else {
                i += 1
            }
        }
        return out
    }

    /// Which of the keyword's words a short text (a title, a heading) has,
    /// anywhere in it.
    static func coverage(_ query: KeywordQuery, in text: String) -> KWCoverage {
        coverage(query, tokens: KeywordText.tokens(text))
    }

    static func coverage(_ query: KeywordQuery, tokens: [KWToken]) -> KWCoverage {
        var result = KWCoverage()
        for (index, term) in query.terms.enumerated() {
            if tokens.contains(where: { KeywordText.close(term, $0) }) { result.found.append(index) } else { result.missing.append(index) }
        }
        result.hits = hits(query, in: tokens)
        result.exact = result.hits.contains(where: \.exact)
        return result
    }
}

// MARK: - the page

/// What the Keyword tab reads of a page: the panel's script in Sero's world
/// (KeywordScripts.facts), or HTML in the tests and nowhere else.
struct KeywordPage: Equatable, Sendable {
    var url = ""
    var title = ""
    var description = ""
    var h1: [String] = []
    /// H2s and H3s, in order.
    var sub: [String] = []
    /// The main content's blocks in order (headings, paragraphs, list
    /// items), nav, header and footer left out.
    var text = ""
    /// The paragraphs, for the weakest one; their order is the script's.
    var paragraphs: [String] = []
    var images = 0
    var alts: [String] = []
    /// The text of links to the same site.
    var anchors: [String] = []
    var jsonld: [String] = []
    /// tel, map, address, cart, byline, date, form; "prices:n".
    var signals: Set<String> = []
    var ogType = ""

    var host: String { SERP.domain(of: url) }
    var path: String { URL(string: url)?.path ?? "/" }

    static func from(_ facts: [String: Any]) -> KeywordPage {
        var page = KeywordPage()
        page.url = facts["url"] as? String ?? ""
        page.title = clean(facts["title"] as? String)
        page.description = clean(facts["description"] as? String)
        page.h1 = (facts["h1"] as? [String] ?? []).map(clean).filter { !$0.isEmpty }
        page.sub = (facts["sub"] as? [String] ?? []).map(clean).filter { !$0.isEmpty }
        page.text = facts["text"] as? String ?? ""
        page.paragraphs = (facts["paragraphs"] as? [String] ?? []).map(clean)
        page.images = facts["images"] as? Int ?? 0
        page.alts = (facts["alts"] as? [String] ?? []).map(clean)
        page.anchors = (facts["anchors"] as? [String] ?? []).map(clean).filter { !$0.isEmpty }
        page.jsonld = facts["jsonld"] as? [String] ?? []
        page.signals = Set(facts["signals"] as? [String] ?? [])
        page.ogType = facts["ogType"] as? String ?? ""
        return page
    }

    private static func clean(_ text: String?) -> String {
        (text ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The same facts from a page's HTML, read as the script reads the live
    /// page, for the tests' fixtures.
    static func from(html: String, url: String) -> KeywordPage {
        // The Mac's HTML tidier predates HTML5 and drops its elements: as
        // marked divs, nav, header and footer can still be left out.
        let tags = "header|nav|footer|aside|main|article|section|figure|figcaption"
        let html = html.replacingOccurrences(of: "<(\(tags))(\\s|>)", with: "<div data-tag=\"$1\"$2", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "</(\(tags))>", with: "</div>", options: [.regularExpression, .caseInsensitive])
        guard let doc = try? XMLDocument(xmlString: html, options: [.documentTidyHTML]) else { return KeywordPage(url: url) }
        func all(_ path: String) -> [XMLNode] { (try? doc.nodes(forXPath: path)) ?? [] }
        func texts(_ path: String) -> [String] { all(path).map { clean($0.stringValue) }.filter { !$0.isEmpty } }
        func named(_ names: [String]) -> String { names.map { "local-name()='\($0)'" }.joined(separator: " or ") }
        let away = "not(ancestor::*[@data-tag='nav' or @data-tag='header' or @data-tag='footer' or @data-tag='aside'])"
        var facts: [String: Any] = ["url": url]
        facts["title"] = texts("//*[local-name()='title']").first ?? ""
        facts["description"] = texts("//*[local-name()='meta'][translate(@name,'DESCRIPTION','description')='description']/@content").first ?? ""
        facts["h1"] = texts("//*[local-name()='h1']")
        facts["sub"] = texts("//*[\(named(["h2", "h3"]))][\(away)]")
        let blocks = all("//*[\(named(["h1", "h2", "h3", "h4", "p", "li", "td", "blockquote"]))][\(away) or local-name()='h1']")
            .filter { node in
                // Not a block inside another block: its words count once.
                var parent = node.parent
                while let up = parent {
                    if ["p", "li", "td", "blockquote"].contains(up.localName ?? "") { return false }
                    parent = up.parent
                }
                return true
            }
        facts["text"] = blocks.map { clean($0.stringValue) }.filter { !$0.isEmpty }.joined(separator: "\n")
        facts["paragraphs"] = blocks.filter { ["p", "li", "blockquote"].contains($0.localName ?? "") }.map { clean($0.stringValue) }
            .filter { !$0.isEmpty }
        let images = all("//*[local-name()='img']")
        facts["images"] = images.count
        facts["alts"] = images.map { ($0 as? XMLElement)?.attribute(forName: "alt")?.stringValue ?? "" }
        let host = SERP.domain(of: url)
        facts["anchors"] = all("//*[local-name()='a'][@href]").compactMap { node -> String? in
            guard let href = (node as? XMLElement)?.attribute(forName: "href")?.stringValue,
                  let target = URL(string: href, relativeTo: URL(string: url)), target.scheme?.hasPrefix("http") == true else { return nil }
            let to = SERP.domain(of: target.absoluteString)
            guard to == host || to.hasSuffix("." + host) else { return nil }
            return clean(node.stringValue)
        }
        facts["jsonld"] = all("//*[local-name()='script'][@type='application/ld+json']").map { $0.stringValue ?? "" }
        var signals: [String] = []
        if !all("//*[local-name()='a'][starts-with(@href,'tel:')]").isEmpty { signals.append("tel") }
        if !all("//*[local-name()='address']").isEmpty { signals.append("address") }
        if !all("//*[local-name()='iframe'][contains(@src,'map')]").isEmpty { signals.append("map") }
        facts["signals"] = signals
        return from(facts)
    }

    var words: [KWToken] { KeywordText.tokens(text) }

    /// Schema nodes: everything in the page's JSON-LD with a type.
    var schemaNodes: [[String: Any]] { GEOReport.nodes(fromJSONLD: jsonld) }
    var schemaTypes: [String] { schemaNodes.flatMap(GEOReport.types(of:)) }

    /// How many prices the script counted on the page.
    var prices: Int {
        signals.first { $0.hasPrefix("prices:") }.flatMap { Int($0.dropFirst(7)) } ?? 0
    }
}

// MARK: - where the keyword appears

/// One line of "Where the keyword appears".
struct KeywordCheck: Equatable, Identifiable, Sendable {
    enum State: Equatable, Sendable { case good, partly, missing, info }
    let id: String
    let title: String
    let state: State
    /// The chip's words: Good, Partly, Missing, or something more exact
    /// ("No area").
    var chip: String
    /// How much the line counts in the placement score.
    var weight: Double = 1
    /// The missing words, for Fix these first.
    var missing: [String] = []

    var level: SEOCheck.Level {
        switch state {
        case .good: return .good
        case .partly: return .warn
        case .missing: return .bad
        case .info: return .info
        }
    }

    var points: Double? {
        switch state {
        case .good: return 1
        case .partly: return 0.5
        case .missing: return 0
        case .info: return nil
        }
    }
}

enum KeywordPlacement {
    static func checks(_ query: KeywordQuery, page: KeywordPage, body: [KWToken]? = nil) -> [KeywordCheck] {
        let body = body ?? page.words
        var out: [KeywordCheck] = []
        func shown(_ indices: [Int]) -> String { indices.map { query.shown[$0] }.joined(separator: " ") }
        func words(_ indices: [Int]) -> [String] { indices.map { query.shown[$0] } }

        // Title: whether it has the keyword, and whether near its start.
        let title = KeywordText.tokens(page.title)
        let inTitle = KeywordMatch.coverage(query, tokens: title)
        if page.title.isEmpty {
            out.append(.init(id: "title", title: "Title", state: .missing, chip: "Missing", weight: 2, missing: query.shown))
        } else if inTitle.full {
            let first = title.firstIndex { token in query.terms.contains { KeywordText.close($0, token) } } ?? 0
            let early = first <= max(3, title.count / 3)
            out.append(.init(id: "title", title: early ? "Title, near the start" : "Title, but late in it",
                             state: early ? .good : .partly, chip: early ? "Good" : "Partly", weight: 2))
        } else if inTitle.some {
            out.append(.init(id: "title", title: "Title has \"\(shown(inTitle.found))\", not \"\(shown(inTitle.missing))\"",
                             state: .partly, chip: "Partly", weight: 2, missing: words(inTitle.missing)))
        } else {
            out.append(.init(id: "title", title: "Title", state: .missing, chip: "Missing", weight: 2, missing: query.shown))
        }

        // Meta description.
        let inDescription = KeywordMatch.coverage(query, in: page.description)
        if page.description.isEmpty {
            out.append(.init(id: "description", title: "Meta description (none)", state: .missing, chip: "Missing", missing: query.shown))
        } else {
            out.append(field("description", "Meta description", inDescription, query))
        }

        // H1.
        if page.h1.isEmpty {
            out.append(.init(id: "h1", title: "H1 (the page has none)", state: .missing, chip: "Missing", weight: 2, missing: query.shown))
        } else {
            let best = page.h1.map { KeywordMatch.coverage(query, in: $0) }.max { $0.found.count < $1.found.count } ?? KWCoverage()
            if best.full {
                out.append(.init(id: "h1", title: "H1", state: .good, chip: "Good", weight: 2))
            } else if best.some {
                out.append(.init(id: "h1", title: "H1 has \"\(shown(best.found))\", not \"\(shown(best.missing))\"",
                                 state: .partly, chip: "Partly", weight: 2, missing: words(best.missing)))
            } else {
                out.append(.init(id: "h1", title: "H1", state: .missing, chip: "Missing", weight: 2, missing: query.shown))
            }
        }

        // H2 or H3.
        let subs = page.sub.map { KeywordMatch.coverage(query, in: $0) }
        if subs.contains(where: \.full) {
            out.append(.init(id: "sub", title: "In an H2 or H3", state: .good, chip: "Good"))
        } else if let best = subs.max(by: { $0.found.count < $1.found.count }), best.some {
            out.append(.init(id: "sub", title: "H2/H3 have \"\(shown(best.found))\", not \"\(shown(best.missing))\"",
                             state: .partly, chip: "Partly", missing: words(best.missing)))
        } else {
            out.append(.init(id: "sub", title: page.sub.isEmpty ? "In an H2 or H3 (the page has none)" : "In an H2 or H3",
                             state: .missing, chip: "Missing", missing: query.shown))
        }

        // The first 100 words.
        let first = KeywordMatch.hits(query, in: body).first.map { $0.start + 1 }
        if let first, first <= 100 {
            out.append(.init(id: "first", title: "First 100 words (word \(first))", state: .good, chip: "Good", weight: 1.5))
        } else {
            let opening = KeywordMatch.coverage(query, tokens: Array(body.prefix(100)))
            let note = first.map { "First 100 words (first at word \(KeywordText.number($0)))" } ?? "First 100 words"
            out.append(.init(id: "first", title: note, state: opening.some && query.terms.count > 1 ? .partly : .missing,
                             chip: opening.some && query.terms.count > 1 ? "Partly" : "Missing", weight: 1.5, missing: words(opening.missing)))
        }

        // The address.
        let path = page.path
        if path.isEmpty || path == "/" {
            out.append(.init(id: "url", title: "URL (the home page has no slug)", state: .info, chip: "Home", weight: 1))
        } else {
            let slug = path.replacingOccurrences(of: "[-_/.+]", with: " ", options: .regularExpression)
            out.append(field("url", "URL", KeywordMatch.coverage(query, in: slug), query))
        }

        // Image alt text: n of m.
        let alts = page.alts.filter { !$0.isEmpty }
        if page.images == 0 {
            out.append(.init(id: "alt", title: "Image alt text (no images)", state: .info, chip: "–", weight: 0.5))
        } else {
            let full = alts.filter { KeywordMatch.coverage(query, in: $0).full }.count
            let some = alts.filter { KeywordMatch.coverage(query, in: $0).some }.count
            let state: KeywordCheck.State = full > 0 ? .good : some > 0 ? .partly : .missing
            out.append(.init(id: "alt", title: "Image alt text (\(max(full, some)) of \(page.images) images)", state: state,
                             chip: state == .good ? "Good" : state == .partly ? "Partly" : "Missing", weight: 0.5))
        }

        // Internal link text.
        if page.anchors.isEmpty {
            out.append(.init(id: "links", title: "Internal link text (no internal links)", state: .info, chip: "–", weight: 0.5))
        } else {
            let covers = page.anchors.prefix(600).map { KeywordMatch.coverage(query, in: $0) }
            let state: KeywordCheck.State = covers.contains(where: \.full) ? .good
                : covers.contains(where: { $0.found.count * 2 >= query.terms.count && $0.some }) ? .partly : .missing
            out.append(.init(id: "links", title: "Internal link text", state: state,
                             chip: state == .good ? "Good" : state == .partly ? "Partly" : "Missing", weight: 0.5))
        }

        out.append(schema(query, page: page))
        return out
    }

    /// A field judged on its own: all of the keyword's words, some, none.
    private static func field(_ id: String, _ title: String, _ cover: KWCoverage, _ query: KeywordQuery) -> KeywordCheck {
        if cover.full { return .init(id: id, title: title, state: .good, chip: "Good") }
        if cover.some {
            let missing = cover.missing.map { query.shown[$0] }
            return .init(id: id, title: "\(title) lacks \"\(missing.joined(separator: " "))\"", state: .partly, chip: "Partly",
                         missing: missing)
        }
        return .init(id: id, title: title, state: .missing, chip: "Missing", missing: query.shown)
    }

    static let schemaKinds: Set<String> = ["Organization", "Corporation", "Service", "ProfessionalService", "MedicalBusiness"]

    /// Structured data: a LocalBusiness, Organization or Service whose name
    /// or description has the keyword's words, and where it serves.
    static func schema(_ query: KeywordQuery, page: KeywordPage) -> KeywordCheck {
        let nodes = page.schemaNodes.filter { node in
            GEOReport.types(of: node).contains { schemaKinds.contains($0) || GEOReport.isLocal($0) }
        }
        guard !nodes.isEmpty else {
            return .init(id: "schema", title: "Schema (no LocalBusiness, Organization or Service)", state: .missing, chip: "Missing",
                         weight: 0.5)
        }
        let kind = nodes.flatMap(GEOReport.types(of:)).first { GEOReport.isLocal($0) } ?? GEOReport.types(of: nodes[0]).first ?? "Schema"
        func text(_ value: Any?) -> String {
            switch value {
            case let s as String: return s
            case let list as [Any]: return list.map(text).joined(separator: " ")
            case let object as [String: Any]:
                return ["name", "addressLocality", "addressRegion", "streetAddress", "description"].map { text(object[$0]) }
                    .joined(separator: " ")
            default: return ""
            }
        }
        let named = nodes.map { [text($0["name"]), text($0["description"]), text($0["serviceType"]), text($0["areaServed"]),
                                 text($0["address"])].joined(separator: " ") }.joined(separator: " ")
        let area = nodes.contains { $0["areaServed"] != nil || $0["address"] != nil || $0["serviceArea"] != nil }
        let cover = KeywordMatch.coverage(query, in: named)
        let label = "Schema (\(kind)\(area ? ", area" : ""))"
        if !area {
            return .init(id: "schema", title: "Schema (\(kind), no area)", state: .partly, chip: "No area", weight: 0.5)
        }
        if cover.full || cover.found.count * 2 >= query.terms.count {
            return .init(id: "schema", title: label, state: .good, chip: "Good", weight: 0.5)
        }
        return .init(id: "schema", title: label + " lacks the keyword", state: .partly, chip: "Partly", weight: 0.5)
    }

    /// 0–1: the lines that count, by weight.
    static func points(_ checks: [KeywordCheck]) -> Double {
        let counted = checks.compactMap { check in check.points.map { ($0, check.weight) } }
        let total = counted.map(\.1).reduce(0, +)
        guard total > 0 else { return 0 }
        return counted.map { $0.0 * $0.1 }.reduce(0, +) / total
    }

    /// "6 of 9": the lines that are Good, of those that count.
    static func tally(_ checks: [KeywordCheck]) -> (good: Int, of: Int) {
        let counted = checks.filter { $0.state != .info }
        return (counted.filter { $0.state == .good }.count, counted.count)
    }
}

// MARK: - how it's used

struct KeywordUsage: Equatable, Sendable {
    enum Stuffing: String, Sendable { case none = "None", heavy = "Heavy", stuffed = "Stuffed" }
    var exact = 0
    var variants = 0
    var words = 0
    /// Uses in each third of the page.
    var thirds = [0, 0, 0]
    var stuffing = Stuffing.none
    /// Close variants found, most common first.
    var found: [String] = []
    /// The word the keyword first appears at, from 1.
    var first: Int?

    var count: Int { exact + variants }
    var perThousand: Double { words > 0 ? Double(count) * 1_000 / Double(words) : 0 }
    var spread: Int { thirds.filter { $0 > 0 }.count }

    /// 0–1, for the score: used, spread out, not stuffed.
    var points: Double {
        guard count > 0 else { return 0 }
        let spreadPoints = [0, 0.1, 0.2, 0.3][spread]
        let stuffPoints: Double = stuffing == .none ? 0.3 : stuffing == .heavy ? 0.1 : 0
        return 0.4 + spreadPoints + stuffPoints
    }

    /// The card's chip: Natural, Heavy, Stuffed, Thin, Not used.
    var verdict: (text: String, level: SEOCheck.Level) {
        if count == 0 { return ("Not used", .bad) }
        if stuffing == .stuffed { return ("Stuffed", .bad) }
        if stuffing == .heavy { return ("Heavy", .warn) }
        if spread < 2 && words >= 300 { return ("Bunched", .warn) }
        return ("Natural", .good)
    }

    /// Uses per 1,000 words past which a keyword reads as stuffed: lower
    /// for longer keywords, which take more words each time.
    static func limit(terms: Int) -> Double {
        terms <= 1 ? 30 : terms == 2 ? 20 : 14
    }

    static func measure(_ query: KeywordQuery, tokens: [KWToken]) -> KeywordUsage {
        var usage = KeywordUsage()
        usage.words = tokens.count
        let hits = KeywordMatch.hits(query, in: tokens, partial: true)
        usage.exact = hits.filter(\.exact).count
        usage.variants = hits.count - usage.exact
        usage.first = hits.first.map { $0.start + 1 }
        if !tokens.isEmpty {
            for hit in hits { usage.thirds[min(2, hit.start * 3 / tokens.count)] += 1 }
        }
        var tally: [String: Int] = [:]
        for hit in hits where !hit.exact { tally[hit.text, default: 0] += 1 }
        usage.found = tally.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
        let limit = limit(terms: query.terms.count)
        // Stuffing is the exact phrase over and over; variants read as
        // natural writing and count for a third.
        let weighted = Double(usage.exact) + Double(usage.variants) / 3
        let rate = usage.words > 0 ? weighted * 1_000 / Double(usage.words) : 0
        if usage.exact >= 4 {
            usage.stuffing = rate > limit * 1.5 ? .stuffed : rate > limit ? .heavy : .none
        }
        return usage
    }

    /// "5 times in 640 words, plus 4 close variants".
    var line: String {
        let times = exact == 1 ? "Once" : "\(exact) times"
        var text = "\(times) in \(KeywordText.number(words)) words"
        if variants > 0 { text += ", plus \(variants) close variant\(variants == 1 ? "" : "s")" }
        if count > 0 { text += String(format: " (%.1f per 1,000)", perThousand) }
        return text
    }
}

/// A secondary keyword, briefly: how often, and in which places.
struct SecondaryKeyword: Equatable, Identifiable, Sendable {
    let phrase: String
    let count: Int
    let inTitle: Bool
    let inHeadings: Bool
    var id: String { phrase }

    var level: SEOCheck.Level { count == 0 ? .bad : (inTitle || inHeadings) ? .good : .warn }
    var chip: String { count == 0 ? "Missing" : (inTitle || inHeadings) ? "Good" : "Text only" }
    var line: String {
        var places: [String] = []
        if inTitle { places.append("title") }
        if inHeadings { places.append("headings") }
        let times = count == 1 ? "once" : "\(count) times"
        return count == 0 ? "Not on the page" : "Used \(times)" + (places.isEmpty ? "" : ", in the " + KeywordText.list(places))
    }

    static func measure(_ phrase: String, page: KeywordPage, body: [KWToken]) -> SecondaryKeyword {
        let query = KeywordQuery(phrase)
        let count = KeywordMatch.hits(query, in: body).count
        let title = KeywordMatch.coverage(query, in: page.title).full
        let headings = (page.h1 + page.sub).contains { KeywordMatch.coverage(query, in: $0).full }
        return SecondaryKeyword(phrase: query.phrase, count: count, inTitle: title, inHeadings: headings)
    }
}

// MARK: - the top 10

/// A result of the search, as read in a hidden page.
struct RivalPage: Equatable, Identifiable, Sendable {
    let position: Int
    let url: String
    let title: String
    /// Nil when it didn't load in time or couldn't be read.
    var page: KeywordPage?
    /// This page itself, ranking.
    var mine = false
    var id: Int { position }
    var host: String { SERP.domain(of: url) }
    var words: Int? { page.map { KeywordText.tokens($0.text, tagging: false).count } }
}

/// A topic the top pages cover: in how many, and whether this page does.
struct KeywordTopic: Equatable, Identifiable, Sendable {
    let text: String
    let count: Int
    let covered: Bool
    var id: String { text }
}

/// A section most of the top pages have.
struct KeywordSection: Equatable, Identifiable, Sendable {
    let title: String
    let count: Int
    let headings: [String]
    var id: String { title }
}

enum PageKind: String, CaseIterable, Sendable {
    case local, directory, service, article, product, category, other

    /// "local business", "directory"…, for sentences.
    var name: String {
        switch self {
        case .local: return "local business"
        case .directory: return "directory"
        case .service: return "service"
        case .article: return "blog or article"
        case .product: return "product"
        case .category: return "category"
        case .other: return "general"
        }
    }

    var plural: String {
        switch self {
        case .local: return "local business pages"
        case .directory: return "directories"
        case .service: return "service pages"
        case .article: return "articles and blog posts"
        case .product: return "product pages"
        case .category: return "category pages"
        case .other: return "general pages"
        }
    }

    /// Kinds that answer the same search: a clinic's page, its service
    /// pages and the directories that list it all answer "doctor near me".
    var group: String {
        switch self {
        case .local, .directory, .service: return "business"
        case .article: return "article"
        case .product, .category: return "shop"
        case .other: return "other"
        }
    }
}

struct KeywordIntent: Equatable, Sendable {
    let kinds: [PageKind: Int]
    let page: PageKind
    let level: SEOCheck.Level
    let line: String
    var chip: String { level == .good ? "Matches" : level == .warn ? "Mixed" : "Mismatch" }
    /// What Google shows most, by count.
    var top: [PageKind] { kinds.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue }.map(\.key) }
    var points: Double { level == .good ? 1 : level == .warn ? 0.5 : 0 }
}

enum KeywordIntentRules {
    static let directories: Set<String> = [
        "justdial.com", "practo.com", "sulekha.com", "lybrate.com", "yelp.com", "yellowpages.com", "tripadvisor.com",
        "tripadvisor.in", "zomato.com", "indiamart.com", "clutch.co", "g2.com", "capterra.com", "healthgrades.com",
        "zocdoc.com", "angi.com", "houzz.com", "thumbtack.com", "booking.com", "trustpilot.com", "yell.com", "bark.com",
        "credihealth.com", "magicpin.in", "nobroker.in", "urbancompany.com", "99acres.com", "magicbricks.com",
        "doctoranytime.com", "vitals.com", "webmd.com", "bbb.org", "foursquare.com", "mapquest.com", "checkatrade.com",
        "expertise.com", "threebestrated.com", "threebestrated.in", "quora.com", "reddit.com", "facebook.com", "instagram.com",
        "youtube.com", "linkedin.com", "wikipedia.org", "amazon.com", "amazon.in", "flipkart.com",
    ]
    /// Sites whose pages are other kinds whatever they show.
    static let kindOfSite: [String: PageKind] = [
        "quora.com": .article, "reddit.com": .article, "wikipedia.org": .article, "youtube.com": .article,
        "webmd.com": .article, "amazon.com": .category, "amazon.in": .category, "flipkart.com": .category,
    ]

    static func kind(url: String, title: String, page: KeywordPage?) -> PageKind {
        let host = SERP.domain(of: url)
        let base = directories.first { host == $0 || host.hasSuffix("." + $0) }
        if let base { return kindOfSite[base] ?? .directory }
        let path = (URL(string: url)?.path ?? "").lowercased()
        let words = KeywordText.fold(title)
        let types = Set(page?.schemaTypes ?? [])
        let signals = page?.signals ?? []
        let prices = page?.prices ?? 0
        if words.range(of: #"^(top|best) \d+|\b\d+ best\b|\blist of\b|\bnear me\b"#, options: .regularExpression) != nil { return .directory }
        if types.contains("Product") || (signals.contains("cart") && prices <= 3) { return .product }
        if path.range(of: #"/(category|categories|collections?|shop|products)(/|$)"#, options: .regularExpression) != nil
            || types.contains("ItemList") && prices > 3 || (signals.contains("cart") && prices > 3) { return .category }
        let articleTypes: Set<String> = ["Article", "BlogPosting", "NewsArticle", "TechArticle", "HowTo"]
        if !types.isDisjoint(with: articleTypes) || page?.ogType == "article"
            || path.range(of: #"/(blog|news|articles?|guides?|posts?|insights|stories)/"#, options: .regularExpression) != nil
            || words.range(of: #"^(how to|what is|what are|why|guide|\d+ (ways|tips|reasons))\b"#, options: .regularExpression) != nil
            || (signals.contains("byline") && signals.contains("date")) {
            return .article
        }
        if types.contains(where: GEOReport.isLocal) && !types.contains("Service") || signals.contains("map")
            || (signals.contains("tel") && signals.contains("address")) { return .local }
        if types.contains("Service") || path.contains("service") || words.contains("service") { return .service }
        if signals.contains("tel") || signals.contains("address") || types.contains(where: GEOReport.isLocal) { return .local }
        return .other
    }

    static func intent(rivals: [RivalPage], page: KeywordPage) -> KeywordIntent? {
        let others = rivals.filter { !$0.mine }
        guard others.count >= 3 else { return nil }
        var kinds: [PageKind: Int] = [:]
        for rival in others { kinds[kind(url: rival.url, title: rival.title, page: rival.page), default: 0] += 1 }
        let mine = kind(url: page.url, title: page.title, page: page)
        var groups: [String: Int] = [:]
        for (kind, count) in kinds { groups[kind.group, default: 0] += count }
        let leading = groups.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key ?? "other"
        let share = Double(groups[mine.group] ?? 0) / Double(others.count)
        let level: SEOCheck.Level = mine.group == leading ? .good : share >= 0.3 ? .warn : .bad
        let shown = kinds.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue }
            .prefix(2).filter { $0.value * 5 >= others.count || $0.key == kinds.max { $0.value < $1.value }?.key }.map(\.key.plural)
        let line = "Google shows \(KeywordText.list(shown)). This is \(mine == .article || mine == .other ? "a" : "a") \(mine.name) page."
        return KeywordIntent(kinds: kinds, page: mine, level: level, line: line)
    }
}

enum KeywordTopics {
    /// Words that are on most pages and say nothing about the subject.
    static let boilerplate: Set<String> = [
        "home", "menu", "search", "cookie", "privacy", "policy", "term", "condition", "right", "copyright", "login", "log",
        "sign", "account", "cart", "email", "newsletter", "subscribe", "share", "facebook", "twitter", "instagram", "linkedin",
        "youtube", "whatsapp", "pinterest", "javascript", "browser", "comment", "reply", "post", "page", "site", "website",
        "click", "link", "view", "detail", "info", "information", "contact", "call", "today", "time", "day", "year", "way",
        "thing", "lot", "part", "number", "people", "use", "list", "result", "read", "more", "skip", "content", "main",
        "navigation", "toggle", "close", "open", "next", "previous", "back", "top", "follow", "download", "app", "map",
        "direction", "photo", "image", "video", "update", "report", "error", "help", "faq", "question", "answer", "name",
        "phone", "address", "message", "form", "submit", "send", "book", "appointment", "now", "free", "best", "new",
        "service", "services", "category", "tag", "author", "date", "rating", "review", "reviews", "india", "inr", "rs",
        "career", "mobile", "location", "partner", "blog", "press", "sitemap", "support", "feedback", "corporate",
    ]

    /// The noun phrases of a text, by key ("consultation fee"), with the way
    /// each is most often written.
    static func phrases(in tokens: [KWToken]) -> [String: String] {
        var out: [String: String] = [:]
        func usable(_ t: KWToken) -> Bool {
            !t.stop && t.surface.count >= 3 && t.surface.rangeOfCharacter(from: .decimalDigits) == nil
        }
        var i = 0
        while i < tokens.count {
            let t = tokens[i]
            guard usable(t), t.kind == "Noun" || t.kind == "Adjective" else { i += 1; continue }
            if t.kind == "Noun", !boilerplate.contains(t.lemma), !boilerplate.contains(t.key) {
                out[t.key] = out[t.key] ?? t.surface
            }
            if i + 1 < tokens.count {
                let next = tokens[i + 1]
                if usable(next), next.kind == "Noun", !boilerplate.contains(next.key) || !boilerplate.contains(t.key),
                   !(boilerplate.contains(t.key) && boilerplate.contains(next.key)) {
                    out[t.key + " " + next.key] = out[t.key + " " + next.key] ?? t.surface + " " + next.surface
                }
            }
            i += 1
        }
        return out
    }

    /// Words of a site's own name, from its address and its title's tail
    /// ("Dr Shinde Homeo Clinic | Pune" → shinde…): not topics.
    static func siteWords(url: String, title: String) -> Set<String> {
        var words = Set<String>()
        for label in SERP.domain(of: url).split(separator: ".").dropLast() {
            for part in label.split(separator: "-") { words.insert(KeywordText.stem(String(part))) }
        }
        let pieces = title.components(separatedBy: CharacterSet(charactersIn: "|–—·:")).map { $0.trimmingCharacters(in: .whitespaces) }
        for piece in pieces.dropFirst() where !piece.isEmpty {
            KeywordText.tokens(piece, tagging: false).forEach { words.insert($0.key) }
        }
        return words
    }

    /// The topics used by many of the top pages: noun phrases in at least
    /// 40% of them (and 3), their site names, the keyword's own words and
    /// boilerplate left out; a word left out when a phrase with it is as
    /// common. Missing ones first, then by how many pages use them.
    static func topics(_ query: KeywordQuery, rivals: [[KWToken]], siteWords: [Set<String>], page: [KWToken], limit: Int = 14) -> [KeywordTopic] {
        guard rivals.count >= 3 else { return [] }
        var count: [String: Int] = [:]
        var shown: [String: [String: Int]] = [:]
        for (index, tokens) in rivals.enumerated() {
            let names = index < siteWords.count ? siteWords[index] : []
            for (key, surface) in phrases(in: tokens) {
                let parts = key.split(separator: " ").map(String.init)
                if parts.contains(where: { names.contains($0) }) { continue }
                count[key, default: 0] += 1
                shown[key, default: [:]][surface, default: 0] += 1
            }
        }
        let keywordKeys = Set(query.terms.map(\.key))
        let threshold = max(3, Int((Double(rivals.count) * 0.4).rounded(.up)))
        var picked = count.filter { key, value in
            value >= threshold && !key.split(separator: " ").allSatisfy { keywordKeys.contains(String($0)) }
                && !query.terms.contains { term in key.split(separator: " ").count == 1 && KeywordText.close(term, KWToken(surface: key, key: key, lemma: key, stop: false)) }
        }
        let pairs = picked.keys.filter { $0.contains(" ") }
        for key in picked.keys where !key.contains(" ") {
            if pairs.contains(where: { $0.split(separator: " ").contains(Substring(key)) && (picked[$0] ?? 0) + 1 >= (picked[key] ?? 0) }) {
                picked[key] = nil
            }
        }
        let ranked = picked.sorted { a, b in
            if a.value != b.value { return a.value > b.value }
            let ap = a.key.contains(" "), bp = b.key.contains(" ")
            return ap != bp ? ap : a.key < b.key
        }.prefix(limit)
        let topics = ranked.map { key, value -> KeywordTopic in
            let surface = shown[key]?.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key ?? key
            let covered = !KeywordMatch.hits(KeywordQuery(surface), in: page).isEmpty
            return KeywordTopic(text: surface, count: value, covered: covered)
        }
        return topics.filter { !$0.covered } + topics.filter(\.covered)
    }
}

enum KeywordSections {
    /// Headings that are a site's furniture, not its content.
    static let furniture = #"^(related|share|comments?|leave a (reply|comment)|newsletter|subscribe|follow us|contact( us)?|get in touch|quick links|useful links|categories|tags|recent posts|popular posts|you may also like|about the author|table of contents|search|menu|footer|sign up|log ?in|cart|our (location|address)|social|connect with us|disclaimer|popular (searches|localities|areas|cities)|people also (ask|search))\b|\b(top (cities|localities)|other (cities|localities)|nearby (areas|localities)|localities)\b"#

    static func usable(_ heading: String) -> Bool {
        let text = KeywordText.fold(heading).trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 3, text.count <= 90, text.rangeOfCharacter(from: .letters) != nil else { return false }
        return text.range(of: furniture, options: .regularExpression) == nil
    }

    /// The headings' content words, by key.
    static func keys(_ heading: String) -> Set<String> {
        Set(KeywordText.tokens(heading).filter { !$0.stop }.map(\.lemma))
    }

    /// Lemma overlap: half their words in common, or one's words all in the
    /// other's when that one is short. The tests' measure, and the app's
    /// when NaturalLanguage has no sentence vectors.
    static func overlap(_ a: String, _ b: String) -> Bool {
        let x = keys(a), y = keys(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        let shared = x.intersection(y).count
        if Double(shared) / Double(x.union(y).count) >= 0.5 { return true }
        let small = x.count <= y.count ? x : y, large = x.count <= y.count ? y : x
        return small.isSubset(of: large) && large.count <= 3
    }

    /// The top pages' H2s and H3s grouped by meaning (`similar`), the groups
    /// at least 30% of them (and 3) have, each named by its shortest
    /// heading. Also how many groups there were, for the score.
    static func clusters(_ headings: [[String]], similar: (String, String) -> Bool = overlap) -> [KeywordSection] {
        let pages = headings.count
        guard pages >= 3 else { return [] }
        var groups: [(members: [(page: Int, text: String)], pages: Set<Int>)] = []
        for (page, list) in headings.enumerated() {
            var seen = Set<String>()
            for heading in list.prefix(60) where usable(heading) && seen.insert(KeywordText.fold(heading)).inserted {
                if let index = groups.firstIndex(where: { group in group.members.prefix(4).contains { similar($0.text, heading) } }) {
                    groups[index].members.append((page, heading))
                    groups[index].pages.insert(page)
                } else {
                    groups.append(([(page, heading)], [page]))
                }
            }
        }
        let threshold = max(3, Int((Double(pages) * 0.3).rounded(.up)))
        return groups.filter { $0.pages.count >= threshold }
            .sorted { $0.pages.count > $1.pages.count }
            .map { group in
                let texts = group.members.map(\.text)
                let name = texts.filter { $0.count <= 48 }.min { $0.count < $1.count } ?? texts[0]
                return KeywordSection(title: tidy(name), count: group.pages.count, headings: texts)
            }
    }

    /// The sections this page lacks: groups none of its headings is like.
    static func missing(_ sections: [KeywordSection], mine: [String], similar: (String, String) -> Bool = overlap) -> [KeywordSection] {
        sections.filter { section in !mine.contains { heading in section.headings.prefix(8).contains { similar($0, heading) } } }
    }

    /// A heading as a name: no trailing colon or question mark's space, a
    /// capital first letter.
    static func tidy(_ heading: String) -> String {
        var text = heading.trimmingCharacters(in: CharacterSet(charactersIn: " :.-–—|"))
        if let first = text.first, first.isLowercase { text = first.uppercased() + text.dropFirst() }
        return text
    }
}

/// What Compare with Google found.
struct KeywordComparison: Equatable, Sendable {
    var rivals: [RivalPage]
    var place: String
    var medianWords: Int
    var myWords: Int
    var topics: [KeywordTopic]
    /// Sections most of the top pages have, and those this page lacks.
    var sections: [KeywordSection]
    var missingSections: [KeywordSection]
    var intent: KeywordIntent?

    var read: [RivalPage] { rivals.filter { $0.page != nil && !$0.mine } }
    /// The sites read, each once: what "n of the top" counts.
    var sites: Int { Set(read.map(\.host)).count }
    var myPosition: Int? { rivals.first(where: \.mine)?.position }
    var missingTopics: [KeywordTopic] { topics.filter { !$0.covered } }

    var lengthVerdict: (text: String, level: SEOCheck.Level) {
        guard medianWords > 0 else { return ("–", .info) }
        let ratio = Double(myWords) / Double(medianWords)
        if ratio < 0.6 { return ("Much shorter", .bad) }
        if ratio < 0.85 { return ("Shorter than most", .warn) }
        if ratio > 2.5 { return ("Much longer", .warn) }
        return ("About right", .good)
    }

    /// 0–1: topics covered, sections there, length, for the score.
    func depth(usage: KeywordUsage) -> Double {
        let topicPart = topics.isEmpty ? 1 : Double(topics.filter(\.covered).count) / Double(topics.count)
        let sectionPart = sections.isEmpty ? 1 : 1 - Double(missingSections.count) / Double(sections.count)
        let lengthPart = medianWords > 0 ? min(1, Double(myWords) / (Double(medianWords) * 0.85)) : 1
        return 0.45 * topicPart + 0.25 * sectionPart + 0.15 * lengthPart + 0.15 * usage.points
    }

    static func median(_ values: [Int]) -> Int {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    /// Everything from the pages read; `similar` groups headings (the app
    /// passes NaturalLanguage's sentence vectors).
    static func build(_ query: KeywordQuery, page: KeywordPage, body: [KWToken], rivals: [RivalPage], place: String,
                      similar: (String, String) -> Bool = KeywordSections.overlap) -> KeywordComparison {
        let read = rivals.filter { $0.page != nil && !$0.mine }
        let words = read.compactMap(\.words)
        // A site that ranks twice counts once for what "most of them" do.
        var hosts = Set<String>()
        let distinct = read.filter { hosts.insert($0.host).inserted }
        let tokens = distinct.map { KeywordText.tokens([$0.page!.title, $0.page!.h1.joined(separator: ". "), $0.page!.sub.joined(separator: ". "),
                                                    String($0.page!.text.prefix(40_000))].joined(separator: "\n")) }
        let names = distinct.map { KeywordTopics.siteWords(url: $0.url, title: $0.title) }
        let mine = KeywordText.tokens([page.title, page.h1.joined(separator: ". "), page.sub.joined(separator: ". "), page.description,
                                       page.text].joined(separator: "\n"))
        let topics = KeywordTopics.topics(query, rivals: tokens, siteWords: names, page: mine)
        let sections = KeywordSections.clusters(distinct.map { $0.page!.sub }, similar: similar)
        let missing = KeywordSections.missing(sections, mine: page.sub + page.h1, similar: similar)
        return KeywordComparison(rivals: rivals, place: place, medianWords: median(words), myWords: body.count, topics: topics,
                                 sections: sections, missingSections: Array(missing.prefix(5)),
                                 intent: KeywordIntentRules.intent(rivals: rivals, page: page))
    }
}

// MARK: - the score, the fixes and the report

enum KeywordScore {
    /// How well the title and H1 carry the keyword, 0–1.
    static func relevance(_ checks: [KeywordCheck]) -> Double {
        let parts = checks.filter { $0.id == "title" || $0.id == "h1" }.compactMap(\.points)
        return parts.isEmpty ? 0 : parts.reduce(0, +) / Double(parts.count)
    }

    /// 0–100: 40% where the keyword appears, 40% the content's depth
    /// against the top 10, 20% search intent and relevance. Before
    /// Compare with Google, from placement, usage and relevance alone.
    static func score(checks: [KeywordCheck], usage: KeywordUsage, comparison: KeywordComparison?) -> Int {
        let placement = KeywordPlacement.points(checks)
        let relevance = relevance(checks)
        guard let comparison else {
            return Int((100 * (0.55 * placement + 0.25 * usage.points + 0.20 * relevance)).rounded())
        }
        let intent = comparison.intent.map { 0.5 * $0.points + 0.5 * relevance } ?? relevance
        return Int((40 * placement + 40 * comparison.depth(usage: usage) + 20 * intent).rounded())
    }

    /// The three things that would help most, worded to be done.
    static func fixes(_ query: KeywordQuery, checks: [KeywordCheck], usage: KeywordUsage, comparison: KeywordComparison?,
                      places: Set<String> = []) -> [String] {
        var list: [(Double, String)] = []
        let phrase = query.phrase
        func check(_ id: String) -> KeywordCheck? { checks.first { $0.id == id } }
        func quoted(_ words: [String]) -> String { "\"" + words.map { places.contains($0) ? $0.capitalized : $0 }.joined(separator: " ") + "\"" }
        let local = { (words: [String]) in words.contains { places.contains($0) } }

        if usage.count == 0 {
            list.append((96, "Use \"\(phrase)\" in the page's text: it doesn't appear yet."))
        }
        if let intent = comparison?.intent, intent.level == .bad {
            let wanted = intent.top.first.map(\.name) ?? "different"
            list.append((95, "Google mostly shows \(intent.top.prefix(2).map(\.plural).joined(separator: " and ")) for this keyword; this is a \(intent.page.name) page. A \(wanted) page has a better chance."))
        }
        if usage.stuffing != .none {
            list.append((92, "Use the exact keyword less: \(usage.exact) times in \(KeywordText.number(usage.words)) words reads as stuffing. Use variants and related words instead."))
        }
        if let h1 = check("h1") {
            if h1.state == .missing {
                list.append((90, h1.title.contains("none") ? "Add an H1 with \"\(phrase)\" in it." : "Put \"\(phrase)\" in the H1."))
            } else if h1.state == .partly {
                var text = "Add \(quoted(h1.missing)) to the H1."
                if local(h1.missing) { text += " It's the part of the keyword that brings local searchers." }
                list.append((88, text))
            }
        }
        if let title = check("title") {
            if title.state == .missing { list.append((87, "Put \"\(phrase)\" in the title, near the start.")) }
            else if title.state == .partly, !title.missing.isEmpty { list.append((80, "Add \(quoted(title.missing)) to the title.")) }
            else if title.state == .partly { list.append((62, "Move the keyword nearer the start of the title.")) }
        }
        if let first = check("first"), first.state != .good, usage.count > 0 {
            let when = usage.first.map { "Today it first appears in word \(KeywordText.number($0))." } ?? ""
            list.append((84, "Mention the keyword in the first 100 words. \(when)".trimmingCharacters(in: .whitespaces)))
        }
        if let comparison {
            let missing = comparison.missingTopics.prefix(2)
            if !missing.isEmpty, let least = missing.map(\.count).min() {
                let n = comparison.sites
                list.append((82, "Cover \(KeywordText.list(missing.map { "\"\($0.text)\"" })): \(least) of the top \(n) do."))
            }
            if let section = comparison.missingSections.first {
                list.append((72, "Add a section on \"\(section.title)\": \(section.count) of the top \(comparison.sites) have one."))
            }
            if comparison.lengthVerdict.level == .bad {
                list.append((66, "Add depth: this page has \(KeywordText.number(comparison.myWords)) words; the top \(comparison.read.count) have a median of \(KeywordText.number(comparison.medianWords))."))
            }
        }
        if let description = check("description"), description.state != .good {
            list.append((description.state == .missing ? 56 : 50, description.title.contains("none")
                ? "Write a meta description with \"\(phrase)\" in it." : "Use the keyword in the meta description."))
        }
        if usage.count > 0, usage.exact == 0 {
            list.append((70, "Use the exact phrase \"\(phrase)\" at least once in the text; today only variants of it appear."))
        }
        if usage.count > 0, usage.spread < 2, usage.words >= 300 {
            list.append((58, "Use the keyword or a variant further down the page too: today it's all in one part of it."))
        }
        if let sub = check("sub") {
            if sub.state == .missing { list.append((52, "Use the keyword or a close variant in an H2 or H3.")) }
            else if sub.state == .partly { list.append((46, "Add \(quoted(sub.missing)) to an H2 or H3 that has the rest of the keyword.")) }
        }
        if let schema = check("schema"), schema.state != .good {
            list.append((40, schema.chip == "No area" ? "Add areaServed (or an address) to the page's \(schema.title.contains("(") ? "schema" : "structured data")."
                : schema.state == .missing ? "Add LocalBusiness or Service structured data that names what you offer and where." : "Name the service in the structured data."))
        }
        if let alt = check("alt"), alt.state != .good, alt.state != .info {
            list.append((alt.state == .missing ? 36 : 32, "Describe an image with the whole keyword in its alt text, where it fits what the image shows."))
        }
        if let url = check("url"), url.state == .missing { list.append((30, "Use the keyword's words in the page's address, if it's new.")) }
        if let links = check("links"), links.state == .missing || links.state == .partly {
            list.append((links.state == .missing ? 26 : 22, "Link to this page from others on the site with the keyword as the link's text."))
        }
        return list.sorted { $0.0 > $1.0 }.prefix(3).map(\.1)
    }

    static let note = "A strong score means the page is well optimised for the keyword. Rankings also depend on links, reviews and authority."

    /// Plain text to paste into an email or a client's document.
    static func report(_ query: KeywordQuery, secondary: [SecondaryKeyword], host: String, title: String, url: String, score: Int,
                       fixes: [String], checks: [KeywordCheck], usage: KeywordUsage, comparison: KeywordComparison?) -> String {
        var lines = ["Keyword report: \(host.isEmpty ? url : host)"]
        if !title.isEmpty { lines.append(title) }
        if !url.isEmpty { lines.append(url) }
        lines.append("Keyword: \(query.phrase)")
        if !secondary.isEmpty { lines.append("Also: " + secondary.map(\.phrase).joined(separator: ", ")) }
        lines.append("Keyword score: \(score)/100" + (comparison == nil ? " (this page only; Compare with Google for the full score)" : ""))
        if !fixes.isEmpty {
            lines += ["", "Fix these first"] + fixes.enumerated().map { "\($0.offset + 1). \($0.element)" }
        }
        let tally = KeywordPlacement.tally(checks)
        lines += ["", "Where the keyword appears (\(tally.good) of \(tally.of))"]
        lines += checks.map { "- [\($0.chip)] \($0.title)" }
        lines += ["", "How it's used (\(usage.verdict.text))", "- " + usage.line, "- Spread: in \(usage.spread) of 3 parts of the page",
                  "- Stuffing: \(usage.stuffing.rawValue)"]
        if !usage.found.isEmpty { lines.append("- Variants found: " + usage.found.prefix(6).map { "\"\($0)\"" }.joined(separator: ", ")) }
        if !secondary.isEmpty {
            lines += ["", "Other keywords"] + secondary.map { "- [\($0.chip)] \($0.phrase): \($0.line)" }
        }
        if let comparison {
            lines += ["", "Compared with Google's top \(comparison.rivals.count)\(comparison.place.isEmpty ? "" : " in " + comparison.place)"]
            lines += comparison.rivals.map { "\($0.position). \($0.mine ? "This page" : $0.title) (\($0.host))" + ($0.words.map { ", \(KeywordText.number($0)) words" } ?? "") }
            lines.append("- Length: this page \(KeywordText.number(comparison.myWords)) words, median \(KeywordText.number(comparison.medianWords)) (\(comparison.lengthVerdict.text))")
            if !comparison.topics.isEmpty {
                let missing = comparison.missingTopics.map { "\($0.text) (\($0.count)/\(comparison.sites))" }
                let covered = comparison.topics.filter(\.covered).map(\.text)
                if !missing.isEmpty { lines.append("- Topics missing: " + missing.joined(separator: ", ")) }
                if !covered.isEmpty { lines.append("- Topics covered: " + covered.joined(separator: ", ")) }
            }
            if !comparison.missingSections.isEmpty {
                lines.append("- Sections they have, you don't: " + comparison.missingSections.map { "\($0.title) (\($0.count) of \(comparison.sites))" }.joined(separator: ", "))
            }
            if let intent = comparison.intent { lines.append("- Search intent (\(intent.chip)): \(intent.line)") }
        }
        lines += ["", note, "", "Checked with Sero"]
        return lines.joined(separator: "\n") + "\n"
    }

    /// The paragraph least about the keyword, of those long enough to
    /// matter (20 words or more, and three of them): lowest `similarity`,
    /// or with none, fewest of the keyword's words, the longest of those.
    static func weakest(_ paragraphs: [String], query: KeywordQuery, similarity: ((String) -> Double)? = nil) -> Int? {
        let long = paragraphs.enumerated().map { ($0.offset, KeywordText.tokens($0.element, tagging: similarity == nil)) }
            .filter { $0.1.count >= 20 }
        guard long.count >= 3 else { return nil }
        let scored = long.map { index, tokens -> (Int, Double, Int) in
            if let similarity { return (index, similarity(paragraphs[index]), tokens.count) }
            let found = KeywordMatch.coverage(query, tokens: tokens).found.count
            return (index, Double(found) / Double(max(1, query.terms.count)), tokens.count)
        }
        return scored.min { $0.1 != $1.1 ? $0.1 < $1.1 : $0.2 > $1.2 }?.0
    }

    /// The words of the keyword NaturalLanguage knows as places in the
    /// page's text ("Lohegaon"), or the search's city.
    static func places(_ query: KeywordQuery, text: String, city: String = "") -> Set<String> {
        var found = Set<String>()
        let cityKey = KeywordText.fold(city)
        for term in query.terms where term.surface == cityKey { found.insert(term.surface) }
        let sample = String(text.prefix(20_000))
        guard !sample.isEmpty else { return found }
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = sample
        let wanted = Set(query.terms.map(\.surface))
        tagger.enumerateTags(in: sample.startIndex..<sample.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitPunctuation, .omitWhitespace, .joinNames]) { tag, range in
            guard tag == .placeName else { return true }
            for word in KeywordText.fold(String(sample[range])).split(separator: " ") where wanted.contains(String(word)) {
                found.insert(String(word))
            }
            return true
        }
        return found
    }
}

// MARK: - remembered keywords

/// A page's keywords and its last score, per client space.
struct KeywordMemory: Codable, Equatable, Sendable {
    var primary: String
    var secondary: [String]
    var score: Int?
    var date: Date
}

enum KeywordMemories {
    static let settingsKey = "marketing.keywords"
    static let cap = 500

    /// The page without its query, fragment, www or trailing slash.
    static func page(_ address: String) -> String {
        guard let parts = URLComponents(string: address), let host = parts.host?.lowercased() else { return address }
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        var path = parts.path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return bare + (path == "/" ? "" : path)
    }

    static func key(space: UUID, address: String) -> String { space.uuidString + " " + page(address) }

    static func decode(_ data: Data?) -> [String: KeywordMemory] {
        guard let data else { return [:] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return (try? decoder.decode([String: KeywordMemory].self, from: data)) ?? [:]
    }

    static func encode(_ all: [String: KeywordMemory]) -> Data? {
        var kept = all
        if kept.count > cap {
            for (key, _) in kept.sorted(by: { $0.value.date < $1.value.date }).prefix(kept.count - cap) { kept[key] = nil }
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(kept)
    }
}
