import Foundation

// Sero 1.3: what the Apple Intelligence features work out for themselves,
// with no model in sight, so the tests can check every piece of it: the
// short digest of a page the model reads, the length checks, the FAQPage
// JSON-LD, campaign names, whether an answer is grounded in the page, and
// the tab groups a suggestion makes. The model is behind Intelligence.swift.

// MARK: - the page, in a few hundred words

/// What of a page the on-device model reads. Its context window is small
/// (about 4,000 tokens for the prompt, the instructions and the answer
/// together), so the page goes in as its title, description, headings,
/// first paragraphs and the facts a visitor would look for (address,
/// hours, phone), cut to a budget of tokens. Read in Sero's own script world
/// (Web.world), so the page can't see it happen.
struct PageDigest: Equatable, Sendable {
    var url = ""
    var title = ""
    var description = ""
    /// "H1 …", "H2 …" in page order.
    var headings: [String] = []
    var paragraphs: [String] = []
    /// "Phone: …", "Address: …", "Hours: …", most useful first.
    var facts: [String] = []
    var words = 0

    var isEmpty: Bool { title.isEmpty && description.isEmpty && headings.isEmpty && paragraphs.isEmpty }

    /// The model's tokens, roughly: about three characters each, erring
    /// long, so a digest cut to a budget fits it.
    static func tokens(_ text: String) -> Int { (text.count + 2) / 3 }

    /// About 230 words a minute, never under a minute.
    var readMinutes: Int { max(1, Int((Double(words) / 230).rounded())) }

    /// The digest as the prompt has it, at most `budget` tokens: the
    /// address, title, description and facts first, then the headings, then
    /// as many paragraphs as still fit.
    func text(budget: Int) -> String {
        func cut(_ text: String, _ most: Int) -> String {
            let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard flat.count > most else { return flat }
            let head = flat.prefix(most)
            return (head.lastIndex(of: " ").map { String(head[..<$0]) } ?? String(head)) + "…"
        }
        var lines: [String] = []
        if !url.isEmpty { lines.append("Address: " + cut(url, 160)) }
        if !title.isEmpty { lines.append("Title: " + cut(title, 200)) }
        if !description.isEmpty { lines.append("Description: " + cut(description, 320)) }
        for fact in facts.prefix(8) { lines.append(cut(fact, 200)) }
        var out = lines.joined(separator: "\n")
        func add(_ line: String) -> Bool {
            let next = out.isEmpty ? line : out + "\n" + line
            guard Self.tokens(next) <= budget else { return false }
            out = next
            return true
        }
        let heads = headings.prefix(14).map { cut($0, 120) }
        if !heads.isEmpty, add("Headings:") {
            for heading in heads where !add("- " + heading) { break }
        }
        if !paragraphs.isEmpty, add("Text:") {
            for paragraph in paragraphs where !add(cut(paragraph, 700)) { break }
        }
        if Self.tokens(out) > budget { out = String(out.prefix(budget * 3)) }
        return out
    }

