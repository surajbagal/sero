import AppKit
import XCTest
@testable import Sero

/// Sero 1.3's Apple Intelligence features, with a fake model: the page
/// digest, length checks, FAQPage JSON-LD, campaign names, grounding, the
/// Write tab's sections, tab groups and the jobs that run the model.
@MainActor
final class IntelligenceTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var savedModel: IntelligenceModel!

    override func setUp() {
        super.setUp()
        savedModel = Intelligence.model
        Intelligence.faking = true
    }

    override func tearDown() {
        Intelligence.model = savedModel
        Intelligence.faking = false
        super.tearDown()
    }

    // MARK: digest

    private let clinic: [String: Any] = [
        "url": "https://clinic.example/",
        "title": "Dr Akshata's Homeopathy Clinic | Best Homeopathy Doctor in Lohegaon Pune India",
        "description": "Gentle homeopathy for skin, allergies and children in Lohegaon, Pune.",
        "headings": ["H1 Homeopathy clinic in Lohegaon", "H2 Treatments", "  "],
        "paragraphs": ["Dr Akshata treats skin, allergy and child health problems with gentle remedies.",
                       "Dr Akshata treats skin, allergy and child health problems with gentle remedies.",
                       "Book by phone or WhatsApp, Monday to Saturday."],
        "phones": ["+91 98765 43210", "+919876543210"],
        "addresses": ["Shop 4, Main Road, Lohegaon, Pune 411047"],
        "hours": ["Mon–Sat 10 am–1 pm, 5 pm–9 pm"],
        "jsonld": [#"{"@type":"FAQPage","mainEntity":[{"@type":"Question","name":"Where is the clinic?"}]}"#,
                   #"{"@context":"https://schema.org","@type":"MedicalClinic","name":"Dr Akshata's Clinic","telephone":"+91 98765 43210","address":{"@type":"PostalAddress","streetAddress":"Shop 4, Main Road","addressLocality":"Pune","postalCode":"411047"}}"#],
        "words": 1840,
    ]

    func testTheDigestKeepsWhatTheModelNeeds() {
        let digest = PageDigest.from(clinic)
        XCTAssertEqual(digest.headings, ["H1 Homeopathy clinic in Lohegaon", "H2 Treatments"])
        XCTAssertEqual(digest.paragraphs.count, 2, "a repeated paragraph once")
        XCTAssertEqual(digest.readMinutes, 8)
        XCTAssertTrue(digest.facts.contains("Name: Dr Akshata's Clinic"), "\(digest.facts)")
        XCTAssertFalse(digest.facts.contains { $0.contains("Where is the clinic") }, "a question isn't the name")
        XCTAssertTrue(digest.facts.contains("Phone: +91 98765 43210"))
        XCTAssertEqual(digest.facts.filter { $0.hasPrefix("Phone:") }.count, 1, "the same number written two ways once")
        XCTAssertTrue(digest.facts.contains("Address: Shop 4, Main Road, Pune, 411047"), "\(digest.facts)")
        XCTAssertTrue(digest.facts.contains("Hours: Mon–Sat 10 am–1 pm, 5 pm–9 pm"))

        let text = digest.text(budget: 2_000)
        XCTAssertTrue(text.hasPrefix("Address: https://clinic.example/\nTitle: Dr Akshata's"))
        XCTAssertTrue(text.contains("- H2 Treatments"))
        XCTAssertTrue(text.contains("Book by phone or WhatsApp"))
    }

    func testTheDigestIsCutToItsBudget() {
        var found = clinic
        found["paragraphs"] = (0..<200).map { "Paragraph \($0) says something long about homeopathy and its gentle remedies for families." }
        let digest = PageDigest.from(found)
        for budget in [60, 300, 900, 1_700] {
            let text = digest.text(budget: budget)
            XCTAssertLessThanOrEqual(PageDigest.tokens(text), budget, "budget \(budget)")
        }
        XCTAssertTrue(digest.text(budget: 300).contains("Title:"), "the title before any paragraph")
        XCTAssertFalse(digest.text(budget: 300).contains("Paragraph 199"))
        XCTAssertTrue(PageDigest().isEmpty)
    }

    // MARK: lengths

    func testLengthChecks() {
        let good = LengthCheck("Homeopathy Doctor in Lohegaon, Pune | Dr Akshata", .title)
        XCTAssertEqual(good.count, 48)
        XCTAssertTrue(good.fits)
        XCTAssertEqual(good.label, "48 characters ✓")
        XCTAssertEqual(LengthCheck(String(repeating: "a", count: 72), .title).label, "72 characters: too long")
        XCTAssertEqual(LengthCheck("Too short", .title).verdict, .short)
        XCTAssertTrue(LengthCheck(String(repeating: "d", count: 140), .description).fits)
        XCTAssertFalse(LengthCheck(String(repeating: "d", count: 159), .description).fits)
        XCTAssertEqual(LengthCheck("Homeopathy in Lohegaon", .headline).short, "22 ✓")
        XCTAssertEqual(LengthCheck(String(repeating: "h", count: 34), .headline).short, "34 ✗ 4 over")
        XCTAssertEqual(LengthRule.best([String(repeating: "a", count: 90), String(repeating: "b", count: 140),
                                         String(repeating: "c", count: 170), String(repeating: "d", count: 115)], .description).map(\.first),
                       ["b", "d", "c", "a"])
        XCTAssertTrue(LengthCheck(String(repeating: "x", count: 90), .adDescription).fits)
        XCTAssertFalse(LengthCheck(String(repeating: "x", count: 91), .adDescription).fits)
    }

    // MARK: FAQ schema

    func testFAQSchemaIsValidJSONLDBuiltFromThePairs() throws {
        let pairs = [QAPair(question: "Is homeopathy safe for children?", answer: "Yes. Dr Akshata treats children of all ages."),
                     QAPair(question: "What are the \"clinic\" timings?", answer: "Monday to Saturday, 10 am to 1 pm </script><b>")]
        let json = FAQSchema.json(pairs)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(root["@context"] as? String, "https://schema.org")
        XCTAssertEqual(root["@type"] as? String, "FAQPage")
        let entity = try XCTUnwrap(root["mainEntity"] as? [[String: Any]])
        XCTAssertEqual(entity.count, 2)
        XCTAssertEqual(entity[1]["@type"] as? String, "Question")
        XCTAssertEqual(entity[1]["name"] as? String, "What are the \"clinic\" timings?")
        let answer = try XCTUnwrap(entity[1]["acceptedAnswer"] as? [String: Any])
        XCTAssertEqual(answer["@type"] as? String, "Answer")
        XCTAssertEqual(answer["text"] as? String, "Monday to Saturday, 10 am to 1 pm </script><b>")

        let script = FAQSchema.script(pairs)
        XCTAssertTrue(script.hasPrefix("<script type=\"application/ld+json\">\n"))
        XCTAssertTrue(script.hasSuffix("\n</script>"))
        XCTAssertEqual(script.components(separatedBy: "</script>").count, 2, "an answer can't close the script")
        let inner = script.dropFirst("<script type=\"application/ld+json\">\n".count).dropLast("\n</script>".count)
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: Data(inner.utf8)), "still JSON with </ written <\\/")
        XCTAssertEqual(FAQSchema.text(pairs).components(separatedBy: "\n\n").count, 2)
    }

    func testOnlyAnswersThePageGivesAreKept() {
        let page = "Dr Akshata's clinic in Lohegaon, Pune is open Monday to Saturday, 10 am to 1 pm. Consultations by video call."
        XCTAssertTrue(Grounding.supported("The clinic is open Monday to Saturday, 10 am to 1 pm.", by: page))
        XCTAssertFalse(Grounding.supported("The clinic is open from 9 am.", by: page), "a time the page doesn't have")
        XCTAssertFalse(Grounding.supported("A consultation costs 500 rupees.", by: page))
        XCTAssertFalse(Grounding.supported("Insurance claims, emergency surgery and dental implants are offered.", by: page))
        XCTAssertTrue(Grounding.supported("Yes, by video call.", by: page))

        var digest = PageDigest()
        digest.title = "Clinic"
        digest.paragraphs = [page]
        let made: [(pair: QAPair, answered: Bool)] = [
            (QAPair(question: "When is it open?", answer: "Monday to Saturday, 10 am to 1 pm."), true),
            (QAPair(question: "How much is it?", answer: "Consultations cost 800 rupees."), true),
            (QAPair(question: "Is there parking?", answer: "The page doesn't say."), false),
            (QAPair(question: "When is it open?", answer: "Monday to Saturday."), true),
        ]
        XCTAssertEqual(MarketingAI.grounded(made, in: digest).map(\.question), ["When is it open?"])
    }

    // MARK: Write

    func testCampaignNamesAreLowercaseHyphens() {
        XCTAssertEqual(CampaignName.normalise("Diwali Offer – Pune 2026!"), "diwali-offer-pune-2026")
        XCTAssertEqual(CampaignName.normalise("  Été_Spécial  "), "ete-special")
        XCTAssertEqual(CampaignName.normalise("summer-sale"), "summer-sale")
        XCTAssertEqual(CampaignName.normalise("---"), "")
        let long = CampaignName.normalise(String(repeating: "homeopathy clinic ", count: 10))
        XCTAssertLessThanOrEqual(long.count, LengthRule.campaign.high)
        XCTAssertFalse(long.hasSuffix("-"))
    }

    func testWriteSections() {
        XCTAssertEqual(Intelligence.oneLine("**Superfast M5 chip**"), "Superfast M5 chip")
        let draft = WriteDraft(headlines: ["\"Homeopathy in Lohegaon\"", "- Gentle Care for Kids", ""],
                               descriptions: ["Safe, gentle homeopathy for skin, allergies and children."],
                               text: "Gentle care for the whole family.", hashtags: ["homeopathy", "#Pune", "pune clinic"],
                               names: ["Diwali Offer Pune", "diwali-offer-pune", "Spring Kids"])
        let ads = WriteFormat.ads.sections(of: draft)
        XCTAssertEqual(ads.map(\.title), ["Headlines (30 characters)", "Descriptions (90 characters)"])
        XCTAssertEqual(ads[0].lines, ["Homeopathy in Lohegaon", "Gentle Care for Kids"])
        XCTAssertEqual(ads[0].rule, .headline)
        let post = WriteFormat.instagram.sections(of: draft)
        XCTAssertEqual(post[0].lines, ["Gentle care for the whole family.\n\n#homeopathy #Pune #puneclinic"])
        XCTAssertEqual(WriteFormat.campaigns.sections(of: draft)[0].lines, ["diwali-offer-pune", "spring-kids"])
        let all = WriteFormat.copyAll(ads)
        XCTAssertEqual(all, "Headlines (30 characters)\nHomeopathy in Lohegaon\nGentle Care for Kids\n\nDescriptions (90 characters)\nSafe, gentle homeopathy for skin, allergies and children.")
    }

    // MARK: tab groups

    func testAGroupPlanIsMadeSafe() {
        let raw: [(name: String, tabs: [Int])] = [
            ("Client: Dr Akshata", [1, 2, 2, 99]),
            ("SEO research", [3, 4, 1]),
            ("seo research", [5, 6]),
            ("Shopping", [7]),
            ("  ", [5, 6]),
            ("docs", [0, 5, 6]),
        ]
        let plans = TabGrouping.plan(raw, count: 7)
        XCTAssertEqual(plans, [GroupPlan(name: "Client: Dr Akshata", members: [0, 1]),
                               GroupPlan(name: "SEO research", members: [2, 3]),
                               GroupPlan(name: "Docs", members: [4, 5])])
        XCTAssertEqual(TabGrouping.list([("Keyword Planner", "ads.google.com"), ("Home", "")]),
                       "1. Keyword Planner (ads.google.com)\n2. Home")
    }

    func testGroupMyTabsAppliesOnlyWhenAsked() {
        let (browser, tabs) = browserWith([
            ("Homeopathy Clinic Lohegaon", "https://clinic.example/"), ("Business Profile", "https://business.example/"),
            ("AI Mode guide", "https://sej.example/ai-mode"), ("Schema FAQ docs", "https://schema.example/faq"),
            ("MacBook Air M5", "https://shop.example/mba"),
        ])
        defer { browser.closeAll() }
        Intelligence.model = FakeModel(groups: [("Client: Dr Akshata", [1, 2]), ("SEO research", [3, 4])])
        XCTAssertEqual(browser.groupableTabs.count, 5)

        let model = TabGroupsModel()
        model.suggest(for: browser)
        until("suggested") { model.job.value != nil }
        XCTAssertTrue(browser.tabGroups.isEmpty, "nothing applied by itself")

        model.apply()
        XCTAssertEqual(browser.tabGroups.map(\.name), ["Client: Dr Akshata", "SEO research"])
        XCTAssertEqual(browser.group(of: tabs[0]), browser.tabGroups[0].id)
        XCTAssertEqual(browser.group(of: tabs[1]), browser.tabGroups[0].id)
        XCTAssertEqual(browser.group(of: tabs[3]), browser.tabGroups[1].id)
        XCTAssertNil(browser.group(of: tabs[4]))
        XCTAssertNil(browser.editingGroupID, "no name left open for typing")
        XCTAssertEqual(browser.groupableTabs.count, 1)

        let ignored = TabGroupsModel()
        ignored.suggest(for: browser)
        until("fails") { ignored.job.failure != nil }
        XCTAssertEqual(ignored.job.failure, IntelligenceError.fewTabs.message)
    }

    // MARK: running the model

    func testATooLongPageIsTriedShorter() async throws {
        var digest = PageDigest()
        digest.title = "Long page"
        digest.paragraphs = (0..<300).map { "Sentence number \($0) of a long page about nothing much at all." }
        let budgets = Budgets()
        let answer = try await Intelligence.ask(digest, budgets: [2_000, 500]) { text in
            await budgets.add(PageDigest.tokens(text))
            if PageDigest.tokens(text) > 600 { throw IntelligenceError.tooLong }
            return "fits"
        }
        XCTAssertEqual(answer, "fits")
        let seen = await budgets.seen
        XCTAssertEqual(seen.count, 2)
        XCTAssertLessThanOrEqual(seen[1], 500)

        do {
            _ = try await Intelligence.ask(digest, budgets: [800]) { _ -> String in throw IntelligenceError.tooLong }
            XCTFail("too long at every budget")
        } catch {
            XCTAssertEqual(error as? IntelligenceError, .tooLong)
        }
    }

    func testFailuresAreSaidPlainlyAndCancelStops() {
        let job = AIJob<String>()
        job.run { throw IntelligenceError.refused }
        until("failed") { job.failure != nil }
        XCTAssertEqual(job.failure, "Apple Intelligence won't write about this page.")
        XCTAssertEqual(IntelligenceError.unavailable(.downloading).message, "Apple Intelligence is still downloading. Try again in a few minutes.")
        XCTAssertEqual(IntelligenceError.message(for: URLError(.badURL)), IntelligenceError.failed.message)

        job.run {
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return "late"
        }
        XCTAssertTrue(job.working)
        job.cancel()
        spin(0.1)
        if case .idle = job.state {} else { XCTFail("cancel leaves it idle") }
    }

    func testFeaturesFollowTheirSwitchesAndAvailability() {
        let prefs = Shared.prefs
        let saved = prefs.intelligenceOff
        defer { prefs.intelligenceOff = saved }
        prefs.intelligenceOff = []
        XCTAssertTrue(Intelligence.on(.write, prefs))
        XCTAssertTrue(MarketingModel.Pane.shown.contains(.write))
        prefs.intelligenceOff = ["write"]
        XCTAssertFalse(Intelligence.on(.write, prefs))
        XCTAssertTrue(Intelligence.on(.seo, prefs))
        XCTAssertFalse(MarketingModel.Pane.shown.contains(.write))
        prefs.intelligenceOff = []
        Intelligence.faking = false
        if !Intelligence.available {
            XCTAssertFalse(Intelligence.on(.seo, prefs), "no Apple Intelligence: no ✦")
            XCTAssertFalse(MarketingModel.Pane.shown.contains(.write))
        }
        XCTAssertEqual(MarketingModel.Pane.allCases.last, .write, "after UTM")
    }

    // MARK: helpers

    private func browserWith(_ pages: [(String, String)]) -> (Browser, [Tab]) {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        var made: [Tab] = []
        for (title, address) in pages {
            browser.newTab()
            let tab = browser.active!
            tab.restore(url: URL(string: address)!, title: title)
            made.append(tab)
        }
        return (browser, made)
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func until(_ what: String, _ done: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(done(), what)
    }
}

private actor Budgets {
    var seen: [Int] = []
    func add(_ tokens: Int) { seen.append(tokens) }
}

/// The model, faked: each answer given up front.
private struct FakeModel: IntelligenceModel {
    var groups: [(name: String, tabs: [Int])] = []

    func titles(page: String, current: String, avoiding: [String]) async throws -> [String] { ["One", "Two", "Three"] }
    func descriptions(page: String, current: String, avoiding: [String]) async throws -> [String] { ["One", "Two", "Three"] }
    func overview(page: String) async throws -> PageOverview { PageOverview(summary: "A page.", suggested: "A page.") }
    func faq(page: String) async throws -> [(pair: QAPair, answered: Bool)] { [] }
    func write(_ format: WriteFormat, tone: WriteTone, page: String) async throws -> WriteDraft { WriteDraft() }
    func summary(page: String) async throws -> [String] { ["One.", "Two.", "Three."] }
    func answer(_ question: String, page: String) async throws -> PageAnswer { PageAnswer(text: "Yes.", quote: "Yes.", found: true) }
    func groups(list: String) async throws -> [(name: String, tabs: [Int])] { groups }
}
