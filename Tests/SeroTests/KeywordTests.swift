import XCTest
@testable import Sero

/// Sero 1.5's Keyword tab (KeywordLogic.swift): smart matching, where the
/// keyword appears, how it's used, the top 10's topics, sections and intent,
/// the score, the fixes and the report. Pages come from fixture HTML,
/// read as the panel's script reads a live page; no page, no network.
final class KeywordTests: XCTestCase {

    // A clinic's page that has most of "homeopathy doctor in lohegaon"
    // but not all of it in the right places.
    static let clinic = """
    <!doctype html><html lang="en"><head>
    <title>Homeopathy Doctor in Lohegaon, Pune | Dr Akshata's Clinic</title>
    <meta name="description" content="Dr Akshata is a homeopathy doctor in Lohegaon, Pune, for skin, allergies and children.">
    <script type="application/ld+json">{"@context":"https://schema.org","@type":"MedicalClinic","name":"Dr Akshata Homeopathy Clinic","address":{"@type":"PostalAddress","addressLocality":"Lohegaon"}}</script>
    </head><body>
    <header><nav><a href="/">Home</a> <a href="/about">About</a> <a href="/homeopathy-doctor-lohegaon">Homeopathy doctor in Lohegaon</a></nav>
    <h1>Homeopathy Doctor for the Whole Family</h1></header>
    <main>
    <p>Welcome to our clinic. For over twelve years we have helped families across the city with gentle, natural care that treats the whole person rather than one symptom at a time. Every visit begins with a long conversation about your health, your habits, your sleep and the things that make you feel better or worse, because the right remedy depends on the whole picture and not only on the problem that brought you here today.</p>
    <h2>Why families choose a homeopathic doctor</h2>
    <p>As a homeopathic doctor in Pune, Dr Akshata treats skin problems, allergies and recurring colds in adults and children. Many patients come to us after years of trying other treatments.</p>
    <p>Our homeopathy doctor in Lohegaon clinic is open six days a week, with morning and evening hours for working parents and school children alike.</p>
    <h3>Skin and allergy care</h3>
    <p>Eczema, psoriasis, hives and seasonal allergies respond well to careful constitutional treatment, which we tailor after a detailed first consultation.</p>
    <p>Our philosophy is simple: listen carefully, prescribe gently, and follow up often until you feel well again and stay that way.</p>
    <img src="a.jpg" alt="Clinic reception"><img src="b.jpg" alt="Dr Akshata">
    </main>
    <footer><p>© Dr Akshata. All rights reserved.</p></footer>
    </body></html>
    """

    private var page: KeywordPage { KeywordPage.from(html: Self.clinic, url: "https://drakshatashomeopathy.com/") }
    private let query = KeywordQuery("homeopathy doctor in lohegaon")

    private func check(_ id: String, _ checks: [KeywordCheck]) -> KeywordCheck? { checks.first { $0.id == id } }

    // MARK: matching

    func testTheKeywordsWordsLeaveOutLittleWords() {
        XCTAssertEqual(query.shown, ["homeopathy", "doctor", "lohegaon"])
        XCTAssertEqual(KeywordQuery("  Best   SEO for the  Café ").phrase, "Best SEO for the Café")
        XCTAssertEqual(KeywordQuery("Best SEO for the Café").shown, ["best", "seo", "cafe"])
    }

    func testWordFormsCountAsTheSameWord() {
        let a = KeywordText.tokens("doctors clinics allergies children homeopathic")
        let b = KeywordText.tokens("doctor clinic allergy child homeopathy")
        for (x, y) in zip(a, b) { XCTAssertTrue(KeywordText.close(x, y), "\(x.surface) ~ \(y.surface)") }
        let unrelated = KeywordText.tokens("doctor dentist")
        XCTAssertFalse(KeywordText.close(unrelated[0], unrelated[1]))
        XCTAssertEqual(KeywordText.stem("classes"), "class")
        XCTAssertEqual(KeywordText.stem("bus"), "bus")
    }

    func testExactAndVariantMatches() {
        let tokens = KeywordText.tokens("Our Homeopathy Doctor in Lohegaon is kind. Lohegaon's homeopathic doctors are near. A doctor elsewhere.")
        let hits = KeywordMatch.hits(query, in: tokens)
        XCTAssertEqual(hits.count, 2)
        XCTAssertTrue(hits[0].exact)
        XCTAssertFalse(hits[1].exact, "reordered and other word forms are a variant")
        XCTAssertEqual(hits[1].text, "lohegaon homeopathic doctors")
    }

