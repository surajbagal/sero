import AppKit

// Is there a newer Sero? Asked of GitHub, where Sero's releases are.
//
// The updater (Updater.swift) fetches and swaps a signed build in, and needs
// a feed signed by a Developer ID team that Sero doesn't have yet
// (Updater.hasOwnFeed). Until then, this is what tells people: at launch and
// then once a day, one anonymous GET of the latest release on GitHub. A
// newer tag shows the quiet update notice (UpdateNotice, .released) with
// Download, which opens the release page in a tab, and the download is the
// person's own, the same as the first time.
//
// No cookies, no identifier, no version of this Mac in the request: GitHub
// sees an address asking for a public page, as any visitor would. Settings ›
// About › Check for new versions switches it off (README, Privacy).

/// Tags compared as versions: "v1.10.0" is newer than "1.9.2".
enum ReleaseVersion {
    /// "v1.2.0" → [1, 2, 0]; a pre-release part ("1.3.0-beta.1") is dropped,
    /// GitHub's latest never names one anyway. Nil for anything else.
    static func parts(_ tag: String) -> [Int]? {
        var text = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.first == "v" || text.first == "V" { text.removeFirst() }
        if let cut = text.firstIndex(where: { $0 == "-" || $0 == "+" }) { text = String(text[..<cut]) }
        let numbers = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !numbers.isEmpty, numbers.allSatisfy({ $0 != nil }) else { return nil }
        return numbers.compactMap { $0 }
    }

    /// `tag` names a later version than `current`; missing parts count as 0.
    static func isNewer(_ tag: String, than current: String) -> Bool {
        guard let new = parts(tag), let old = parts(current) else { return false }
        for index in 0..<max(new.count, old.count) {
            let a = index < new.count ? new[index] : 0
            let b = index < old.count ? old[index] : 0
            if a != b { return a > b }
        }
        return false
    }
}

@MainActor
final class ReleaseCheck: ObservableObject {
    static let shared = ReleaseCheck()

    struct Found: Equatable {
        /// "1.3.0", without the tag's v.
        let version: String
        let tag: String
        /// The release's page on GitHub, where its DMG is.
        let page: URL
    }

    nonisolated static let latest = URL(string: "https://api.github.com/repos/surajbagal/sero/releases/latest")!
    nonisolated static let releases = URL(string: "https://github.com/surajbagal/sero/releases")!
    /// Settings › About › Check for new versions. On unless switched off.
    nonisolated static let key = "update.github"
    private static let lastKey = "update.github.checked"
    private static let hiddenKey = "update.github.hidden"

    @Published private(set) var newer: Found?
    @Published private(set) var checking = false
    @Published private(set) var lastChecked = Store.settings.object(forKey: lastKey) as? Date
    /// The tag whose notice was put away (× or Hide): hidden until a later one.
    @Published var hiddenTag = Store.settings.string(forKey: hiddenKey) ?? "" {
        didSet { Store.settings.set(hiddenTag, forKey: Self.hiddenKey) }
    }

    var on: Bool { Store.settings.object(forKey: Self.key) as? Bool ?? true }

    private var clock: Timer?
    private var say: ((String) -> Void)?

    /// At launch, then whenever a day has gone by: the clock looks every
    /// hour, so a Mac that slept through the day still asks soon after.
    func start(say: @escaping (String) -> Void) {
        self.say = say
        guard clock == nil else { return }
        clock = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
        clock?.tolerance = 60 * 5
        check { _ in }
    }

    private func checkIfDue() {
        let last = lastChecked ?? .distantPast
        guard Date().timeIntervalSince(last) > 60 * 60 * 23 else { return }
        check { _ in }
    }

    /// Sero › Check for Updates…: asked even with the daily check off,
    /// since the person asked; the answer goes in the line at the window's
    /// foot.
    func checkByHand() {
        guard !checking else { return }
        say?("Checking for updates…")
        check(byHand: true) { [weak self] outcome in
            switch outcome {
            case .some(.some(let found)): self?.say?("Sero \(found.version) is out — Download is at the foot of the column")
            case .some(.none): self?.say?("Sero is up to date")
            case .none: self?.say?("Sero couldn't reach GitHub to check for updates")
            }
        }
    }

    /// `done` gets nil when GitHub couldn't be read, .some(nil) when this is
    /// the latest, and the newer release otherwise.
    func check(byHand: Bool = false, then done: @escaping (Found??) -> Void) {
        // Test runs never go out; the bench sets what was found instead.
        guard !Store.testing, byHand || on, !checking else { done(nil); return }
        checking = true
        Task { [weak self] in
            let found = await Self.fetch()
            guard let self else { return }
            checking = false
            guard let found else { done(nil); return }
            lastChecked = Date()
            Store.settings.set(lastChecked, forKey: Self.lastKey)
            let isNewer = ReleaseVersion.isNewer(found.tag, than: Updater.version)
            newer = isNewer ? found : nil
            if byHand, isNewer { hiddenTag = "" }
            done(isNewer ? .some(found) : .some(nil))
        }
    }

    /// The notice's Download: the release's page, in a tab.
    func download() {
        let page = newer?.page ?? Self.releases
        let browser = Browsers.frontBrowser
        _ = browser.open(page, foreground: true)
        browser.window?.makeKeyAndOrderFront(nil)
    }

    func setForTest(_ found: Found?) { newer = found }

    /// Its own session, with nothing kept: no cookies, no cache.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }()

    private static func fetch() async -> Found? {
        var request = URLRequest(url: latest)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        // GitHub refuses a request without one; the app's name only.
        request.setValue("Sero", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return parse(data)
    }

    /// GitHub's answer: the tag and its page, which must be on github.com
    /// (a tab is opened at it).
    nonisolated static func parse(_ data: Data) -> Found? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tag = json["tag_name"] as? String, let parts = ReleaseVersion.parts(tag) else { return nil }
        let link = (json["html_url"] as? String).flatMap(URL.init(string:))
        let page = link.flatMap { $0.scheme == "https" && $0.host == "github.com" ? $0 : nil } ?? releases
        return Found(version: parts.map(String.init).joined(separator: "."), tag: tag, page: page)
    }
}
