import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Sero's marketing tools (MarketingPanel.swift): the parts that are only
// reading — what a page's SEO facts mean, which marketing tag a request
// belongs to, how Google is asked for results "as if from" a city, and the
// CSV a results page is saved as. Nothing here touches a page or the
// network, so the unit tests can hold all of it.

// MARK: - SEO

/// One line of the SEO tab: what was found, and whether it is fine.
struct SEOCheck: Equatable, Identifiable {
    enum Level: Int, Comparable {
        case good, info, warn, bad
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    let id: String
    let title: String
    let value: String
    let level: Level
    let note: String
}

/// What the page script reports (MarketingPanel.seoScript), read into
/// checks. Lengths follow what Google shows before cutting a line off:
/// about 30–60 characters of title and 70–160 of description.
enum SEOReport {
    static func checks(from facts: [String: Any]) -> [SEOCheck] {
        var out: [SEOCheck] = []
        let title = (facts["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch title.count {
        case 0:
            out.append(.init(id: "title", title: "Title", value: "Missing", level: .bad, note: "Every page needs a <title>."))
        case 1..<30:
            out.append(.init(id: "title", title: "Title", value: title, level: .warn, note: "\(title.count) characters: short. Aim for 30–60."))
        case 30...60:
            out.append(.init(id: "title", title: "Title", value: title, level: .good, note: "\(title.count) characters."))
        default:
            out.append(.init(id: "title", title: "Title", value: title, level: .warn, note: "\(title.count) characters: Google may cut it off after about 60."))
        }

        let description = (facts["description"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch description.count {
        case 0:
            out.append(.init(id: "description", title: "Meta description", value: "Missing", level: .warn, note: "Google writes its own snippet without one."))
        case 1..<70:
            out.append(.init(id: "description", title: "Meta description", value: description, level: .warn, note: "\(description.count) characters: short. Aim for 70–160."))
        case 70...160:
            out.append(.init(id: "description", title: "Meta description", value: description, level: .good, note: "\(description.count) characters."))
        default:
            out.append(.init(id: "description", title: "Meta description", value: description, level: .warn, note: "\(description.count) characters: may be cut off after about 160."))
        }

        let h1s = facts["h1"] as? [String] ?? []
        switch h1s.count {
        case 0: out.append(.init(id: "h1", title: "H1", value: "Missing", level: .bad, note: "The page has no main heading."))
        case 1: out.append(.init(id: "h1", title: "H1", value: h1s[0], level: .good, note: "One main heading."))
        default: out.append(.init(id: "h1", title: "H1", value: h1s.joined(separator: " · "), level: .warn, note: "\(h1s.count) H1s: one is clearer."))
        }

        let robots = (facts["robots"] as? String ?? "").lowercased()
        if robots.contains("noindex") {
            out.append(.init(id: "robots", title: "Robots", value: robots, level: .bad, note: "noindex: search engines are told not to list this page."))
        } else if robots.contains("nofollow") {
            out.append(.init(id: "robots", title: "Robots", value: robots, level: .warn, note: "nofollow: links on this page pass nothing on."))
        } else {
            out.append(.init(id: "robots", title: "Robots", value: robots.isEmpty ? "Not set (index, follow)" : robots, level: .good, note: "Search engines may list this page."))
        }

        let canonical = facts["canonical"] as? String ?? ""
        let address = facts["url"] as? String ?? ""
        if canonical.isEmpty {
            out.append(.init(id: "canonical", title: "Canonical", value: "Missing", level: .warn, note: "Without one, copies of this page can compete with it."))
        } else if !canonical.hasPrefix("http") {
            out.append(.init(id: "canonical", title: "Canonical", value: canonical, level: .warn, note: "Relative: an absolute address is safer."))
        } else if strip(canonical) != strip(address) {
            out.append(.init(id: "canonical", title: "Canonical", value: canonical, level: .info, note: "Points to another address: this page defers to it."))
        } else {
            out.append(.init(id: "canonical", title: "Canonical", value: canonical, level: .good, note: "Points to this page."))
        }

        let lang = facts["lang"] as? String ?? ""
        out.append(.init(id: "lang", title: "Language", value: lang.isEmpty ? "Not set" : lang,
                         level: lang.isEmpty ? .warn : .good, note: lang.isEmpty ? "Add lang to <html>." : "From <html lang>."))

        let viewport = facts["viewport"] as? String ?? ""
        out.append(.init(id: "viewport", title: "Mobile viewport", value: viewport.isEmpty ? "Missing" : viewport,
                         level: viewport.isEmpty ? .bad : .good, note: viewport.isEmpty ? "Phones will show the desktop layout, shrunk." : "Set for phones."))

        let hreflang = facts["hreflang"] as? [String] ?? []
        if !hreflang.isEmpty {
            out.append(.init(id: "hreflang", title: "hreflang", value: hreflang.joined(separator: ", "), level: .info, note: "\(hreflang.count) language versions."))
        }

        let images = facts["images"] as? Int ?? 0
        let noAlt = facts["imagesNoAlt"] as? Int ?? 0
        if images > 0 {
            out.append(.init(id: "alt", title: "Image alt text", value: noAlt == 0 ? "All \(images) have it" : "\(noAlt) of \(images) missing",
                             level: noAlt == 0 ? .good : .warn, note: noAlt == 0 ? "" : "Alt text helps image search and screen readers."))
        }

        let words = facts["words"] as? Int ?? 0
        out.append(.init(id: "words", title: "Words", value: "\(words)", level: words < 300 ? .warn : .good,
                         note: words < 300 ? "Under 300: may read as thin content." : ""))

        let inside = facts["linksInternal"] as? Int ?? 0
        let external = facts["linksExternal"] as? Int ?? 0
        let nofollow = facts["linksNofollow"] as? Int ?? 0
        out.append(.init(id: "links", title: "Links", value: "\(inside) internal · \(external) external",
                         level: .info, note: nofollow > 0 ? "\(nofollow) marked nofollow or sponsored." : ""))

        let schema = facts["schema"] as? [String] ?? []
        let schemaErrors = facts["schemaErrors"] as? Int ?? 0
        if schemaErrors > 0 {
            out.append(.init(id: "schema", title: "Structured data", value: schema.isEmpty ? "Unreadable" : schema.joined(separator: ", "),
                             level: .bad, note: "\(schemaErrors) JSON-LD block\(schemaErrors == 1 ? "" : "s") won't parse."))
        } else {
            out.append(.init(id: "schema", title: "Structured data", value: schema.isEmpty ? "None" : schema.joined(separator: ", "),
                             level: schema.isEmpty ? .info : .good, note: schema.isEmpty ? "No JSON-LD found." : "JSON-LD types."))
        }

        let ogTitle = facts["ogTitle"] as? String ?? ""
        let ogImage = facts["ogImage"] as? String ?? ""
        let twitter = facts["twitterCard"] as? String ?? ""
        let social: SEOCheck.Level = ogTitle.isEmpty || ogImage.isEmpty ? .warn : .good
        out.append(.init(id: "social", title: "Social sharing", value: ogImage.isEmpty ? "No og:image" : "og:image set",
                         level: social, note: [ogTitle.isEmpty ? "No og:title." : nil, twitter.isEmpty ? "No twitter:card." : "twitter:card \(twitter)."]
                            .compactMap { $0 }.joined(separator: " ")))
        return out
    }

    /// An address with what doesn't change the page taken off, for telling
    /// whether a canonical points back to it.
    static func strip(_ address: String) -> String {
        var text = address.lowercased()
        if let hash = text.firstIndex(of: "#") { text = String(text[..<hash]) }
        if text.hasSuffix("/") { text.removeLast() }
        return text.replacingOccurrences(of: "://www.", with: "://")
    }

    /// The headings, in order, as "H2  Text", for the outline.
    static func outline(from facts: [String: Any]) -> [String] {
        (facts["headings"] as? [[String: Any]] ?? []).compactMap { item in
            guard let level = item["level"] as? Int, let text = item["text"] as? String else { return nil }
            return String(repeating: "   ", count: max(0, level - 1)) + "H\(level)  " + text
        }
    }
}

// MARK: - Tags

/// A marketing tag installed on the page, with the ids it was set up with.
struct TagFound: Equatable, Identifiable, Hashable {
    let vendor: String
    let ids: [String]
    var id: String { vendor }
}

/// One request a tag sent: who to, which account, which event.
struct TagHit: Equatable, Identifiable, Hashable {
    let vendor: String
    let account: String
    let event: String
    let detail: String
    let url: String
    var id: String { url + event }
}

enum TagHits {
    /// The vendors the Tags tab names, and the window globals or script
    /// addresses that show each is on a page (MarketingPanel.tagScript).
    static let vendors = [
        "Google Tag Manager", "Google Analytics 4", "Google Ads", "Meta Pixel", "LinkedIn Insight",
        "TikTok Pixel", "Microsoft UET", "Pinterest Tag", "Snap Pixel", "X Pixel", "Hotjar", "Microsoft Clarity",
    ]

    /// The request a tag sends, read: nil for one that isn't a known tag's.
    /// `body` is a POST's text when the page script caught it.
    static func parse(url text: String, body: String? = nil) -> [TagHit] {
        guard let url = URL(string: text), let host = url.host?.lowercased() else { return [] }
        let path = url.path.lowercased()
        let query = params(url.query)

        // GA4: /g/collect, one event in the address, or several in the body,
        // a line each.
        if (host.hasSuffix("google-analytics.com") || host == "analytics.google.com"), path.hasSuffix("/g/collect") {
            let account = query["tid"] ?? ""
            let lines = (body ?? "").split(separator: "\n").map(String.init).filter { !$0.isEmpty }
            if lines.isEmpty {
                return [TagHit(vendor: "Google Analytics 4", account: account, event: query["en"] ?? "hit",
                               detail: query["dl"] ?? "", url: text)]
            }
            return lines.enumerated().map { index, line in
                let one = params(line)
                return TagHit(vendor: "Google Analytics 4", account: account, event: one["en"] ?? query["en"] ?? "hit",
                              detail: query["dl"] ?? "", url: text + "#\(index)")
            }
        }
        // Google Ads conversions and remarketing: the AW id is in the path.
        if host.hasSuffix("googleadservices.com") || host == "googleads.g.doubleclick.net" || host.hasSuffix("google.com"),
           path.contains("/pagead/conversion") || path.contains("/pagead/viewthroughconversion") || path.contains("/ccm/collect") {
            let number = url.pathComponents.last(where: { $0.allSatisfy(\.isNumber) && !$0.isEmpty }) ?? ""
            let label = query["label"].map { " · label \($0)" } ?? ""
            let event = path.contains("viewthrough") ? "remarketing" : "conversion"
            return [TagHit(vendor: "Google Ads", account: number.isEmpty ? "" : "AW-\(number)", event: event,
                           detail: (query["value"].map { "value \($0)" } ?? "") + label, url: text)]
        }
        if host.hasSuffix("facebook.com") || host.hasSuffix("facebook.net"), path == "/tr" || path == "/tr/" {
            return [TagHit(vendor: "Meta Pixel", account: query["id"] ?? "", event: query["ev"] ?? "hit",
                           detail: query["dl"] ?? "", url: text)]
        }
        if host == "px.ads.linkedin.com" || host == "dc.ads.linkedin.com" {
            let account = query["pid"] ?? ""
            let event = query["conversionId"].map { "conversion \($0)" } ?? "page view"
            return [TagHit(vendor: "LinkedIn Insight", account: account, event: event, detail: query["url"] ?? "", url: text)]
        }
        if host.hasSuffix("analytics.tiktok.com"), path.contains("/pixel") {
            var account = query["sdkid"] ?? ""
            var event = "hit"
            if let data = body?.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                event = json["event"] as? String ?? event
                if let context = json["context"] as? [String: Any], let pixel = context["pixel"] as? [String: Any] {
                    account = pixel["code"] as? String ?? account
                }
            }
            return [TagHit(vendor: "TikTok Pixel", account: account, event: event, detail: "", url: text)]
        }
        if host == "bat.bing.com", path.hasPrefix("/action") {
            return [TagHit(vendor: "Microsoft UET", account: query["ti"] ?? "", event: query["evt"] ?? "hit",
                           detail: query["ea"] ?? "", url: text)]
        }
        if host == "ct.pinterest.com" {
            return [TagHit(vendor: "Pinterest Tag", account: query["tid"] ?? "", event: query["event"] ?? "hit", detail: "", url: text)]
        }
        if host == "tr.snapchat.com" || host == "tr-shadow.snapchat.com" {
            return [TagHit(vendor: "Snap Pixel", account: query["pid"] ?? "", event: query["ev"] ?? "hit", detail: "", url: text)]
        }
        if (host == "analytics.twitter.com" || host == "t.co"), path.contains("adsct") {
            return [TagHit(vendor: "X Pixel", account: query["txn_id"] ?? "", event: query["events"] ?? "hit", detail: "", url: text)]
        }
        return []
    }

    /// A query string's pairs, decoded. A key given twice keeps its first.
    static func params(_ query: String?) -> [String: String] {
        guard let query, !query.isEmpty else { return [:] }
        var out: [String: String] = [:]
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard let key = parts.first?.removingPercentEncoding, !key.isEmpty, out[key] == nil else { continue }
            let value = parts.count > 1 ? parts[1].replacingOccurrences(of: "+", with: " ") : ""
            out[key] = value.removingPercentEncoding ?? value
        }
        return out
    }

    /// What the page script found installed, read: vendors with their ids,
    /// in the order of `vendors`, each id once.
    static func found(from facts: [String: Any]) -> [TagFound] {
        let tags = facts["tags"] as? [String: [String]] ?? [:]
        return vendors.compactMap { vendor in
            guard let ids = tags[vendor] else { return nil }
            var seen = Set<String>()
            return TagFound(vendor: vendor, ids: ids.filter { !$0.isEmpty && seen.insert($0).inserted })
        }
    }
}

// MARK: - Google results by location

/// A place Google can be asked to search from: its country code, the
/// language it is asked in, and the place's canonical name as Google's
/// geotargets list spells it (nil for the whole country).
struct SERPPlace: Hashable, Identifiable {
    let name: String
    let country: String
    let language: String
    let canonical: String?
    /// Where the place is, handed to Google as the browser's location
    /// (SERP.locationScript); nil for a whole country.
    var latitude: Double? = nil
    var longitude: Double? = nil
    var id: String { country + "|" + name }
}

enum SERP {
    /// The places offered, by country, cities after their country.
    static let places: [SERPPlace] = [
        .init(name: "India", country: "IN", language: "en", canonical: nil),
        .init(name: "Mumbai", country: "IN", language: "en", canonical: "Mumbai,Maharashtra,India", latitude: 19.076, longitude: 72.8777),
        .init(name: "Delhi", country: "IN", language: "en", canonical: "New Delhi,Delhi,India", latitude: 28.6139, longitude: 77.209),
        .init(name: "Bengaluru", country: "IN", language: "en", canonical: "Bengaluru,Karnataka,India", latitude: 12.9716, longitude: 77.5946),
        .init(name: "Hyderabad", country: "IN", language: "en", canonical: "Hyderabad,Telangana,India", latitude: 17.385, longitude: 78.4867),
        .init(name: "Chennai", country: "IN", language: "en", canonical: "Chennai,Tamil Nadu,India", latitude: 13.0827, longitude: 80.2707),
        .init(name: "Kolkata", country: "IN", language: "en", canonical: "Kolkata,West Bengal,India", latitude: 22.5726, longitude: 88.3639),
        .init(name: "Pune", country: "IN", language: "en", canonical: "Pune,Maharashtra,India", latitude: 18.5204, longitude: 73.8567),
        .init(name: "Ahmedabad", country: "IN", language: "en", canonical: "Ahmedabad,Gujarat,India", latitude: 23.0225, longitude: 72.5714),
        .init(name: "United States", country: "US", language: "en", canonical: nil),
        .init(name: "New York", country: "US", language: "en", canonical: "New York,New York,United States", latitude: 40.7128, longitude: -74.006),
        .init(name: "Los Angeles", country: "US", language: "en", canonical: "Los Angeles,California,United States", latitude: 34.0522, longitude: -118.2437),
        .init(name: "Chicago", country: "US", language: "en", canonical: "Chicago,Illinois,United States", latitude: 41.8781, longitude: -87.6298),
        .init(name: "San Francisco", country: "US", language: "en", canonical: "San Francisco,California,United States", latitude: 37.7749, longitude: -122.4194),
        .init(name: "United Kingdom", country: "GB", language: "en", canonical: nil),
        .init(name: "London", country: "GB", language: "en", canonical: "London,England,United Kingdom", latitude: 51.5074, longitude: -0.1278),
        .init(name: "Manchester", country: "GB", language: "en", canonical: "Manchester,England,United Kingdom", latitude: 53.4808, longitude: -2.2426),
        .init(name: "Canada", country: "CA", language: "en", canonical: nil),
        .init(name: "Toronto", country: "CA", language: "en", canonical: "Toronto,Ontario,Canada", latitude: 43.6532, longitude: -79.3832),
        .init(name: "Australia", country: "AU", language: "en", canonical: nil),
        .init(name: "Sydney", country: "AU", language: "en", canonical: "Sydney,New South Wales,Australia", latitude: -33.8688, longitude: 151.2093),
        .init(name: "United Arab Emirates", country: "AE", language: "en", canonical: nil),
        .init(name: "Dubai", country: "AE", language: "en", canonical: "Dubai,Dubai,United Arab Emirates", latitude: 25.2048, longitude: 55.2708),
        .init(name: "Singapore", country: "SG", language: "en", canonical: nil, latitude: 1.3521, longitude: 103.8198),
        .init(name: "Germany", country: "DE", language: "de", canonical: nil),
        .init(name: "Berlin", country: "DE", language: "de", canonical: "Berlin,Berlin,Germany", latitude: 52.52, longitude: 13.405),
        .init(name: "France", country: "FR", language: "fr", canonical: nil),
        .init(name: "Paris", country: "FR", language: "fr", canonical: "Paris,Ile-de-France,France", latitude: 48.8566, longitude: 2.3522),
        .init(name: "Spain", country: "ES", language: "es", canonical: nil),
        .init(name: "Brazil", country: "BR", language: "pt", canonical: nil),
        .init(name: "Japan", country: "JP", language: "ja", canonical: nil),
    ]

