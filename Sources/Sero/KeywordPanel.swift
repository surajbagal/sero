import AppKit
import NaturalLanguage
import SwiftUI
import WebKit

// Sero 1.5: the Marketing panel's Keyword tab. The judging is in
// KeywordLogic.swift; here are the page's scripts (Sero's own world, run
// only when the tab is used or a button pressed: never on a page's
// mutations or a keystroke, see PERFORMANCE.md), Compare with Google's
// hidden pages and the cards. No Apple Intelligence here: every line it
// shows is Sero's own rules.
//
// Compare with Google is the one part that goes out: one Google search as
// the SERP tab makes it (gl, hl, uule, the place's coordinates), then each
// result loaded once in a hidden page with its own throwaway cookie jar, a
// few at a time, images and fonts not fetched, nothing kept, no history,
// no retries, and about 20 seconds for the lot. Only when pressed.

/// What the tab shows for the keyword before Compare.
struct KeywordAnalysis: Equatable {
    let query: KeywordQuery
    let checks: [KeywordCheck]
    let usage: KeywordUsage
    let secondary: [SecondaryKeyword]
    let places: Set<String>
    /// The paragraph least about the keyword, by its index in the page's.
    let weakest: Int?
    let weakestText: String
}

@MainActor
final class KeywordModel: ObservableObject {
    weak var marketing: MarketingModel?

    @Published var primary = ""
    @Published var secondary: [String] = []
    @Published var adding = ""
    @Published var addingOpen = false
    @Published private(set) var analysis: KeywordAnalysis?
    @Published private(set) var comparison: KeywordComparison?
    /// Compare with Google as it goes: "Searching…", "Reading 3 of 10…".
    @Published private(set) var progress: String?
    @Published private(set) var failure: String?
    @Published private(set) var reading = false
    @Published private(set) var showing = false
    /// The score last time this page was checked, from memory.
    @Published private(set) var remembered: Int?

    private var page: KeywordPage?
    private var body: [KWToken] = []
    private var address: URL?
    private var compareTask: Task<Void, Never>?
    private var hidden: HiddenPages?
    private weak var shownOn: WKWebView?

    var score: Int? {
        analysis.map { KeywordScore.score(checks: $0.checks, usage: $0.usage, comparison: comparison) }
    }

    var fixes: [String] {
        guard let analysis else { return [] }
        return KeywordScore.fixes(analysis.query, checks: analysis.checks, usage: analysis.usage, comparison: comparison,
                                  places: analysis.places)
    }

    var comparing: Bool { compareTask != nil }

    // MARK: the page

    /// Another page in front: what was found goes, and the keyword this
    /// space last used for the new page comes back.
    func pageChanged(to url: URL?) {
        hide()
        compareTask?.cancel()
        compareTask = nil
        hidden = nil
        progress = nil
        failure = nil
        page = nil
        body = []
        analysis = nil
        comparison = nil
        address = url
        if let url, let memory = memories[memoryKey(url)] {
            primary = memory.primary
            secondary = memory.secondary
            remembered = memory.score
        } else {
            remembered = nil
            if url != nil { primary = ""; secondary = [] }
        }
    }

    /// The tab is up: check the remembered keyword once.
    func use() {
        guard analysis == nil, !reading, !primary.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        Task { await analyse() }
    }

    func addSecondary() {
        let words = adding.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        adding = ""
        addingOpen = false
        guard !words.isEmpty, secondary.count < 3,
              !secondary.contains(where: { KeywordText.fold($0) == KeywordText.fold(words) }) else { return }
        secondary.append(words)
        if analysis != nil { Task { await analyse() } }
    }

    func removeSecondary(_ words: String) {
        secondary.removeAll { $0 == words }
        if analysis != nil { Task { await analyse() } }
    }

    /// Return in the field, or the tab opened with a keyword: the page read
    /// once (again only after it changes), and judged.
    func analyse() async {
        let phrase = primary.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !phrase.isEmpty, let marketing, let tab = marketing.frontTab, tab.isWeb, let web = tab.built else { return }
        if analysis?.query.phrase != phrase { comparison = nil }
        reading = true
        failure = nil
        defer { reading = false }
        if page == nil || address != tab.pageAddress {
            address = tab.pageAddress
            guard let value = await Self.run(KeywordScripts.facts, on: web, arguments: ["cap": 200_000]),
                  let facts = value as? [String: Any] else {
                failure = "This page couldn't be read."
                return
            }
            page = KeywordPage.from(facts)
        }
        guard let page else { return }
        let secondary = self.secondary
        let city = marketing.place.name
        let (analysis, tokens) = await Task.detached(priority: .userInitiated) { () -> (KeywordAnalysis, [KWToken]) in
            Self.judge(phrase, secondary: secondary, page: page, city: city)
        }.value
        guard address == tab.pageAddress else { return }
        body = tokens
        self.analysis = analysis
        if let comparison, comparison.myWords != tokens.count { self.comparison = nil }
        remembered = score
        remember()
        if showing { await show() }
    }

