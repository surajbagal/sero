import AppKit
import CoreLocation
import SwiftUI
import WebKit

// Sero's marketing tools: View › Marketing… (⌥⇧⌘M), once Settings ›
// Browsing › Pages › Marketing tools is on. A small floating panel beside
// the window, for the tab in front:
//
// - SEO: the page's title, description, headings, canonical, robots,
//   hreflang, alt text, words, links, structured data and social tags,
//   read in Sero's own script world (Web.world), so the page can't see it.
// - Keyword (1.5): how well the page is optimised for a keyword typed in,
//   and, from its Compare with Google button only, against Google's top 10
//   from the chosen city (KeywordLogic.swift, KeywordPanel.swift).
// - Tags: which marketing tags the page has (GTM, GA4, Google Ads, Meta,
//   LinkedIn, TikTok and others) and the hits they send. Read in the page's
//   own world, where the tags live: its globals, the requests it has made
//   (resource timing), and, from the first look on, fetch, XHR and
//   sendBeacon as they go, kept in the page until it is left. Sero's ad
//   blocker stops most of these tags on purpose; the tab says so and can
//   turn the blocker off for that one site (the same switch as the site
//   card's), so a client's tags can be tested.
// - GEO: how ready the page is for AI search: which AI crawlers its
//   robots.txt lets in, llms.txt, how much text is there without
//   JavaScript, its structured data, answer-shaped content and who stands
//   behind it, scored as "readiness".
// - Speed: Google's PageSpeed Insights score, lab metrics, real visitors
//   Core Web Vitals and what to fix, asked only from its Check speed
//   button; and this Mac's own timings for the page, right away.
// - SERP: Google's results as someone in a chosen city would see them
//   (gl, hl, uule; pws=0), numbered on the page, your domain outlined,
//   saved as CSV.
// - UTM: campaign links built from saved templates, checked, and as a QR
//   code; a link's right-click menu opens it with that link.
// - Write (1.3, Apple Intelligence only): ad copy, posts, captions and
//   campaign names from the page, written on this Mac. The SEO and GEO tabs
//   get ✦ cards too (IntelligenceViews.swift).
//
// Nothing here sends anything anywhere unasked: the SERP tab opens a Google
// search in a tab, as typing it would, the GEO tab fetches robots.txt,
// llms.txt and the page's own HTML from the page's own site, and the Speed
// tab sends the page's address to Google only when Check speed is pressed.

@MainActor
final class MarketingModel: ObservableObject {
    static let shared = MarketingModel()

    enum Pane: String, CaseIterable, Identifiable {
        case seo = "SEO", geo = "GEO"
        /// Sero 1.5: one keyword on this page, and against Google's top 10.
        case keyword = "Keyword"
        case speed = "Speed", tags = "Tags", serp = "SERP", utm = "UTM"
        /// Sero 1.3: written by Apple Intelligence, only where it is on.
        case write = "Write"
        var id: String { rawValue }

        /// The tabs shown: Write only with Apple Intelligence and its switch on.
        @MainActor static var shown: [Pane] { allCases.filter { $0 != .write || Intelligence.on(.write) } }
    }

    /// The ✦ cards' work for the page in front (IntelligenceViews.swift).
    let ai = MarketingAI()
    /// The Keyword tab's work (KeywordPanel.swift).
    let keyword = KeywordModel()

    @Published var pane: Pane = .seo {
        didSet {
            // Show on page's marks go when the tab does.
            if oldValue == .keyword, pane != .keyword { keyword.hide() }
            refresh()
        }
    }
    @Published private(set) var pageTitle = ""
    @Published private(set) var pageHost = ""
    @Published private(set) var message: String?

    @Published private(set) var pageAddress = ""
    @Published private(set) var pageIcon: NSImage?

    @Published private(set) var checks: [SEOCheck] = []
    @Published private(set) var outline: [String] = []
    var seoScore: Int? { checks.isEmpty ? nil : MarketingScore.score(checks) }

    @Published private(set) var geo: GEOReport?
    @Published private(set) var geoReading = false

    /// Google's answers for the page in front, one for each strategy, and
    /// the strategy the ring and the tab show.
    @Published var speedStrategy: PageSpeed.Strategy = .mobile
    @Published private(set) var speed: [PageSpeed.Strategy: PageSpeed.Report] = [:]
    @Published private(set) var speedChecking: Set<PageSpeed.Strategy> = []
    @Published private(set) var speedFailure: [PageSpeed.Strategy: String] = [:]
    @Published private(set) var timings: LocalTimings?
    var speedScore: Int? { speed[speedStrategy]?.score }

    /// The UTM tab's link: its base address follows the page in front until
    /// one is typed or brought from a link's menu.
    @Published var utmBase = ""
    @Published var utmFollows = true
    @Published var utm = UTMFields()
    @Published var utmTidy = Store.settings.object(forKey: "marketing.utmTidy") as? Bool ?? true {
        didSet { Store.settings.set(utmTidy, forKey: "marketing.utmTidy") }
    }
    @Published private(set) var templates = UTM.templates(from: Store.settings.string(forKey: "marketing.utmTemplates"))
    @Published private(set) var templateName = ""
    @Published var checkLink = ""
    var utmLink: String? { UTM.link(base: utmBase, fields: utm, tidy: utmTidy) }

    @Published private(set) var found: [TagFound] = []
    @Published private(set) var hits: [TagHit] = []
    @Published private(set) var dataLayer = ""
    @Published private(set) var hasDataLayer = false
    @Published private(set) var blockerOn = false

    @Published var query = ""
    /// The place Google is searched from, kept for next time (SERP and
    /// Keyword share it).
    @Published var placeID = Store.settings.string(forKey: "marketing.placeID").flatMap { id in SERP.places.first { $0.id == id }?.id }
        ?? SERP.places[1].id {
        didSet { Store.settings.set(placeID, forKey: "marketing.placeID") }
    }
    @Published var domain = Store.settings.string(forKey: "marketing.domain") ?? "" {
        didSet { Store.settings.set(domain, forKey: "marketing.domain") }
    }
    /// A place typed in, as Google's geotargets name it ("Lohegaon,
    /// Maharashtra,India"), used over the list's when there is one.
    @Published var customPlace = Store.settings.string(forKey: "marketing.customPlace") ?? "" {
        didSet { Store.settings.set(customPlace, forKey: "marketing.customPlace") }
    }
    /// The search in a private tab: its own empty cookie jar, so no
    /// location Google keeps in your cookies, and nothing of your account.
    @Published var searchesPrivately = Store.settings.object(forKey: "marketing.private") as? Bool ?? true {
        didSet { Store.settings.set(searchesPrivately, forKey: "marketing.private") }
    }
    @Published private(set) var results: [SERPResult] = []
    @Published private(set) var searchedFor = ""

    weak var browser: Browser?
    private var timer: Timer?
    /// The location script for each tab a SERP check opened (Tab.arm asks).
    private static var placed: [Tab.ID: String] = [:]
    static func placeScript(for tab: Tab.ID) -> String? { placed[tab] }
    /// Where the last search was placed, and its tab, for the bench.
    private(set) var lastCoordinates: (Double, Double)?
    private(set) var lastTab: Tab.ID?
    private var opening: ((URL) -> Tab)?
    private var cleared = Set<String>()
    private var lastPage: URL?
    /// The pages SEO and GEO were last read for: the rings show both
    /// scores, so each is read once per page whatever tab is up, and again
    /// only while its own tab is.
    private var seoPage: URL?
    private var geoPage: URL?