    /// A script for the page's own world, at document start, that answers
    /// the page's location questions with this place: navigator.geolocation
    /// gives these coordinates and the permission reads as granted, so
    /// Google takes them as the browser's precise location, over the one it
    /// guesses from the network. Only on Google's own pages.
    static func locationScript(latitude: Double, longitude: Double) -> String {
        """
        (() => {
          if (!/(^|\\.)google\\.[a-z.]+$/.test(location.hostname)) return;
          // What happened, for the bench to read: installed, asked, pressed.
          const note = { installed: Date.now(), asked: 0, permission: 0, pressed: "", found: 0 };
          try { Object.defineProperty(window, "__seroGeo", { value: note, enumerable: false }); } catch (e) {}
          const coords = { latitude: \(latitude), longitude: \(longitude), accuracy: 25, altitude: null,
                           altitudeAccuracy: null, heading: null, speed: null };
          const where = () => ({ coords, timestamp: Date.now() });
          // Google fetches the location after the page is drawn and uses it
          // from its next page on: the first time it asks in this tab, the
          // page is loaded again, once, so the results follow the place.
          const settle = () => {
            try {
              if (sessionStorage.getItem("seroPlaced")) return;
              sessionStorage.setItem("seroPlaced", "1");
              note.reloaded = true;
              setTimeout(() => location.reload(), 1800);
            } catch (e) {}
          };
          const geo = {
            getCurrentPosition(ok) { note.asked++; setTimeout(() => ok(where()), 5); settle(); },
            watchPosition(ok) { note.asked++; setTimeout(() => ok(where()), 5); settle(); return 1; },
            clearWatch() {}
          };
          try { Object.defineProperty(Navigator.prototype, "geolocation", { get() { return geo; }, configurable: true }); } catch (e) {}
          // A switch for testing from the bench: "1" leaves the page's own
          // answer to whether location is allowed.
          let realPermission = false;
          try { realPermission = localStorage.getItem("seroGeoRealPermission") === "1"; } catch (e) {}
          if (!realPermission) try {
            const ask = navigator.permissions && navigator.permissions.query.bind(navigator.permissions);
            if (ask) navigator.permissions.query = d => (d && d.name === "geolocation" && ++note.permission)
              ? Promise.resolve({ name: "geolocation", state: "granted", onchange: null, addEventListener() {}, removeEventListener() {} })
              : ask(d);
          } catch (e) {}
          // Google guesses from the network until it is asked to use the
          // browser's location: its "Use precise location" pressed once in
          // this tab, so these coordinates are what it takes.
          const press = () => {
            try {
              if (sessionStorage.getItem("seroLocated")) return;
              const found = [...document.querySelectorAll('[role="button"], button, a, span, div')]
                .filter(e => /^\\s*use precise location\\s*$/i.test(e.textContent || ""));
              note.found = found.length;
              const button = found.pop();
              if (!button) { note.pressed = note.pressed || "no button"; return; }
              note.pressed = "pressed";
              sessionStorage.setItem("seroLocated", "1");
              (button.closest('[role="button"], button, a') || button).click();
            } catch (e) {}
          };
          addEventListener("load", () => { setTimeout(press, 800); setTimeout(press, 2500); });
        })();
        """
    }