    nonisolated static func judge(_ phrase: String, secondary: [String], page: KeywordPage, city: String) -> (KeywordAnalysis, [KWToken]) {
        let query = KeywordQuery(phrase)
        let tokens = page.words
        let checks = KeywordPlacement.checks(query, page: page, body: tokens)
        let usage = KeywordUsage.measure(query, tokens: tokens)
        let others = secondary.map { SecondaryKeyword.measure($0, page: page, body: tokens) }
        let places = KeywordScore.places(query, text: page.title + "\n" + page.text, city: city)
        let embedding = NLEmbedding.sentenceEmbedding(for: .english)
        let folded = KeywordText.fold(phrase)
        let weakest = KeywordScore.weakest(page.paragraphs, query: query, similarity: embedding.map { vectors in
            { paragraph in 1 - vectors.distance(between: folded, and: KeywordText.fold(String(paragraph.prefix(400)))) / 2 }
        })
        let text = weakest.map { page.paragraphs[$0] } ?? ""
        let analysis = KeywordAnalysis(query: query, checks: checks, usage: usage, secondary: others, places: places, weakest: weakest,
                                       weakestText: text)
        return (analysis, tokens)
    }

    // MARK: Show on page

    func toggleShow() {
        if showing { hide() } else { Task { await show() } }
    }

    /// The keyword violet, its variants blue, and dashed "should appear
    /// here" marks on the H1 and the first paragraph when they lack it.
    func show() async {
        guard let analysis, let web = marketing?.frontTab?.built else { return }
        let exact = [KeywordText.fold(analysis.query.phrase)]
        let variants = Array(analysis.usage.found.prefix(40))
        let h1 = analysis.checks.first { $0.id == "h1" }
        let first = analysis.checks.first { $0.id == "first" }
        let h1Mark = h1?.state == .good || h1 == nil ? ""
            : "+ " + (h1!.missing.isEmpty ? analysis.query.phrase : h1!.missing.map { analysis.places.contains($0) ? $0.capitalized : $0 }.joined(separator: " "))
        let firstMark = first?.state == .good ? "" : "Keyword missing in first 100 words"
        showing = true
        shownOn = web
        _ = await Self.run(KeywordScripts.highlight, on: web, arguments: ["exact": exact, "variants": variants, "h1": h1Mark,
                                                                        "firstLabel": firstMark, "clear": false])
    }

    /// Everything Show on page added, taken off again: the tab closed, the
    /// panel put away, another page.
    func hide() {
        guard showing else { return }
        showing = false
        if let web = shownOn {
            web.callAsyncJavaScript(KeywordScripts.highlight, arguments: ["exact": [String](), "variants": [String](), "h1": "",
                                                                          "firstLabel": "", "clear": true], in: nil, in: Web.world) { _ in }
        }
        shownOn = nil
    }

    /// The weakest paragraph, scrolled to and outlined for a moment.
    func showWeakest() {
        guard let index = analysis?.weakest, let web = marketing?.frontTab?.built else { return }
        web.callAsyncJavaScript(KeywordScripts.paragraph, arguments: ["index": index], in: nil, in: Web.world) { _ in }
    }

    // MARK: Compare with Google

    func compare() {
        guard compareTask == nil, analysis != nil else { return }
        compareTask = Task { [weak self] in
            await self?.runCompare()
            self?.compareTask = nil
            self?.objectWillChange.send()
        }
    }

    func cancelCompare() {
        compareTask?.cancel()
        compareTask = nil
        hidden = nil
        progress = nil
    }

    /// The whole of Compare with Google, awaited (the bench waits on it).
    func runCompare() async {
        guard let marketing, let analysis, let page else { return }
        failure = nil
        let place = marketing.place
        let phrase = analysis.query.phrase
        let pages = HiddenPages()
        hidden = pages
        defer { progress = nil; if hidden === pages { hidden = nil } }
        await HiddenPages.prepare()

        // 1. One search, or the SERP tab's own results for the same words.
        var results: [SERPResult]
        if !marketing.results.isEmpty, KeywordText.fold(marketing.searchedFor) == KeywordText.fold(phrase) {
            results = marketing.results
        } else {
            progress = "Searching Google from \(place.name)…"
            switch await pages.search(phrase, in: place) {
            case .success(let found): results = found
            case .failure(let why): failure = why.message; return
            }
        }
        guard !Task.isCancelled else { return }
        results = Array(results.prefix(10))
        guard !results.isEmpty else {
            failure = "Google showed no ordinary results for \"\(phrase)\"."
            return
        }

        // 2. Each result once, three at a time, about 20 seconds in all.
        let mine = KeywordMemories.page(page.url)
        var rivals = results.map { result in
            RivalPage(position: result.position, url: result.url, title: result.title, page: nil,
                      mine: KeywordMemories.page(result.url) == mine)
        }
        if let index = rivals.firstIndex(where: \.mine) { rivals[index].page = page }
        let deadline = Date().addingTimeInterval(20)
        var done = 0
        let wanted = rivals.indices.filter { !rivals[$0].mine }
        progress = "Reading the top \(results.count): 0 of \(wanted.count)…"
        var queue = wanted[...]
        await withTaskGroup(of: (Int, KeywordPage?).self) { group in
            func next() {
                guard let index = queue.popFirst(), let url = URL(string: rivals[index].url) else { return }
                group.addTask { @MainActor in (index, await pages.read(url, until: deadline)) }
            }
            for _ in 0..<3 { next() }
            for await (index, read) in group {
                rivals[index].page = read
                done += 1
                progress = "Reading the top \(results.count): \(done) of \(wanted.count)…"
                if !Task.isCancelled { next() }
            }
        }
        guard !Task.isCancelled else { return }
        guard rivals.filter({ $0.page != nil && !$0.mine }).count >= 3 else {
            failure = "Only \(rivals.filter { $0.page != nil && !$0.mine }.count) of the top results could be read in time. Try again later."
            return
        }

        // 3. Topics, sections and intent, off the main thread.
        progress = "Comparing…"
        let body = self.body
        let query = analysis.query
        let built = await Task.detached(priority: .userInitiated) {
            let vectors = NLEmbedding.sentenceEmbedding(for: .english)
            return KeywordComparison.build(query, page: page, body: body, rivals: rivals, place: place.name) { a, b in
                if KeywordSections.overlap(a, b) { return true }
                guard let vectors else { return false }
                return vectors.distance(between: KeywordText.fold(a), and: KeywordText.fold(b)) <= 0.8
            }
        }.value
        guard !Task.isCancelled, self.analysis?.query == query else { return }
        comparison = built
        remembered = score
        remember()
    }