    var place: SERPPlace {
        let picked = SERP.places.first { $0.id == placeID } ?? SERP.places[0]
        let typed = customPlace.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return picked }
        return SERPPlace(name: typed.components(separatedBy: ",").first ?? typed, country: picked.country,
                         language: picked.language, canonical: typed)
    }
    private var front: Browser { browser ?? Browsers.frontBrowser }
    private var tab: Tab? { pinnedTab ?? front.active }
    /// The bench's tab, read in place of the one in front.
    weak var pinnedTab: Tab?
    /// The tab the panel reads, for the ✦ cards.
    var frontTab: Tab? { tab }
    /// The window it belongs to, for the Keyword tab's client space.
    var frontBrowser: Browser { front }

    /// What the SEO tab found for a check ("title", "description"), not
    /// "Missing".
    func checkValue(_ id: String) -> String {
        guard let value = checks.first(where: { $0.id == id })?.value, value != "Missing" else { return "" }
        return value
    }

    /// Use in UTM, on a campaign name the Write tab suggested.
    func useCampaign(_ name: String) {
        utm.campaign = CampaignName.normalise(name)
        pane = .utm
    }

    /// The tab in front, read again for the pane showing. `force`: the
    /// refresh button's, SEO and GEO read again even for the same page.
    func refresh(force: Bool = false) {
        if ai.marketing == nil { ai.marketing = self }
        if keyword.marketing == nil { keyword.marketing = self }
        if pane == .write, !Intelligence.on(.write) { pane = .seo; return }
        guard let tab, tab.isWeb, let page = tab.built else {
            ai.reset()
            pageTitle = ""
            pageHost = ""
            pageAddress = ""
            pageIcon = nil
            message = pane == .utm ? nil : "Open a web page to check it."
            checks = []; outline = []; found = []; hits = []; dataLayer = ""; results = []; geo = nil
            speed = [:]; speedFailure = [:]; timings = nil
            seoPage = nil; geoPage = nil
            if lastPage != nil { lastPage = nil; keyword.pageChanged(to: nil) }
            return
        }
        let address = tab.pageAddress
        if address != lastPage {
            cleared = []
            lastPage = address
            ai.reset()
            keyword.pageChanged(to: address)
            checks = []; outline = []; geo = nil
            speed = [:]; speedFailure = [:]; timings = nil
        }
        if force { seoPage = nil; geoPage = nil }
        pageTitle = page.title ?? ""
        pageHost = address?.host ?? ""
        pageAddress = address?.absoluteString ?? ""
        pageIcon = tab.icon
        if utmFollows, let address { utmBase = address.absoluteString }
        message = nil
        blockerOn = Shield.shared.enabled && !Shield.shared.isPaused(on: address?.host)
        if pane == .seo || seoPage != address { seoPage = address; readSEO(page) }
        // GEO fetches three files and the page again: once per page, or
        // when the refresh button asks.
        if geoPage != address { geoPage = address; readGEO(page) }
        switch pane {
        case .tags: readTags(page)
        case .serp: if address?.host?.contains("google.") == true { markResults() }
        case .speed: readTimings(page)
        case .keyword: keyword.use()
        case .seo, .geo, .utm, .write: break
        }
    }

    /// While the panel is up: Tags again every two seconds, so hits show
    /// as they're sent; the other panes when the tab in front changes.
    func watch(_ on: Bool) {
        timer?.invalidate()
        timer = nil
        guard on else { keyword.hide(); return }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.pane == .tags || self.tab?.pageAddress != self.lastPage { self.refresh() }
            }
        }
    }

    // MARK: SEO

    private func readSEO(_ page: PageView) {
        page.callAsyncJavaScript(MarketingModel.seoScript, arguments: [:], in: nil, in: Web.world) { [weak self] result in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch result {
                case .success(let value):
                    let facts = value as? [String: Any] ?? [:]
                    self.checks = SEOReport.checks(from: facts)
                    self.outline = SEOReport.outline(from: facts)
                case .failure:
                    self.message = "This page couldn't be read."
                }
            }
        }
    }

    /// The SEO tab's lines in the order and sections it shows them.
    static let seoSections: [(name: String, ids: [String])] = [
        ("Basics", ["title", "description", "h1", "lang", "viewport"]),
        ("Indexing", ["robots", "canonical", "hreflang"]),
        ("Content", ["alt", "words", "links"]),
        ("Rich results and sharing", ["schema", "social"]),
    ]

    var seoGroups: [(name: String, checks: [SEOCheck])] {
        let known = Set(Self.seoSections.flatMap(\.ids))
        var groups = Self.seoSections.map { section in
            (name: section.name, checks: section.ids.compactMap { id in checks.first { $0.id == id } })
        }
        groups[groups.count - 1].checks += checks.filter { !known.contains($0.id) }
        return groups.filter { !$0.checks.isEmpty }
    }

    func copySEOReport() {
        copy(MarketingScore.report(kind: "SEO", score: seoScore, host: pageHost, title: pageTitle, url: pageAddress, sections: seoGroups))
    }

    // MARK: GEO

    private func readGEO(_ page: PageView) {
        geoReading = true
        page.callAsyncJavaScript(MarketingModel.geoScript, arguments: [:], in: nil, in: Web.world) { [weak self] result in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.geoReading = false
                switch result {
                case .success(let value):
                    self.geo = GEOReport.build(from: value as? [String: Any] ?? [:])
                case .failure:
                    if self.pane == .geo { self.message = "This page couldn't be read." }
                }
            }
        }
    }

    func copyGEOReport() {
        guard let geo else { return }
        var text = MarketingScore.report(kind: "GEO", score: geo.score, host: pageHost, title: pageTitle, url: pageAddress,
                                         sections: geo.sections.map { ($0.name, $0.checks) })
        let crawlers = geo.crawlers.map { "- \($0.crawler.name): \($0.access.rawValue)" }.joined(separator: "\n")
        text = text.replacingOccurrences(of: "\nAccess\n", with: "\nAccess\n" + crawlers + "\n")
        copy(text)
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: Speed

    /// This Mac's own numbers, from the page's Performance API: read in
    /// Sero's world, sent nowhere. Again with every refresh while the tab
    /// is up, so a page still loading catches up.
    private func readTimings(_ page: PageView) {
        page.callAsyncJavaScript(MarketingModel.timingScript, arguments: [:], in: nil, in: Web.world) { [weak self] result in
            MainActor.assumeIsolated {
                guard let self, case .success(let value) = result else { return }
                self.timings = LocalTimings.build(from: value as? [String: Any] ?? [:])
            }
        }
    }

    static let timingScript = """
    const nav = performance.getEntriesByType('navigation')[0];
    const resources = performance.getEntriesByType('resource');
    const paint = performance.getEntriesByName('first-contentful-paint')[0];
    let bytes = nav ? (nav.transferSize || 0) : 0;
    for (const r of resources) bytes += r.transferSize || 0;
    return {
      load: nav ? nav.loadEventEnd : 0,
      ready: nav ? nav.domContentLoadedEventEnd : 0,
      firstByte: nav ? nav.responseStart : 0,
      fcp: paint ? paint.startTime : 0,
      bytes: bytes,
      requests: resources.length + (nav ? 1 : 0)
    };
    """

    /// The Speed tab's button, and only it: Google PageSpeed Insights loads
    /// the page on its own machines (15–40 seconds), so the address goes to
    /// Google. Each strategy is checked on its own.
    func checkSpeed() {
        let strategy = speedStrategy
        guard let address = tab?.pageAddress, !speedChecking.contains(strategy) else { return }
        guard let request = PageSpeed.request(for: address, strategy: strategy, key: PageSpeedKey.key()) else {
            speedFailure[strategy] = PageSpeed.Failure.notPublic("").message
            return
        }
        speedChecking.insert(strategy)
        speedFailure[strategy] = nil
        Task { [weak self] in
            var asked = URLRequest(url: request, timeoutInterval: 90)
            asked.setValue("application/json", forHTTPHeaderField: "Accept")
            let outcome: Result<PageSpeed.Report, PageSpeed.Failure>
            do {
                let (data, response) = try await MarketingModel.speedSession.data(for: asked)
                outcome = PageSpeed.parse(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0, strategy: strategy)
            } catch {
                outcome = .failure(.other((error as? URLError)?.code == .timedOut ? "Google took too long. Try again."
                                          : "Sero couldn't reach Google (\(error.localizedDescription))."))
            }
            guard let self else { return }
            self.speedChecking.remove(strategy)
            // A different page by now: this answer isn't for it.
            guard self.tab?.pageAddress == address else { return }
            switch outcome {
            case .success(let report): self.speed[strategy] = report
            case .failure(let failure): self.speedFailure[strategy] = failure.message
            }
        }
    }

    /// Its own session, with no cookies or cache kept: Google learns the
    /// page's address and nothing of this Mac's browsing.
    private static let speedSession = URLSession(configuration: .ephemeral)

    // MARK: UTM

    /// A link's "Copy Link with UTM…": the UTM tab, with that link to build on.
    func openUTM(for link: URL) {
        utmFollows = false
        utmBase = link.absoluteString
        if pane != .utm { pane = .utm }
    }

    /// Back to the page in front as the base.
    func followPage() {
        utmFollows = true
        utmBase = pageAddress
    }

    func pick(template name: String) {
        templateName = name
        if let template = templates.first(where: { $0.name == name }) { utm = template.fields }
    }

    func saveTemplate(named name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        templates = UTM.saving(UTMTemplate(name: name, fields: utm), into: templates)
        templateName = name
        Store.settings.set(UTM.text(of: templates), forKey: "marketing.utmTemplates")
    }

    func deleteTemplate() {
        templates.removeAll { $0.name == templateName }
        templateName = ""
        Store.settings.set(UTM.text(of: templates), forKey: "marketing.utmTemplates")
    }

    /// A name to offer when saving: the values it holds.
    var suggestedTemplateName: String {
        [utm.source, utm.medium, utm.campaign].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    func saveQR() {
        guard let link = utmLink, let png = QR.png(for: link) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let campaign = UTM.tidy(utm.campaign)
        panel.nameFieldStringValue = "QR – \(campaign.isEmpty ? "link" : campaign).png"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            try png.write(to: file)
        } catch {
            message = "Couldn't save: \(error.localizedDescription)"
        }
    }

    // MARK: Tags

    private func readTags(_ page: PageView) {
        page.callAsyncJavaScript(MarketingModel.tagScript, arguments: [:], in: nil, in: .page) { [weak self] result in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard case .success(let value) = result, let facts = value as? [String: Any] else {
                    self.message = "This page couldn't be read."
                    return
                }
                self.found = TagHits.found(from: facts)
                var seen = Set<String>()
                let raw = facts["hits"] as? [[String: Any]] ?? []
                self.hits = raw.flatMap { TagHits.parse(url: $0["url"] as? String ?? "", body: $0["body"] as? String) }
                    .filter { !self.cleared.contains($0.id) && seen.insert($0.id).inserted }
                    .reversed()
                self.dataLayer = facts["dataLayer"] as? String ?? ""
                self.hasDataLayer = facts["hasDataLayer"] as? Bool ?? false
            }
        }
    }

    func clearHits() {
        cleared.formUnion(hits.map(\.id))
        hits = []
    }

    /// Sero's ad blocker off (or on again) for this site, as the site
    /// card's switch does, and the page loaded again so the tags can run.
    func allowTags(_ allow: Bool) {
        guard let host = tab?.pageAddress?.host else { return }
        Shield.shared.pause(host, allow)
        cleared = []
        front.reload()
        blockerOn = !allow && Shield.shared.enabled
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    // MARK: SERP

    /// `privately` nil: as the panel's switch says. The bench passes false,
    /// so the tab is one it can read.
    func searchGoogle(privately: Bool? = nil, opening: ((URL) -> Tab)? = nil) {
        self.opening = opening
        let privately = privately ?? searchesPrivately
        let place = self.place
        guard let url = SERP.url(for: query, in: place) else { return }
        searchedFor = query
        results = []
        message = nil
        if let latitude = place.latitude, let longitude = place.longitude {
            open(url, at: (latitude, longitude), privately: privately)
        } else if let typed = place.canonical, SERP.places.allSatisfy({ $0.canonical != typed }) {
            // A place typed in: its coordinates from the Mac's own geocoder.
            message = "Finding \(place.name)…"
            CLGeocoder().geocodeAddressString(typed.replacingOccurrences(of: ",", with: ", ")) { [weak self] marks, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let found = marks?.first?.location?.coordinate
                    self.message = found == nil ? "Couldn't find \(place.name) on the map; searching by name only." : nil
                    self.open(url, at: found.map { ($0.latitude, $0.longitude) }, privately: privately)
                }
            }
            return
        } else {
            open(url, at: nil, privately: privately)
        }
    }

    /// The search in its tab, private or not, with the place's coordinates
    /// handed to Google from the first page on.
    private func open(_ url: URL, at coordinates: (Double, Double)?, privately: Bool) {
        let script = coordinates.map { SERP.locationScript(latitude: $0.0, longitude: $0.1) }
        lastCoordinates = coordinates
        if let opening {
            // The bench's own tab: placed before its first page.
            let tab = opening(URL(string: "about:blank")!)
            if let script { MarketingModel.placed[tab.id] = script }
            tab.go(to: url)
            lastTab = tab.id
            self.opening = nil
            return
        }
        if privately {
            front.openShy(url) { tab in
                if let script { MarketingModel.placed[tab.id] = script }
            }
        } else {
            let tab = front.open(url, foreground: true)
            if let script {
                MarketingModel.placed[tab.id] = script
                tab.rearm()
                tab.reload()
            }
        }
        // The results page has to load before it can be numbered, and with a
        // place it loads once more after Google has its coordinates
        // (SERP.locationScript): numbered each time, the last one kept. A
        // "prove you're not a robot" page in between leaves the tab's address
        // changing after it, which numbers it then (see watch).
        for delay in [2.5, 5.0, 8.0, 12.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated { self?.markResults() }
            }
        }
    }

    func markResults() {
        guard let page = tab?.built, tab?.pageAddress?.host?.contains("google.") == true else {
            message = "Search Google first, or open a Google results page."
            return
        }
        page.callAsyncJavaScript(MarketingModel.serpScript, arguments: ["domain": domain], in: nil, in: Web.world) { [weak self] result in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard case .success(let value) = result else {
                    if case .failure(let error) = result {
                        self.message = "Couldn't number this page: \(error.localizedDescription)"
                    }
                    return
                }
                let answer = value as? [String: Any] ?? [:]
                let rows = answer["results"] as? [[String: Any]] ?? []
                self.results = rows.compactMap { row in
                    guard let position = row["position"] as? Int, let url = row["url"] as? String else { return nil }
                    return SERPResult(position: position, title: row["title"] as? String ?? "", url: url)
                }
                let address = self.tab?.pageAddress?.absoluteString ?? ""
                if address.contains("/sorry/") {
                    self.message = "Google wants to check you're not a robot. Answer it in the page; the results are numbered once they show."
                } else if self.results.isEmpty {
                    let headings = answer["headings"] as? Int ?? 0
                    let area = answer["area"] as? String ?? "?"
                    let skipped = answer["skipped"] as? [String: Int] ?? [:]
                    let why = [("ads", skipped["ad"] ?? 0), ("without a link", skipped["noLink"] ?? 0),
                               ("Google's own", skipped["google"] ?? 0), ("repeats", skipped["again"] ?? 0)]
                        .filter { $0.1 > 0 }.map { "\($0.1) \($0.0)" }.joined(separator: ", ")
                    self.message = "No ordinary results found on this page yet (\(headings) titles in \(area)\(why.isEmpty ? "" : ": " + why)). Scroll or wait for it to finish, then press Number This Page."
                } else {
                    self.message = nil
                }
                if self.searchedFor.isEmpty, let q = self.tab?.pageAddress.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) })?
                    .queryItems?.first(where: { $0.name == "q" })?.value {
                    self.searchedFor = q
                }
            }
        }
    }

    var yourPositions: [Int] {
        results.filter { SERP.matches($0.url, domain) }.map(\.position)
    }

    func exportCSV() {
        guard !results.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        let safe = searchedFor.isEmpty ? "results" : searchedFor.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "Google – \(safe) – \(place.name).csv"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        let text = CSV.results(results, query: searchedFor, place: place.name)
        do {
            try text.write(to: file, atomically: true, encoding: .utf8)
        } catch {
            message = "Couldn't save: \(error.localizedDescription)"
        }
    }

    // MARK: - page scripts

    /// The SEO facts, read in Sero's world.
    static let seoScript = #"""
    const meta = n => { const e = document.querySelector(`meta[name="${n}" i]`); return e ? (e.content || "") : ""; };
    const prop = n => { const e = document.querySelector(`meta[property="${n}" i]`); return e ? (e.content || "") : ""; };
    const words = e => (e.innerText || e.textContent || "").replace(/\s+/g, " ").trim();
    const headings = [...document.querySelectorAll("h1,h2,h3,h4,h5,h6")].slice(0, 300)
        .map(h => ({ level: +h.tagName[1], text: words(h).slice(0, 160) })).filter(h => h.text);
    const host = location.hostname.replace(/^www\./, "");
    let internal = 0, external = 0, nofollow = 0;
    for (const a of document.querySelectorAll("a[href]")) {
        let u; try { u = new URL(a.href); } catch (e) { continue; }
        if (!/^https?:$/.test(u.protocol)) continue;
        const h = u.hostname.replace(/^www\./, "");
        if (h === host || h.endsWith("." + host)) internal++; else external++;
        if (/nofollow|sponsored|ugc/i.test(a.rel || "")) nofollow++;
    }
    const images = [...document.images];
    const schema = []; let schemaErrors = 0;
    const types = v => {
        if (!v) return;
        if (Array.isArray(v)) return v.forEach(types);
        if (typeof v === "object") {
            if (v["@type"]) [].concat(v["@type"]).forEach(t => schema.push(String(t)));
            if (v["@graph"]) types(v["@graph"]);
        }
    };
    for (const s of document.querySelectorAll('script[type="application/ld+json"]')) {
        try { types(JSON.parse(s.textContent)); } catch (e) { schemaErrors++; }
    }
    const canonical = document.querySelector('link[rel="canonical"]');
    const text = document.body ? (document.body.innerText || "") : "";
    return {
        url: location.href, title: document.title, description: meta("description"), robots: meta("robots"),
        canonical: canonical ? (canonical.getAttribute("href") || "") : "", lang: document.documentElement.lang || "",
        viewport: meta("viewport"),
        hreflang: [...document.querySelectorAll('link[rel="alternate"][hreflang]')].map(l => l.hreflang),
        h1: headings.filter(h => h.level === 1).map(h => h.text), headings,
        images: images.length, imagesNoAlt: images.filter(i => !i.hasAttribute("alt")).length,
        words: (text.match(/\S+/g) || []).length,
        linksInternal: internal, linksExternal: external, linksNofollow: nofollow,
        schema: [...new Set(schema)], schemaErrors,
        ogTitle: prop("og:title"), ogImage: prop("og:image"), twitterCard: meta("twitter:card")
    };
    """#

    /// The GEO facts, read in Sero's world. robots.txt, llms.txt and the
    /// page's own HTML come from the page's own site, without cookies, as
    /// a crawler would fetch them; the raw HTML's text is counted with its
    /// scripts left out, as a crawler that runs no JavaScript reads it.
    static let geoScript = #"""
    const words = t => ((t || "").match(/\S+/g) || []).length;
    const text = e => (e.innerText || e.textContent || "").replace(/\s+/g, " ").trim();
    const meta = n => { const e = document.querySelector(`meta[name="${n}" i]`); return e ? (e.content || "") : ""; };
    const prop = n => { const e = document.querySelector(`meta[property="${n}" i]`); return e ? (e.content || "") : ""; };
    const get = async (path, limit) => {
        try {
            const r = await fetch(new URL(path, location.origin).href, { credentials: "omit", cache: "no-store", redirect: "follow" });
            const body = (await r.text()).slice(0, limit);
            return { status: r.status, type: r.headers.get("content-type") || "", body };
        } catch (e) { return { status: 0, type: "", body: "" }; }
    };
    const path = location.pathname + location.search;
    const [robots, llms, llmsFull, raw] = await Promise.all([
        get("/robots.txt", 500000), get("/llms.txt", 4000), get("/llms-full.txt", 4000), get(path, 5000000)
    ]);
    let rawWords = -1;
    if (raw.status >= 200 && raw.status < 400 && raw.body) {
        try {
            const doc = new DOMParser().parseFromString(raw.body, "text/html");
            doc.querySelectorAll("script, style, template").forEach(e => e.remove());
            rawWords = words(doc.body ? doc.body.textContent : "");
        } catch (e) {}
    }
    const root = document.querySelector("main, [role=main]") || document.querySelector("article") || document.body;
    const away = e => e.closest("nav, header, footer, aside");
    const firstH2 = root.querySelector("h2");
    const before = [...root.querySelectorAll("p")].filter(p => !away(p)
        && (!firstH2 || (p.compareDocumentPosition(firstH2) & Node.DOCUMENT_POSITION_FOLLOWING)));
    const links = [...document.querySelectorAll("a[href]")];
    return {
        path,
        robots, llms, llmsFull,
        rawWords, renderedWords: words(document.body ? document.body.innerText : ""),
        robotsMeta: meta("robots"),
        jsonld: [...document.querySelectorAll('script[type="application/ld+json"]')].slice(0, 40).map(s => s.textContent || ""),
        h1Count: document.querySelectorAll("h1").length,
        hasMain: !!document.querySelector("main, [role=main]"),
        hasArticle: !!document.querySelector("article"),
        subheadings: [...document.querySelectorAll("h2, h3")].map(text).filter(Boolean).slice(0, 200),
        faqHeading: [...document.querySelectorAll("h1, h2, h3, h4, summary, dt")].some(h => /\bfaqs?\b|frequently asked/i.test(text(h)))
            || !!document.querySelector('[id*="faq" i], [class*="faq" i]'),
        lists: [...root.querySelectorAll("ul, ol")].filter(l => !away(l) && l.querySelectorAll(":scope > li").length >= 2).length,
        tables: root.querySelectorAll("table").length,
        leadWords: before.map(p => words(text(p))).find(n => n >= 12) || 0,
        summaryBox: !!root.querySelector('[class*="summary" i], [id*="summary" i], [class*="tldr" i], [id*="tldr" i], [class*="takeaway" i], [id*="takeaway" i]'),
        metaAuthor: meta("author"),
        publishedMeta: prop("article:published_time"),
        modifiedMeta: prop("article:modified_time") || prop("og:updated_time"),
        byline: !!document.querySelector('[rel~="author"], [itemprop="author"], [class*="byline" i], [class*="author" i]'),
        aboutLink: links.some(a => /about/i.test(a.pathname || "") || /^about\b/i.test(text(a))),
        contactLink: links.some(a => /contact/i.test(a.pathname || "") || /^contact\b/i.test(text(a)))
    };
    """#

    /// The tags and their hits, read in the page's own world. The first
    /// call leaves a small recorder in the page (window.__seroTagHits) for
    /// fetch, XHR and sendBeacon; it goes when the page does.
    static let tagScript = #"""
    const T = {};
    const add = (v, id) => { (T[v] = T[v] || []); if (id !== undefined && id !== null && id !== "") T[v].push(String(id)); };
    let gtm = [];
    try { gtm = window.google_tag_manager ? Object.keys(window.google_tag_manager) : []; } catch (e) {}
    gtm.filter(k => /^GTM-/.test(k)).forEach(k => add("Google Tag Manager", k));
    gtm.filter(k => /^G-/.test(k)).forEach(k => add("Google Analytics 4", k));
    gtm.filter(k => /^AW-/.test(k)).forEach(k => add("Google Ads", k));
    for (const s of document.scripts) {
        if (!s.src) continue;
        let u; try { u = new URL(s.src); } catch (e) { continue; }
        const h = u.hostname, id = u.searchParams.get("id") || "";
        if (/googletagmanager\.com$/.test(h)) {
            if (/^GTM-/.test(id)) add("Google Tag Manager", id);
            else if (/^G-/.test(id)) add("Google Analytics 4", id);
            else if (/^AW-/.test(id)) add("Google Ads", id);
        }
        if (/connect\.facebook\.net$/.test(h)) add("Meta Pixel");
        if (/snap\.licdn\.com$/.test(h)) add("LinkedIn Insight");
        if (/analytics\.tiktok\.com$/.test(h)) add("TikTok Pixel", u.searchParams.get("sdkid"));
        if (/bat\.bing\.com$/.test(h)) add("Microsoft UET");
        if (/s\.pinimg\.com$/.test(h) && /\/ct\/|pinit/.test(u.pathname)) add("Pinterest Tag");
        if (/sc-static\.net$/.test(h)) add("Snap Pixel");
        if (/static\.ads-twitter\.com$/.test(h)) add("X Pixel");
        if (/static\.hotjar\.com$/.test(h)) add("Hotjar");
        if (/clarity\.ms$/.test(h)) add("Microsoft Clarity", /^\/tag\//.test(u.pathname) ? u.pathname.split("/").pop() : null);
    }
    try {
        if (window.fbq) {
            add("Meta Pixel");
            const st = typeof fbq.getState === "function" ? fbq.getState() : null;
            if (st && st.pixels) st.pixels.forEach(p => add("Meta Pixel", p.id));
        }
    } catch (e) {}
    try { if (window._linkedin_data_partner_ids) [].concat(window._linkedin_data_partner_ids).forEach(i => add("LinkedIn Insight", i)); } catch (e) {}
    try { if (window._linkedin_partner_id) add("LinkedIn Insight", window._linkedin_partner_id); } catch (e) {}
    try { if (window.ttq) { add("TikTok Pixel"); if (ttq._i) Object.keys(ttq._i).forEach(k => add("TikTok Pixel", k)); } } catch (e) {}
    if (window.uetq) add("Microsoft UET");
    if (window.pintrk) add("Pinterest Tag");
    if (window.snaptr) add("Snap Pixel");
    if (window.twq) add("X Pixel");
    try { if (window._hjSettings) add("Hotjar", window._hjSettings.hjid); } catch (e) {}
    if (window.clarity) add("Microsoft Clarity");

    if (!window.__seroTagHits) {
        const list = [];
        Object.defineProperty(window, "__seroTagHits", { value: list, enumerable: false });
        try { performance.setResourceTimingBufferSize(1000); } catch (e) {}
        const keep = (u, b) => {
            try {
                list.push({ url: new URL(String(u), location.href).href, body: typeof b === "string" ? b.slice(0, 20000) : "" });
                if (list.length > 500) list.shift();
            } catch (e) {}
        };
        const f = window.fetch;
        if (f) window.fetch = function (input, init) {
            try { keep(typeof input === "string" ? input : (input && input.url) || "", init && init.body); } catch (e) {}
            return f.apply(this, arguments);
        };
        if (navigator.sendBeacon) {
            const beacon = navigator.sendBeacon.bind(navigator);
            navigator.sendBeacon = function (u, d) { keep(u, d); return beacon(u, d); };
        }
        const open = XMLHttpRequest.prototype.open, send = XMLHttpRequest.prototype.send;
        XMLHttpRequest.prototype.open = function (m, u) { this.__seroURL = u; return open.apply(this, arguments); };
        XMLHttpRequest.prototype.send = function (b) { keep(this.__seroURL || "", b); return send.apply(this, arguments); };
    }
    const hits = performance.getEntriesByType("resource").map(e => ({ url: e.name, body: "" })).concat(window.__seroTagHits);
    let dataLayer = "";
    try {
        const held = new WeakSet();
        dataLayer = JSON.stringify((window.dataLayer || []).slice(-40), (k, v) => {
            if (typeof v === "function") return "ƒ";
            if (v && typeof v === "object") {
                if (typeof Node !== "undefined" && v instanceof Node) return "[element]";
                if (held.has(v)) return "[…]";
                held.add(v);
            }
            return v;
        }, 2);
    } catch (e) {}
    return { tags: T, hits, dataLayer, hasDataLayer: Array.isArray(window.dataLayer) };
    """#

    /// Google's organic results numbered in place, `domain`'s outlined;
    /// returned in order. Ads (#tads) are skipped. Run again, it starts over.
    static let serpScript = #"""
    const want = (domain || "").toLowerCase().trim().replace(/^https?:\/\//, "").replace(/^www\./, "").replace(/\/.*$/, "");
    document.querySelectorAll(".sero-pos").forEach(e => e.remove());
    document.querySelectorAll("[data-sero-hit]").forEach(e => { e.style.outline = ""; e.style.outlineOffset = ""; e.removeAttribute("data-sero-hit"); });
    const out = [], seen = new Set();
    const skipped = { ad: 0, noLink: 0, google: 0, again: 0 };
    const root = document.querySelector("#rso") || document.querySelector("#search") || document.querySelector("#center_col") || document.body;
    // A result's title: an <h3>, or, in Google's newer layouts, an element
    // marked as a level-3 heading, or the heading-like line inside a
    // result's link.
    const titles = new Set();
    const look = r => r.querySelectorAll('h3, [role="heading"][aria-level="3"], a[href] [role="heading"]').forEach(t => titles.add(t));
    look(root);
    const more = document.querySelector("#botstuff");
    if (more && root.id === "rso") look(more);
    const ordered = [...titles].filter(t => ![...titles].some(o => o !== t && o.contains(t)))
        .sort((a, b) => a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING ? -1 : 1);
    for (const h3 of ordered) {
        const box = h3.closest("[data-hveid], .MjjYud, .g") || h3.parentElement;
        const a = h3.closest("a[href]") || (box && box.querySelector("a[href]"));
        if (!a) { skipped.noLink++; continue; }
        if (a.closest("#tads, #tadsb, #bottomads, [data-text-ad], [aria-label='Ads'], [aria-label='Sponsored']")) { skipped.ad++; continue; }
        let u; try { u = new URL(a.href); } catch (e) { skipped.noLink++; continue; }
        if (/(^|\.)google\./.test(u.hostname)) {
            const inner = u.searchParams.get("url") || u.searchParams.get("q");
            let ok = false;
            if (inner) { try { const v = new URL(inner); if (/^https?:$/.test(v.protocol) && !/(^|\.)google\./.test(v.hostname)) { u = v; ok = true; } } catch (e) {} }
            // Google's newer pages link through /goto?url=<a code>: the site
            // shows only in the address line under the title, "https://www.
            // practo.com › Pune", read back into an address.
            if (!ok && /^\/(goto|url)$/.test(u.pathname)) {
                const holder = h3.closest(".MjjYud, [data-hveid]") || box;
                const cite = holder && holder.querySelector("cite");
                const shown = cite ? (cite.innerText || cite.textContent || "").trim() : "";
                const parts = shown.split("›").map(x => x.trim()).filter(Boolean);
                if (parts.length) {
                    const base = /^https?:\/\//.test(parts[0]) ? parts[0] : "https://" + parts[0];
                    try {
                        const v = new URL(base);
                        if (!/(^|\.)google\./.test(v.hostname)) {
                            v.pathname = "/" + parts.slice(1).map(x => x.replace(/\s+/g, "-").replace(/\.{3}|…/g, "")).filter(Boolean).join("/");
                            u = v; ok = true;
                        }
                    } catch (e) {}
                }
            }
            if (!ok) { skipped.google++; continue; }
        }
        if (!/^https?:$/.test(u.protocol) || seen.has(u.href)) { skipped.again++; continue; }
        seen.add(u.href);
        const title = (h3.innerText || h3.textContent || "").trim();
        if (!title) { skipped.noLink++; continue; }
        const position = out.length + 1;
        const badge = document.createElement("span");
        badge.className = "sero-pos";
        badge.textContent = String(position);
        badge.style.cssText = "display:inline-block;min-width:22px;margin-right:8px;padding:1px 6px;border-radius:10px;background:#4a40ed;color:#fff;font:600 12px -apple-system,system-ui,sans-serif;text-align:center;vertical-align:middle;line-height:18px";
        h3.prepend(badge);
        const host = u.hostname.replace(/^www\./, "");
        if (want && (host === want || host.endsWith("." + want))) {
            const mark = a.closest("[data-hveid]") || box || a.parentElement;
            mark.setAttribute("data-sero-hit", "");
            mark.style.outline = "2px solid #4a40ed";
            mark.style.outlineOffset = "4px";
        }
        out.push({ position, title, url: u.href });
    }
    return { results: out, headings: ordered.length, skipped, area: root.id ? "#" + root.id : root.tagName.toLowerCase() };
    """#
}

// MARK: - the panel

/// The optional PageSpeed Insights API key (Settings › Browsing › Pages ›
/// Marketing tools), for more checks than Google allows without one. In
/// the keychain, never the settings file, read only as a check goes out.
/// The data protection keychain when this copy is signed with Sero's
/// profile, as AIKeys keeps its keys; a copy without one (the free ad-hoc
/// download) keeps it in the login keychain instead. Unlike an AI
/// provider's key, this one costs nothing and can only ask Google for page
/// speed, so somewhere a little weaker beats not keeping it at all.
@MainActor
enum PageSpeedKey {
    private static let service = "com.surajbagal.sero.pagespeed"
    private static var rehearsal: String?

    private static func query(protected: Bool) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecUseDataProtectionKeychain as String: protected,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "pagespeedonline.googleapis.com"]
    }

    @discardableResult
    static func save(_ key: String) -> Bool {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return false }
        if Store.testing { rehearsal = key; return true }
        forget()
        for protected in [true, false] {
            var item = query(protected: protected)
            item[kSecValueData as String] = Data(key.utf8)
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            item[kSecAttrSynchronizable as String] = false
            item[kSecAttrLabel as String] = "Sero — PageSpeed Insights key"
            item[kSecAttrComment as String] = String(key.suffix(4))
            let status = SecItemAdd(item as CFDictionary, nil)
            if status == errSecSuccess { return true }
            if status != errSecMissingEntitlement { return false }
        }
        return false
    }

    private static func found(_ extra: [String: Any]) -> CFTypeRef? {
        for protected in [true, false] {
            var asked = query(protected: protected)
            extra.forEach { asked[$0.key] = $0.value }
            var out: CFTypeRef?
            if SecItemCopyMatching(asked as CFDictionary, &out) == errSecSuccess { return out }
        }
        return nil
    }

    static func key() -> String? {
        if Store.testing { return rehearsal }
        guard let data = found([kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]) as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// "••••1a2b", without reading the key itself.
    static func hint() -> String? {
        if Store.testing { return rehearsal.map { "••••" + $0.suffix(4) } }
        guard let attributes = found([kSecReturnAttributes as String: true]) as? [String: Any] else { return nil }
        return "••••" + (attributes[kSecAttrComment as String] as? String ?? "")
    }

    static func forget() {
        if Store.testing { rehearsal = nil; return }
        SecItemDelete(query(protected: true) as CFDictionary)
        SecItemDelete(query(protected: false) as CFDictionary)
    }
}

/// Settings' row for it: paste and Save, or the kept one's last four and
/// Remove.
struct PageSpeedKeyBox: View {
    @State private var pasted = ""
    @State private var hint = PageSpeedKey.hint()

    var body: some View {
        HStack(spacing: 6) {
            if let hint {
                Text(hint).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.muted)
                Pill("Remove") { PageSpeedKey.forget(); self.hint = PageSpeedKey.hint() }
            } else {
                SecureField("", text: $pasted, prompt: Text("Key").foregroundStyle(Palette.faint))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .frame(width: 130)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Palette.wash, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .onSubmit(save)
                Pill("Save", action: save)
            }
        }
    }

    private func save() {
        let key = pasted
        pasted = ""
        PageSpeedKey.save(key)
        hint = PageSpeedKey.hint()
    }
}

@MainActor
enum MarketingPanel {
    private static var panel: NSPanel?
    private static var closing: NSObjectProtocol?

    /// The chart button, View › Marketing… and ⌥⇧⌘M: open, or put away if
    /// it is up.
    static func toggle(for browser: Browser) {
        if let panel, panel.isVisible {
            panel.orderOut(nil)
            MarketingModel.shared.watch(false)
            return
        }
        show(for: browser)
    }

    /// "Copy Link with UTM…" in a page's menu: WebKit's Copy Link has put
    /// the link on the pasteboard (since `count`), and the UTM tab opens
    /// with it.
    static func utmFromCopiedLink(since count: Int, browser: Browser?, tries: Int = 20) {
        let board = NSPasteboard.general
        guard board.changeCount != count else {
            if tries > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    MainActor.assumeIsolated { utmFromCopiedLink(since: count, browser: browser, tries: tries - 1) }
                }
            }
            return
        }
        let text = board.string(forType: .URL) ?? board.string(forType: .string)
        guard let text, let link = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        MarketingModel.shared.openUTM(for: link)
        show(for: browser ?? Browsers.frontBrowser)
    }

    static func show(for browser: Browser) {
        let model = MarketingModel.shared
        model.browser = browser
        guard !Store.testing else { return }
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            model.refresh()
            model.watch(true)
            return
        }
        let host = NSHostingView(rootView: MarketingView(model: model))
        let made = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 470, height: 720),
                           styleMask: [.titled, .closable, .resizable, .utilityWindow],
                           backing: .buffered, defer: false)
        made.title = "Marketing"
        made.isFloatingPanel = true
        made.hidesOnDeactivate = true
        made.isReleasedWhenClosed = false
        made.contentView = host
        made.minSize = NSSize(width: 380, height: 460)
        if let window = browser.window {
            let frame = window.frame
            made.setFrameTopLeftPoint(NSPoint(x: max(frame.minX, frame.maxX - 490), y: frame.maxY - 60))
        } else {
            made.center()
        }
        closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: made, queue: .main) { _ in
            MainActor.assumeIsolated { MarketingModel.shared.watch(false) }
        }
        made.makeKeyAndOrderFront(nil)
        panel = made
        model.refresh()
        model.watch(true)
    }
}

// MARK: - the look
//
// As the approved mockup has it: the site and its scores on a soft aurora
// strip, pill tabs, and the content as rounded cards on the window's quiet
// ground, each line with a chip that says Good, Needs work or Problem.
// Every colour is a Palette pair, so it reads in a light window and a dark.

enum MLook {
    static func colour(_ level: SEOCheck.Level) -> Color {
        switch level {
        case .good: return Palette.safe
        case .warn: return Palette.unsafe
        case .bad: return Palette.danger
        case .info: return Palette.accent
        }
    }

    static func level(_ access: Robots.Access) -> SEOCheck.Level {
        switch access {
        case .allowed: return .good
        case .partly: return .warn
        case .blocked: return .bad
        }
    }

    /// Sero's aurora (SpaceGradient.aurora), faint, behind the header.
    static let aurora: LinearGradient = {
        let strengths = [0.16, 0.11, 0.16]
        let colours = SpaceGradient.aurora.colours.enumerated().map { index, hex in
            colour(hex: hex).opacity(strengths[min(index, strengths.count - 1)])
        }
        return LinearGradient(colors: colours, startPoint: .topLeading, endPoint: .bottomTrailing)
    }()

    private static func colour(hex: String) -> Color {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        let value = UInt32(digits, radix: 16) ?? 0x808080
        return Color(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }

    static let title = Font.system(size: 12.5, weight: .semibold)
    static let body = Font.system(size: 12)
    static let small = Font.system(size: 11)
    static let code = Font.system(size: 11, design: .monospaced)
}

struct Chip: View {
    let text: String
    let level: SEOCheck.Level

    init(_ text: String, _ level: SEOCheck.Level) {
        self.text = text
        self.level = level
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(MLook.colour(level))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(MLook.colour(level).opacity(0.14), in: Capsule())
            .fixedSize()
    }
}

struct MCard<Content: View>: View {
    var title: String? = nil
    var outlined = false
    var accessory: AnyView? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if title != nil || accessory != nil {
                HStack(alignment: .center) {
                    if let title { Text(title).font(MLook.title).foregroundStyle(Palette.ink) }
                    Spacer(minLength: 8)
                    accessory
                }
            }
            content
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.ground)
            .shadow(color: .black.opacity(0.06), radius: 1.5, y: 1))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(outlined ? Palette.accent.opacity(0.35) : Palette.hairline, lineWidth: outlined ? 1.5 : 1))
    }
}

/// A small action in Sero's violet, for a card's corner: Copy report, Save
/// as PNG…; says it is done for a moment after.
struct TextAction: View {
    let title: String
    var done: String? = nil
    let action: () -> Void
    @State private var shown = false

    var body: some View {
        Button {
            action()
            guard done != nil else { return }
            shown = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { shown = false }
        } label: {
            Text(shown ? (done ?? title) : title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.accent)
        }
        .buttonStyle(.plain)
    }
}

/// A copy button beside a value worth pasting: a tag's id, a canonical.
private struct CopyButton: View {
    let value: String
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(copied ? Palette.safe : Palette.muted)
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Copy")
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Palette.hairline).frame(height: 1) }
}

/// A check as a line: what, what was found, why it matters, and its chip.
private struct CheckRow: View {
    let check: SEOCheck
    var copyable = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(check.title).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.ink)
                if !check.value.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(check.value)
                            .font(MLook.body)
                            .foregroundStyle(Palette.ink.opacity(0.85))
                            .lineLimit(3)
                            .textSelection(.enabled)
                        if copyable { CopyButton(value: check.value) }
                    }
                }
                if !check.note.isEmpty {
                    Text(check.note).font(MLook.small).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 6)
            Chip(MarketingScore.label(check.level), check.level)
        }
        .padding(.vertical, 4)
    }
}

private struct CheckRows: View {
    let checks: [SEOCheck]
    var copyable: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(checks.enumerated()), id: \.element.id) { index, check in
                if index > 0 { Hairline() }
                CheckRow(check: check, copyable: copyable.contains(check.id) && check.value != "Missing")
            }
        }
    }
}

/// The top three problems, and the whole report to paste elsewhere.
private struct FixCard: View {
    let fixes: [SEOCheck]
    let copy: () -> Void

    var body: some View {
        MCard(title: "Fix these first", outlined: true,
             accessory: AnyView(TextAction(title: "Copy report", done: "Copied", action: copy))) {
            if fixes.isEmpty {
                Text("Nothing to fix: every check passes.").font(MLook.body).foregroundStyle(Palette.muted)
            }
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(fixes.enumerated()), id: \.element.id) { index, check in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(index + 1).").font(MLook.body.monospacedDigit()).foregroundStyle(MLook.colour(check.level))
                        Text(check.fix).font(MLook.body).foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

struct ScoreRing: View {
    let label: String
    let score: Int?
    /// What it says without a score: "…" while reading, "Check" for one
    /// not measured yet.
    var placeholder = "…"
    var dashed = false
    var action: (() -> Void)?

    var body: some View {
        Button { action?() } label: {
            VStack(spacing: 3) {
                ZStack {
                    Circle().stroke(Palette.hairline, lineWidth: 5)
                    if let score {
                        Circle()
                            .trim(from: 0, to: CGFloat(max(2, score)) / 100)
                            .stroke(MLook.colour(MarketingScore.band(score)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text("\(score)").font(.system(size: 15, weight: .bold).monospacedDigit()).foregroundStyle(Palette.ink)
                    } else {
                        if dashed {
                            Circle().stroke(Palette.faint, style: StrokeStyle(lineWidth: 5, dash: [3, 3]))
                        }
                        Text(placeholder).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Palette.muted)
                    }
                }
                .frame(width: 50, height: 50)
                .padding(2)
                Text(label).font(MLook.small).foregroundStyle(Palette.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.ground)
                .shadow(color: .black.opacity(0.06), radius: 1.5, y: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(Motion.settle, value: score)
    }
}

/// A labelled field in the panel's own style.
struct MField: View {
    var label = ""
    @Binding var text: String
    var placeholder = ""
    var mono = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if !label.isEmpty { Text(label).font(MLook.small).foregroundStyle(Palette.muted) }
            // The placeholder drawn by hand: a plain field's own takes the
            // ink set for its text, and read as a value already filled in.
            ZStack(alignment: .leading) {
                if text.isEmpty {
                    Text(placeholder).foregroundStyle(Palette.muted.opacity(0.75)).lineLimit(1).allowsHitTesting(false)
                }
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .foregroundStyle(Palette.ink)
            }
                .font(mono ? .system(size: 11.5, design: .monospaced) : .system(size: 12.5))
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.ground))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
        }
    }
}

private struct SwitchRow: View {
    let label: String
    @Binding var on: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text(label).font(MLook.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Switch(on: $on)
        }
    }
}

// MARK: - the panel's view

struct MarketingView: View {
    @ObservedObject var model: MarketingModel

    var body: some View {
        VStack(spacing: 0) {
            Hero(model: model, rings: model.pane != .serp && model.pane != .utm && model.pane != .write && model.pane != .keyword)
            Tabs(model: model)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let message = model.message {
                        Text(message).font(MLook.body).foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 2)
                    }
                    switch model.pane {
                    case .seo: SEOPane(model: model)
                    case .geo: GEOPane(model: model)
                    case .keyword: KeywordPane(model: model.keyword, marketing: model)
                    case .speed: SpeedPane(model: model)
                    case .tags: TagsPane(model: model)
                    case .serp: SERPPane(model: model)
                    case .utm: UTMPane(model: model)
                    case .write: WritePane(ai: model.ai, useCampaign: model.useCampaign)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Palette.frame)
        }
        .background(Palette.ground)
        .frame(minWidth: 380, minHeight: 460)
    }
}

private struct Hero: View {
    @ObservedObject var model: MarketingModel
    let rings: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.ground)
                        .shadow(color: .black.opacity(0.08), radius: 1.5, y: 1)
                    if let icon = model.pageIcon {
                        Image(nsImage: icon).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(width: 18, height: 18)
                    } else {
                        Text(initials).font(.system(size: 12, weight: .bold)).foregroundStyle(Palette.accent)
                    }
                }
                .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.pageHost.isEmpty ? "No page" : model.pageHost)
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                    if !model.pageTitle.isEmpty {
                        Text(model.pageTitle).font(.system(size: 11.5)).foregroundStyle(Palette.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                Button {
                    model.refresh(force: true)
                } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.muted)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Read the page in front again")
            }
            if model.pane == .keyword {
                KeywordEntry(model: model.keyword)
            }
            if rings {
                HStack(spacing: 10) {
                    ScoreRing(label: "SEO", score: model.seoScore, placeholder: model.pageHost.isEmpty ? "–" : "…") { model.pane = .seo }
                    ScoreRing(label: "GEO readiness", score: model.geo?.score, placeholder: model.pageHost.isEmpty ? "–" : "…") { model.pane = .geo }
                    let checking = model.speedChecking.contains(model.speedStrategy)
                    ScoreRing(label: "Speed · \(model.speedStrategy.title.lowercased())", score: model.speedScore,
                              placeholder: model.pageHost.isEmpty ? "–" : checking ? "…" : "Check",
                              dashed: model.speedScore == nil && !checking) { model.pane = .speed }
                        .help("Google PageSpeed Insights' performance score. The Speed tab checks it when you ask.")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, rings || model.pane == .keyword ? 16 : 12)
        .background(MLook.aurora)
    }

    /// Two letters of the site for a page without an icon: "SEJ" for
    /// searchenginejournal.com would need a dictionary; "SE" will do.
    private var initials: String {
        var host = model.pageHost
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return String(host.prefix(2)).uppercased()
    }
}

private struct Tabs: View {
    @ObservedObject var model: MarketingModel
    @Namespace private var segment

    var body: some View {
        // A segmented control: one grey track, equal segments, the chosen
        // one a white raised segment in the accent colour.
        HStack(spacing: 0) {
            ForEach(MarketingModel.Pane.shown) { pane in
                let on = model.pane == pane
                Button {
                    model.pane = pane
                } label: {
                    Text(pane.rawValue)
                        .font(.system(size: 11.5, weight: on ? .semibold : .medium))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(on ? Palette.accent : Palette.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.ground)
                                    .shadow(color: .black.opacity(0.12), radius: 1.5, y: 1)
                                    .matchedGeometryEffect(id: "segment", in: segment)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Palette.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Palette.ground)
        .overlay(alignment: .bottom) { Hairline() }
        .animation(Motion.quick, value: model.pane)
    }
}

// MARK: - SEO

private struct SEOPane: View {
    @ObservedObject var model: MarketingModel

    var body: some View {
        if model.checks.isEmpty {
            if model.message == nil {
                Text("Reading the page…").font(MLook.body).foregroundStyle(Palette.muted)
            }
        } else {
            FixCard(fixes: MarketingScore.fixFirst(model.checks), copy: model.copySEOReport)
            ForEach(model.seoGroups, id: \.name) { group in
                MCard(title: group.name) {
                    CheckRows(checks: group.checks, copyable: ["title", "description", "canonical"])
                }
                // Sero 1.3: better titles and descriptions, under their checks.
                if group.name == model.seoGroups.first?.name, Intelligence.on(.seo) {
                    SEOIdeasCard(ai: model.ai)
                }
            }
            if !model.outline.isEmpty {
                MCard {
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(model.outline.enumerated()), id: \.offset) { _, line in
                                Text(line).font(MLook.code).foregroundStyle(Palette.ink).lineLimit(1)
                            }
                        }
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6)
                    } label: {
                        Text("Headings (\(model.outline.count))").font(MLook.title).foregroundStyle(Palette.ink)
                    }
                }
            }
        }
    }
}

// MARK: - GEO

private struct GEOPane: View {
    @ObservedObject var model: MarketingModel

    var body: some View {
        if let geo = model.geo {
            FixCard(fixes: MarketingScore.fixFirst(geo.sections.flatMap(\.checks)), copy: model.copyGEOReport)
            // Sero 1.3: the summary and FAQ the readiness checks ask for.
            if Intelligence.on(.geo) {
                GEOOverviewCard(ai: model.ai)
                GEOFAQCard(ai: model.ai)
            }
            let allowed = geo.allowedCount
            let total = geo.crawlers.count
            MCard(title: "AI crawlers",
                 accessory: AnyView(Chip("\(allowed) of \(total) allowed",
                                         allowed == total ? .good : allowed * 2 >= total ? .warn : .bad))) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], alignment: .leading, spacing: 6) {
                    ForEach(geo.crawlers) { bot in
                        HStack(spacing: 4) {
                            Text(bot.crawler.name).font(MLook.body).foregroundStyle(Palette.ink)
                                .lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 2)
                            Chip(bot.access.rawValue, MLook.level(bot.access))
                        }
                    }
                }
                Text(geo.robotsNote + " Partly: allowed on this page but not on the whole site.")
                    .font(MLook.small).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(geo.sections) { section in
                MCard(title: section.name,
                     accessory: MarketingScore.score(section.checks).map { score in
                         AnyView(Text("\(score)/100 · weight \(section.weight)").font(MLook.small).foregroundStyle(Palette.muted))
                     }) {
                    CheckRows(checks: section.checks)
                }
            }
            Text("GEO readiness \(geo.score)/100: how well AI search tools can reach, understand, quote and trust this page. robots.txt, llms.txt and the page's HTML are fetched from the site itself.")
                .font(MLook.small).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
        } else if model.message == nil {
            Text(model.geoReading ? "Reading robots.txt, llms.txt and the page…" : "Reading the page…")
                .font(MLook.body).foregroundStyle(Palette.muted)
        }
    }
}

// MARK: - Speed

private struct SpeedPane: View {
    @ObservedObject var model: MarketingModel

    var body: some View {
        if !model.pageHost.isEmpty {
            let strategy = model.speedStrategy
            let checking = model.speedChecking.contains(strategy)
            let report = model.speed[strategy]
            MCard(title: "Google PageSpeed", outlined: report == nil,
                 accessory: AnyView(StrategySwitch(selection: $model.speedStrategy))) {
                if checking {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Google is loading the page on a \(strategy == .mobile ? "phone" : "desktop computer")… usually 15–40 seconds.")
                            .font(MLook.body).foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    HStack(alignment: .center, spacing: 10) {
                        Pill(report == nil ? "Check Speed" : "Check Again", filled: report == nil) { model.checkSpeed() }
                        if let score = report?.score {
                            Chip("\(score)/100 · \(MarketingScore.label(MarketingScore.band(score)))", MarketingScore.band(score))
                        }
                    }
                }
                if let failure = model.speedFailure[strategy] {
                    Text(failure).font(MLook.body).foregroundStyle(Palette.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Sends this page's address to Google PageSpeed Insights, which loads it from Google's own machines. Only public pages can be checked.")
                    .font(MLook.small).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let timings = model.timings {
                MCard(title: "This Mac's timings", accessory: AnyView(Chip("Local", .info))) {
                    MetricLines(lines: timings.lines.map { ($0.title, $0.value, nil) })
                    Text("Measured by Sero on this Mac, for this visit, so a warm cache and a fast connection show. Nothing is sent.")
                        .font(MLook.small).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let report {
                if !report.opportunities.isEmpty {
                    MCard(title: "Fix these first", outlined: true) {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(Array(report.opportunities.enumerated()), id: \.element.id) { index, item in
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text("\(index + 1).").font(MLook.body.monospacedDigit()).foregroundStyle(Palette.unsafe)
                                    Text(item.title).font(MLook.body).foregroundStyle(Palette.ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 6)
                                    Text(item.savings).font(MLook.small.monospacedDigit()).foregroundStyle(Palette.muted)
                                }
                            }
                        }
                    }
                }
                MCard(title: "Lab test (\(strategy.title.lowercased()))") {
                    MetricLines(lines: report.lab.map { ($0.title, $0.value, Chip(MarketingScore.label($0.level), $0.level)) })
                }
                MCard(title: "Real visitors (Core Web Vitals)") {
                    if report.field.isEmpty {
                        Text("Google hasn't enough Chrome visitors to this page or its site yet to show real-world numbers.")
                            .font(MLook.body).foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        MetricLines(lines: report.field.map { ($0.title, $0.value, Chip(PageSpeed.cruxLabel($0.level), $0.level)) })
                        Text((report.fieldIsSite ? "Not enough visits to this page alone, so these are for the whole site. " : "")
                             + "Chrome users over the last 28 days, the 75th percentile.")
                            .font(MLook.small).foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

/// Mobile or Desktop, as small capsules in a card's corner.
private struct StrategySwitch: View {
    @Binding var selection: PageSpeed.Strategy

    var body: some View {
        HStack(spacing: 2) {
            ForEach(PageSpeed.Strategy.allCases) { strategy in
                let on = selection == strategy
                Button { selection = strategy } label: {
                    Text(strategy.title)
                        .font(.system(size: 11, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? Color.white : Palette.muted)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(on ? AnyShapeStyle(Palette.accentRun) : AnyShapeStyle(Color.clear), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .overlay(Capsule().strokeBorder(Palette.hairline))
    }
}

/// Name, value and, when judged, a chip: one line each, with hairlines.
private struct MetricLines: View {
    let lines: [(title: String, value: String, chip: Chip?)]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                if index > 0 { Hairline() }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(line.title).font(MLook.body).foregroundStyle(Palette.ink)
                    Spacer(minLength: 6)
                    Text(line.value).font(.system(size: 12, weight: .medium).monospacedDigit()).foregroundStyle(Palette.ink)
                    if let chip = line.chip { chip }
                }
                .padding(.vertical, 2)
            }
        }
    }
}

// MARK: - Tags

private struct TagsPane: View {
    @ObservedObject var model: MarketingModel

    var body: some View {
        if !model.pageHost.isEmpty {
            MCard {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: model.blockerOn ? "shield.lefthalf.filled" : "shield.slash")
                        .font(.system(size: 14))
                        .foregroundStyle(model.blockerOn ? Palette.unsafe : Palette.muted)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(model.blockerOn
                             ? "Sero's ad blocker stops most marketing tags on \(model.pageHost). Allow them here to test this site's tags."
                             : "Tags are allowed on \(model.pageHost).")
                            .font(MLook.body).foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Pill(model.blockerOn ? "Allow Tags on This Site" : "Block Again", filled: model.blockerOn) {
                            model.allowTags(model.blockerOn)
                        }
                    }
                }
            }
        }

        MCard(title: "Installed", accessory: AnyView(Chip("\(model.found.count) found", model.found.isEmpty ? .warn : .good))) {
            if model.found.isEmpty {
                Text("No marketing tags found.").font(MLook.body).foregroundStyle(Palette.muted)
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(model.found.enumerated()), id: \.element.id) { index, tag in
                    if index > 0 { Hairline() }
                    HStack(alignment: .firstTextBaseline) {
                        Text(tag.vendor).font(MLook.body).foregroundStyle(Palette.ink)
                        Spacer(minLength: 8)
                        if tag.ids.isEmpty {
                            Chip("Present", .good)
                        } else {
                            VStack(alignment: .trailing, spacing: 2) {
                                ForEach(tag.ids, id: \.self) { id in
                                    HStack(spacing: 4) {
                                        Text(id).font(MLook.code).foregroundStyle(Palette.ink).textSelection(.enabled)
                                        CopyButton(value: id)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        }

        MCard(title: "Hits (\(model.hits.count))",
             accessory: model.hits.isEmpty ? nil : AnyView(TextAction(title: "Clear") { model.clearHits() })) {
            if model.hits.isEmpty {
                Text("Nothing sent yet. Click around the page; hits show here as they go.")
                    .font(MLook.body).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(model.hits.enumerated()), id: \.element.id) { index, hit in
                    if index > 0 { Hairline() }
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(hit.event).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.ink)
                            Spacer()
                            Text(hit.vendor).font(MLook.small).foregroundStyle(Palette.muted)
                        }
                        Text([hit.account, hit.detail].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(MLook.code)
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                    }
                    .padding(.vertical, 2)
                    .help(hit.url)
                    .contextMenu {
                        Button("Copy Request Address") { model.copy(hit.url) }
                    }
                }
            }
        }

        if model.hasDataLayer {
            MCard(accessory: AnyView(TextAction(title: "Copy", done: "Copied") { model.copy(model.dataLayer) })) {
                DisclosureGroup {
                    Text(model.dataLayer.isEmpty ? "[]" : model.dataLayer)
                        .font(MLook.code)
                        .foregroundStyle(Palette.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6)
                } label: {
                    Text("dataLayer").font(MLook.title).foregroundStyle(Palette.ink)
                }
            }
        }
    }
}

// MARK: - SERP

private struct SERPPane: View {
    @ObservedObject var model: MarketingModel

    var body: some View {
        MCard(title: "Google results from a place") {
            MField(label: "Search words", text: $model.query, placeholder: "homeopathy doctor near me")
                .onSubmit { model.searchGoogle() }
            VStack(alignment: .leading, spacing: 3) {
                Text("Searching from").font(MLook.small).foregroundStyle(Palette.muted)
                Picker("", selection: $model.placeID) {
                    ForEach(SERP.places) { place in
                        Text(place.canonical == nil ? place.name : "    " + place.name).tag(place.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
            MField(label: "Or a place as Google names it", text: $model.customPlace, placeholder: "Lohegaon,Maharashtra,India")
            MField(label: "Your domain, to outline (optional)", text: $model.domain, placeholder: "example.com")
            SwitchRow(label: "Search in a private tab (no location saved in your Google cookies)", on: $model.searchesPrivately)
            HStack(spacing: 8) {
                Pill("Search Google", filled: true) { model.searchGoogle() }
                    .fixedSize()
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.query.trimmingCharacters(in: .whitespaces).isEmpty)
                Pill("Number This Page") { model.markResults() }
                    .fixedSize()
                Spacer()
                Pill("Export CSV…") { model.exportCSV() }
                    .fixedSize()
                    .disabled(model.results.isEmpty)
            }
        }

        if !model.results.isEmpty {
            MCard(title: "Results", accessory: AnyView(Text(summary).font(MLook.small).foregroundStyle(Palette.muted).lineLimit(2)
                .multilineTextAlignment(.trailing))) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(model.results.enumerated()), id: \.element.id) { index, result in
                        if index > 0 { Hairline() }
                        let yours = SERP.matches(result.url, model.domain)
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(result.position)")
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(yours ? Color.white : Palette.ink)
                                .frame(minWidth: 22)
                                .padding(.vertical, 1)
                                .background(yours ? AnyShapeStyle(Palette.accentRun) : AnyShapeStyle(Palette.wash), in: Capsule())
                            VStack(alignment: .leading, spacing: 1) {
                                Text(result.title).font(MLook.body).foregroundStyle(Palette.ink).lineLimit(2)
                                Text(result.domain).font(MLook.small).foregroundStyle(yours ? Palette.accent : Palette.muted)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 3)
                        .contextMenu {
                            Button("Copy Address") { model.copy(result.url) }
                        }
                    }
                }
            }
        }

        Text("Keep the place out of the search words: Google uses a place you type (\"…in Lohegaon\") over the one picked here. It may still use your network's location.")
            .font(MLook.small).foregroundStyle(Palette.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }

    private var summary: String {
        let mine = model.yourPositions
        let count = "\(model.results.count) from \(model.place.name)"
        guard !model.domain.trimmingCharacters(in: .whitespaces).isEmpty else { return count }
        return mine.isEmpty ? count + " · \(model.domain) not on this page"
            : count + " · \(model.domain) at " + mine.map { "#\($0)" }.joined(separator: ", ")
    }
}

// MARK: - UTM

private struct UTMPane: View {
    @ObservedObject var model: MarketingModel
    @State private var naming = false
    @State private var name = ""

    private var base: Binding<String> {
        Binding(get: { model.utmBase }, set: { model.utmBase = $0; model.utmFollows = false })
    }

    var body: some View {
        MCard(title: "Build a link") {
            if !model.templates.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Template").font(MLook.small).foregroundStyle(Palette.muted)
                    HStack(spacing: 6) {
                        Picker("", selection: Binding(get: { model.templateName }, set: { model.pick(template: $0) })) {
                            Text("None").tag("")
                            ForEach(model.templates) { template in Text(template.name).tag(template.name) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        if !model.templateName.isEmpty {
                            Button { model.deleteTemplate() } label: {
                                Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(Palette.muted)
                                    .frame(width: 22, height: 22).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Delete this template")
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                MField(label: "Page", text: base, placeholder: "https://example.com/offer", mono: true)
                if !model.utmFollows, !model.pageAddress.isEmpty, model.utmBase != model.pageAddress {
                    TextAction(title: "Use the page in front") { model.followPage() }
                }
            }
            HStack(spacing: 8) {
                MField(label: "Source", text: $model.utm.source, placeholder: "instagram")
                MField(label: "Medium", text: $model.utm.medium, placeholder: "social")
            }
            MField(label: "Campaign", text: $model.utm.campaign, placeholder: "diwali-offer-2026")
            HStack(spacing: 8) {
                MField(label: "Content (optional)", text: $model.utm.content, placeholder: "story-1")
                MField(label: "Term (optional)", text: $model.utm.term, placeholder: "—")
            }
            SwitchRow(label: "Tidy: lowercase, spaces to dashes", on: $model.utmTidy)
            if let link = model.utmLink {
                Text(link)
                    .font(MLook.code)
                    .foregroundStyle(Palette.ink)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Palette.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                Text(model.utmBase.trimmingCharacters(in: .whitespaces).isEmpty
                     ? "Give the page the link goes to."
                     : "Fill in source, medium and campaign to make the link.")
                    .font(MLook.body).foregroundStyle(Palette.muted)
            }
            if naming {
                HStack(spacing: 8) {
                    MField(text: $name, placeholder: "Template name")
                        .onSubmit { save() }
                    Pill("Save", filled: true) { save() }
                        .fixedSize()
                    Pill("Cancel") { naming = false }
                        .fixedSize()
                }
            } else {
                HStack(spacing: 8) {
                    Pill("Copy link", filled: true) { if let link = model.utmLink { model.copy(link) } }
                        .fixedSize()
                        .disabled(model.utmLink == nil)
                    Pill("Save template") {
                        name = model.templateName.isEmpty ? model.suggestedTemplateName : model.templateName
                        naming = true
                    }
                    .fixedSize()
                    .disabled(model.suggestedTemplateName.isEmpty)
                    Spacer()
                }
            }
        }

        if let link = model.utmLink, let qr = QR.cgImage(for: link, scale: 4) {
            MCard {
                HStack(spacing: 12) {
                    Image(decorative: qr, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 84, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("QR code").font(MLook.title).foregroundStyle(Palette.ink)
                        Text("For posters, flyers and visiting cards").font(MLook.body).foregroundStyle(Palette.muted)
                        TextAction(title: "Save as PNG…") { model.saveQR() }
                    }
                }
            }
        }

        let checked = UTM.inspect(model.checkLink)
        let warnings = checked.params.reduce(0) { $0 + $1.warnings.count } + checked.missing.count
        MCard(title: "Check a link",
             accessory: model.checkLink.trimmingCharacters(in: .whitespaces).isEmpty ? nil
                : AnyView(Chip(warnings == 0 ? "Good" : "\(warnings) warning\(warnings == 1 ? "" : "s")", warnings == 0 ? .good : .warn))) {
            MField(text: $model.checkLink, placeholder: "Paste any link with utm_ parameters", mono: true)
            if let link = model.utmLink, model.checkLink != link {
                TextAction(title: "Check the link above") { model.checkLink = link }
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(checked.params) { param in
                    if param.index > 0 { Hairline() }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(param.key) = \(param.value.isEmpty ? "(empty)" : param.value)")
                            .font(MLook.code).foregroundStyle(Palette.ink)
                            .lineLimit(2).textSelection(.enabled)
                        Spacer(minLength: 4)
                        if param.warnings.isEmpty {
                            Chip("Good", .good)
                        } else {
                            HStack(spacing: 3) { ForEach(param.warnings, id: \.self) { Chip($0, .warn) } }
                        }
                    }
                    .padding(.vertical, 2)
                }
                ForEach(checked.missing, id: \.self) { key in
                    Hairline()
                    HStack {
                        Text(key).font(MLook.code).foregroundStyle(Palette.ink)
                        Spacer()
                        Chip("Missing", .bad)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func save() {
        model.saveTemplate(named: name)
        naming = false
    }
}