    /// Google's `uule` value for a place: its canonical name, base64, after
    /// a fixed prefix and a letter that says how long the name is.
    static func uule(for canonical: String) -> String? {
        let key = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        let bytes = Array(canonical.utf8)
        guard !bytes.isEmpty, bytes.count < key.count else { return nil }
        return "w+CAIQICI" + String(key[bytes.count]) + Data(bytes).base64EncodedString()
    }

    /// Google's results for `query` as someone in `place` would see them,
    /// without the results tuned to whoever is signed in (pws=0).
    static func url(for query: String, in place: SERPPlace, language: String? = nil) -> URL? {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return nil }
        var parts = URLComponents(string: "https://www.google.com/search")
        var items = [
            URLQueryItem(name: "q", value: words),
            URLQueryItem(name: "gl", value: place.country.lowercased()),
            URLQueryItem(name: "hl", value: language ?? place.language),
            URLQueryItem(name: "pws", value: "0"),
        ]
        if let canonical = place.canonical, let code = uule(for: canonical) {
            items.append(URLQueryItem(name: "uule", value: code))
        }
        parts?.queryItems = items
        // URLComponents leaves "+" alone, and Google reads it as a space.
        let encoded = parts?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        parts?.percentEncodedQuery = encoded
        return parts?.url
    }

    /// The host a result is on, without www, for matching your domain.
    static func domain(of address: String) -> String {
        let host = URL(string: address)?.host?.lowercased() ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Whether a result's host is `wanted` or under it.
    static func matches(_ address: String, _ wanted: String) -> Bool {
        let want = wanted.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "www.", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !want.isEmpty else { return false }
        let host = domain(of: address)
        return host == want || host.hasSuffix("." + want)
    }
}

/// One organic result, numbered as it appears.
struct SERPResult: Equatable, Identifiable {
    let position: Int
    let title: String
    let url: String
    var id: Int { position }
    var domain: String { SERP.domain(of: url) }
}

enum CSV {
    /// Rows as CSV, every field quoted, quotes doubled (RFC 4180).
    static func text(_ rows: [[String]]) -> String {
        rows.map { row in
            row.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: ",")
        }.joined(separator: "\r\n") + "\r\n"
    }

    static func results(_ results: [SERPResult], query: String, place: String) -> String {
        text([["Position", "Title", "URL", "Domain", "Query", "Location"]]
             + results.map { ["\($0.position)", $0.title, $0.url, $0.domain, query, place] })
    }
}

// MARK: - Scores and reports

extension SEOCheck.Level {
    /// What a line counts for in a score: a pass whole, a warning half, a
    /// problem nothing. Info lines (`nil`) only tell, and don't count.
    var points: Double? {
        switch self {
        case .good: return 1
        case .warn: return 0.5
        case .bad: return 0
        case .info: return nil
        }
    }
}

extension SEOCheck {
    /// The line as a thing to fix, for "Fix these first" and the report.
    var fix: String { title + ": " + (note.isEmpty ? value : note) }
}

enum MarketingScore {
    /// 0–100 from the lines that count; nil when none does.
    static func score(_ checks: [SEOCheck]) -> Int? {
        let points = checks.compactMap(\.level.points)
        guard !points.isEmpty else { return nil }
        return Int((100 * points.reduce(0, +) / Double(points.count)).rounded())
    }

    /// The worst lines first, problems before warnings, in the order they
    /// came within each; at most `count`.
    static func fixFirst(_ checks: [SEOCheck], count: Int = 3) -> [SEOCheck] {
        let order = checks.enumerated().filter { $0.element.level == .bad || $0.element.level == .warn }
            .sorted { a, b in a.element.level != b.element.level ? a.element.level > b.element.level : a.offset < b.offset }
        return order.prefix(count).map(\.element)
    }