    // MARK: memory and report

    private var memories: [String: KeywordMemory] {
        KeywordMemories.decode(Store.settings.data(forKey: KeywordMemories.settingsKey))
    }

    private func memoryKey(_ url: URL) -> String {
        KeywordMemories.key(space: marketing?.frontBrowser.spaceID ?? Spaces.current, address: url.absoluteString)
    }

    private func remember() {
        guard let address, let analysis else { return }
        var all = memories
        all[memoryKey(address)] = KeywordMemory(primary: analysis.query.phrase, secondary: secondary, score: score, date: Date())
        if let data = KeywordMemories.encode(all) { Store.settings.set(data, forKey: KeywordMemories.settingsKey) }
    }

    func report() -> String {
        guard let analysis, let marketing else { return "" }
        return KeywordScore.report(analysis.query, secondary: analysis.secondary, host: marketing.pageHost, title: marketing.pageTitle,
                                   url: marketing.pageAddress, score: score ?? 0, fixes: fixes, checks: analysis.checks,
                                   usage: analysis.usage, comparison: comparison)
    }

    // MARK: running scripts

    /// A script in Sero's world, its answer or nil; never waits long.
    static func run(_ script: String, on web: WKWebView, arguments: [String: Any], timeout: TimeInterval = 8) async -> Any? {
        await withCheckedContinuation { (done: CheckedContinuation<Any?, Never>) in
            var finished = false
            let finish: (Any?) -> Void = { value in
                guard !finished else { return }
                finished = true
                done.resume(returning: value)
            }
            web.callAsyncJavaScript(script, arguments: arguments, in: nil, in: Web.world) { result in
                MainActor.assumeIsolated { finish(try? result.get()) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { MainActor.assumeIsolated { finish(nil) } }
        }
    }
}

// MARK: - hidden pages

/// Compare with Google's pages: never shown, each with the same throwaway
/// cookie jar for this one comparison, images, media and fonts not fetched.
@MainActor
final class HiddenPages: NSObject, WKNavigationDelegate {
    enum Failure: Error {
        case robot, nothing, failed
        var message: String {
            switch self {
            case .robot: return "Google wants to check you're not a robot. Search once from the SERP tab and answer it there, then Compare again."
            case .nothing: return "Google's results couldn't be read. Try again in a minute, or search from the SERP tab first."
            case .failed: return "Google didn't answer. Check the connection and try again."
            }
        }
    }

    private let store = WKWebsiteDataStore.nonPersistent()
    private var waiting: [ObjectIdentifier: CheckedContinuation<Bool, Never>] = [:]
    private var views = Set<WKWebView>()
    private static var light: WKContentRuleList?

    /// Images, media and fonts blocked: the words are what's read.
    static func prepare() async {
        guard light == nil else { return }
        let rules = #"[{"trigger":{"url-filter":".*","resource-type":["image","media","font"]},"action":{"type":"block"}}]"#
        light = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "sero-keyword-light",
                                                                                   encodedContentRuleList: rules)
    }

    deinit {
        let all = views
        DispatchQueue.main.async { MainActor.assumeIsolated { all.forEach { $0.stopLoading(); $0.navigationDelegate = nil } } }
    }

    private func make(script: String? = nil) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        config.applicationNameForUserAgent = Web.userAgentName
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        if let script {
            config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        if let light = Self.light { config.userContentController.add(light) }
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 900), configuration: config)
        web.navigationDelegate = self
        views.insert(web)
        return web
    }

    private func drop(_ web: WKWebView) {
        web.stopLoading()
        web.navigationDelegate = nil
        views.remove(web)
    }

    /// Loads `url`; true once it has finished, false on failure or timeout.
    private func load(_ web: WKWebView, _ url: URL, timeout: TimeInterval) async -> Bool {
        await withCheckedContinuation { done in
            waiting[ObjectIdentifier(web)] = done
            web.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout))
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.5, timeout)) { [weak self, weak web] in
                MainActor.assumeIsolated { if let web { self?.finish(web, false) } }
            }
        }
    }

    private func finish(_ web: WKWebView, _ ok: Bool) {
        waiting.removeValue(forKey: ObjectIdentifier(web))?.resume(returning: ok)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(webView, true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(webView, false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(webView, false)
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(webView, false) }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void) {
        // A page, not a download or a PDF.
        decisionHandler(navigationResponse.canShowMIMEType && (navigationResponse.response.mimeType ?? "text/html").contains("html") ? .allow : .cancel)
    }

    /// The search as the SERP tab makes it, read as the SERP tab reads it.
    func search(_ phrase: String, in place: SERPPlace) async -> Result<[SERPResult], Failure> {
        guard let url = SERP.url(for: phrase, in: place) else { return .failure(.failed) }
        let script = place.latitude.flatMap { lat in place.longitude.map { SERP.locationScript(latitude: lat, longitude: $0) } }
        let web = make(script: script)
        defer { drop(web) }
        let loaded = await load(web, url, timeout: 10)
        if web.url?.path.contains("/sorry/") == true { return .failure(.robot) }
        guard loaded || web.url != nil else { return .failure(.failed) }
        // With a place, Google may load once more after taking the
        // coordinates (SERP.locationScript): read until it holds still.
        var best: [SERPResult] = []
        var steady = 0
        for _ in 0..<6 {
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            if Task.isCancelled { return .failure(.failed) }
            if web.url?.path.contains("/sorry/") == true { return .failure(.robot) }
            let value = await KeywordModel.run(MarketingModel.serpScript, on: web, arguments: ["domain": ""], timeout: 4)
            let rows = (value as? [String: Any])?["results"] as? [[String: Any]] ?? []
            let found = rows.compactMap { row -> SERPResult? in
                guard let position = row["position"] as? Int, let url = row["url"] as? String else { return nil }
                return SERPResult(position: position, title: row["title"] as? String ?? "", url: url)
            }
            if !found.isEmpty, found.map(\.url) == best.map(\.url) { steady += 1 } else { steady = 0 }
            if !found.isEmpty { best = found }
            if best.count >= 5, steady >= 1 { break }
        }
        return best.isEmpty ? .failure(.nothing) : .success(best)
    }

    /// One result, loaded once and read; nil when it couldn't be in time.
    func read(_ url: URL, until deadline: Date) async -> KeywordPage? {
        let left = deadline.timeIntervalSinceNow
        guard left > 1.5 else { return nil }
        let web = make()
        defer { drop(web) }
        let loaded = await load(web, url, timeout: min(9, left - 1))
        guard loaded || web.url != nil else { return nil }
        // A moment for pages that draw their words with JavaScript.
        try? await Task.sleep(nanoseconds: loaded ? 700_000_000 : 0)
        let budget = max(1, min(4, deadline.timeIntervalSinceNow))
        guard let facts = await KeywordModel.run(KeywordScripts.facts, on: web, arguments: ["cap": 60_000], timeout: budget) as? [String: Any]
        else { return nil }
        let page = KeywordPage.from(facts)
        return page.text.count < 200 ? nil : page
    }
}

