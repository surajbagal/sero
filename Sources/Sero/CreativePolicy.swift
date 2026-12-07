import Foundation

// Sero 1.4: rejection risk. The creative's own words (read off it, and
// heard in a video) and the ad text pasted beside it, matched against
// phrases that often get Meta and Google ads rejected or limited, with
// India's rules as packs: health claims in the words of the Drugs and Magic
// Remedies (Objectionable Advertisements) Act 1954, a RERA registration on
// real estate, the risk disclaimer on finance, and terms on an offer.
//
// A risk warning, not a guarantee: the platforms' reviewers decide, and
// these lists catch common patterns only. Sources: Meta Advertising
// Standards (transparency.meta.com/policies/ad-standards: personal
// attributes, health and wellness, unacceptable business practices) and
// Google Ads policies (support.google.com/adspolicy: misleading content,
// healthcare and medicines, financial services); the DMR Act 1954 and its
// schedule; RERA 2016 s.11(2) (the registration number on every ad); SEBI's
// and AMFI's mutual fund disclaimer.

/// The ad's own text, pasted in by hand.
struct AdText: Equatable, Sendable {
    var primary = ""
    var headline = ""

    var isEmpty: Bool { primary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && headline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

enum PolicyCategory: String, CaseIterable, Identifiable, Sendable {
    case general, health, realEstate, finance, shopping, education

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .health: return "Health clinic"
        case .realEstate: return "Real estate"
        case .finance: return "Finance"
        case .shopping: return "Shopping and offers"
        case .education: return "Education"
        }
    }

    /// Words that suggest it, for the picker's guess.
    var signs: [String] {
        switch self {
        case .general: return []
        case .health: return ["clinic", "doctor", "dr.", "dr ", "treatment", "homeopathy", "ayurved", "skin", "hair", "acne", "diabetes",
                              "weight", "pain", "health", "dental", "therapy", "consult", "hospital", "physio", "cure", "patients"]
        case .realEstate: return ["bhk", "flat", "flats", "apartment", "villa", "plot", "possession", "sq ft", "sq. ft", "sqft", "carpet area",
                                  "township", "rera", "realty", "builder", "homes", "residences"]
        case .finance: return ["loan", "emi", "mutual fund", "sip", "invest", "returns", "stock", "trading", "insurance", "credit card",
                               "interest", "nifty", "crypto", "demat", "fd ", "fixed deposit"]
        case .shopping: return ["sale", "off", "offer", "discount", "shop", "buy", "cashback", "free delivery", "coupon", "deal", "₹", "rs."]
        case .education: return ["course", "admission", "coaching", "classes", "neet", "jee", "upsc", "certificate", "batch", "enrol"]
        }
    }

    /// The likeliest category for these words, or general.
    static func suggest(_ text: String) -> PolicyCategory {
        let lower = " " + text.lowercased() + " "
        let scored = allCases.filter { $0 != .general }.map { category in
            (category, category.signs.reduce(0) { $0 + (lower.contains($1) ? 1 : 0) })
        }
        guard let best = scored.max(by: { $0.1 < $1.1 }), best.1 >= 2 else { return .general }
        // A shop's words show up in most ads; only a clear lead wins it.
        if best.0 == .shopping, let second = scored.filter({ $0.0 != .shopping }).max(by: { $0.1 < $1.1 }), second.1 >= 2 {
            return second.0
        }
        return best.0
    }
}

/// One rule: a phrase that tends to get ads rejected, why, and what to say
/// instead.
struct PolicyRule: Sendable {
    let id: String
    let pattern: NSRegularExpression
    let reason: String
    let level: SEOCheck.Level
    /// Where it applies; empty: everywhere.
    let categories: Set<PolicyCategory>
    let india: Bool
    /// What to try instead, when there's a plain swap.
    let instead: String

    init(_ id: String, _ pattern: String, _ reason: String, _ level: SEOCheck.Level = .bad,
         categories: Set<PolicyCategory> = [], india: Bool = false, instead: String = "") {
        self.id = id
        self.pattern = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        self.reason = reason
        self.level = level
        self.categories = categories
        self.india = india
        self.instead = instead
    }
}

struct PolicyHit: Equatable, Sendable {
    let rule: String
    let phrase: String
    let reason: String
    let level: SEOCheck.Level
    let instead: String
}

struct PolicyResult: Sendable {
    enum Risk: Sendable {
        case low, medium, high
        var label: String { self == .high ? "High risk" : self == .medium ? "Some risk" : "Low risk" }
        var level: SEOCheck.Level { self == .high ? .bad : self == .medium ? .warn : .good }
    }

    var hits: [PolicyHit]
    /// Category lines: what an ad of this kind should show, and whether it does.
    var category: [CCheck]
    /// Ad text against the placement's limits.
    var lengths: [CCheck]

    var risk: Risk { hits.contains { $0.level == .bad } ? .high : hits.isEmpty ? .low : .medium }