    /// The ring's colour band: green from 80, amber from 50, red below.
    static func band(_ score: Int) -> SEOCheck.Level {
        score >= 80 ? .good : score >= 50 ? .warn : .bad
    }

    static func label(_ level: SEOCheck.Level) -> String {
        switch level {
        case .good: return "Good"
        case .warn: return "Needs work"
        case .bad: return "Problem"
        case .info: return "Info"
        }
    }

    /// A tidy plain-text summary to paste into an email or a client's doc:
    /// the page, the score, what to fix first, then every line by section.
    static func report(kind: String, score: Int?, host: String, title: String, url: String,
                       sections: [(name: String, checks: [SEOCheck])]) -> String {
        var lines = ["\(kind) report: \(host.isEmpty ? url : host)"]
        if !title.isEmpty { lines.append(title) }
        if !url.isEmpty { lines.append(url) }
        if let score { lines.append("\(kind) score: \(score)/100") }
        let all = sections.flatMap(\.checks)
        let first = fixFirst(all)
        if !first.isEmpty {
            lines.append("")
            lines.append("Fix these first")
            lines += first.enumerated().map { "\($0.offset + 1). \($0.element.fix)" }
        }
        for section in sections where !section.checks.isEmpty {
            lines.append("")
            lines.append(section.name)
            for check in section.checks {
                var line = "- [\(label(check.level))] \(check.title): \(check.value)"
                if !check.note.isEmpty { line += " (\(check.note))" }
                lines.append(line)
            }
        }
        lines.append("")
        lines.append("Checked with Sero")
        return lines.joined(separator: "\n") + "\n"
    }
}

// MARK: - robots.txt

/// A robots.txt read as RFC 9309 (and Google) read it: groups of
/// user-agent lines with their Allow and Disallow rules; a crawler follows
/// the groups that name it, or the `*` group when none does; of the rules
/// that match a path the longest wins, and Allow wins a tie.
struct Robots: Equatable {
    struct Rule: Equatable {
        let allow: Bool
        let pattern: String
    }

    struct Group: Equatable {
        var agents: [String]
        var rules: [Rule]
    }

    enum Access: String { case allowed = "Allowed", blocked = "Blocked", partly = "Partly" }

    let groups: [Group]

    init(_ text: String) {
        var groups: [Group] = []
        var current: Group?
        // A user-agent line after rules starts a new group; one after
        // another user-agent line adds to the same group.
        var sawRule = false
        for raw in text.components(separatedBy: .newlines) {
            let line = (raw.firstIndex(of: "#").map { String(raw[..<$0]) } ?? raw).trimmingCharacters(in: .whitespaces)
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch key {
            case "user-agent", "useragent", "user agent":
                if current == nil || sawRule {
                    if let done = current { groups.append(done) }
                    current = Group(agents: [], rules: [])
                    sawRule = false
                }
                // "GPTBot/1.0" names GPTBot: the product token, without case.
                let token = value.split(separator: "/").first.map(String.init) ?? value
                current?.agents.append(token.trimmingCharacters(in: .whitespaces).lowercased())
            case "allow", "disallow":
                // Rules before any user-agent belong to no group.
                guard current != nil else { continue }
                sawRule = true
                // An empty Disallow allows everything: no rule at all.
                guard !value.isEmpty else { continue }
                current?.rules.append(Rule(allow: key == "allow", pattern: value))
            default:
                // Sitemap, Crawl-delay and the like neither end a group nor
                // count as rules.
                continue
            }
        }
        if let done = current { groups.append(done) }
        self.groups = groups
    }

    /// The rules `agent` follows: every group that names it, together, or
    /// the `*` groups' when none does; none at all means it may go anywhere.
    func rules(for agent: String) -> [Rule] {
        let name = agent.lowercased()
        let own = groups.filter { $0.agents.contains(name) }
        let chosen = own.isEmpty ? groups.filter { $0.agents.contains("*") } : own
        return chosen.flatMap(\.rules)
    }

    /// Whether `agent` may fetch `path` (path and query, "/a/b?c=d").
    func allows(_ agent: String, path: String) -> Bool {
        let path = path.isEmpty ? "/" : path
        // robots.txt itself is always allowed.
        if path == "/robots.txt" { return true }
        var best: Rule?
        for rule in rules(for: agent) where Robots.matches(rule.pattern, path) {
            guard let held = best else { best = rule; continue }
            let longer = rule.pattern.count > held.pattern.count
            let tie = rule.pattern.count == held.pattern.count
            if longer || (tie && rule.allow && !held.allow) { best = rule }
        }
        return best?.allow ?? true
    }

    /// For the GEO tab: blocked from this page; allowed here but not at the
    /// site's front (only some of the site open to it); or allowed.
    func access(_ agent: String, path: String) -> Access {
        if !allows(agent, path: path) { return .blocked }
        return allows(agent, path: "/") ? .allowed : .partly
    }

    /// A rule's pattern against a path: from the start, `*` for any run of
    /// characters, `$` at the end for the end of the path. Both are
    /// compared with their percent-encoding undone, so "/caf%C3%A9" and
    /// "/café" are the same path.
    static func matches(_ pattern: String, _ path: String) -> Bool {
        let pattern = pattern.removingPercentEncoding ?? pattern
        let path = Array(path.removingPercentEncoding ?? path)
        var parts = pattern
        let anchored = parts.hasSuffix("$")
        if anchored { parts.removeLast() }
        let pieces = parts.split(separator: "*", omittingEmptySubsequences: false).map(Array.init)
        var at = 0
        for (index, piece) in pieces.enumerated() {
            if index == 0 {
                guard path.count >= piece.count, Array(path[0..<piece.count]) == piece else { return false }
                at = piece.count
                continue
            }
            if piece.isEmpty { continue }
            // The last piece of an anchored pattern has to end the path.
            if anchored, index == pieces.count - 1 {
                guard path.count - piece.count >= at, Array(path[(path.count - piece.count)...]) == piece else { return false }
                return true
            }
            guard let found = find(piece, in: path, from: at) else { return false }
            at = found + piece.count
        }
        if anchored {
            // "/a$" or "/a*$": the path has to end where the pattern does,
            // unless the pattern ended with a star.
            return pieces.last?.isEmpty == true && pieces.count > 1 ? true : at == path.count
        }
        return true
    }

    private static func find(_ piece: [Character], in path: [Character], from start: Int) -> Int? {
        guard piece.count <= path.count else { return nil }
        var index = start
        while index + piece.count <= path.count {
            if Array(path[index..<(index + piece.count)]) == piece { return index }
            index += 1
        }
        return nil
    }
}

// MARK: - GEO (AI search readiness)

/// A crawler the GEO tab looks up in robots.txt. `search` and `user` ones
/// fetch pages to answer people (an AI search index, or a page someone
/// asked the assistant to read); `training` ones gather text for models,
/// and blocking them doesn't hide a site from AI answers.
struct AICrawler: Equatable, Identifiable {
    enum Kind { case search, user, training }
    let name: String
    let kind: Kind
    var id: String { name }

    static let all: [AICrawler] = [
        .init(name: "GPTBot", kind: .training), .init(name: "ChatGPT-User", kind: .user),
        .init(name: "OAI-SearchBot", kind: .search), .init(name: "ClaudeBot", kind: .training),
        .init(name: "Claude-User", kind: .user), .init(name: "Claude-SearchBot", kind: .search),
        .init(name: "Google-Extended", kind: .training), .init(name: "Googlebot", kind: .search),
        .init(name: "PerplexityBot", kind: .search), .init(name: "Perplexity-User", kind: .user),
        .init(name: "Applebot-Extended", kind: .training), .init(name: "CCBot", kind: .training),
        .init(name: "meta-externalagent", kind: .training), .init(name: "Bytespider", kind: .training),
        .init(name: "Amazonbot", kind: .training), .init(name: "Bingbot", kind: .search),
    ]
}

struct CrawlerAccess: Equatable, Identifiable {
    let crawler: AICrawler
    let access: Robots.Access
    var id: String { crawler.name }
}

struct GEOSection: Equatable, Identifiable {
    let name: String
    let weight: Int
    let checks: [SEOCheck]
    var id: String { name }
}

struct GEOReport: Equatable {
    let crawlers: [CrawlerAccess]
    /// What robots.txt was: found, missing (everything allowed), unreadable.
    let robotsNote: String
    let sections: [GEOSection]