    func testTheExactPhraseWinsOverAVariantAcrossALine() {
        // drakshatashomeopathy.com: the place line above the H1 once made a
        // variant that swallowed the H1's exact phrase.
        let tokens = KeywordText.tokens("Dr. Akshata's Homeopathy Clinic · Lohegaon, Pune\nHomeopathy Doctor in Lohegaon, Pune")
        let hits = KeywordMatch.hits(query, in: tokens, partial: true)
        XCTAssertEqual(hits.filter(\.exact).count, 1, "\(hits)")
        XCTAssertFalse(hits.contains { $0.text.contains("pune homeopathy") }, "no match across a line")
    }

    func testAccentsAndCaseAreFolded() {
        let cafe = KeywordQuery("cafe paris")
        XCTAssertTrue(KeywordMatch.hits(cafe, in: KeywordText.tokens("Le Café Paris")).first?.exact == true)
    }

    // MARK: where it appears

    func testFixtureIsReadLikeTheLivePage() {
        let page = self.page
        XCTAssertEqual(page.h1, ["Homeopathy Doctor for the Whole Family"])
        XCTAssertEqual(page.sub.count, 2)
        XCTAssertFalse(page.text.contains("All rights reserved"), "the footer isn't content")
        XCTAssertEqual(page.images, 2)
        XCTAssertTrue(page.anchors.contains("Homeopathy doctor in Lohegaon"))
        XCTAssertEqual(page.schemaTypes.first, "MedicalClinic")
    }

    func testPlacement() {
        let checks = KeywordPlacement.checks(query, page: page)
        XCTAssertEqual(check("title", checks)?.state, .good)
        XCTAssertEqual(check("title", checks)?.title, "Title, near the start")
        XCTAssertEqual(check("description", checks)?.state, .good)
        let h1 = check("h1", checks)
        XCTAssertEqual(h1?.state, .partly)
        XCTAssertEqual(h1?.title, "H1 has \"homeopathy doctor\", not \"lohegaon\"")
        XCTAssertEqual(h1?.missing, ["lohegaon"])
        XCTAssertEqual(check("sub", checks)?.state, .partly, "an H2 has two of the three words")
        let first = check("first", checks)
        XCTAssertNotEqual(first?.state, .good)
        XCTAssertTrue(first?.title.contains("first at word") == true)
        XCTAssertEqual(check("url", checks)?.state, .info, "a home page has no slug")
        XCTAssertEqual(check("alt", checks)?.title, "Image alt text (0 of 2 images)")
        XCTAssertEqual(check("alt", checks)?.state, .missing)
        XCTAssertEqual(check("links", checks)?.state, .good)
        XCTAssertEqual(check("schema", checks)?.state, .good, "a clinic in Lohegaon with an address")
    }

