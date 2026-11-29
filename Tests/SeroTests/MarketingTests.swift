import XCTest
@testable import Sero

/// Sero's marketing tools (MarketingLogic.swift): SEO facts read into
/// checks, tag requests read into hits, Google asked "as if from" a city,
/// and results saved as CSV. No page, no network.
final class MarketingTests: XCTestCase {

    // MARK: SEO

    private func check(_ id: String, in facts: [String: Any]) -> SEOCheck? {
        SEOReport.checks(from: facts).first { $0.id == id }
    }

    func testTitleLengthIsJudgedAsGoogleShowsIt() {
        XCTAssertEqual(check("title", in: [:])?.level, .bad)
        XCTAssertEqual(check("title", in: ["title": "Short"])?.level, .warn)
        XCTAssertEqual(check("title", in: ["title": "Running Shoes for Men – Free Delivery | Shop"])?.level, .good)
        XCTAssertEqual(check("title", in: ["title": String(repeating: "word ", count: 20)])?.level, .warn)
    }

    func testDescriptionAndHeadings() {
        XCTAssertEqual(check("description", in: [:])?.level, .warn)
        XCTAssertEqual(check("description", in: ["description": String(repeating: "a", count: 120)])?.level, .good)
        XCTAssertEqual(check("h1", in: ["h1": [String]()])?.level, .bad)
        XCTAssertEqual(check("h1", in: ["h1": ["One"]])?.level, .good)
        XCTAssertEqual(check("h1", in: ["h1": ["One", "Two"]])?.level, .warn)
    }

    func testNoindexAndCanonical() {
        XCTAssertEqual(check("robots", in: ["robots": "noindex, follow"])?.level, .bad)
        XCTAssertEqual(check("robots", in: [:])?.level, .good)
        XCTAssertEqual(check("canonical", in: ["url": "https://www.shop.com/a/", "canonical": "https://shop.com/a"])?.level, .good)
        XCTAssertEqual(check("canonical", in: ["url": "https://shop.com/a?x=1", "canonical": "https://shop.com/b"])?.level, .info)
        XCTAssertEqual(check("canonical", in: ["canonical": "/a"])?.level, .warn)
        XCTAssertEqual(check("canonical", in: [:])?.level, .warn)
    }

    func testStructuredDataAltTextAndOutline() {
        XCTAssertEqual(check("schema", in: ["schema": ["Product", "BreadcrumbList"]])?.value, "Product, BreadcrumbList")
        XCTAssertEqual(check("schema", in: ["schemaErrors": 1])?.level, .bad)
        XCTAssertEqual(check("alt", in: ["images": 10, "imagesNoAlt": 3])?.value, "3 of 10 missing")
        XCTAssertNil(check("alt", in: ["images": 0]))
        XCTAssertEqual(SEOReport.outline(from: ["headings": [["level": 1, "text": "Shoes"], ["level": 2, "text": "Sizes"]]]),
                       ["H1  Shoes", "   H2  Sizes"])
    }

    // MARK: Tags

    func testGA4HitInTheAddressAndInABatch() {
        let single = TagHits.parse(url: "https://www.google-analytics.com/g/collect?v=2&tid=G-ABC123&en=page_view&dl=https%3A%2F%2Fshop.com%2F")
        XCTAssertEqual(single.count, 1)
        XCTAssertEqual(single.first?.vendor, "Google Analytics 4")
        XCTAssertEqual(single.first?.account, "G-ABC123")
        XCTAssertEqual(single.first?.event, "page_view")
        XCTAssertEqual(single.first?.detail, "https://shop.com/")

        let batch = TagHits.parse(url: "https://region1.google-analytics.com/g/collect?v=2&tid=G-ABC123",
                                  body: "en=scroll&epn.percent_scrolled=90\nen=add_to_cart")
        XCTAssertEqual(batch.map(\.event), ["scroll", "add_to_cart"])
        XCTAssertEqual(Set(batch.map(\.id)).count, 2, "each event of a batch is its own hit")
    }