    /// 0–100: each section's share of its weight (Access 30, Understanding
    /// 25, Answer-ready 25, Trust 20), from the lines in it that count.
    var score: Int {
        var total = 0.0, weights = 0.0
        for section in sections {
            guard let part = MarketingScore.score(section.checks) else { continue }
            total += Double(section.weight) * Double(part) / 100
            weights += Double(section.weight)
        }
        return weights == 0 ? 0 : Int((100 * total / weights).rounded())
    }

    var allowedCount: Int { crawlers.filter { $0.access == .allowed }.count }

    /// What a fetch of a file from the site gave: a real text file, or not
    /// there. A site made of one page of JavaScript answers every address
    /// with its own HTML and a 200, which isn't the file.
    static func isTextFile(_ fetched: [String: Any]?) -> Bool {
        guard let fetched, fetched["status"] as? Int == 200 else { return false }
        let type = (fetched["type"] as? String ?? "").lowercased()
        let body = (fetched["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if type.contains("html") || body.lowercased().hasPrefix("<!doctype") || body.hasPrefix("<") { return false }
        return !body.isEmpty
    }

    static let wantedTypes = ["Organization", "Person", "Article", "FAQPage", "HowTo", "Product", "LocalBusiness"]
    private static let articleKinds: Set<String> = ["Article", "NewsArticle", "BlogPosting", "TechArticle", "ScholarlyArticle", "Report"]
    private static let organisationKinds: Set<String> = ["Organization", "Corporation", "LocalBusiness", "NGO", "EducationalOrganization",
                                                         "MedicalOrganization", "OnlineBusiness", "OnlineStore"]
    /// LocalBusiness and the kinds of it local sites use most; schema.org
    /// has hundreds, so a type ending in Business, Store or Service counts too.
    private static let localKinds: Set<String> = ["LocalBusiness", "Dentist", "Physician", "MedicalClinic", "Hospital", "Pharmacy",
                                                  "Optician", "Restaurant", "CafeOrCoffeeShop", "Bakery", "FoodEstablishment", "Hotel",
                                                  "BeautySalon", "HairSalon", "DaySpa", "HealthClub", "Attorney", "LegalService",
                                                  "RealEstateAgent", "Plumber", "Electrician", "TravelAgency", "AutoRepair"]

    private static func isLocal(_ type: String) -> Bool {
        localKinds.contains(type) || (type != "OnlineBusiness" && type != "OnlineStore"
            && (type.hasSuffix("Business") || type.hasSuffix("Store") || type.hasSuffix("Service")))
    }

    /// Every object in the page's JSON-LD with a @type, however deep: in
    /// arrays, @graph, or inside another (an Article's publisher).
    static func nodes(fromJSONLD blocks: [String]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        func walk(_ value: Any) {
            if let list = value as? [Any] { list.forEach(walk); return }
            guard let object = value as? [String: Any] else { return }
            if object["@type"] != nil { out.append(object) }
            for (_, inner) in object { walk(inner) }
        }
        for block in blocks {
            guard let data = block.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) else { continue }
            walk(json)
        }
        return out
    }

    static func types(of node: [String: Any]) -> [String] {
        if let one = node["@type"] as? String { return [one] }
        return (node["@type"] as? [Any] ?? []).compactMap { $0 as? String }
    }

    /// Whether a JSON-LD field holds something: text, a list, an object.
    private static func has(_ value: Any?) -> Bool {
        switch value {
        case let text as String: return !text.trimmingCharacters(in: .whitespaces).isEmpty
        case let list as [Any]: return !list.isEmpty
        case is [String: Any]: return true
        default: return false
        }
    }

    /// A heading that asks: ends in "?", or starts the way questions do.
    static func isQuestion(_ heading: String) -> Bool {
        let text = heading.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasSuffix("?") { return true }
        let first = text.split(whereSeparator: { !$0.isLetter && $0 != "'" }).first.map(String.init) ?? ""
        return ["what", "why", "how", "when", "where", "who", "which", "can", "does", "do", "is", "are",
                "should", "will", "could", "would"].contains(first)
    }

    /// What the page script reports (MarketingPanel.geoScript), read.
    static func build(from facts: [String: Any]) -> GEOReport {
        // Access: robots.txt per crawler, llms.txt, noai, and the text a
        // crawler that runs no JavaScript gets.
        let path = facts["path"] as? String ?? "/"
        let robotsFetch = facts["robots"] as? [String: Any]
        let robotsStatus = robotsFetch?["status"] as? Int ?? 0
        let robots: Robots
        let robotsNote: String
        if isTextFile(robotsFetch) {
            robots = Robots(robotsFetch?["body"] as? String ?? "")
            robotsNote = "From robots.txt, for this page."
        } else if robotsStatus == 0 {
            robots = Robots("")
            robotsNote = "robots.txt couldn't be read; shown as if there were none."
        } else {
            robots = Robots("")
            robotsNote = "No robots.txt: every crawler may read the site."
        }
        let crawlers = AICrawler.all.map { CrawlerAccess(crawler: $0, access: robots.access($0.name, path: path)) }
        var access: [SEOCheck] = []
        let answering = crawlers.filter { $0.crawler.kind != .training }
        let open = answering.filter { $0.access != .blocked }
        let engines = crawlers.filter { ["Googlebot", "Bingbot"].contains($0.crawler.name) && $0.access == .blocked }
        let blockedNames = answering.filter { $0.access == .blocked }.map(\.crawler.name)
        access.append(.init(
            id: "geo.search", title: "AI search and assistants", value: "\(open.count) of \(answering.count) may read this page",
            level: !engines.isEmpty || open.count * 2 < answering.count ? .bad : open.count == answering.count ? .good : .warn,
            note: blockedNames.isEmpty ? "" : "robots.txt blocks " + blockedNames.joined(separator: ", ") + ": those can't quote or link to this page."))
        let training = crawlers.filter { $0.crawler.kind == .training }
        let trainingOpen = training.filter { $0.access != .blocked }.count
        access.append(.init(id: "geo.training", title: "AI training crawlers", value: "\(trainingOpen) of \(training.count) allowed",
                            level: .info, note: "Blocking these keeps the text out of model training; it doesn't hide the site from AI answers."))

        let llms = isTextFile(facts["llms"] as? [String: Any])
        let llmsFull = isTextFile(facts["llmsFull"] as? [String: Any])
        access.append(.init(id: "geo.llms", title: "llms.txt",
                            value: llms && llmsFull ? "llms.txt and llms-full.txt" : llms ? "llms.txt" : llmsFull ? "llms-full.txt only" : "Missing",
                            level: llms ? .good : .warn,
                            note: llms ? "" : "No llms.txt file: a short Markdown guide to the site some AI tools read. Optional; Google ignores it."))

        let robotsMeta = (facts["robotsMeta"] as? String ?? "").lowercased()
        let noai = ["noai", "noimageai"].filter { robotsMeta.contains($0) }
        access.append(.init(id: "geo.noai", title: "noai / noimageai", value: noai.isEmpty ? "Not set" : noai.joined(separator: ", "),
                            level: noai.isEmpty ? .good : .warn,
                            note: noai.isEmpty ? "" : "Meta robots asks AI tools not to use this page."))

        let raw = facts["rawWords"] as? Int ?? -1
        let rendered = facts["renderedWords"] as? Int ?? 0
        if raw < 0 {
            access.append(.init(id: "geo.nojs", title: "Text without JavaScript", value: "Couldn't fetch the page's HTML", level: .info, note: ""))
        } else if rendered < 50 {
            access.append(.init(id: "geo.nojs", title: "Text without JavaScript", value: "\(raw) of \(rendered) words", level: .info,
                                note: "Too little text on the page to tell."))
        } else {
            let share = Double(raw) / Double(rendered)
            let percent = min(100, Int((share * 100).rounded()))
            access.append(.init(id: "geo.nojs", title: "Text without JavaScript", value: "\(percent)% of the text is in the HTML",
                                level: share >= 0.7 ? .good : share >= 0.3 ? .warn : .bad,
                                note: share >= 0.7 ? "" : "Most text loads only with JavaScript: AI crawlers that don't run it see little."))
        }

        // Understanding: what the page is and who is behind it.
        let nodes = self.nodes(fromJSONLD: facts["jsonld"] as? [String] ?? [])
        let allTypes = Set(nodes.flatMap(types))
        var present: [String] = []
        for wanted in wantedTypes {
            let hit: Bool
            switch wanted {
            case "Article": hit = !allTypes.isDisjoint(with: articleKinds)
            case "LocalBusiness": hit = allTypes.contains(where: isLocal)
            default: hit = allTypes.contains(wanted)
            }
            if hit { present.append(wanted) }
        }
        var understanding: [SEOCheck] = []
        understanding.append(.init(id: "geo.schema", title: "Structured data", value: present.isEmpty ? "None of the useful types" : present.joined(separator: ", "),
                                   level: present.isEmpty ? .warn : .good,
                                   note: present.isEmpty ? "Add JSON-LD (Organization, Article, FAQPage, Product…) so AI tools know what the page is." : ""))
        let organisations = nodes.filter { !Set(types(of: $0)).isDisjoint(with: organisationKinds) || types(of: $0).contains(where: isLocal) }
        let best = organisations.max { a, b in
            [has(a["name"]), has(a["logo"]), has(a["sameAs"])].filter { $0 }.count < [has(b["name"]), has(b["logo"]), has(b["sameAs"])].filter { $0 }.count
        }
        if let org = best {
            let missing = [("name", has(org["name"])), ("logo", has(org["logo"])), ("sameAs", has(org["sameAs"]))].filter { !$0.1 }.map(\.0)
            understanding.append(.init(id: "geo.org", title: "Organization", value: missing.isEmpty ? "Name, logo and sameAs" : "Missing " + missing.joined(separator: ", "),
                                       level: missing.isEmpty ? .good : .warn,
                                       note: missing.isEmpty ? "" : "An Organization with name, logo and sameAs (its social profiles) ties the site to the brand."))
        } else {
            understanding.append(.init(id: "geo.org", title: "Organization", value: "Missing", level: .warn,
                                       note: "No Organization schema: add one with name, logo and sameAs."))
        }
        let h1 = facts["h1Count"] as? Int ?? 0
        understanding.append(.init(id: "geo.h1", title: "One H1", value: h1 == 1 ? "One" : "\(h1)",
                                   level: h1 == 1 ? .good : h1 == 0 ? .bad : .warn,
                                   note: h1 == 1 ? "" : h1 == 0 ? "No H1: the page's topic isn't stated." : "\(h1) H1s: one main heading is clearer."))
        let main = facts["hasMain"] as? Bool ?? false
        let article = facts["hasArticle"] as? Bool ?? false
        understanding.append(.init(id: "geo.main", title: "<main> or <article>",
                                   value: main && article ? "Both" : main ? "<main>" : article ? "<article>" : "Neither",
                                   level: main || article ? .good : .warn,
                                   note: main || article ? "" : "No <main> or <article>: crawlers can't tell the content from the menus."))

        // Answer-ready: text shaped the way answers are quoted.
        var answers: [SEOCheck] = []
        let subheadings = facts["subheadings"] as? [String] ?? []
        let questions = subheadings.filter(isQuestion).count
        if subheadings.isEmpty {
            answers.append(.init(id: "geo.questions", title: "Question headings", value: "No H2 or H3", level: .warn,
                                 note: "No subheadings: break the page into sections, some phrased as the questions people ask."))
        } else {
            let share = Double(questions) / Double(subheadings.count)
            answers.append(.init(id: "geo.questions", title: "Question headings", value: "\(questions) of \(subheadings.count)",
                                 level: share >= 0.25 ? .good : .warn,
                                 note: share >= 0.25 ? "" : "Few H2/H3s are questions: phrase some as the questions people ask."))
        }
        let faqHeading = facts["faqHeading"] as? Bool ?? false
        let faqSchema = allTypes.contains("FAQPage")
        answers.append(.init(id: "geo.faq", title: "FAQ", value: faqSchema && faqHeading ? "Section and schema" : faqSchema ? "FAQPage schema" : faqHeading ? "FAQ section" : "Missing",
                             level: faqSchema || faqHeading ? .good : .warn,
                             note: faqSchema || faqHeading ? "" : "No FAQ section or FAQ schema."))
        let lists = facts["lists"] as? Int ?? 0
        let tables = facts["tables"] as? Int ?? 0
        answers.append(.init(id: "geo.lists", title: "Lists and tables", value: "\(lists) list\(lists == 1 ? "" : "s") · \(tables) table\(tables == 1 ? "" : "s")",
                             level: lists + tables > 0 ? .good : .warn,
                             note: lists + tables > 0 ? "" : "No lists or tables: steps and comparisons are easier to quote as lists."))
        let summaryBox = facts["summaryBox"] as? Bool ?? false
        let lead = facts["leadWords"] as? Int ?? 0
        let summary: (String, SEOCheck.Level, String) = summaryBox ? ("Summary block", .good, "")
            : (20...100).contains(lead) ? ("Opening paragraph, \(lead) words", .good, "")
            : lead > 100 ? ("Opening paragraph, \(lead) words", .warn, "The opening paragraph is long: start with a two- or three-sentence answer.")
            : ("Missing", .bad, "No summary near the top: open with a short paragraph that answers the page's question.")
        answers.append(.init(id: "geo.summary", title: "Summary at the top", value: summary.0, level: summary.1, note: summary.2))

        // Trust: who wrote it, when, and how to reach them.
        var trust: [SEOCheck] = []
        let schemaAuthor = nodes.contains { has($0["author"]) }
        let metaAuthor = !(facts["metaAuthor"] as? String ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        let byline = facts["byline"] as? Bool ?? false
        let authorWays = [schemaAuthor ? "schema" : nil, metaAuthor ? "meta" : nil, byline ? "byline" : nil].compactMap { $0 }
        trust.append(.init(id: "geo.author", title: "Author", value: authorWays.isEmpty ? "Missing" : "In " + authorWays.joined(separator: ", "),
                           level: authorWays.isEmpty ? .warn : .good,
                           note: authorWays.isEmpty ? "No author named: add a byline and an author in the schema." : ""))
        let published = nodes.contains { has($0["datePublished"]) } || !(facts["publishedMeta"] as? String ?? "").isEmpty
        let modified = nodes.contains { has($0["dateModified"]) } || !(facts["modifiedMeta"] as? String ?? "").isEmpty
        trust.append(.init(id: "geo.dates", title: "Dates",
                           value: published && modified ? "Published and updated" : published ? "Only published" : modified ? "Only updated" : "None",
                           level: published && modified ? .good : .warn,
                           note: published && modified ? "" : published ? "No updated date: AI tools favour fresh pages." : "No published or updated date in the schema or article: meta."))
        let about = facts["aboutLink"] as? Bool ?? false
        let contact = facts["contactLink"] as? Bool ?? false
        trust.append(.init(id: "geo.about", title: "About and Contact links",
                           value: about && contact ? "Both" : about ? "About only" : contact ? "Contact only" : "Neither",
                           level: about && contact ? .good : .warn,
                           note: about && contact ? "" : "Link to About and Contact pages so the business behind the site is clear."))

        return GEOReport(crawlers: crawlers, robotsNote: robotsNote, sections: [
            GEOSection(name: "Access", weight: 30, checks: access),
            GEOSection(name: "Understanding", weight: 25, checks: understanding),
            GEOSection(name: "Answer-ready", weight: 25, checks: answers),
            GEOSection(name: "Trust", weight: 20, checks: trust),
        ])
    }
}

// MARK: - UTM links

/// The five utm_ values of a campaign link.
struct UTMFields: Codable, Equatable {
    var source = ""
    var medium = ""
    var campaign = ""
    var content = ""
    var term = ""
}

/// A saved set of values, picked from the UTM tab's menu.
struct UTMTemplate: Codable, Equatable, Identifiable {
    var name: String
    var fields: UTMFields
    var id: String { name }
}

/// One utm_ parameter of a link being checked, and what is wrong with it.
struct UTMParam: Equatable, Identifiable {
    let key: String
    let value: String
    let warnings: [String]
    let index: Int
    var id: Int { index }
}

enum UTM {
    static let keys = ["utm_source", "utm_medium", "utm_campaign", "utm_content", "utm_term"]

    /// Lowercase, spaces (and runs of them) to one dash: "Diwali Offer" →
    /// "diwali-offer". Analytics counts "Instagram" and "instagram" apart.
    static func tidy(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .split(whereSeparator: \.isWhitespace).joined(separator: "-")
    }

    /// A query value encoded so nothing in it reads as the query's own
    /// punctuation: & = + # and spaces included.
    static func encode(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+#?/")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    /// The base address (https:// added when it has no scheme) with the
    /// fields as utm_ parameters, replacing any it had, its other
    /// parameters and its #fragment kept. Nil until source, medium and
    /// campaign are all filled in, or for an address that isn't a web one.
    static func link(base: String, fields: UTMFields, tidy tidying: Bool) -> String? {
        var text = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(),
              scheme == "http" || scheme == "https", parts.host?.isEmpty == false else { return nil }
        let clean: (String) -> String = { tidying ? tidy($0) : $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let values = [fields.source, fields.medium, fields.campaign, fields.content, fields.term].map(clean)
        guard !values[0].isEmpty, !values[1].isEmpty, !values[2].isEmpty else { return nil }

        // Split by hand, so the base's own parameters stay exactly as they
        // were written.
        var head = text
        var fragment = ""
        if let hash = head.firstIndex(of: "#") { fragment = String(head[hash...]); head = String(head[..<hash]) }
        var query: [String] = []
        if let mark = head.firstIndex(of: "?") {
            query = head[head.index(after: mark)...].split(separator: "&").map(String.init)
                .filter { pair in !keys.contains(String(pair.split(separator: "=", maxSplits: 1).first ?? "").lowercased()) }
            head = String(head[..<mark])
        }
        if parts.path.isEmpty, !head.hasSuffix("/") { head += "/" }
        for (key, value) in zip(keys, values) where !value.isEmpty {
            query.append(key + "=" + encode(value))
        }
        return head + "?" + query.joined(separator: "&") + fragment
    }

    /// The utm_ parameters of any link, each with its warnings, and what the
    /// link as a whole is missing.
    static func inspect(_ link: String) -> (params: [UTMParam], missing: [String]) {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let mark = text.firstIndex(of: "?") else { return ([], text.isEmpty ? [] : ["utm_source", "utm_medium", "utm_campaign"]) }
        var query = String(text[text.index(after: mark)...])
        if let hash = query.firstIndex(of: "#") { query = String(query[..<hash]) }
        var params: [UTMParam] = []
        var counts: [String: Int] = [:]
        let pairs: [(String, String)] = query.split(separator: "&").map { pair in
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            let key = parts.first.flatMap { $0.removingPercentEncoding } ?? ""
            let raw = parts.count > 1 ? parts[1].replacingOccurrences(of: "+", with: " ") : ""
            return (key, raw.removingPercentEncoding ?? raw)
        }.filter { $0.0.lowercased().hasPrefix("utm_") }
        for (key, _) in pairs { counts[key.lowercased(), default: 0] += 1 }
        for (index, (key, value)) in pairs.enumerated() {
            var warnings: [String] = []
            if key != key.lowercased() { warnings.append("Key in capitals") }
            if value.isEmpty { warnings.append("Empty") }
            if value != value.lowercased() { warnings.append("Capital letter") }
            if value.contains(where: \.isWhitespace) { warnings.append("Space") }
            if (counts[key.lowercased()] ?? 0) > 1 { warnings.append("Duplicate") }
            params.append(UTMParam(key: key, value: value, warnings: warnings, index: index))
        }
        let present = Set(pairs.map { $0.0.lowercased() })
        let missing = ["utm_source", "utm_medium", "utm_campaign"].filter { !present.contains($0) }
        return (params, missing)
    }

    static func templates(from text: String?) -> [UTMTemplate] {
        guard let data = text?.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([UTMTemplate].self, from: data)) ?? []
    }

    static func text(of templates: [UTMTemplate]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(templates)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    /// A template saved under `name`: a new one, or the one of that name
    /// replaced in its place.
    static func saving(_ template: UTMTemplate, into list: [UTMTemplate]) -> [UTMTemplate] {
        var out = list
        if let at = out.firstIndex(where: { $0.name == template.name }) { out[at] = template } else { out.append(template) }
        return out
    }
}

// MARK: - QR code

enum QR {
    /// A QR code of `text` as a PNG, drawn by the Mac's own CoreImage: each
    /// module `scale` pixels, sharp, black on white, with the four-module
    /// white margin scanners need around it.
    static func png(for text: String, scale: Int = 12) -> Data? {
        guard let image = cgImage(for: text, scale: scale) else { return nil }
        let data = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(out, image, nil)
        return CGImageDestinationFinalize(out) ? data as Data : nil
    }

    static func cgImage(for text: String, scale: Int = 12) -> CGImage? {
        guard !text.isEmpty, let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage,
              let modules = CIContext(options: [.useSoftwareRenderer: true]).createCGImage(output, from: output.extent) else { return nil }
        let margin = 4
        let side = (modules.width + 2 * margin) * scale
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.interpolationQuality = .none
        context.draw(modules, in: CGRect(x: margin * scale, y: margin * scale, width: modules.width * scale, height: modules.height * scale))
        return context.makeImage()
    }
}

// MARK: - Speed

/// Google PageSpeed Insights (API v5), read into what the Speed tab shows.
/// Asked only from the tab's Check speed button: it sends the page's
/// address to Google, which loads the page itself on its own machines.
enum PageSpeed {
    enum Strategy: String, CaseIterable, Identifiable {
        case mobile, desktop
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    struct Metric: Equatable, Identifiable {
        let id: String
        let title: String
        let value: String
        let level: SEOCheck.Level
    }

    struct Opportunity: Equatable, Identifiable {
        let id: String
        let title: String
        /// "≈1.2 s" or "≈340 KB", what Lighthouse thinks fixing it saves.
        let savings: String
    }

    struct Report: Equatable {
        let strategy: Strategy
        /// Lighthouse's performance score, 0–100; nil when the run had none.
        let score: Int?
        let lab: [Metric]
        /// Chrome's real visitors over the last 28 days (loadingExperience);
        /// empty when Google hasn't enough of them.
        let field: [Metric]
        /// The field data is the whole site's, not enough for this page alone.
        let fieldIsSite: Bool
        let opportunities: [Opportunity]
    }

    enum Failure: Error, Equatable {
        /// Too many checks without a key (Google allows a few a minute).
        case quota
        /// The page isn't on the public internet, or Google couldn't load it.
        case notPublic(String)
        case badKey
        case other(String)

        var message: String {
            switch self {
            case .quota:
                return "Google's free checks are used up for now. Wait a minute, or add a free API key in Settings › Browsing › Pages › Marketing tools."
            case .notPublic(let why):
                return "Google couldn't load this page" + (why.isEmpty ? "" : " (\(why))") + ". PageSpeed checks only public pages: not ones behind a sign-in, on this Mac or on a private network."
            case .badKey:
                return "Google refused the PageSpeed API key. Check it in Settings › Browsing › Pages › Marketing tools, or remove it to check without one."
            case .other(let message):
                return "PageSpeed didn't answer: \(message)"
            }
        }
    }

    /// The address to ask, or nil for a page Google can't reach anyway, so
    /// a local or private address is never sent.
    static func request(for page: URL, strategy: Strategy, key: String?) -> URL? {
        guard isPublic(page) else { return nil }
        var parts = URLComponents(string: "https://www.googleapis.com/pagespeedonline/v5/runPagespeed")!
        parts.queryItems = [URLQueryItem(name: "url", value: page.absoluteString),
                            URLQueryItem(name: "strategy", value: strategy.rawValue),
                            URLQueryItem(name: "category", value: "performance")]
        if let key = key?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            parts.queryItems?.append(URLQueryItem(name: "key", value: key))
        }
        // A page address with + or & in its query must reach Google whole.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }

    /// http(s) on a name or address the internet can reach: not localhost,
    /// .local, .test, or a private, loopback or link-local IP.
    static func isPublic(_ page: URL) -> Bool {
        guard let scheme = page.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = page.host?.lowercased(), !host.isEmpty else { return false }
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") || host.hasSuffix(".test")
            || host.hasSuffix(".internal") || host.hasSuffix(".lan") || !host.contains(".") && !host.contains(":") { return false }
        if host.contains(":") { return !(host == "::1" || host.hasPrefix("fe80") || host.hasPrefix("fc") || host.hasPrefix("fd")) }
        let octets = host.split(separator: ".").compactMap { Int($0) }
        if octets.count == 4 {
            switch (octets[0], octets[1]) {
            case (10, _), (127, _), (0, _), (169, 254), (192, 168): return false
            case (172, 16...31), (100, 64...127): return false
            default: return true
            }
        }
        return true
    }

    /// Lighthouse's lab metrics, in the order PageSpeed's own page shows them.
    static let labAudits: [(id: String, title: String)] = [
        ("largest-contentful-paint", "Largest Contentful Paint (LCP)"),
        ("cumulative-layout-shift", "Cumulative Layout Shift (CLS)"),
        ("total-blocking-time", "Total Blocking Time (TBT)"),
        ("first-contentful-paint", "First Contentful Paint (FCP)"),
        ("speed-index", "Speed Index"),
    ]

    /// The three Core Web Vitals, as CrUX names them.
    static let fieldMetrics: [(id: String, title: String)] = [
        ("LARGEST_CONTENTFUL_PAINT_MS", "Largest Contentful Paint (LCP)"),
        ("INTERACTION_TO_NEXT_PAINT", "Interaction to Next Paint (INP)"),
        ("CUMULATIVE_LAYOUT_SHIFT_SCORE", "Cumulative Layout Shift (CLS)"),
    ]

    /// A response, good or not: `status` is the HTTP status.
    static func parse(_ data: Data, status: Int, strategy: Strategy) -> Result<Report, Failure> {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if let error = json["error"] as? [String: Any] ?? (status == 200 ? nil : [:]) {
            return .failure(failure(error, status: status))
        }
        guard let lighthouse = json["lighthouseResult"] as? [String: Any] else {
            return .failure(.other("no Lighthouse result"))
        }
        // A run that couldn't load the page still answers 200, with the
        // reason in runtimeError.
        if let runtime = lighthouse["runtimeError"] as? [String: Any], let code = runtime["code"] as? String, code != "NO_ERROR" {
            return .failure(.notPublic(code))
        }
        let categories = lighthouse["categories"] as? [String: Any]
        let performance = categories?["performance"] as? [String: Any]
        let score = (performance?["score"] as? Double).map { Int(($0 * 100).rounded()) }
        let audits = lighthouse["audits"] as? [String: Any] ?? [:]

        let lab: [Metric] = labAudits.compactMap { audit in
            guard let found = audits[audit.id] as? [String: Any] else { return nil }
            let value = (found["displayValue"] as? String ?? "–").replacingOccurrences(of: "\u{a0}", with: " ")
            return Metric(id: audit.id, title: audit.title, value: value, level: level(lighthouse: found["score"] as? Double))
        }

        let experience = json["loadingExperience"] as? [String: Any] ?? [:]
        let metrics = experience["metrics"] as? [String: Any] ?? [:]
        let field: [Metric] = fieldMetrics.compactMap { metric in
            guard let found = metrics[metric.id] as? [String: Any], let percentile = found["percentile"] as? Double else { return nil }
            let value = metric.id == "CUMULATIVE_LAYOUT_SHIFT_SCORE"
                ? String(format: "%.2f", percentile / 100)   // CrUX gives CLS × 100
                : duration(ms: percentile)
            return Metric(id: metric.id, title: metric.title, value: value, level: level(crux: found["category"] as? String))
        }

        return .success(Report(strategy: strategy, score: score, lab: lab, field: field,
                               fieldIsSite: experience["origin_fallback"] as? Bool ?? false,
                               opportunities: opportunities(audits)))
    }

    private static func failure(_ error: [String: Any], status: Int) -> Failure {
        let message = error["message"] as? String ?? ""
        let reason = error["status"] as? String ?? ""
        let code = error["code"] as? Int ?? status
        let lower = message.lowercased()
        if code == 429 || reason == "RESOURCE_EXHAUSTED" || lower.contains("quota") { return .quota }
        if lower.contains("api key") || reason == "PERMISSION_DENIED" && lower.contains("key") { return .badKey }
        // "Lighthouse returned error: FAILED_DOCUMENT_REQUEST. …": the code
        // alone says it.
        if let range = message.range(of: #"[A-Z][A-Z_]{4,}"#, options: .regularExpression),
           lower.contains("lighthouse") || lower.contains("unable to") || lower.contains("document") {
            return .notPublic(String(message[range]))
        }
        if lower.contains("unable to process") || lower.contains("failed to load") { return .notPublic("") }
        return .other(message.isEmpty ? "HTTP \(code)" : message)
    }

    /// What Lighthouse would save most time with, worst first: audits that
    /// fall short (score under 0.9) and name a saving, in milliseconds
    /// (older runs: details.overallSavingsMs; newer insights: metricSavings)
    /// or else in bytes.
    static func opportunities(_ audits: [String: Any], count: Int = 5) -> [Opportunity] {
        var found: [(Opportunity, ms: Double, bytes: Double)] = []
        for (id, value) in audits {
            guard let audit = value as? [String: Any], let title = audit["title"] as? String else { continue }
            guard let score = audit["score"] as? Double, score < 0.9 else { continue }
            if labAudits.contains(where: { $0.id == id }) { continue }
            let details = audit["details"] as? [String: Any] ?? [:]
            let saved = audit["metricSavings"] as? [String: Any] ?? [:]
            let ms = max(details["overallSavingsMs"] as? Double ?? 0,
                         saved["LCP"] as? Double ?? 0, saved["FCP"] as? Double ?? 0, saved["TBT"] as? Double ?? 0)
            let bytes = details["overallSavingsBytes"] as? Double ?? 0
            guard ms > 0 || bytes > 0 else { continue }
            let savings = ms > 0 ? "≈" + duration(ms: ms) : "≈" + size(bytes: bytes)
            found.append((Opportunity(id: id, title: title, savings: savings), ms, bytes))
        }
        return found.sorted { a, b in a.ms != b.ms ? a.ms > b.ms : a.bytes != b.bytes ? a.bytes > b.bytes : a.0.id < b.0.id }
            .prefix(count).map(\.0)
    }

    /// Lighthouse's own bands: 0.9 and up passes, 0.5 needs work.
    static func level(lighthouse score: Double?) -> SEOCheck.Level {
        guard let score else { return .info }
        return score >= 0.9 ? .good : score >= 0.5 ? .warn : .bad
    }

    static func level(crux category: String?) -> SEOCheck.Level {
        switch category {
        case "FAST": return .good
        case "AVERAGE": return .warn
        case "SLOW": return .bad
        default: return .info
        }
    }

    /// The chip's word for a field metric: CrUX's own three.
    static func cruxLabel(_ level: SEOCheck.Level) -> String {
        switch level {
        case .good: return "Fast"
        case .warn: return "Average"
        case .bad: return "Slow"
        case .info: return "–"
        }
    }

    static func duration(ms: Double) -> String {
        ms >= 1000 ? String(format: "%.1f s", ms / 1000) : "\(Int(ms.rounded())) ms"
    }

    static func size(bytes: Double) -> String {
        if bytes >= 1_000_000 { return String(format: "%.1f MB", bytes / 1_000_000) }
        return "\(max(1, Int((bytes / 1000).rounded()))) KB"
    }
}

/// This Mac's own timings for the page in front, from its Performance API
/// (MarketingPanel.timingScript): measured here, for this visit, so warm
/// caches and a fast connection show. Nothing is sent anywhere.
struct LocalTimings: Equatable {
    let lines: [(title: String, value: String)]

    static func == (a: LocalTimings, b: LocalTimings) -> Bool {
        a.lines.map(\.title) == b.lines.map(\.title) && a.lines.map(\.value) == b.lines.map(\.value)
    }

    static func build(from facts: [String: Any]) -> LocalTimings? {
        func number(_ key: String) -> Double? { (facts[key] as? Double).flatMap { $0 > 0 ? $0 : nil } }
        var lines: [(String, String)] = []
        if let load = number("load") { lines.append(("Load time", PageSpeed.duration(ms: load))) }
        else if number("ready") != nil { lines.append(("Load time", "Still loading")) }
        if let ready = number("ready") { lines.append(("Page ready (DOMContentLoaded)", PageSpeed.duration(ms: ready))) }
        if let first = number("firstByte") { lines.append(("First byte", PageSpeed.duration(ms: first))) }
        if let paint = number("fcp") { lines.append(("First paint with content", PageSpeed.duration(ms: paint))) }
        if let bytes = number("bytes") { lines.append(("Transferred", PageSpeed.size(bytes: bytes))) }
        if let requests = facts["requests"] as? Int, requests > 0 { lines.append(("Requests", "\(requests)")) }
        return lines.isEmpty ? nil : LocalTimings(lines: lines)
    }
}