    /// The digest from what `PageDigest.script` found on the page.
    static func from(_ found: [String: Any]) -> PageDigest {
        func strings(_ key: String) -> [String] {
            (found[key] as? [Any] ?? []).compactMap { $0 as? String }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        var digest = PageDigest()
        digest.url = found["url"] as? String ?? ""
        digest.title = (found["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        digest.description = (found["description"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        digest.headings = strings("headings")
        var seen = Set<String>()
        digest.paragraphs = strings("paragraphs").filter { seen.insert($0).inserted }
        digest.words = found["words"] as? Int ?? (found["words"] as? Double).map { Int($0) } ?? 0
        digest.facts = facts(from: found)
        return digest
    }

    /// The facts a visitor looks for, from the page's structured data first
    /// (it says what each is), then what shows on the page: phone links,
    /// <address> blocks, lines with opening hours.
    static func facts(from found: [String: Any]) -> [String] {
        var out: [String] = []
        func add(_ label: String, _ value: String) {
            let flat = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !flat.isEmpty else { return }
            let line = label + ": " + flat
            if !out.contains(where: { $0.caseInsensitiveCompare(line) == .orderedSame }) { out.append(line) }
        }
        let nodes = GEOReport.nodes(fromJSONLD: (found["jsonld"] as? [Any] ?? []).compactMap { $0 as? String })
        for node in nodes {
            let types = GEOReport.types(of: node)
            if let name = node["name"] as? String, !types.isEmpty, types.allSatisfy({ !notNamed.contains($0) }) {
                if out.filter({ $0.hasPrefix("Name:") }).isEmpty { add("Name", name) }
            }
            if let phone = node["telephone"] as? String { add("Phone", phone) }
            if let address = node["address"] { add("Address", text(ofAddress: address)) }
            if let hours = node["openingHours"] {
                let list = (hours as? [Any] ?? [hours]).compactMap { $0 as? String }
                if !list.isEmpty { add("Hours", list.joined(separator: ", ")) }
            }
            if let specs = node["openingHoursSpecification"] as? [[String: Any]] {
                let lines = specs.compactMap { spec -> String? in
                    let days = (spec["dayOfWeek"] as? [Any] ?? [spec["dayOfWeek"] as Any]).compactMap { $0 as? String }
                        .map { $0.components(separatedBy: "/").last ?? $0 }
                    guard let opens = spec["opens"] as? String, let closes = spec["closes"] as? String else { return nil }
                    return (days.isEmpty ? "" : days.joined(separator: ", ") + " ") + opens + "–" + closes
                }
                if !lines.isEmpty { add("Hours", lines.joined(separator: "; ")) }
            }
            if let price = node["priceRange"] as? String { add("Price range", price) }
            if let email = node["email"] as? String { add("Email", email.replacingOccurrences(of: "mailto:", with: "")) }
        }
        for phone in (found["phones"] as? [Any] ?? []).compactMap({ $0 as? String }).prefix(2) {
            if !out.contains(where: { $0.hasPrefix("Phone:") && digits($0) == digits(phone) }) { add("Phone", phone) }
        }
        for address in (found["addresses"] as? [Any] ?? []).compactMap({ $0 as? String }).prefix(2) where !out.contains(where: { $0.hasPrefix("Address:") }) {
            add("Address", address)
        }
        for hours in (found["hours"] as? [Any] ?? []).compactMap({ $0 as? String }).prefix(3) where !out.contains(where: { $0.hasPrefix("Hours:") }) {
            add("Hours", hours)
        }
        return Array(out.prefix(8))
    }

    private static func digits(_ text: String) -> String { text.filter(\.isNumber) }

    /// Structured data whose "name" isn't the business or the thing the
    /// page is about.
    private static let notNamed: Set<String> = [
        "WebPage", "WebSite", "BreadcrumbList", "ListItem", "Question", "Answer", "FAQPage", "ImageObject",
        "SiteNavigationElement", "SearchAction", "Offer", "Review", "Rating", "AggregateRating", "ItemList",
        "PostalAddress", "OpeningHoursSpecification", "ContactPoint", "Place", "GeoCoordinates",
    ]

    private static func text(ofAddress value: Any) -> String {
        if let text = value as? String { return text }
        if let list = value as? [Any], let first = list.first { return text(ofAddress: first) }
        guard let parts = value as? [String: Any] else { return "" }
        return ["streetAddress", "addressLocality", "addressRegion", "postalCode", "addressCountry"]
            .compactMap { key -> String? in
                if let text = parts[key] as? String { return text }
                if let country = parts[key] as? [String: Any] { return country["name"] as? String }
                return nil
            }
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// Read in Sero's world: what a person reading the page can see, never
    /// a box's contents. Runs once, when a ✦ button is pressed, and never
    /// again on its own (no observers, no listeners: see PERFORMANCE.md).
    static let script = #"""
    const meta = n => { const e = document.querySelector(`meta[name="${n}" i]`); return e ? (e.content || "") : ""; };
    const flat = t => (t || "").replace(/\s+/g, " ").trim();
    const shown = e => { const r = e.getClientRects(); if (!r.length) return false; const s = getComputedStyle(e); return s.visibility !== "hidden" && +s.opacity > 0.05; };
    const root = document.querySelector("main, [role=main]") || document.querySelector("article") || document.body;
    const headings = [...document.querySelectorAll("h1, h2, h3")].filter(shown).slice(0, 40)
        .map(h => h.tagName + " " + flat(h.innerText).slice(0, 160)).filter(t => t.length > 3);
    const away = e => e.closest("nav, footer, aside, form, [aria-hidden=true]");
    const paragraphs = [];
    for (const p of (root || document.body).querySelectorAll("p, li, blockquote, dd")) {
        if (paragraphs.length >= 40) break;
        if (away(p) || (p.tagName === "LI" && p.querySelector("p, li"))) continue;
        const t = flat(p.innerText);
        if (t.split(" ").length < (p.tagName === "P" ? 6 : 8) || !shown(p)) continue;
        paragraphs.push(t.slice(0, 900));
    }
    const phones = [...document.querySelectorAll('a[href^="tel:"]')].map(a => decodeURIComponent(a.getAttribute("href").slice(4))).slice(0, 4);
    const addresses = [...document.querySelectorAll("address, [itemprop=address]")].filter(shown).map(a => flat(a.innerText).slice(0, 240)).slice(0, 3);
    const day = /\b(mon|tue|tues|wed|thu|thur|thurs|fri|sat|sun)(day|sday|nesday|rsday|urday)?\b.{0,40}(\b\d{1,2}(:\d\d)?\s*(am|pm|a\.m\.|p\.m\.)|\b\d{1,2}[:.]\d\d\b)/i;
    const hours = [];
    for (const e of document.querySelectorAll("p, li, td, dd, span, div")) {
        if (hours.length >= 3) break;
        if (e.children.length > 3) continue;
        const t = flat(e.innerText);
        if (t.length < 8 || t.length > 160 || !day.test(t) || hours.includes(t)) continue;
        hours.push(t);
    }
    const body = document.body ? (document.body.innerText || "") : "";
    return {
        url: location.href, title: document.title, description: meta("description"),
        headings, paragraphs, phones, addresses, hours,
        jsonld: [...document.querySelectorAll('script[type="application/ld+json"]')].slice(0, 20).map(s => (s.textContent || "").slice(0, 20000)),
        words: (body.match(/\S+/g) || []).length
    };
    """#
}

// MARK: - lengths

/// How long a piece may be, in characters: Google's ranges for titles and
/// descriptions, the ad and post limits for the Write tab.
struct LengthRule: Equatable, Sendable {
    var low: Int? = nil
    let high: Int

    static let title = LengthRule(low: 30, high: 60)
    static let description = LengthRule(low: 120, high: 158)
    static let headline = LengthRule(high: 30)
    static let adDescription = LengthRule(high: 90)
    static let linkedIn = LengthRule(high: 3000)
    static let instagram = LengthRule(high: 2200)
    static let campaign = LengthRule(high: 50)

    /// Options in the order the rule likes them: those that fit first, then
    /// the nearest misses; otherwise as they came.
    static func best(_ options: [String], _ rule: LengthRule) -> [String] {
        func miss(_ text: String) -> Int {
            let count = text.count
            if count > rule.high { return count - rule.high }
            if let low = rule.low, count < low { return low - count }
            return 0
        }
        return options.enumerated().sorted { (miss($0.element), $0.offset) < (miss($1.element), $1.offset) }.map(\.element)
    }
}

struct LengthCheck: Equatable {
    enum Verdict: Equatable { case fits, short, long }
    let count: Int
    let verdict: Verdict
    let rule: LengthRule

    init(_ text: String, _ rule: LengthRule) {
        self.rule = rule
        count = text.count
        if count > rule.high { verdict = .long }
        else if let low = rule.low, count < low { verdict = .short }
        else { verdict = .fits }
    }

    var fits: Bool { verdict == .fits }

    /// "49 characters ✓", "72 characters: too long".
    var label: String {
        switch verdict {
        case .fits: return "\(count) characters ✓"
        case .short: return "\(count) characters: too short"
        case .long: return "\(count) characters: too long"
        }
    }

    /// For a limit: "22 ✓", "34 ✗ 4 over".
    var short: String {
        verdict == .long ? "\(count) ✗ \(count - rule.high) over" : "\(count) ✓"
    }
}

// MARK: - the FAQ

struct QAPair: Equatable, Sendable, Hashable {
    let question: String
    let answer: String
}

enum FAQSchema {
    /// FAQPage JSON-LD for the pairs, built here rather than by the model,
    /// so it is always valid: schema.org's Question and Answer, every
    /// string escaped by JSONSerialization.
    static func json(_ pairs: [QAPair]) -> String {
        let entity: [[String: Any]] = pairs.map {
            ["@type": "Question", "name": $0.question,
             "acceptedAnswer": ["@type": "Answer", "text": $0.answer]]
        }
        let root: [String: Any] = ["@context": "https://schema.org", "@type": "FAQPage", "mainEntity": entity]
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return text
    }

    /// As it goes into a page's HTML. A "</" in an answer would end the
    /// script early, so it is written "<\/", which JSON reads the same.
    static func script(_ pairs: [QAPair]) -> String {
        "<script type=\"application/ld+json\">\n" + json(pairs).replacingOccurrences(of: "</", with: "<\\/") + "\n</script>"
    }

    /// Copy questions: each question with its answer under it.
    static func text(_ pairs: [QAPair]) -> String {
        pairs.map { $0.question + "\n" + $0.answer }.joined(separator: "\n\n")
    }
}

/// Whether an answer only says what the page says: every number in it is
/// on the page (a time, a price, a phone number made up is the worst kind
/// of mistake), and most of its longer words are too. An answer that isn't
/// is left out rather than shown.
enum Grounding {
    private static let common: Set<String> = [
        "about", "above", "after", "again", "their", "there", "these", "those", "which", "while", "would", "could",
        "should", "where", "being", "other", "every", "still", "through", "under", "yours", "offer", "offers",
        "provide", "provides", "available", "please", "contact", "visit", "include", "includes", "including", "using",
    ]

    static func supported(_ answer: String, by source: String) -> Bool {
        let page = source.lowercased()
        let pageNumbers = Set(numbers(page))
        guard numbers(answer).allSatisfy(pageNumbers.contains) else { return false }
        let pageWords = Set(words(page).map { String($0.prefix(5)) })
        let wanted = words(answer.lowercased()).filter { $0.count >= 5 && !common.contains($0) }
        guard wanted.count >= 2 else { return true }
        let found = wanted.filter { pageWords.contains(String($0.prefix(5))) }.count
        return Double(found) / Double(wanted.count) >= 0.6
    }

    static func numbers(_ text: String) -> [String] {
        text.split { !$0.isNumber }.map(String.init).filter { !$0.isEmpty }
    }

    private static func words(_ text: String) -> [String] {
        text.split { !$0.isLetter }.map(String.init)
    }
}

// MARK: - the Write tab

enum WriteFormat: String, CaseIterable, Identifiable, Sendable {
    case ads = "Google Ads", linkedIn = "LinkedIn", instagram = "Instagram", campaigns = "Campaign names"
    var id: String { rawValue }
}

enum WriteTone: String, CaseIterable, Identifiable, Sendable {
    case friendly = "Friendly", professional = "Professional", bold = "Bold"
    var id: String { rawValue }
}

/// What the model wrote for a format, before it is laid out.
struct WriteDraft: Equatable, Sendable {
    var headlines: [String] = []
    var descriptions: [String] = []
    var text = ""
    var hashtags: [String] = []
    var names: [String] = []
}

/// A titled list on the Write tab: "Headlines (30 characters)" and its lines.
struct WriteSection: Equatable, Identifiable {
    let title: String
    let rule: LengthRule?
    let lines: [String]
    var id: String { title }
}

extension WriteFormat {
    func sections(of draft: WriteDraft) -> [WriteSection] {
        let tidy = { (lines: [String]) in lines.map(Intelligence.oneLine).filter { !$0.isEmpty } }
        switch self {
        case .ads:
            return [WriteSection(title: "Headlines (30 characters)", rule: .headline, lines: tidy(draft.headlines)),
                    WriteSection(title: "Descriptions (90 characters)", rule: .adDescription, lines: tidy(draft.descriptions))]
        case .linkedIn:
            return [WriteSection(title: "Post", rule: .linkedIn, lines: [Self.post(draft)].filter { !$0.isEmpty })]
        case .instagram:
            return [WriteSection(title: "Caption (2,200 characters)", rule: .instagram, lines: [Self.post(draft)].filter { !$0.isEmpty })]
        case .campaigns:
            var seen = Set<String>()
            let names = draft.names.map(CampaignName.normalise).filter { !$0.isEmpty && seen.insert($0).inserted }
            return [WriteSection(title: "Campaign names (for utm_campaign)", rule: .campaign, lines: names)]
        }
    }

    /// The post's text, its hashtags on a line of their own.
    private static func post(_ draft: WriteDraft) -> String {
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let tags = draft.hashtags.map { tag -> String in
            let word = tag.filter { $0.isLetter || $0.isNumber || $0 == "_" }
            return word.isEmpty ? "" : "#" + word
        }.filter { !$0.isEmpty && !text.contains($0) }
        return tags.isEmpty ? text : text + "\n\n" + tags.joined(separator: " ")
    }

    /// Copy all: every section, titled, in order.
    static func copyAll(_ sections: [WriteSection]) -> String {
        sections.filter { !$0.lines.isEmpty }
            .map { $0.title + "\n" + $0.lines.joined(separator: $0.lines.contains { $0.contains("\n") } ? "\n\n" : "\n") }
            .joined(separator: "\n\n")
    }
}

/// UTM campaign names as analytics wants them: lowercase words joined by
/// hyphens, plain letters and digits only, so "Diwali Offer – Pune 2026!"
/// is "diwali-offer-pune-2026".
enum CampaignName {
    static func normalise(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        var out = ""
        var dash = false
        for scalar in folded.unicodeScalars {
            if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) {
                if dash, !out.isEmpty { out.append("-") }
                out.unicodeScalars.append(scalar)
                dash = false
            } else {
                dash = true
            }
        }
        guard out.count > LengthRule.campaign.high else { return out }
        let head = out.prefix(LengthRule.campaign.high)
        return head.lastIndex(of: "-").map { String(head[..<$0]) } ?? String(head)
    }
}

// MARK: - tab groups

/// A group the model suggested: its name and its tabs, by their place in
/// the list it was shown.
struct GroupPlan: Equatable, Identifiable {
    let name: String
    let members: [Int]
    var id: String { name }
}

enum TabGrouping {
    /// The most tabs one suggestion looks at: their titles must fit the
    /// model's context with room to answer.
    static let most = 40

    /// The tabs as the model reads them, numbered from 1.
    static func list(_ tabs: [(title: String, host: String)]) -> String {
        tabs.prefix(most).enumerated().map { index, tab in
            let title = tab.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return "\(index + 1). \(title.prefix(90))" + (tab.host.isEmpty ? "" : " (\(tab.host))")
        }.joined(separator: "\n")
    }

    /// What the model said, made safe to apply: numbers it was shown (from
    /// 1) to places (from 0), each tab in one group only, names tidied and
    /// never twice, and only groups of two or more.
    static func plan(_ raw: [(name: String, tabs: [Int])], count: Int) -> [GroupPlan] {
        var taken = Set<Int>()
        var names = Set<String>()
        var out: [GroupPlan] = []
        for group in raw {
            var name = Intelligence.oneLine(group.name)
            if name.count > 32 { name = String(name.prefix(32)).trimmingCharacters(in: .whitespaces) }
            // "apple products" → "Apple products".
            if name == name.lowercased(), let first = name.first { name = first.uppercased() + name.dropFirst() }
            guard !name.isEmpty, !names.contains(name.lowercased()) else { continue }
            var members: [Int] = []
            for number in group.tabs {
                let at = number - 1
                guard (0..<min(count, most)).contains(at), !taken.contains(at), !members.contains(at) else { continue }
                members.append(at)
            }
            guard members.count >= 2 else { continue }
            members.forEach { taken.insert($0) }
            names.insert(name.lowercased())
            out.append(GroupPlan(name: name, members: members))
            if out.count == 6 { break }
        }
        return out
    }
}

extension Browser {
    /// The tabs Group my tabs looks at: the space's loose tabs, in no group
    /// and not pinned, and none of a private window's or a script's (which
    /// never join a group).
    var groupableTabs: [Tab] {
        Array(tabs.filter { $0.pin == nil && !$0.shy && !$0.bench && group(of: $0) == nil }.prefix(TabGrouping.most))
    }

    /// Group my tabs › Apply: each suggested group made as New Group makes
    /// one, named, with its tabs in their order. Returns the groups made.
    @discardableResult
    func apply(_ plans: [GroupPlan], to listed: [Tab]) -> [UUID] {
        var made: [UUID] = []
        for plan in plans {
            let open = Set(tabs.map(\.id))
            let members: [Tab] = plan.members.compactMap { (at: Int) -> Tab? in
                guard listed.indices.contains(at) else { return nil }
                let tab = listed[at]
                return tab.pin == nil && open.contains(tab.id) ? tab : nil
            }
            guard members.count >= 2, let id = addTabGroup(containing: members) else { continue }
            renameTabGroup(id, to: plan.name)
            made.append(id)
        }
        editingGroupID = nil
        return made
    }
}