    func testSlugAndSchemaWithoutArea() {
        var page = self.page
        page.url = "https://example.com/services/homeopathy-doctor-lohegaon/"
        page.jsonld = [#"{"@type":"Organization","name":"Clinic"}"#]
        let checks = KeywordPlacement.checks(query, page: page)
        XCTAssertEqual(check("url", checks)?.state, .good)
        XCTAssertEqual(check("schema", checks)?.chip, "No area")
        page.jsonld = []
        XCTAssertEqual(check("schema", KeywordPlacement.checks(query, page: page))?.state, .missing)
    }

    func testFirstHundredWordsGivesThePosition() {
        var page = self.page
        page.text = "Homeopathy doctor in Lohegaon " + String(repeating: "word ", count: 200)
        XCTAssertEqual(check("first", KeywordPlacement.checks(query, page: page))?.title, "First 100 words (word 1)")
    }

    // MARK: usage

    func testUsageCountsSpreadAndVariants() {
        let usage = KeywordUsage.measure(query, tokens: page.words)
        XCTAssertEqual(usage.exact, 1)
        XCTAssertGreaterThanOrEqual(usage.variants, 1)
        XCTAssertEqual(usage.stuffing, .none)
        XCTAssertTrue(usage.found.contains { $0.contains("homeopathic doctor") })
        XCTAssertGreaterThan(usage.perThousand, 0)
        XCTAssertTrue(usage.line.hasPrefix("Once in "))
    }

    func testStuffingIsFlagged() {
        let stuffed = KeywordText.tokens(String(repeating: "homeopathy doctor in lohegaon. Call now. ", count: 30))
        XCTAssertEqual(KeywordUsage.measure(query, tokens: stuffed).stuffing, .stuffed)
        var natural = String(repeating: "Gentle care for the whole family with time to listen and explain every step. ", count: 40)
        natural += "Visit our homeopathy doctor in Lohegaon. "
        natural += String(repeating: "Patients of every age are welcome here most days of the week. ", count: 30)
        natural += "Ask the homeopathy doctor in Lohegaon. " + String(repeating: "We follow up often. ", count: 50)
        natural += "A homeopathy doctor in Lohegaon you can trust. Homeopathy doctor in Lohegaon."
        let usage = KeywordUsage.measure(query, tokens: KeywordText.tokens(natural))
        XCTAssertEqual(usage.stuffing, .none)
        XCTAssertEqual(usage.spread, 2)
    }

    func testSecondaryKeyword() {
        let page = self.page
        let skin = SecondaryKeyword.measure("skin treatment", page: page, body: page.words)
        XCTAssertEqual(skin.level, .bad)
        let allergy = SecondaryKeyword.measure("allergy care", page: page, body: page.words)
        XCTAssertTrue(allergy.inHeadings)
        XCTAssertEqual(allergy.level, .good)
    }

    // MARK: the top 10

    private func rival(_ n: Int, _ host: String, title: String, headings: [String], text: String, jsonld: [String] = [],
                       signals: Set<String> = []) -> RivalPage {
        var page = KeywordPage()
        page.url = "https://\(host)/page"
        page.title = title
        page.sub = headings
        page.text = text
        page.jsonld = jsonld
        page.signals = signals
        return RivalPage(position: n, url: page.url, title: title, page: page)
    }

    private var rivals: [RivalPage] {
        let local = [#"{"@type":"MedicalClinic","name":"x"}"#]
        let body = "Homeopathy doctor in Lohegaon. Consultation fees start low and clinic timings suit everyone. "
        return [
            rival(1, "practo.com", title: "Homeopaths in Lohegaon | Practo", headings: ["Fees and timings", "Patient reviews"],
                  text: body + "Read patient reviews. Skin allergy care for children."),
            rival(2, "justdial.com", title: "Homeopathy Clinics in Lohegaon - Justdial", headings: ["Consultation fees and clinic timings", "Reviews"],
                  text: body + "Skin problems and allergy relief."),
            rival(3, "shindehomeo.com", title: "Dr Shinde Homeo Clinic | Pune", headings: ["Fees & timings", "What our patients say", "Our story"],
                  text: body + "Skin care and children's health. Shinde clinic welcomes you.", jsonld: local, signals: ["tel", "address"]),
            rival(4, "lohegaonhomeo.in", title: "Lohegaon Homeo Care", headings: ["Clinic timings and fees", "Patient reviews"],
                  text: body + "Gentle skin treatment for children.", jsonld: local, signals: ["tel", "map"]),
            rival(5, "puneclinic.com", title: "Pune Homeopathy Clinic", headings: ["Timings and fees", "Areas served"],
                  text: body + "Skin, allergy and children.", jsonld: local),
        ]
    }

    func testTopicsTheTopPagesCover() {
        let page = self.page
        let comparison = KeywordComparison.build(query, page: page, body: page.words, rivals: rivals, place: "Pune")
        let missing = comparison.missingTopics.map(\.text)
        XCTAssertTrue(missing.contains("consultation fees"), "\(missing)")
        XCTAssertTrue(missing.contains("clinic timings"), "\(missing)")
        XCTAssertTrue(comparison.topics.contains { $0.covered && $0.text == "skin" }, "\(comparison.topics)")
        XCTAssertFalse(comparison.topics.contains { $0.text.contains("shinde") || $0.text.contains("practo") }, "site names aren't topics")
        XCTAssertFalse(comparison.topics.contains { $0.text == "doctor" || $0.text == "homeopathy" }, "the keyword's own words aren't topics")
        XCTAssertEqual(comparison.topics.first { $0.text == "consultation fees" }?.count, 5)
    }

    func testASiteRankingTwiceCountsOnce() {
        let page = self.page
        var twice = rivals
        twice.append(rival(6, "practo.com", title: "Best Homeopaths in Lohegaon | Practo", headings: ["Fees and timings", "Clinics in Top Localities"],
                           text: "Consultation fees and clinic timings for homeopathy doctors."))
        let comparison = KeywordComparison.build(query, page: page, body: page.words, rivals: twice, place: "Pune")
        XCTAssertEqual(comparison.sites, 5)
        XCTAssertEqual(comparison.topics.first { $0.text == "consultation fees" }?.count, 5)
        XCTAssertFalse(comparison.sections.contains { $0.title.contains("Localities") })
    }

    func testSectionsTheyHaveYouDont() {
        let page = self.page
        let comparison = KeywordComparison.build(query, page: page, body: page.words, rivals: rivals, place: "Pune")
        let titles = comparison.missingSections.map(\.title)
        XCTAssertEqual(comparison.missingSections.first?.count, 5, "\(comparison.sections)")
        XCTAssertTrue(titles.first?.lowercased().contains("fees") == true, "\(titles)")
        XCTAssertTrue(comparison.missingSections.contains { $0.title.lowercased().contains("review") && $0.count >= 3 }, "\(titles)")
        XCTAssertFalse(titles.contains("Our story"), "one page's section isn't a pattern")
    }

    func testLengthMedian() {
        XCTAssertEqual(KeywordComparison.median([640, 1240, 980, 1060]), 1020)
        XCTAssertEqual(KeywordComparison.median([3, 1, 2]), 2)
        XCTAssertEqual(KeywordComparison.median([]), 0)
    }

    func testIntentRules() {
        XCTAssertEqual(KeywordIntentRules.kind(url: "https://www.practo.com/pune/homeopath", title: "x", page: nil), .directory)
        XCTAssertEqual(KeywordIntentRules.kind(url: "https://site.com/blog/what-is-homeopathy", title: "What is homeopathy", page: nil), .article)
        var shop = KeywordPage()
        shop.jsonld = [#"{"@type":"Product","name":"Tea"}"#]
        XCTAssertEqual(KeywordIntentRules.kind(url: "https://shop.com/tea", title: "Tea", page: shop), .product)
        XCTAssertEqual(KeywordIntentRules.kind(url: "https://shop.com/collections/tea", title: "Tea", page: nil), .category)
        XCTAssertEqual(KeywordIntentRules.kind(url: "https://clinic.com/", title: "Clinic", page: page), .local)

        let intent = KeywordIntentRules.intent(rivals: rivals, page: page)
        XCTAssertEqual(intent?.level, .good)
        XCTAssertEqual(intent?.chip, "Matches")
        var blog = page
        blog.url = "https://drakshatashomeopathy.com/blog/homeopathy-myths/"
        blog.jsonld = [#"{"@type":"BlogPosting","headline":"x"}"#]
        XCTAssertEqual(KeywordIntentRules.intent(rivals: rivals, page: blog)?.level, .bad)
    }

    // MARK: score, fixes, report

    func testScoreBeforeAndAfterCompare() {
        let page = self.page
        let checks = KeywordPlacement.checks(query, page: page)
        let usage = KeywordUsage.measure(query, tokens: page.words)
        let before = KeywordScore.score(checks: checks, usage: usage, comparison: nil)
        XCTAssertTrue((40...95).contains(before), "\(before)")
        let comparison = KeywordComparison.build(query, page: page, body: page.words, rivals: rivals, place: "Pune")
        let after = KeywordScore.score(checks: checks, usage: usage, comparison: comparison)
        XCTAssertLessThan(after, before, "missing topics and sections cost depth")
        XCTAssertTrue((0...100).contains(after))
        let empty = KeywordScore.score(checks: KeywordPlacement.checks(KeywordQuery("tax lawyer"), page: page),
                                       usage: KeywordUsage.measure(KeywordQuery("tax lawyer"), tokens: page.words), comparison: nil)
        XCTAssertLessThan(empty, 25)
    }

    func testFixTheseFirst() {
        let page = self.page
        let checks = KeywordPlacement.checks(query, page: page)
        let usage = KeywordUsage.measure(query, tokens: page.words)
        let places = KeywordScore.places(query, text: page.text, city: "Lohegaon")
        XCTAssertEqual(places, ["lohegaon"])
        let fixes = KeywordScore.fixes(query, checks: checks, usage: usage, comparison: nil, places: places)
        XCTAssertEqual(fixes.count, 3)
        XCTAssertEqual(fixes[0], "Add \"Lohegaon\" to the H1. It's the part of the keyword that brings local searchers.")
        XCTAssertTrue(fixes[1].hasPrefix("Mention the keyword in the first 100 words. Today it first appears in word "), fixes[1])
        let comparison = KeywordComparison.build(query, page: page, body: page.words, rivals: rivals, place: "Pune")
        let after = KeywordScore.fixes(query, checks: checks, usage: usage, comparison: comparison, places: places)
        XCTAssertTrue(after.contains { $0.hasPrefix("Cover \"") && $0.hasSuffix("of the top 5 do.") }, "\(after)")
    }

    func testReport() {
        let page = self.page
        let checks = KeywordPlacement.checks(query, page: page)
        let usage = KeywordUsage.measure(query, tokens: page.words)
        let report = KeywordScore.report(query, secondary: [], host: "drakshatashomeopathy.com", title: page.title, url: page.url,
                                         score: 70, fixes: ["One"], checks: checks, usage: usage, comparison: nil)
        XCTAssertTrue(report.contains("Keyword: homeopathy doctor in lohegaon"))
        XCTAssertTrue(report.contains("Keyword score: 70/100 (this page only; Compare with Google for the full score)"))
        XCTAssertTrue(report.contains("- [Partly] H1 has \"homeopathy doctor\", not \"lohegaon\""))
        XCTAssertTrue(report.contains(KeywordScore.note))
        XCTAssertFalse(report.lowercased().contains("density"))
    }

    func testWeakestParagraph() {
        let paragraphs = page.paragraphs
        let index = KeywordScore.weakest(paragraphs, query: query)
        XCTAssertNotNil(index)
        XCTAssertFalse(paragraphs[index!].lowercased().contains("homeopath"), paragraphs[index!])
        XCTAssertEqual(KeywordScore.weakest(paragraphs, query: query, similarity: { $0.hasPrefix("Our philosophy") ? 0 : 1 }),
                       paragraphs.firstIndex { $0.hasPrefix("Our philosophy") })
    }

    func testSuggestionsKeepThePagesCapitals() {
        let ideas = KeywordIdeas(h1: "homeopathy doctor in lohegaon, pune", intro: "dr akshata treats skin. she consults online.",
                                 outline: ["fees and timings"])
        let cased = ideas.cased(like: Self.clinic + "\nFamilies in Pune and Lohegaon trust Dr Akshata.")
        XCTAssertEqual(cased.h1, "Homeopathy Doctor in Lohegaon, Pune", "as the page's title writes it")
        XCTAssertEqual(cased.intro, "Dr Akshata treats skin. She consults online.")
        XCTAssertEqual(cased.outline, ["Fees and timings"])
    }

    // MARK: memory

    func testKeywordsAreRememberedPerSpaceAndPage() {
        XCTAssertEqual(KeywordMemories.page("https://www.Example.com/a/b/?utm=1#top"), "example.com/a/b")
        XCTAssertEqual(KeywordMemories.page("https://example.com/"), "example.com")
        let space = UUID()
        let key = KeywordMemories.key(space: space, address: "https://example.com/x")
        XCTAssertNotEqual(key, KeywordMemories.key(space: UUID(), address: "https://example.com/x"))
        let memory = KeywordMemory(primary: "seo pune", secondary: ["local seo"], score: 71, date: Date(timeIntervalSince1970: 100))
        let back = KeywordMemories.decode(KeywordMemories.encode([key: memory]))
        XCTAssertEqual(back[key], memory)
        var many: [String: KeywordMemory] = [:]
        for i in 0..<(KeywordMemories.cap + 5) {
            many["k\(i)"] = KeywordMemory(primary: "k", secondary: [], score: nil, date: Date(timeIntervalSince1970: Double(i)))
        }
        let kept = KeywordMemories.decode(KeywordMemories.encode(many))
        XCTAssertEqual(kept.count, KeywordMemories.cap)
        XCTAssertNil(kept["k0"], "the oldest go first")
    }
}