    func testAdsMetaLinkedInTikTokAndOthers() {
        let ads = TagHits.parse(url: "https://www.googleadservices.com/pagead/conversion/123456789/?label=abcDEF&value=49.0")
        XCTAssertEqual(ads.first?.account, "AW-123456789")
        XCTAssertEqual(ads.first?.event, "conversion")

        let meta = TagHits.parse(url: "https://www.facebook.com/tr/?id=1122334455&ev=Purchase&dl=https%3A%2F%2Fshop.com")
        XCTAssertEqual(meta.first?.vendor, "Meta Pixel")
        XCTAssertEqual(meta.first?.event, "Purchase")
        XCTAssertEqual(meta.first?.account, "1122334455")

        let linkedIn = TagHits.parse(url: "https://px.ads.linkedin.com/collect?pid=998877&conversionId=554433&fmt=gif")
        XCTAssertEqual(linkedIn.first?.event, "conversion 554433")

        let tiktok = TagHits.parse(url: "https://analytics.tiktok.com/api/v2/pixel",
                                   body: #"{"event":"CompletePayment","context":{"pixel":{"code":"CABC123"}}}"#)
        XCTAssertEqual(tiktok.first?.event, "CompletePayment")
        XCTAssertEqual(tiktok.first?.account, "CABC123")

        XCTAssertEqual(TagHits.parse(url: "https://bat.bing.com/action/0?ti=5566&evt=pageLoad").first?.vendor, "Microsoft UET")
        XCTAssertTrue(TagHits.parse(url: "https://shop.com/api/cart").isEmpty)
        XCTAssertTrue(TagHits.parse(url: "not a url").isEmpty)
    }

    func testQueryPairsAreDecodedAndInstalledTagsListedOnce() {
        XCTAssertEqual(TagHits.params("a=1&b=two+words&c=%2Fx&a=2"), ["a": "1", "b": "two words", "c": "/x"])
        let found = TagHits.found(from: ["tags": ["Meta Pixel": ["1", "1", ""], "Google Tag Manager": ["GTM-XYZ"]]])
        XCTAssertEqual(found.map(\.vendor), ["Google Tag Manager", "Meta Pixel"], "in the panel's own order")
        XCTAssertEqual(found.last?.ids, ["1"])
    }

    // MARK: SERP

    func testUuleIsGooglesLocationCode() {
        XCTAssertEqual(SERP.uule(for: "Mumbai,Maharashtra,India"), "w+CAIQICIYTXVtYmFpLE1haGFyYXNodHJhLEluZGlh")
        XCTAssertEqual(SERP.uule(for: "London,England,United Kingdom"), "w+CAIQICIdTG9uZG9uLEVuZ2xhbmQsVW5pdGVkIEtpbmdkb20=")
        XCTAssertNil(SERP.uule(for: ""))
    }

    func testSearchAddressCarriesCountryLanguageAndCity() throws {
        let mumbai = try XCTUnwrap(SERP.places.first { $0.name == "Mumbai" })
        let url = try XCTUnwrap(SERP.url(for: "best c++ course", in: mumbai))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        XCTAssertEqual(url.host, "www.google.com")
        XCTAssertEqual(value("q"), "best c++ course", "a plus stays a plus, not a space")
        XCTAssertEqual(value("gl"), "in")
        XCTAssertEqual(value("hl"), "en")
        XCTAssertEqual(value("pws"), "0")
        XCTAssertEqual(value("uule"), SERP.uule(for: "Mumbai,Maharashtra,India"))

        let india = try XCTUnwrap(SERP.places.first { $0.name == "India" })
        XCTAssertNil(URLComponents(url: try XCTUnwrap(SERP.url(for: "shoes", in: india)), resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "uule" }, "a whole country needs no city")
        XCTAssertNil(SERP.url(for: "   ", in: india))
    }

    func testCitiesCarryCoordinatesAndCountriesDont() throws {
        let pune = try XCTUnwrap(SERP.places.first { $0.name == "Pune" })
        XCTAssertEqual(pune.latitude ?? 0, 18.52, accuracy: 0.01)
        XCTAssertEqual(pune.longitude ?? 0, 73.86, accuracy: 0.01)
        XCTAssertNil(SERP.places.first { $0.name == "India" }?.latitude)
        XCTAssertTrue(SERP.places.filter { $0.canonical != nil }.allSatisfy { $0.latitude != nil },
                      "every city can be handed to Google as a location")
    }

    func testLocationScriptAnswersOnlyOnGoogleWithThePlace() {
        let script = SERP.locationScript(latitude: 18.5204, longitude: 73.8567)
        XCTAssertTrue(script.contains("latitude: 18.5204"))
        XCTAssertTrue(script.contains("longitude: 73.8567"))
        XCTAssertTrue(script.contains(#"/(^|\.)google\.[a-z.]+$/"#), "Google's own pages only")
        XCTAssertTrue(script.contains(#"state: "granted""#))
        XCTAssertTrue(script.contains("use precise location"), "Google is asked to use it")
        XCTAssertTrue(script.contains("location.reload()") && script.contains("seroPlaced"),
                      "loaded again once, so the results follow the place")
    }

    func testDomainMatchingAndCSV() {
        XCTAssertTrue(SERP.matches("https://www.shop.com/shoes", "shop.com"))
        XCTAssertTrue(SERP.matches("https://blog.shop.com/a", "https://www.shop.com/"))
        XCTAssertFalse(SERP.matches("https://notshop.com/", "shop.com"))
        XCTAssertFalse(SERP.matches("https://shop.com/", ""))

        let csv = CSV.results([SERPResult(position: 1, title: #"Shoes "Sale""#, url: "https://shop.com/a")],
                              query: "shoes, men", place: "Mumbai")
        XCTAssertEqual(csv, "\"Position\",\"Title\",\"URL\",\"Domain\",\"Query\",\"Location\"\r\n"
                       + "\"1\",\"Shoes \"\"Sale\"\"\",\"https://shop.com/a\",\"shop.com\",\"shoes, men\",\"Mumbai\"\r\n")
    }

    // MARK: Scores and reports

    func testSEOScoreCountsPassesWholeWarningsHalfAndSkipsInfo() {
        let lines = [SEOCheck(id: "a", title: "A", value: "", level: .good, note: ""),
                     SEOCheck(id: "b", title: "B", value: "", level: .warn, note: ""),
                     SEOCheck(id: "c", title: "C", value: "", level: .bad, note: ""),
                     SEOCheck(id: "d", title: "D", value: "", level: .info, note: "")]
        XCTAssertEqual(MarketingScore.score(lines), 50)
        XCTAssertNil(MarketingScore.score([lines[3]]))
        XCTAssertEqual(MarketingScore.band(80), .good)
        XCTAssertEqual(MarketingScore.band(79), .warn)
        XCTAssertEqual(MarketingScore.band(50), .warn)
        XCTAssertEqual(MarketingScore.band(49), .bad)
        // A real page's checks give a score in range.
        let score = MarketingScore.score(SEOReport.checks(from: ["title": "Running Shoes for Men – Free Delivery | Shop"])) ?? -1
        XCTAssert((0...100).contains(score))
    }

    func testFixFirstPutsProblemsBeforeWarningsAndReportReadsPlainly() {
        let lines = [SEOCheck(id: "w1", title: "W1", value: "v", level: .warn, note: "warn one"),
                     SEOCheck(id: "g", title: "G", value: "v", level: .good, note: ""),
                     SEOCheck(id: "b1", title: "B1", value: "v", level: .bad, note: "bad one"),
                     SEOCheck(id: "w2", title: "W2", value: "v", level: .warn, note: ""),
                     SEOCheck(id: "b2", title: "B2", value: "v", level: .bad, note: "bad two")]
        XCTAssertEqual(MarketingScore.fixFirst(lines).map(\.id), ["b1", "b2", "w1"])
        XCTAssertEqual(lines[3].fix, "W2: v")
        let text = MarketingScore.report(kind: "SEO", score: 62, host: "shop.com", title: "Shop", url: "https://shop.com/",
                                         sections: [("Basics", lines)])
        XCTAssert(text.hasPrefix("SEO report: shop.com\nShop\nhttps://shop.com/\nSEO score: 62/100\n"))
        XCTAssert(text.contains("Fix these first\n1. B1: bad one\n2. B2: bad two\n3. W1: warn one\n"))
        XCTAssert(text.contains("- [Problem] B1: v (bad one)"))
        XCTAssert(text.contains("- [Good] G: v\n"))
    }

    // MARK: robots.txt

    func testRobotsGroupsAndStarFallback() {
        let robots = Robots("""
        # comment
        User-agent: GPTBot
        User-agent: CCBot
        Disallow: /

        User-agent: *
        Disallow: /private/
        Sitemap: https://shop.com/sitemap.xml

        User-agent: ClaudeBot/1.0
        Allow: /
        """)
        XCTAssertEqual(robots.groups.count, 3)
        XCTAssertFalse(robots.allows("GPTBot", path: "/a"))
        XCTAssertFalse(robots.allows("ccbot", path: "/a"))
        XCTAssertTrue(robots.allows("ClaudeBot", path: "/private/x"))
        XCTAssertTrue(robots.allows("PerplexityBot", path: "/a"))
        XCTAssertFalse(robots.allows("PerplexityBot", path: "/private/x"))
        XCTAssertTrue(robots.allows("GPTBot", path: "/robots.txt"))
        XCTAssertEqual(robots.access("GPTBot", path: "/a"), .blocked)
        XCTAssertEqual(robots.access("Bingbot", path: "/a"), .allowed)
    }

    func testRobotsLongestMatchWinsAndAllowWinsATie() {
        let robots = Robots("""
        User-agent: *
        Disallow: /shop
        Allow: /shop/sale
        Disallow: /page
        Allow: /page
        """)
        XCTAssertFalse(robots.allows("x", path: "/shop/shoes"))
        XCTAssertTrue(robots.allows("x", path: "/shop/sale/1"))
        XCTAssertTrue(robots.allows("x", path: "/page"))
        // Only some of the site open: allowed here, not at the front.
        let some = Robots("User-agent: GPTBot\nDisallow: /\nAllow: /blog/\n")
        XCTAssertEqual(some.access("GPTBot", path: "/blog/post"), .partly)
        XCTAssertEqual(some.access("GPTBot", path: "/about"), .blocked)
    }

    func testRobotsWildcardsAndEndAnchor() {
        XCTAssertTrue(Robots.matches("/*.php$", "/index.php"))
        XCTAssertFalse(Robots.matches("/*.php$", "/index.php?x=1"))
        XCTAssertTrue(Robots.matches("/*.php", "/index.php?x=1"))
        XCTAssertTrue(Robots.matches("/fish*", "/fish.html"))
        XCTAssertFalse(Robots.matches("/fish", "/Fish"))
        XCTAssertTrue(Robots.matches("/a$", "/a"))
        XCTAssertFalse(Robots.matches("/a$", "/ab"))
        XCTAssertTrue(Robots.matches("/a*$", "/abc"))
        XCTAssertTrue(Robots.matches("*", "/anything"))
        XCTAssertTrue(Robots.matches("/*/sale/*/end$", "/x/sale/y/end"))
        XCTAssertFalse(Robots.matches("/*/sale/*/end$", "/x/sale/y/end/z"))
        XCTAssertTrue(Robots.matches("/caf%C3%A9", "/café/menu"))
        let robots = Robots("User-agent: *\nDisallow: /*?sort=\nDisallow: /*.pdf$\n")
        XCTAssertFalse(robots.allows("x", path: "/list?sort=price"))
        XCTAssertFalse(robots.allows("x", path: "/files/guide.pdf"))
        XCTAssertTrue(robots.allows("x", path: "/files/guide.pdf?v=2"))
    }

    func testRobotsEdgeCases() {
        // An empty Disallow allows everything; rules before any user-agent
        // belong to nobody; no file at all blocks nothing.
        XCTAssertTrue(Robots("User-agent: *\nDisallow:\n").allows("x", path: "/a"))
        XCTAssertTrue(Robots("Disallow: /\nUser-agent: *\nAllow: /\n").allows("x", path: "/a"))
        XCTAssertTrue(Robots("").allows("GPTBot", path: "/"))
        // Two groups naming the same crawler are read together, and a
        // crawler with its own group ignores the star group.
        let robots = Robots("User-agent: GPTBot\nDisallow: /a\n\nUser-agent: *\nDisallow: /b\n\nUser-agent: gptbot\nDisallow: /c\n")
        XCTAssertFalse(robots.allows("GPTBot", path: "/a"))
        XCTAssertFalse(robots.allows("GPTBot", path: "/c"))
        XCTAssertTrue(robots.allows("GPTBot", path: "/b"))
        // Windows line ends, spaces and comments after a rule.
        XCTAssertFalse(Robots("User-Agent : *\r\nDisallow : /x # private\r\n").allows("y", path: "/x/1"))
    }

    // MARK: GEO

    private func fetched(_ body: String, status: Int = 200, type: String = "text/plain") -> [String: Any] {
        ["status": status, "type": type, "body": body]
    }

    private func geoCheck(_ id: String, in report: GEOReport) -> SEOCheck? {
        report.sections.flatMap(\.checks).first { $0.id == id }
    }

    func testGEOAccessReadsRobotsLlmsAndTheHTMLOnlyText() {
        let report = GEOReport.build(from: [
            "path": "/blog/post",
            "robots": fetched("User-agent: GPTBot\nDisallow: /\n\nUser-agent: PerplexityBot\nDisallow: /blog/\n"),
            "llms": fetched("# Shop\n> A shop."),
            // A site of one page of JavaScript answers every address with it.
            "llmsFull": fetched("<!doctype html><html>", type: "text/html"),
            "robotsMeta": "index, noai",
            "rawWords": 40, "renderedWords": 400,
        ])
        XCTAssertEqual(report.crawlers.first { $0.id == "GPTBot" }?.access, .blocked)
        XCTAssertEqual(report.crawlers.first { $0.id == "PerplexityBot" }?.access, .blocked)
        XCTAssertEqual(report.crawlers.first { $0.id == "ClaudeBot" }?.access, .allowed)
        XCTAssertEqual(report.allowedCount, AICrawler.all.count - 2)
        XCTAssertEqual(geoCheck("geo.search", in: report)?.level, .warn)
        XCTAssertEqual(geoCheck("geo.training", in: report)?.level, .info)
        XCTAssertEqual(geoCheck("geo.llms", in: report)?.value, "llms.txt")
        XCTAssertEqual(geoCheck("geo.noai", in: report)?.level, .warn)
        XCTAssertEqual(geoCheck("geo.nojs", in: report)?.level, .bad)
        XCTAssertEqual(report.robotsNote, "From robots.txt, for this page.")

        let missing = GEOReport.build(from: ["robots": fetched("", status: 404), "rawWords": 380, "renderedWords": 400])
        XCTAssert(missing.crawlers.allSatisfy { $0.access == .allowed })
        XCTAssertEqual(geoCheck("geo.search", in: missing)?.level, .good)
        XCTAssertEqual(geoCheck("geo.nojs", in: missing)?.level, .good)
        XCTAssertEqual(geoCheck("geo.llms", in: missing)?.level, .warn)
        // Googlebot blocked is a problem whatever else is open.
        let hidden = GEOReport.build(from: ["robots": fetched("User-agent: Googlebot\nDisallow: /\n")])
        XCTAssertEqual(geoCheck("geo.search", in: hidden)?.level, .bad)
    }

    func testGEOReadsSchemaForOrganizationAuthorAndDates() {
        let ld = """
        {"@context":"https://schema.org","@graph":[
          {"@type":"Organization","name":"Shop","logo":"https://shop.com/l.png","sameAs":["https://x.com/shop"]},
          {"@type":"BlogPosting","headline":"Hi","author":{"@type":"Person","name":"Asha"},"datePublished":"2026-01-01",
           "publisher":{"@type":"Organization","name":"Shop"}}]}
        """
        XCTAssertEqual(GEOReport.nodes(fromJSONLD: [ld, "not json"]).count, 4)
        let report = GEOReport.build(from: ["jsonld": [ld], "h1Count": 1, "hasMain": true])
        XCTAssertEqual(geoCheck("geo.schema", in: report)?.value, "Organization, Person, Article")
        XCTAssertEqual(geoCheck("geo.org", in: report)?.level, .good)
        XCTAssertEqual(geoCheck("geo.h1", in: report)?.level, .good)
        XCTAssertEqual(geoCheck("geo.main", in: report)?.level, .good)
        XCTAssertEqual(geoCheck("geo.author", in: report)?.value, "In schema")
        XCTAssertEqual(geoCheck("geo.dates", in: report)?.value, "Only published")

        let bare = GEOReport.build(from: ["jsonld": [#"{"@type":"Dentist","name":"Dr A"}"#], "h1Count": 0,
                                          "metaAuthor": "Asha", "publishedMeta": "2026-01-01", "modifiedMeta": "2026-02-01"])
        XCTAssertEqual(geoCheck("geo.schema", in: bare)?.value, "LocalBusiness")
        XCTAssertEqual(geoCheck("geo.org", in: bare)?.value, "Missing logo, sameAs")
        XCTAssertEqual(geoCheck("geo.h1", in: bare)?.level, .bad)
        XCTAssertEqual(geoCheck("geo.author", in: bare)?.value, "In meta")
        XCTAssertEqual(geoCheck("geo.dates", in: bare)?.level, .good)
    }

    func testGEOAnswerReadyAndTrust() {
        XCTAssertTrue(GEOReport.isQuestion("How much does it cost"))
        XCTAssertTrue(GEOReport.isQuestion("Pricing?"))
        XCTAssertFalse(GEOReport.isQuestion("Our prices"))
        let report = GEOReport.build(from: [
            "subheadings": ["What is homeopathy?", "Our clinic", "Timings", "Is it safe?"],
            "faqHeading": true, "lists": 2, "tables": 0, "leadWords": 45,
            "byline": true, "aboutLink": true, "contactLink": false,
        ])
        XCTAssertEqual(geoCheck("geo.questions", in: report)?.value, "2 of 4")
        XCTAssertEqual(geoCheck("geo.questions", in: report)?.level, .good)
        XCTAssertEqual(geoCheck("geo.faq", in: report)?.value, "FAQ section")
        XCTAssertEqual(geoCheck("geo.lists", in: report)?.level, .good)
        XCTAssertEqual(geoCheck("geo.summary", in: report)?.level, .good)
        XCTAssertEqual(geoCheck("geo.about", in: report)?.value, "About only")
        let none = GEOReport.build(from: ["leadWords": 0])
        XCTAssertEqual(geoCheck("geo.summary", in: none)?.level, .bad)
        XCTAssertEqual(geoCheck("geo.faq", in: none)?.level, .warn)
        XCTAssertEqual(geoCheck("geo.summary", in: GEOReport.build(from: ["leadWords": 180]))?.level, .warn)
        XCTAssertEqual(geoCheck("geo.summary", in: GEOReport.build(from: ["summaryBox": true]))?.level, .good)
    }

    func testGEOScoreWeighsTheFourSections() {
        let good = SEOCheck(id: "g", title: "", value: "", level: .good, note: "")
        let bad = SEOCheck(id: "b", title: "", value: "", level: .bad, note: "")
        let report = GEOReport(crawlers: [], robotsNote: "", sections: [
            GEOSection(name: "Access", weight: 30, checks: [good]),
            GEOSection(name: "Understanding", weight: 25, checks: [bad]),
            GEOSection(name: "Answer-ready", weight: 25, checks: [good]),
            GEOSection(name: "Trust", weight: 20, checks: [bad]),
        ])
        XCTAssertEqual(report.score, 55)
        let all = GEOReport.build(from: [:])
        XCTAssertEqual(all.sections.map(\.weight), [30, 25, 25, 20])
        XCTAssert((0...100).contains(all.score))
    }

    // MARK: UTM

    func testUTMLinkIsBuiltReplacingOldUTMAndKeepingTheRest() {
        var fields = UTMFields(source: "instagram", medium: "social", campaign: "diwali-offer-2026", content: "story-1")
        XCTAssertEqual(UTM.link(base: "https://drakshatashomeopathy.com", fields: fields, tidy: false),
                       "https://drakshatashomeopathy.com/?utm_source=instagram&utm_medium=social&utm_campaign=diwali-offer-2026&utm_content=story-1")
        XCTAssertEqual(UTM.link(base: "shop.com/a?id=7&utm_source=old#top", fields: fields, tidy: false),
                       "https://shop.com/a?id=7&utm_source=instagram&utm_medium=social&utm_campaign=diwali-offer-2026&utm_content=story-1#top")
        fields.campaign = ""
        XCTAssertNil(UTM.link(base: "https://shop.com", fields: fields, tidy: false))
        XCTAssertNil(UTM.link(base: "ftp://shop.com", fields: UTMFields(source: "a", medium: "b", campaign: "c"), tidy: false))
        XCTAssertNil(UTM.link(base: "", fields: UTMFields(source: "a", medium: "b", campaign: "c"), tidy: false))
    }

    func testUTMTidyAndEncoding() {
        XCTAssertEqual(UTM.tidy("  Diwali   Offer 2026 "), "diwali-offer-2026")
        let fields = UTMFields(source: "News Letter", medium: "email", campaign: "A&B + C=D")
        XCTAssertEqual(UTM.link(base: "https://shop.com/", fields: fields, tidy: true),
                       "https://shop.com/?utm_source=news-letter&utm_medium=email&utm_campaign=a%26b-%2B-c%3Dd")
        XCTAssertEqual(UTM.link(base: "https://shop.com/", fields: fields, tidy: false),
                       "https://shop.com/?utm_source=News%20Letter&utm_medium=email&utm_campaign=A%26B%20%2B%20C%3DD")
    }

    func testCheckingALinkWarnsOfCapitalsSpacesDuplicatesAndGaps() {
        let checked = UTM.inspect("https://shop.com/?utm_source=Instagram&utm_medium=social&UTM_Campaign=big+sale&utm_medium=paid#x")
        XCTAssertEqual(checked.params.map(\.key), ["utm_source", "utm_medium", "UTM_Campaign", "utm_medium"])
        XCTAssertEqual(checked.params[0].warnings, ["Capital letter"])
        XCTAssertEqual(checked.params[1].warnings, ["Duplicate"])
        XCTAssertEqual(checked.params[2].value, "big sale")
        XCTAssertEqual(checked.params[2].warnings, ["Key in capitals", "Space"])
        XCTAssertEqual(checked.missing, [])
        XCTAssertEqual(UTM.inspect("https://shop.com/?utm_source=x").missing, ["utm_medium", "utm_campaign"])
        XCTAssertEqual(UTM.inspect("https://shop.com/").missing, ["utm_source", "utm_medium", "utm_campaign"])
        XCTAssertEqual(UTM.inspect("").missing, [])
    }

    func testUTMTemplatesRoundTripAndReplaceByName() {
        let one = UTMTemplate(name: "Insta", fields: UTMFields(source: "instagram", medium: "social", campaign: "diwali"))
        let two = UTMTemplate(name: "Mail", fields: UTMFields(source: "newsletter", medium: "email", campaign: "nov", term: "shoes"))
        var list = UTM.saving(two, into: UTM.saving(one, into: []))
        XCTAssertEqual(UTM.templates(from: UTM.text(of: list)), list)
        list = UTM.saving(UTMTemplate(name: "Insta", fields: UTMFields(source: "ig", medium: "social", campaign: "x")), into: list)
        XCTAssertEqual(list.map(\.name), ["Insta", "Mail"])
        XCTAssertEqual(list[0].fields.source, "ig")
        XCTAssertEqual(UTM.templates(from: nil), [])
        XCTAssertEqual(UTM.templates(from: "garbage"), [])
    }

    func testQRCodeIsASquarePNGWithAMargin() throws {
        XCTAssertNil(QR.png(for: ""))
        let image = try XCTUnwrap(QR.cgImage(for: "https://shop.com/?utm_source=instagram", scale: 4))
        XCTAssertEqual(image.width, image.height)
        XCTAssertEqual(image.width % 4, 0)
        let png = try XCTUnwrap(QR.png(for: "https://shop.com/", scale: 4))
        XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
    }

    // MARK: Speed

    /// A trimmed PageSpeed Insights v5 answer: the parts the Speed tab reads.
    private let pageSpeedFixture = """
    {
      "loadingExperience": {
        "origin_fallback": true,
        "metrics": {
          "LARGEST_CONTENTFUL_PAINT_MS": {"percentile": 2600, "category": "AVERAGE"},
          "INTERACTION_TO_NEXT_PAINT": {"percentile": 180, "category": "FAST"},
          "CUMULATIVE_LAYOUT_SHIFT_SCORE": {"percentile": 31, "category": "SLOW"}
        }
      },
      "lighthouseResult": {
        "categories": {"performance": {"score": 0.62}},
        "audits": {
          "largest-contentful-paint": {"title": "Largest Contentful Paint", "score": 0.41, "displayValue": "4.1\\u00a0s"},
          "cumulative-layout-shift": {"title": "Cumulative Layout Shift", "score": 1, "displayValue": "0.02"},
          "total-blocking-time": {"title": "Total Blocking Time", "score": 0.7, "displayValue": "320\\u00a0ms"},
          "first-contentful-paint": {"title": "First Contentful Paint", "score": 0.95, "displayValue": "1.1\\u00a0s"},
          "speed-index": {"title": "Speed Index", "score": 0.8, "displayValue": "3.0\\u00a0s"},
          "render-blocking-resources": {"title": "Eliminate render-blocking resources", "score": 0.3,
                                        "details": {"type": "opportunity", "overallSavingsMs": 1240}},
          "uses-optimized-images": {"title": "Efficiently encode images", "score": 0.5,
                                    "details": {"type": "opportunity", "overallSavingsMs": 0, "overallSavingsBytes": 345000}},
          "lcp-discovery-insight": {"title": "LCP request discovery", "score": 0, "metricSavings": {"LCP": 600}},
          "unused-javascript": {"title": "Reduce unused JavaScript", "score": 0.5,
                                "details": {"type": "opportunity", "overallSavingsMs": 450}},
          "unminified-css": {"title": "Minify CSS", "score": 1, "details": {"overallSavingsMs": 900}},
          "font-display": {"title": "Font display", "score": 0.5, "metricSavings": {"FCP": 30}},
          "dom-size": {"title": "Avoid an excessive DOM size", "score": 0.5, "details": {"type": "table"}}
        }
      }
    }
    """

    func testPageSpeedAnswerIsReadIntoScoreMetricsAndOpportunities() throws {
        let report = try PageSpeed.parse(Data(pageSpeedFixture.utf8), status: 200, strategy: .mobile).get()
        XCTAssertEqual(report.score, 62)
        XCTAssertEqual(report.lab.map(\.id), PageSpeed.labAudits.map(\.id))
        XCTAssertEqual(report.lab.first?.value, "4.1 s", "the no-break space Lighthouse puts in is a plain one")
        XCTAssertEqual(report.lab.map(\.level), [.bad, .good, .warn, .good, .warn])

        XCTAssertEqual(report.field.map(\.value), ["2.6 s", "180 ms", "0.31"], "CrUX gives CLS × 100")
        XCTAssertEqual(report.field.map(\.level), [.warn, .good, .bad])
        XCTAssertTrue(report.fieldIsSite)

        XCTAssertEqual(report.opportunities.map(\.title), [
            "Eliminate render-blocking resources", "LCP request discovery", "Reduce unused JavaScript",
            "Font display", "Efficiently encode images",
        ], "most time saved first, then bytes; passing audits and ones without a saving left out; five at most")
        XCTAssertEqual(report.opportunities.first?.savings, "≈1.2 s")
        XCTAssertEqual(report.opportunities[4].savings, "≈345 KB")
    }

    func testPageSpeedWithoutFieldDataOrScore() throws {
        let json = #"{"loadingExperience": {"id": "x"}, "lighthouseResult": {"categories": {"performance": {}}, "audits": {}}}"#
        let report = try PageSpeed.parse(Data(json.utf8), status: 200, strategy: .desktop).get()
        XCTAssertNil(report.score)
        XCTAssertTrue(report.field.isEmpty)
        XCTAssertFalse(report.fieldIsSite)
        XCTAssertTrue(report.opportunities.isEmpty)
    }

    func testPageSpeedFailuresSayWhatToDo() {
        func failure(_ json: String, _ status: Int) -> PageSpeed.Failure? {
            if case .failure(let failure) = PageSpeed.parse(Data(json.utf8), status: status, strategy: .mobile) { return failure }
            return nil
        }
        XCTAssertEqual(failure(#"{"error": {"code": 429, "message": "Quota exceeded for quota metric 'Queries'", "status": "RESOURCE_EXHAUSTED"}}"#, 429), .quota)
        XCTAssertEqual(failure(#"{"error": {"code": 400, "message": "API key not valid. Please pass a valid API key.", "status": "INVALID_ARGUMENT"}}"#, 400), .badKey)
        XCTAssertEqual(failure(#"{"error": {"code": 500, "message": "Lighthouse returned error: FAILED_DOCUMENT_REQUEST. Lighthouse was unable to reliably load the page you requested."}}"#, 500),
                       .notPublic("FAILED_DOCUMENT_REQUEST"))
        XCTAssertEqual(failure(#"{"lighthouseResult": {"runtimeError": {"code": "DNS_FAILURE"}}}"#, 200), .notPublic("DNS_FAILURE"))
        XCTAssertEqual(failure("Bad gateway", 502), .other("HTTP 502"))
        XCTAssertTrue(PageSpeed.Failure.quota.message.contains("API key"))
    }

    func testPageSpeedAsksOnlyForPublicPages() throws {
        let page = URL(string: "https://shop.com/a?b=1&c=x+y")!
        let asked = try XCTUnwrap(PageSpeed.request(for: page, strategy: .desktop, key: nil))
        let items = URLComponents(url: asked, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(asked.host, "www.googleapis.com")
        XCTAssertEqual(items.first { $0.name == "url" }?.value, page.absoluteString, "the page's own query arrives whole")
        XCTAssertEqual(items.first { $0.name == "strategy" }?.value, "desktop")
        XCTAssertEqual(items.first { $0.name == "category" }?.value, "performance")
        XCTAssertNil(items.first { $0.name == "key" })
        let keyed = try XCTUnwrap(PageSpeed.request(for: page, strategy: .mobile, key: " abc "))
        XCTAssertTrue(keyed.absoluteString.hasSuffix("&key=abc"))

        for local in ["http://localhost:3000/", "http://192.168.1.4/", "http://10.0.0.2/", "http://172.20.0.1/", "http://127.0.0.1/",
                      "http://printer.local/", "http://intranet/", "file:///Users/a/index.html", "http://[::1]/", "http://app.test/"] {
            XCTAssertNil(PageSpeed.request(for: URL(string: local)!, strategy: .mobile, key: nil), local)
        }
        XCTAssertNotNil(PageSpeed.request(for: URL(string: "http://8.8.8.8/")!, strategy: .mobile, key: nil))
    }

    func testThisMacsTimings() {
        let timings = LocalTimings.build(from: ["load": 1834.0, "ready": 950.0, "firstByte": 120.0, "fcp": 0.0, "bytes": 2_400_000.0, "requests": 87])
        XCTAssertEqual(timings?.lines.map(\.title), ["Load time", "Page ready (DOMContentLoaded)", "First byte", "Transferred", "Requests"])
        XCTAssertEqual(timings?.lines.map(\.value), ["1.8 s", "950 ms", "120 ms", "2.4 MB", "87"])
        XCTAssertEqual(LocalTimings.build(from: ["ready": 400.0])?.lines.first?.value, "Still loading")
        XCTAssertNil(LocalTimings.build(from: [:]))
    }
}