// MARK: - the scripts

enum KeywordScripts {
    /// The page's facts for the Keyword tab, in Sero's world. The
    /// paragraphs' elements are kept in this world's own global (the page
    /// can't see it) for Show; nothing is added to the page.
    static let facts = #"""
    const clean = t => (t || "").replace(/\s+/g, " ").trim();
    const text = e => clean(e.innerText || e.textContent);
    const meta = n => { const e = document.querySelector(`meta[name="${n}" i]`); return e ? (e.content || "") : ""; };
    const prop = n => { const e = document.querySelector(`meta[property="${n}" i]`); return e ? (e.content || "") : ""; };
    const root = document.querySelector("main, [role=main]") || document.querySelector("article") || document.body;
    if (!root) return { url: location.href };
    const away = e => !!e.closest("nav, header, footer, aside, [role=navigation], [role=banner], [role=contentinfo], [aria-hidden=true]");
    const kinds = "h1,h2,h3,h4,h5,h6,p,li,td,th,blockquote,dd,dt,figcaption";
    const blocks = [], paragraphs = [], refs = [];
    let size = 0;
    for (const e of root.querySelectorAll(kinds)) {
        if (e.tagName !== "H1" && away(e)) continue;
        if (e.parentElement && e.parentElement.closest(kinds)) continue;
        const t = text(e);
        if (!t) continue;
        blocks.push(t);
        size += t.length;
        if (/^(P|LI|BLOCKQUOTE|DD)$/.test(e.tagName)) { paragraphs.push(t); refs.push(e); }
        if (size > cap) break;
    }
    let body = blocks.join("\n");
    const all = text(root);
    // Pages that put their words in plain divs: the main part's text.
    if ((body.match(/\S+/g) || []).length < 0.5 * (all.match(/\S+/g) || []).length) body = all.slice(0, cap);
    globalThis.__seroKeyword = { paragraphs: refs };
    const host = location.hostname.replace(/^www\./, "");
    const anchors = [];
    for (const a of document.querySelectorAll("a[href]")) {
        let u; try { u = new URL(a.href); } catch (e) { continue; }
        const h = u.hostname.replace(/^www\./, "");
        if (!/^https?:$/.test(u.protocol) || !(h === host || h.endsWith("." + host))) continue;
        const label = text(a) || a.getAttribute("aria-label") || (a.querySelector("img[alt]") || {}).alt || "";
        if (label) anchors.push(label.slice(0, 160));
        if (anchors.length >= 600) break;
    }
    const images = [...document.images].filter(i => !(i.naturalWidth && i.naturalWidth <= 2) && !(i.width && i.width <= 2));
    const signals = [];
    if (document.querySelector('a[href^="tel:"]')) signals.push("tel");
    if (document.querySelector('address, [itemprop="address"]')) signals.push("address");
    if (document.querySelector('iframe[src*="google.com/maps"], iframe[src*="maps.google"], a[href*="google.com/maps"], a[href*="goo.gl/maps"], a[href*="maps.app.goo.gl"]')) signals.push("map");
    if ([...document.querySelectorAll("button, a, input[type=submit]")].slice(0, 800).some(b => /\b(add to (cart|bag|basket)|buy now)\b/i.test(b.innerText || b.value || ""))) signals.push("cart");
    if (document.querySelector('[rel~="author"], [itemprop="author"], [class*="byline" i]')) signals.push("byline");
    if (document.querySelector("time[datetime]") || prop("article:published_time")) signals.push("date");
    signals.push("prices:" + ((body.match(/(₹|\$|£|€|Rs\.?\s?)\s?\d/g) || []).length));
    return {
        url: location.href, title: document.title, description: meta("description"),
        h1: [...document.querySelectorAll("h1")].map(text).filter(Boolean).slice(0, 10),
        sub: [...document.querySelectorAll("h2, h3")].filter(h => !away(h)).map(text).filter(Boolean).slice(0, 200),
        text: body, paragraphs,
        images: images.length, alts: images.slice(0, 400).map(i => i.getAttribute("alt") || ""),
        anchors,
        jsonld: [...document.querySelectorAll('script[type="application/ld+json"]')].slice(0, 40).map(s => (s.textContent || "").slice(0, 100000)),
        signals, ogType: prop("og:type")
    };
    """#

    /// Show on page: the keyword's exact uses violet, its variants blue,
    /// dashed marks where it should be. `clear`: all of it off again. Run
    /// again, it starts over.
    static let highlight = #"""
    const S = "data-sero-keyword";
    for (const m of document.querySelectorAll("mark[" + S + "]")) {
        const p = m.parentNode; if (!p) continue;
        p.replaceChild(document.createTextNode(m.textContent), m); p.normalize();
    }
    document.querySelectorAll("span[" + S + "]").forEach(e => e.remove());
    if (clear) return 0;
    const esc = s => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&").replace(/\s+/g, "[^\\p{L}\\p{N}]{1,4}");
    const list = exact.map(p => [p, "k"]).concat(variants.map(p => [p, "v"])).filter(x => x[0]).sort((a, b) => b[0].length - a[0].length);
    const kind = new Map();
    for (const [p, k] of list) { const key = p.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " "); if (!kind.has(key)) kind.set(key, k); }
    const style = {
        k: "background:#e7e4ff;color:inherit;border-radius:3px;padding:0 2px;box-shadow:inset 0 -2px 0 #4a40ed",
        v: "background:#e8f1ff;color:inherit;border-radius:3px;padding:0 2px;box-shadow:inset 0 -2px 0 #3b82f6"
    };
    let marks = 0, first = null;
    if (list.length && document.body) {
        const re = new RegExp("(?<![\\p{L}\\p{N}])(" + list.map(x => esc(x[0])).join("|") + ")(?![\\p{L}\\p{N}])", "giu");
        const skip = /^(SCRIPT|STYLE|NOSCRIPT|TEXTAREA|INPUT|SELECT|OPTION|SVG|CODE|PRE|MARK|IFRAME)$/;
        const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
            acceptNode: n => {
                const p = n.parentElement;
                if (!p || skip.test(p.tagName) || p.isContentEditable) return NodeFilter.FILTER_REJECT;
                return NodeFilter.FILTER_ACCEPT;
            }
        });
        const nodes = [];
        while (walker.nextNode() && nodes.length < 20000) nodes.push(walker.currentNode);
        // Matched across a block's text nodes: "Homeopathy <span>Doctor</span>
        // in Lohegaon" is one heading. Accents off one character at a time,
        // so offsets stay the page's.
        const inline = /^(A|SPAN|B|STRONG|EM|I|U|SMALL|SUB|SUP|ABBR|CITE|Q|TIME|FONT|LABEL|MARK|S|DEL|INS|BDI|BDO)$/;
        const blockOf = n => { let e = n.parentElement; while (e && inline.test(e.tagName) && e.parentElement) e = e.parentElement; return e; };
        const fold = t => Array.from(t).map(c => c.length === 1 ? c.normalize("NFD")[0] : c).join("");
        const groups = [];
        for (const node of nodes) {
            const block = blockOf(node), last = groups[groups.length - 1];
            if (last && last.block === block) last.nodes.push(node); else groups.push({ block, nodes: [node] });
        }
        for (const group of groups) {
            if (marks >= 400) break;
            const starts = [];
            let joined = "";
            for (const n of group.nodes) { starts.push(joined.length); joined += n.nodeValue; }
            re.lastIndex = 0;
            const found = [...fold(joined).matchAll(re)];
            if (!found.length) continue;
            const pieces = group.nodes.map(() => []);
            for (const m of found) {
                if (marks >= 400) break;
                const key = m[0].toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ");
                const k = kind.get(key) || "v";
                const from = m.index, to = m.index + m[0].length;
                group.nodes.forEach((n, i) => {
                    const a = Math.max(from, starts[i]), b = Math.min(to, starts[i] + n.nodeValue.length);
                    if (a < b) pieces[i].push([a - starts[i], b - starts[i], k]);
                });
                marks++;
            }
            group.nodes.forEach((n, i) => {
                for (const [a, b, k] of pieces[i].reverse()) {
                    n.splitText(b);
                    const middle = n.splitText(a);
                    const mark = document.createElement("mark");
                    mark.setAttribute(S, "");
                    mark.style.cssText = style[k];
                    middle.parentNode.replaceChild(mark, middle);
                    mark.appendChild(middle);
                }
            });
        }
        first = document.querySelector("mark[" + S + "]");
    }
    const should = (host, label) => {
        if (!host || !label) return;
        const s = document.createElement("span");
        s.setAttribute(S, "");
        s.textContent = label;
        s.style.cssText = "display:inline-block;font:600 11px -apple-system,system-ui,sans-serif;color:#dc2626;border:1.5px dashed #dc2626;border-radius:6px;padding:1px 6px;margin-left:6px;vertical-align:middle;line-height:1.4;letter-spacing:0;text-transform:none;background:transparent";
        host.appendChild(s);
        if (!first) first = s;
    };
    should(document.querySelector("h1"), h1);
    const kept = (globalThis.__seroKeyword || {}).paragraphs || [];
    should(kept.find(p => p.isConnected && (p.innerText || "").trim().split(/\s+/).length >= 8) || kept[0], firstLabel);
    if (first) first.scrollIntoView({ block: "center", behavior: "smooth" });
    return marks;
    """#

    /// The weakest paragraph, brought into view and outlined for a moment.
    static let paragraph = #"""
    const p = ((globalThis.__seroKeyword || {}).paragraphs || [])[index];
    if (!p || !p.isConnected) return false;
    p.scrollIntoView({ block: "center", behavior: "smooth" });
    const was = [p.style.outline, p.style.outlineOffset];
    p.style.outline = "2px dashed #3b82f6"; p.style.outlineOffset = "4px";
    setTimeout(() => { p.style.outline = was[0]; p.style.outlineOffset = was[1]; }, 2600);
    return true;
    """#
}

// MARK: - the views

private let variantBlue = Color(red: 0.23, green: 0.51, blue: 0.96)

private extension KeywordCheck {
    var chipLevel: SEOCheck.Level { state == .info ? .info : level }
}

/// The hero's keyword: the field, the other keywords as chips, the ring.
struct KeywordEntry: View {
    @ObservedObject var model: KeywordModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .leading) {
                    if model.primary.isEmpty {
                        Text("Keyword, e.g. homeopathy doctor in pune").foregroundStyle(Palette.muted.opacity(0.75)).lineLimit(1)
                            .allowsHitTesting(false)
                    }
                    TextField("", text: $model.primary)
                        .textFieldStyle(.plain)
                        .foregroundStyle(Palette.ink)
                        .focused($focused)
                        .onSubmit { Task { await model.analyse() } }
                }
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.ground)
                    .shadow(color: .black.opacity(0.08), radius: 1.5, y: 1))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(focused ? Palette.accent : Palette.hairline, lineWidth: focused ? 1.5 : 1))
                HStack(spacing: 5) {
                    ForEach(model.secondary, id: \.self) { words in
                        Button { model.removeSecondary(words) } label: {
                            Text("+ \(words)  ×").font(.system(size: 11)).foregroundStyle(Palette.muted).lineLimit(1)
                                .padding(.horizontal, 9).padding(.vertical, 2)
                                .background(Palette.ground, in: Capsule())
                                .shadow(color: .black.opacity(0.05), radius: 1, y: 1)
                        }
                        .buttonStyle(.plain)
                        .help("Remove this keyword")
                    }
                    if model.secondary.count < 3 {
                        if model.addingOpen {
                            TextField("another keyword", text: $model.adding)
                                .textFieldStyle(.plain).font(.system(size: 11)).foregroundStyle(Palette.ink)
                                .frame(width: 130)
                                .padding(.horizontal, 9).padding(.vertical, 2)
                                .background(Palette.ground, in: Capsule())
                                .onSubmit { model.addSecondary() }
                        } else {
                            Button { model.addingOpen = true } label: {
                                Text("+ Add").font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.accent)
                                    .padding(.horizontal, 9).padding(.vertical, 2)
                                    .background(Palette.ground, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .help("Up to three more keywords, checked more briefly")
                        }
                    }
                }
            }
            ScoreRing(label: "Keyword", score: model.score ?? model.remembered,
                      placeholder: model.reading ? "…" : "–", dashed: model.score == nil && model.remembered == nil)
                .frame(width: 84)
                .help(model.comparison == nil ? "On-page only until you Compare with Google." : "Keyword score: placement, depth against the top 10, intent.")
        }
    }
}

struct KeywordPane: View {
    @ObservedObject var model: KeywordModel
    /// For the place Google is searched from, shared with the SERP tab.
    @ObservedObject var marketing: MarketingModel
    @State private var allChecks = false

    var body: some View {
        if let failure = model.failure, model.analysis == nil {
            Text(failure).font(MLook.body).foregroundStyle(Palette.muted)
        }
        if let analysis = model.analysis {
            FixesCard(model: model)
            checks(analysis)
            compare
            if let comparison = model.comparison { CompareCard(model: model, comparison: comparison) }
            Text(KeywordScore.note).font(MLook.small).foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .center)
        } else if model.reading {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Reading the page…").font(MLook.body).foregroundStyle(Palette.muted)
            }
        } else if model.failure == nil {
            MCard(title: "Check this page for a keyword") {
                VStack(alignment: .leading, spacing: 6) {
                    step(1, "Type the keyword this page should rank for, above.")
                    step(2, "Press Return: you get a score and the three things to fix first.")
                    step(3, "Compare with Google to see what the top 10 have that this page doesn't.")
                }
            }
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n)").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.accent)
                .frame(width: 18, height: 18).background(Palette.accent.opacity(0.12), in: Circle())
            Text(text).font(MLook.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// One row of the checklist.
    private struct Row: Identifiable {
        let id: String
        let title: String
        let chip: String
        let level: SEOCheck.Level
        var passes: Bool { level == .good || level == .info }
    }

    private func rows(_ analysis: KeywordAnalysis) -> [Row] {
        var rows = analysis.checks.map { Row(id: "c" + $0.id, title: $0.title, chip: $0.chip, level: $0.chipLevel) }
        let usage = analysis.usage
        rows.append(Row(id: "used", title: "Used: " + usage.line, chip: usage.count == 0 ? "Missing" : "Good", level: usage.count == 0 ? .bad : .good))
        let spreadOK = usage.spread >= 2 || usage.words < 300
        rows.append(Row(id: "spread", title: spreadOK ? "Spread through the page" : "Spread: all in one part of the page",
                        chip: spreadOK ? "Good" : usage.spread == 1 ? "Bunched" : "None", level: spreadOK ? .good : usage.spread == 1 ? .warn : .bad))
        rows.append(Row(id: "stuffing", title: "Not stuffed (no keyword repeated too often)",
                        chip: usage.stuffing == .none ? "Good" : usage.stuffing == .heavy ? "Heavy" : "Stuffed",
                        level: usage.stuffing == .none ? .good : usage.stuffing == .heavy ? .warn : .bad))
        rows += analysis.secondary.map { Row(id: "s" + $0.phrase, title: "\"\($0.phrase)\": \($0.line)", chip: $0.chip, level: $0.level) }
        return rows
    }

    private func checks(_ analysis: KeywordAnalysis) -> some View {
        let all = rows(analysis)
        let passing = all.filter(\.passes).count
        let shown = allChecks ? all : all.filter { !$0.passes }
        let level: SEOCheck.Level = passing == all.count ? .good : passing * 3 >= all.count * 2 ? .warn : .bad
        return MCard(title: "Checklist", accessory: AnyView(Chip("\(passing) of \(all.count) pass", level))) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { Hairline() }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(row.title).font(MLook.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        Chip(row.chip, row.level)
                    }
                    .padding(.vertical, 2)
                }
                if !shown.isEmpty { Hairline() }
                HStack(spacing: 12) {
                    if passing < all.count || allChecks {
                        TextAction(title: allChecks ? "Only what needs work" : "✓ \(passing) pass · Show all") { allChecks.toggle() }
                    } else {
                        Text("✓ Every check passes").font(MLook.small).foregroundStyle(Palette.safe)
                    }
                    Spacer(minLength: 6)
                    TextAction(title: model.showing ? "Hide on page" : "Show on page") { model.toggleShow() }
                        .help("Highlights the keyword on the page: exact in violet, variants in blue")
                }
                .padding(.top, 2)
                if analysis.weakest != nil {
                    WeakestRow(model: model, text: analysis.weakestText)
                }
            }
        }
    }

    /// Where Google is searched from: the SERP tab's list, or a place
    /// typed as Google names it, which wins over the list.
    private var location: some View {
        HStack(spacing: 8) {
            Text("📍 Search from").font(MLook.small).foregroundStyle(Palette.muted).fixedSize()
            Picker("", selection: $marketing.placeID) {
                ForEach(SERP.places) { place in
                    Text(place.canonical == nil ? place.name : "    " + place.name).tag(place.id)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(maxWidth: 150)
            .disabled(!marketing.customPlace.trimmingCharacters(in: .whitespaces).isEmpty)
            MField(text: $marketing.customPlace, placeholder: "or type: Lohegaon,Maharashtra,India")
        }
        .help("The same place as the SERP tab. A typed place, as Google names it, is used over the list.")
    }

    @ViewBuilder private var compare: some View {
        location.disabled(model.comparing)
        if let progress = model.progress {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(progress).font(MLook.body).foregroundStyle(Palette.muted)
                Spacer(minLength: 6)
                TextAction(title: "Cancel") { model.cancelCompare() }
            }
        } else if model.comparison == nil {
            VStack(spacing: 6) {
                AIButton(title: model.comparing ? "Comparing…" : "Compare with Google", primary: true, enabled: !model.comparing) { model.compare() }
                Text("Reads Google's top 10 for this keyword as searched from \(marketing.place.name), about 20 seconds, for the full score.")
                    .font(MLook.small).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
            }
        }
        if let failure = model.failure {
            AIFailure(message: failure)
        }
    }
}

private struct FixesCard: View {
    @ObservedObject var model: KeywordModel

    var body: some View {
        let fixes = model.fixes
        MCard(title: "Fix these first", outlined: true,
             accessory: AnyView(TextAction(title: "Copy report", done: "Copied") { model.marketing?.copy(model.report()) })) {
            if fixes.isEmpty {
                Text("Nothing to fix: the page is well optimised for this keyword.").font(MLook.body).foregroundStyle(Palette.muted)
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(fixes.enumerated()), id: \.offset) { index, fix in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(index + 1)").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.white)
                            .frame(width: 18, height: 18).background(Palette.accentRun, in: Circle())
                        Text(fix).font(MLook.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }
}

private struct WeakestRow: View {
    @ObservedObject var model: KeywordModel
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Weakest paragraph: \"\(String(text.prefix(48)))\(text.count > 48 ? "…" : "")\"")
                .font(MLook.small).foregroundStyle(Palette.muted).lineLimit(2)
            Spacer(minLength: 6)
            TextAction(title: "Show") { model.showWeakest() }
        }
        .padding(.top, 2)
    }
}

/// Compare with Google in one card: a line each, the details below.
private struct CompareCard: View {
    @ObservedObject var model: KeywordModel
    let comparison: KeywordComparison
    @State private var results = false

    var body: some View {
        let n = comparison.sites
        MCard(title: "Against Google's top \(comparison.rivals.count)",
             accessory: AnyView(HStack(spacing: 8) {
                 Text("📍 \(comparison.place)").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(variantBlue)
                     .padding(.horizontal, 7).padding(.vertical, 2).background(variantBlue.opacity(0.11), in: Capsule())
                 TextAction(title: "Again") { model.compare() }
             })) {
            VStack(alignment: .leading, spacing: 4) {
                line("Your position", comparison.myPosition.map { "#\($0)" } ?? "Not in top \(comparison.rivals.count)",
                     comparison.myPosition == nil ? .warn : .good)
                Hairline()
                line("Length: \(KeywordText.number(comparison.myWords)) words, their median \(KeywordText.number(comparison.medianWords))",
                     comparison.lengthVerdict.text, comparison.lengthVerdict.level)
                Hairline()
                let topics = comparison.missingTopics
                line("Topics most of them cover, you don't", topics.isEmpty ? "None" : "\(topics.count)", topics.isEmpty ? .good : topics.count <= 2 ? .warn : .bad)
                if !topics.isEmpty {
                    Flow(spacing: 5) {
                        ForEach(topics) { topic in
                            Text("\(topic.text)  \(topic.count)/\(n)").font(.system(size: 11.5)).foregroundStyle(Palette.danger)
                                .padding(.horizontal, 9).padding(.vertical, 3)
                                .background(Palette.danger.opacity(0.07), in: Capsule())
                        }
                    }
                    .padding(.bottom, 2)
                }
                Hairline()
                let sections = comparison.missingSections
                line("Sections they have, you don't", sections.isEmpty ? "None" : "\(sections.count)", sections.isEmpty ? .good : .warn)
                ForEach(sections) { section in
                    Text("• \(section.title) (\(section.count) of \(n))").font(MLook.small).foregroundStyle(Palette.ink)
                        .help(section.headings.prefix(6).joined(separator: "\n"))
                }
                if let intent = comparison.intent {
                    Hairline()
                    line("Search intent", intent.chip, intent.level)
                    Text(intent.line).font(MLook.small).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                Hairline()
                TextAction(title: results ? "Hide the results" : "See the results and their length") { results.toggle() }
                    .padding(.top, 2)
                if results { list }
            }
        }
    }

    private func line(_ title: String, _ chip: String, _ level: SEOCheck.Level) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(MLook.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            Chip(chip, level)
        }
        .padding(.vertical, 2)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            LengthBars(comparison: comparison).padding(.vertical, 6)
            ForEach(comparison.rivals) { rival in
                HStack(spacing: 8) {
                    Text("\(rival.position)").font(MLook.small.monospacedDigit()).foregroundStyle(Palette.muted).frame(width: 18, alignment: .leading)
                    Text(rival.mine ? "\(rival.host) (this page)" : rival.host)
                        .font(.system(size: 12, weight: rival.mine ? .semibold : .regular)).foregroundStyle(Palette.ink).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(rival.words.map { KeywordText.number($0) + " words" } ?? "not read")
                        .font(MLook.small.monospacedDigit()).foregroundStyle(Palette.muted)
                }
                .padding(.vertical, 3)
                .padding(.horizontal, rival.mine ? 6 : 0)
                .background(rival.mine ? Palette.accent.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                .help(rival.title + "\n" + rival.url)
            }
            Text("One normal search and one visit to each result, only when you press Compare.")
                .font(MLook.small).foregroundStyle(Palette.muted).padding(.top, 6)
        }
    }
}

private struct LengthBars: View {
    let comparison: KeywordComparison

    var body: some View {
        let bars: [(id: Int, words: Int, mine: Bool)] = comparison.rivals.compactMap { rival in
            (rival.mine ? comparison.myWords : rival.words).map { (rival.position, $0, rival.mine) }
        } + (comparison.myPosition == nil ? [(0, comparison.myWords, true)] : [])
        let top = max(1, bars.map(\.words).max() ?? 1)
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(bars, id: \.id) { bar in
                UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                    .fill(bar.mine ? AnyShapeStyle(Palette.accentRun) : AnyShapeStyle(Palette.accent.opacity(0.18)))
                    .frame(height: max(3, 64 * CGFloat(bar.words) / CGFloat(top)))
                    .help(bar.mine ? "This page: \(KeywordText.number(bar.words)) words" : "#\(bar.id): \(KeywordText.number(bar.words)) words")
            }
        }
        .frame(height: 64, alignment: .bottom)
    }
}

/// Chips that wrap onto as many lines as they need.
private struct Flow: Layout {
    var spacing: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? 360, subviews: subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(width: bounds.width, subviews: subviews)
        for row in rows {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [(items: [Int], y: CGFloat, height: CGFloat, width: CGFloat)] {
        var rows: [(items: [Int], y: CGFloat, height: CGFloat, width: CGFloat)] = []
        var items: [Int] = [], x: CGFloat = 0, y: CGFloat = 0, height: CGFloat = 0
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !items.isEmpty, x + size.width > width {
                rows.append((items, y, height, x - spacing))
                y += height + spacing
                items = []; x = 0; height = 0
            }
            items.append(index)
            x += size.width + spacing
            height = max(height, size.height)
        }
        if !items.isEmpty { rows.append((items, y, height, x - spacing)) }
        return rows
    }
}