    var score: Int {
        let bad = hits.filter { $0.level == .bad }.count + category.filter { $0.level == .bad }.count
        let warn = hits.filter { $0.level == .warn }.count + category.filter { $0.level == .warn }.count
        return max(0, 100 - 30 * bad - 12 * warn)
    }

    var checks: [CCheck] {
        hits.enumerated().map { index, hit in
            CCheck(id: "policy.\(index)", title: "\"\(CreativeText.short(hit.phrase, 34))\" · \(hit.reason)", level: hit.level,
                   chip: hit.level == .bad ? "Change" : hit.rule == "offer.terms" ? "Add" : "Reword",
                   fix: hit.instead.isEmpty ? "\"\(CreativeText.short(hit.phrase, 34))\" can get the ad rejected (\(hit.reason))."
                       : "\"\(CreativeText.short(hit.phrase, 34))\" can get the ad rejected. \(hit.instead)")
        } + category.filter { $0.level != .good && $0.level != .info } + lengths.filter { $0.level != .good }
    }
}

enum AdPolicy {
    static let rules: [PolicyRule] = [
        // Meta and Google, everywhere.
        PolicyRule("personal.are-you", #"\b(are you|do you (suffer|have|struggle)|suffering from|struggling with)\b[^.?!\n]{0,40}"#,
                   "personal attributes", .warn, instead: "Speak about the offer, not the reader: \"Skin troubles? We can help.\""),
        PolicyRule("personal.your", #"\byour (debt|weight|acne|pimples|diabetes|credit score|depression|anxiety|hair loss|baldness|infertility|belly fat|bad credit)\b"#,
                   "personal attributes", .warn, instead: "Say what you offer instead of what the reader has."),
        PolicyRule("claim.guarantee", #"\b(guaranteed?|100\s?% (results?|guaranteed|success|safe|effective|natural)|risk[- ]free|no risk|instant results?|overnight results?)\b"#,
                   "guaranteed results", instead: "Drop the guarantee, or say what it is based on."),
        PolicyRule("claim.before-after", #"\bbefore\s*(and|&|/|-|vs\.?)\s*after\b"#, "before and after", instead: "Show the product or the process, not a before and after."),
        PolicyRule("health.cure", #"\b(cures?|cured|curing|permanent(ly)?\s+(cure|solution|relief|treatment|results?)|miracle|magic(al)?\s+(cure|remedy|pill)|no side[- ]effects?|lose \d+\s?(kg|kgs|kilos|pounds|lbs))\b"#,
                   "sensational health claim", categories: [], instead: "Try \"care\", \"support\" or \"help with\" in place of a cure."),
        PolicyRule("health.permanent", #"\bpermanent(ly)?\b"#, "a claim of permanent results", .warn, categories: [.health], instead: "Say \"lasting\" only with evidence, or leave it out."),
        PolicyRule("health.100", #"\b100\s?%"#, "an absolute claim", .warn, categories: [.health], instead: "Avoid 100% in a health ad."),
        PolicyRule("finance.returns", #"\b(guaranteed|assured|fixed|sure[- ]shot)\s+(returns?|profits?|income)\b|\bdouble your money\b"#,
                   "guaranteed returns", categories: [.finance], instead: "No promised returns: past performance at most, with the disclaimer."),
        // India: the DMR Act's schedule, in an ad's words.
        PolicyRule("india.dmr", #"\b(cure|treat(s|ment)?|heal|remedy|get rid of|reverse)\b[^.\n]{0,30}\b(diabetes|cancer|obesity|infertility|impotence|sterility|asthma|arthritis|paralysis|epilepsy|blood pressure|hypertension|kidney stones?|piles|leucoderma|cataract|baldness|premature ageing|fairness|height)\b"#,
                   "health claim the Drugs and Magic Remedies Act bars", categories: [.health], india: true,
                   instead: "Name the service (a consultation, a check-up), not a disease it treats."),
        PolicyRule("india.fairness", #"\b(fair(ness)?|whiten(ing)?|lighten(ing)?)\s+(skin|cream|complexion|treatment)\b"#,
                   "fairness claim (DMR Act, ASCI)", categories: [.health, .shopping], india: true, instead: "Talk about healthy or even skin, not fairer skin."),
    ]

    static let terms = try! NSRegularExpression(pattern: #"t\s?&\s?c|t\s?and\s?c|terms\s?(and|&)\s?conditions|conditions apply|\*\s?(t|terms|conditions)|offer valid"#, options: [.caseInsensitive])
    static let offer = try! NSRegularExpression(pattern: #"\b\d{1,3}\s?%\s?off\b|\bflat\s+\d|\b(free|discount|cashback|sale|offer|deal|coupon|bogo|buy \d+ get \d+)\b"#, options: [.caseInsensitive])
    /// RERA numbers: Maharashtra's P5…, Karnataka's PRM/KA/RERA/…, and
    /// the word RERA with a registration after it.
    static let rera = try! NSRegularExpression(pattern: #"\bP5\d{10}\b|\bPRM/[A-Z]{2}/RERA/[\w/]+|\bRERA\s*(reg(istration)?\.?\s*)?(no\.?|number|#|:)?\s*[:\-]?\s*[A-Z0-9][A-Z0-9/\-]{5,}"#, options: [.caseInsensitive])
    static let marketRisk = try! NSRegularExpression(pattern: #"subject to market risks?|read (all )?(the )?(scheme|offer) (related )?documents|investments? (are|is) subject to|t\s?&\s?c apply|terms (and|&) conditions"#, options: [.caseInsensitive])
    static let doctor = try! NSRegularExpression(pattern: #"\bdr\.?\s+[a-z]{2,}"#, options: [.caseInsensitive])
    static let registration = try! NSRegularExpression(pattern: #"\b(reg(istration)?\.?\s*(no\.?|number)?|mci|nmc|bams|bhms|mbbs|md)\b"#, options: [.caseInsensitive])

    static func found(_ regex: NSRegularExpression, _ text: String) -> String? {
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else { return nil }
        return String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func check(creativeText: String, adText: AdText, placement: AdPlacement, category: PolicyCategory, india: Bool) -> PolicyResult {
        let all = [creativeText, adText.headline, adText.primary].filter { !$0.isEmpty }.joined(separator: "\n")
        var hits: [PolicyHit] = []
        var phrases = Set<String>()
        for rule in rules where (rule.categories.isEmpty || rule.categories.contains(category)) && (!rule.india || india) {
            guard let phrase = found(rule.pattern, all), phrases.insert(phrase.lowercased()).inserted,
                  !hits.contains(where: { $0.phrase.lowercased().contains(phrase.lowercased()) }) else { continue }
            // A health rule and the DMR one on the same words: the stronger reason.
            hits.append(PolicyHit(rule: rule.id, phrase: phrase, reason: rule.reason, level: rule.level, instead: rule.instead))
        }
        if let deal = found(offer, all), found(terms, all) == nil {
            hits.append(PolicyHit(rule: "offer.terms", phrase: deal, reason: "an offer with no \"T&C apply\"", level: .warn,
                                  instead: "Add \"T&C apply\" to the offer."))
        }
        return PolicyResult(hits: hits, category: categoryLines(all, category: category, india: india),
                            lengths: lengths(adText, placement))
    }

    /// What an ad of this category should show.
    static func categoryLines(_ text: String, category: PolicyCategory, india: Bool) -> [CCheck] {
        var out: [CCheck] = []
        let beforeAfter = found(rules.first { $0.id == "claim.before-after" }!.pattern, text) != nil
        switch category {
        case .health:
            out.append(beforeAfter ? CCheck(id: "cat.ba", title: "Before and after", level: .bad, chip: "Remove", fix: "Health ads can't show a before and after.")
                                   : CCheck(id: "cat.ba", title: "No before/after", level: .good, chip: "Good"))
            if india {
                let named = found(doctor, text) != nil && found(registration, text) != nil
                out.append(named ? CCheck(id: "cat.doctor", title: "Doctor's name and registration", level: .good, chip: "Shown")
                                 : CCheck(id: "cat.doctor", title: "Doctor's name and registration", level: .info, chip: "Not seen"))
            }
        case .realEstate where india:
            out.append(found(rera, text) != nil
                       ? CCheck(id: "cat.rera", title: "RERA registration number", level: .good, chip: "Shown")
                       : CCheck(id: "cat.rera", title: "RERA registration number", level: .bad, chip: "Missing",
                                fix: "Show the project's RERA registration number and the RERA website: every real estate ad in India needs both."))
        case .finance:
            out.append(found(marketRisk, text) != nil
                       ? CCheck(id: "cat.risk", title: "Risk disclaimer", level: .good, chip: "Shown")
                       : CCheck(id: "cat.risk", title: "Risk disclaimer", level: india ? .bad : .warn, chip: "Missing",
                                fix: india ? "Add \"Mutual fund investments are subject to market risks, read all scheme related documents carefully.\""
                                           : "Add the risk disclaimer your regulator asks for."))
        default:
            break
        }
        return out
    }

    static func lengths(_ ad: AdText, _ placement: AdPlacement) -> [CCheck] {
        var out: [CCheck] = []
        let headline = ad.headline.trimmingCharacters(in: .whitespacesAndNewlines)
        let primary = ad.primary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !headline.isEmpty {
            let over = headline.count > placement.headlineLimit
            out.append(CCheck(id: "len.headline", title: "Headline \(headline.count) of \(placement.headlineLimit) characters", level: over ? .warn : .good,
                              chip: over ? "Too long" : "Good", fix: over ? "Shorten the headline to \(placement.headlineLimit) characters for \(placement.title)." : ""))
        }
        if !primary.isEmpty {
            let over = primary.count > placement.textLimit
            out.append(CCheck(id: "len.primary", title: "Primary text \(primary.count) characters, \(placement.textLimit) shown", level: over ? .warn : .good,
                              chip: over ? "Cut off" : "Good",
                              fix: over ? "Put the point in the first \(placement.textLimit) characters: \(placement.title) cuts the rest behind \"more\"." : ""))
        }
        return out
    }
}
