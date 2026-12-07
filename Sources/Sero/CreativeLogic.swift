import Foundation

// Sero 1.4: the Creative Checker's logic that needs no framework: what was
// found where, what the app hides, what reads on a phone, where attention
// goes, the scores, the fixes and the report. Vision, AVFoundation and
// Speech fill in a CreativeFacts (CreativeAnalysis.swift); everything here
// turns facts into findings, so the tests drive it with made-up facts and
// generated pictures. The rules' numbers are in CreativeSpecs.swift.

/// The file being checked.
struct CreativeFile: Equatable, Sendable {
    var name: String
    /// Lowercased, no dot: "png", "mp4".
    var type: String
    var bytes: Int
    var width: Int
    var height: Int
    var isVideo: Bool
    var duration: Double? = nil

    var ratioLabel: String {
        for ratio in [AdRatio.vertical, .portrait, .square, .wide, .landscape, .tall] where ratio.matches(width: width, height: height) {
            return ratio.label
        }
        guard width > 0, height > 0 else { return "" }
        let g = CreativeText.gcd(width, height)
        return "\(width / g):\(height / g)"
    }

    /// "1080 × 1920 · 9:16 · PNG · 1.8 MB", the line under the name.
    var summary: String {
        var parts = ["\(width) × \(height)", ratioLabel, type.uppercased(), CreativeText.bytes(bytes)]
        if let duration { parts.append(CreativeText.clock(duration)) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// One thing found on the creative.
struct CreativeItem: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable { case text, face, logo, object }
    enum Role: String, Sendable { case headline, price, cta, brand, other }

    var id: Int
    var kind: Kind
    var rect: UnitRect
    var text: String = ""
    /// WCAG contrast of the text against what is behind it.
    var contrast: Double? = nil
    var role: Role = .other
    /// Seconds into a video; nil on an image.
    var time: Double? = nil

    /// What a finding calls it.
    var name: String {
        switch kind {
        case .text: return "\"" + CreativeText.short(text) + "\""
        case .face: return "A face"
        case .logo: return text.isEmpty ? "The logo" : "The logo \"" + CreativeText.short(text, 12) + "\""
        case .object: return "The product"
        }
    }
}

/// A grid of values 0–1, row by row from the top: attention, or luminance.
struct Grid: Equatable, Sendable {
    let width: Int
    let height: Int
    var values: [Swift.Float]

    init(width: Int, height: Int, values: [Swift.Float]) {
        self.width = width
        self.height = height
        self.values = values
    }

    func at(_ x: Int, _ y: Int) -> Swift.Float { values[y * width + x] }

    /// The cells inside `rect`.
    func cells(in rect: UnitRect) -> [Swift.Float] {
        guard width > 0, height > 0 else { return [] }
        let x0 = max(0, Int((rect.x * Double(width)).rounded(.down)))
        let y0 = max(0, Int((rect.y * Double(height)).rounded(.down)))
        let x1 = min(width, max(x0 + 1, Int((rect.maxX * Double(width)).rounded(.up))))
        let y1 = min(height, max(y0 + 1, Int((rect.maxY * Double(height)).rounded(.up))))
        guard x0 < x1, y0 < y1 else { return [] }
        var out: [Swift.Float] = []
        out.reserveCapacity((x1 - x0) * (y1 - y0))
        for y in y0..<y1 { for x in x0..<x1 { out.append(at(x, y)) } }
        return out
    }

    func sum(in rect: UnitRect) -> Double { cells(in: rect).reduce(0) { $0 + Double($1) } }
    var total: Double { values.reduce(0) { $0 + Double($1) } }

    /// The mean of a band `depth` deep along all four edges.
    func edgeMean(depth: Double = 0.02) -> Double {
        let bands = [UnitRect(0, 0, 1, depth), UnitRect(0, 1 - depth, 1, depth), UnitRect(0, 0, depth, 1), UnitRect(1 - depth, 0, depth, 1)]
        let cells = bands.flatMap { self.cells(in: $0) }
        return cells.isEmpty ? 0 : cells.reduce(0) { $0 + Double($1) } / Double(cells.count)
    }
}

/// Everything the frameworks found, for one creative.
struct CreativeFacts: Sendable {
    var file: CreativeFile
    /// On an image; on a video, the first frame's.
    var found: [CreativeItem] = []
    /// Attention, from Apple's saliency.
    var heat: Grid? = nil
    /// Relative luminance (linear, 0–1), small.
    var luma: Grid? = nil
    /// Where the salient objects are.
    var objects: [UnitRect] = []
    var video: VideoFacts? = nil
    /// Text recognition ran in these languages.
    var languages: [String] = []
}

// MARK: - text helpers

enum CreativeText {
    static func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? max(1, a) : gcd(b, a % b) }

    static func bytes(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1f MB", Double(count) / 1_000_000) }
        if count >= 1_000 { return "\(Int((Double(count) / 1_000).rounded())) KB" }
        return "\(count) bytes"
    }

    /// 0:07, 1:02:03.
    static func clock(_ seconds: Double) -> String {
        let whole = max(0, Int(seconds.rounded(.down)))
        let h = whole / 3600, m = (whole % 3600) / 60, s = whole % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// One decimal under 10 s: "1.4 s", "12 s".
    static func seconds(_ value: Double) -> String {
        value < 10 ? String(format: "%.1f s", value) : "\(Int(value.rounded())) s"
    }

    /// At most `limit` characters, with an ellipsis.
    static func short(_ text: String, _ limit: Int = 28) -> String {
        let clean = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return clean.count <= limit ? clean : String(clean.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    static func words(_ text: String) -> Int { text.split(whereSeparator: { $0.isWhitespace }).count }

    /// The same text read twice (two frames, two passes) counts once.
    static func key(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }

    // Currency or a number with money around it: ₹499, Rs. 499, $20, 50% off, 1,999/-.
    static let price = try! NSRegularExpression(
        pattern: #"(₹|rs\.?|inr|\$|€|£|¥)\s?\d[\d,.]*|\d[\d,.]*\s?(/-|rs\b|inr\b|usd\b|%\s?off)|\b\d+\s?%"#,
        options: [.caseInsensitive])
    static let cta = try! NSRegularExpression(
        pattern: #"\b(book|shop|buy|order|call|whats\s?app|sign\s?up|register|enrol|enroll|download|install|learn more|get (it|yours|started|a quote)|visit|apply|subscribe|claim|try|dm us|message us|contact|join|swipe up|tap)\b"#,
        options: [.caseInsensitive])

    static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// A price is currency, or a number of two digits or more in a short
    /// line ("499 consult", "Only 999").
    static func isPrice(_ text: String) -> Bool {
        matches(price, text) || words(text) <= 4 && matches(number, text)
    }
    static let number = try! NSRegularExpression(pattern: #"\b\d{2,}[\d,]*\b"#)

    /// What Vision reads off a creative, tidied: the rupee sign it often
    /// takes for a dot or a bullet comes back as ₹.
    static func cleanRead(_ text: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        return rupee.stringByReplacingMatches(in: text, range: range, withTemplate: "₹")
    }
    /// A dot or bullet right before a number of two digits or more, at the
    /// start or after a space: "·499", "Only ·499".
    static let rupee = try! NSRegularExpression(pattern: #"(?<=^|\s)[·•∙*]\s?(?=\d{2,})"#)
    static func isCTA(_ text: String) -> Bool { matches(cta, text) }
}

// MARK: - roles

enum CreativeRoles {
    /// Price for currency or numbers, CTA for an action, the brand for its
    /// name, the headline for the largest other text.
    static func assign(_ found: [CreativeItem], brand: String = "") -> [CreativeItem] {
        var out = found
        let brandKey = CreativeText.key(brand)
        for index in out.indices where out[index].kind == .text {
            let text = out[index].text
            if !brandKey.isEmpty, brandKey.count >= 2, CreativeText.key(text).contains(brandKey) {
                out[index].role = .brand
            } else if CreativeText.isPrice(text) {
                out[index].role = .price
            } else if CreativeText.isCTA(text) {
                out[index].role = .cta
            } else {
                out[index].role = .other
            }
        }
        let headline = out.indices.filter { out[$0].kind == .text && out[$0].role == .other && CreativeText.words(out[$0].text) >= 1 }
            .max { out[$0].rect.h < out[$1].rect.h }
        if let headline { out[headline].role = .headline }
        return out
    }

    /// A logo: a small mark near an edge or a corner. A word or two of
    /// short text there first (a wordmark like "DR"), else a small salient
    /// object that isn't text. Returns the text's id when it is one.
    static func guessLogo(objects: [UnitRect], found: [CreativeItem]) -> (rect: UnitRect, textID: Int?)? {
        func edge(_ r: UnitRect) -> Bool { r.x < 0.15 || r.maxX > 0.85 || r.y < 0.15 || r.maxY > 0.85 }
        let texts = found.filter { $0.kind == .text }
        if let brand = texts.first(where: { $0.role == .brand }) { return (brand.rect, brand.id) }
        if let mark = texts.filter({ CreativeText.words($0.text) <= 2 && $0.text.count <= 12 && $0.rect.area < 0.01 && edge($0.rect)
                                     && !CreativeText.isPrice($0.text) && !CreativeText.isCTA($0.text) })
            .min(by: { $0.rect.area < $1.rect.area }) {
            // The mark around the word, when an object holds it.
            let around = objects.first { mark.rect.covered(by: $0) > 0.8 && $0.area < 0.03 }
            return (around ?? mark.rect, mark.id)
        }
        let mark = objects.filter { object in
            object.area < 0.03 && object.area > 0.0004 && edge(object)
                && !texts.contains { $0.rect.covered(by: object) > 0.5 || object.covered(by: $0.rect) > 0.5 }
        }.min { $0.area < $1.area }
        return mark.map { ($0, nil) }
    }
}

// MARK: - checks

/// A line on a card: what, a short value, its chip and the fix.
struct CCheck: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let level: SEOCheck.Level
    let chip: String
    /// One sentence for "Fix these first"; empty when nothing to fix.
    var fix: String = ""
    /// Seconds into a video, for Jump to.
    var time: Double? = nil
    /// The item to outline on the preview.
    var rect: UnitRect? = nil
}

enum CreativeScore {
    static func score(_ checks: [CCheck]) -> Int? {
        let points = checks.compactMap(\.level.points)
        guard !points.isEmpty else { return nil }
        return Int((100 * points.reduce(0, +) / Double(points.count)).rounded())
    }

    /// A card's chip: Good, Needs work, or "2 problems".
    static func headline(_ checks: [CCheck]) -> (String, SEOCheck.Level) {
        let bad = checks.filter { $0.level == .bad }.count
        if bad > 0 { return (bad == 1 ? "1 problem" : "\(bad) problems", .bad) }
        if checks.contains(where: { $0.level == .warn }) { return ("Needs work", .warn) }
        return ("Good", .good)
    }

    /// The worst first, problems before warnings, at most `count`.
    static func fixFirst(_ checks: [CCheck], count: Int = 3) -> [CCheck] {
        checks.enumerated().filter { ($0.element.level == .bad || $0.element.level == .warn) && !$0.element.fix.isEmpty }
            .sorted { a, b in a.element.level != b.element.level ? a.element.level > b.element.level : a.offset < b.offset }
            .prefix(count).map(\.element)
    }
}

/// A crop that would make the creative fit.
struct CropSuggestion: Equatable, Sendable {
    let placement: String
    let ratio: String
    /// In fractions of the creative.
    let rect: UnitRect
    let width: Int
    let height: Int

    var line: String { "\(placement): crop to \(width) × \(height) (\(ratio))" }
}

enum Fit {
    /// The largest crop of `ratio` inside width × height, centred on
    /// `focus` (where attention is) as far as the edges allow.
    static func crop(width: Int, height: Int, to ratio: AdRatio, focus: (x: Double, y: Double) = (0.5, 0.5), placement: String) -> CropSuggestion {
        let w = Double(width), h = Double(height)
        var cw = w, ch = w / ratio.value
        if ch > h { ch = h; cw = h * ratio.value }
        let cx = min(max(focus.x * w - cw / 2, 0), w - cw)
        let cy = min(max(focus.y * h - ch / 2, 0), h - ch)
        return CropSuggestion(placement: placement, ratio: ratio.label,
                              rect: UnitRect(cx / w, cy / h, cw / w, ch / h), width: Int(cw.rounded()), height: Int(ch.rounded()))
    }

    /// Size, aspect, file type and file size against one placement, and the
    /// crops for the chosen placements it doesn't fit.
    static func checks(_ file: CreativeFile, _ placement: AdPlacement) -> [CCheck] {
        var out: [CCheck] = []
        let size = "\(file.width) × \(file.height)"
        // What it takes.
        if file.isVideo, !placement.takesVideo {
            out.append(CCheck(id: "fit.kind", title: "\(placement.title) takes images, not video", level: .bad, chip: "Image only",
                              fix: "\(placement.title) runs images: use a still from this video."))
        } else if !file.isVideo, !placement.takesImages {
            out.append(CCheck(id: "fit.kind", title: "\(placement.title) runs video only", level: .bad, chip: "Video only",
                              fix: "\(placement.title) runs videos: turn this into a short video."))
        }
        // Size and aspect.
        if !placement.sizes.isEmpty {
            let exact = placement.sizes.contains { $0.w == file.width && $0.h == file.height }
            let double = placement.sizes.contains { $0.w * 2 == file.width && $0.h * 2 == file.height }
            if exact || double {
                out.append(CCheck(id: "fit.size", title: "Size \(size)\(double ? " (2× for sharp screens)" : "")", level: .good, chip: "Good"))
            } else {
                let near = nearestSize(file, placement.sizes)
                out.append(CCheck(id: "fit.size", title: "Size \(size) isn't a display size", level: .bad, chip: "Resize",
                                  fix: "Make it \(near.w) × \(near.h), the nearest Google Display size."))
            }
        } else {
            let fits = placement.ratios.first { $0.matches(width: file.width, height: file.height) }
            if let fits {
                let soft = file.width < placement.least.w || file.height < placement.least.h
                out.append(CCheck(id: "fit.size", title: "Size \(size), \(fits.label)", level: soft ? .warn : .good, chip: soft ? "Low resolution" : "Good",
                                  fix: soft ? "Export at \(placement.best.w) × \(placement.best.h) or larger; this will look soft." : ""))
            } else if let best = placement.ratios.first {
                out.append(CCheck(id: "fit.size", title: "Size \(size), \(file.ratioLabel) isn't \(placement.ratios.map(\.label).joined(separator: " or "))",
                                  level: .bad, chip: "Crop",
                                  fix: "Make it \(placement.best.w) × \(placement.best.h) (\(best.label)) for \(placement.title)."))
            }
        }
        // File type and size.
        let types = file.isVideo ? placement.videoTypes : placement.imageTypes
        let limit = file.isVideo ? placement.videoBytes : placement.imageBytes
        if !types.isEmpty {
            if !types.contains(file.type) {
                out.append(CCheck(id: "fit.type", title: "File \(file.type.uppercased()) isn't taken", level: .bad, chip: "Convert",
                                  fix: "Save it as \(types.first!.uppercased()) for \(placement.title)."))
            } else if let limit, file.bytes > limit {
                out.append(CCheck(id: "fit.type", title: "File \(file.type.uppercased()), \(CreativeText.bytes(file.bytes)) is over \(CreativeText.bytes(limit))",
                                  level: .bad, chip: "Too big",
                                  fix: "Bring the file under \(CreativeText.bytes(limit)) for \(placement.title)."))
            } else if file.isVideo, file.bytes < placement.leastVideoBytes {
                out.append(CCheck(id: "fit.type", title: "File \(CreativeText.bytes(file.bytes)) is under \(CreativeText.bytes(placement.leastVideoBytes))",
                                  level: .bad, chip: "Too small", fix: "Export at a higher quality for \(placement.title)."))
            } else {
                out.append(CCheck(id: "fit.type", title: "File \(file.type.uppercased()), \(CreativeText.bytes(file.bytes))", level: .good, chip: "Good"))
            }
        }
        // Length.
        if file.isVideo, let duration = file.duration, let range = placement.seconds {
            if duration < range.lowerBound {
                out.append(CCheck(id: "fit.length", title: "Length \(CreativeText.seconds(duration)) is under \(Int(range.lowerBound)) s", level: .bad, chip: "Too short",
                                  fix: "Make the video at least \(Int(range.lowerBound)) s for \(placement.title)."))
            } else if duration > range.upperBound {
                out.append(CCheck(id: "fit.length", title: "Length \(CreativeText.seconds(duration)) is over \(lengthLabel(range.upperBound))", level: .bad, chip: "Too long",
                                  fix: "Cut the video to \(lengthLabel(range.upperBound)) for \(placement.title)."))
            } else {
                out.append(CCheck(id: "fit.length", title: "Length \(CreativeText.seconds(duration))", level: .good, chip: "Fits"))
            }
        }
        return out
    }

    static func lengthLabel(_ seconds: Double) -> String {
        seconds >= 120 ? "\(Int(seconds / 60)) min" : "\(Int(seconds)) s"
    }

    static func nearestSize(_ file: CreativeFile, _ sizes: [(w: Int, h: Int)]) -> (w: Int, h: Int) {
        let ratio = Double(file.width) / Double(max(1, file.height))
        return sizes.min { a, b in
            abs(log(Double(a.w) / Double(a.h) / ratio)) < abs(log(Double(b.w) / Double(b.h) / ratio))
        } ?? (300, 250)
    }

    /// The crops for the chosen placements this creative doesn't fit.
    static func crops(_ file: CreativeFile, for placements: [AdPlacement], focus: (x: Double, y: Double)) -> [CropSuggestion] {
        var seen = Set<String>()
        return placements.compactMap { placement in
            guard placement.sizes.isEmpty, let ratio = placement.ratios.first,
                  file.isVideo ? placement.takesVideo : placement.takesImages,
                  !placement.ratios.contains(where: { $0.matches(width: file.width, height: file.height) }),
                  seen.insert(ratio.label).inserted
            else { return nil }
            return crop(width: file.width, height: file.height, to: ratio, focus: focus, placement: placement.title)
        }
    }

    /// The pass/fail dot on a placement's chip.
    static func passes(_ file: CreativeFile, _ placement: AdPlacement, hidden: [HiddenItem]) -> Bool {
        !checks(file, placement).contains { $0.level == .bad } && !hidden.contains { $0.serious }
    }
}

// MARK: - hidden by the app

struct HiddenItem: Equatable, Sendable {
    let found: CreativeItem
    let zone: DangerZone
    let share: Double

    /// Text, a logo or a face under the app: a problem. A product under an
    /// edge margin: a warning.
    var serious: Bool { found.kind != .object && zone.kind != .edge || found.kind == .text && share > 0.6 }
}

enum Hidden {
    /// The items under a danger zone, most covered first; each once, under
    /// the zone covering most of it.
    static func items(_ found: [CreativeItem], in placement: AdPlacement) -> [HiddenItem] {
        found.compactMap { item -> HiddenItem? in
            let best = placement.zones.map { (zone: $0, share: item.rect.covered(by: $0.rect)) }.max { $0.share < $1.share }
            guard let best, best.share >= ReadRules.hiddenShare else { return nil }
            return HiddenItem(found: item, zone: best.zone, share: best.share)
        }
        .sorted { $0.share > $1.share }
    }

    /// How far to move an item out of its zone, as a share of the height or
    /// width: "Move it up by about 12%".
    static func move(_ item: HiddenItem) -> String {
        let r = item.found.rect, z = item.zone.rect
        switch item.zone.kind {
        case .caption:
            return "Move it up by about \(CreativeText.percent(max(0.01, r.maxY - z.y + 0.02)))."
        case .top:
            return "Move it down by about \(CreativeText.percent(max(0.01, z.maxY - r.y + 0.02)))."
        case .buttons:
            return item.found.kind == .logo ? "Move it to the top left, inside the safe area." :
                "Move it left by about \(CreativeText.percent(max(0.01, r.maxX - z.x + 0.02)))."
        case .edge:
            return z.x < 0.5 ? "Move it in from the left edge." : "Move it in from the right edge."
        }
    }

    static func checks(_ found: [CreativeItem], _ placement: AdPlacement) -> [CCheck] {
        guard !placement.zones.isEmpty else {
            return [CCheck(id: "hidden.none", title: "\(placement.title) draws nothing over the ad", level: .good, chip: "Good")]
        }
        let hidden = items(found, in: placement)
        var out: [CCheck] = []
        var seen = Set<String>()
        for item in hidden {
            let key = item.found.kind == .text ? CreativeText.key(item.found.text) : item.found.kind.rawValue
            guard seen.insert(key).inserted else { continue }
            let what = item.found.name
            let level: SEOCheck.Level = item.serious ? .bad : .warn
            let at = item.found.time.map { " at \(CreativeText.clock($0))" } ?? ""
            out.append(CCheck(id: "hidden.\(item.found.id)", title: "\(what) under \(item.zone.under)\(at)", level: level,
                              chip: item.serious ? "Hidden" : "Close to the edge",
                              fix: "\(what) sits under the \(placement.app) \(item.zone.under.replacingOccurrences(of: "the ", with: "")). \(move(item))",
                              time: item.found.time, rect: item.found.rect))
        }
        // The headline, when it is clear.
        if let headline = found.first(where: { $0.role == .headline }), !hidden.contains(where: { $0.found.id == headline.id }) {
            out.append(CCheck(id: "hidden.headline", title: "Headline in the safe area", level: .good, chip: "Good", rect: headline.rect))
        }
        if out.isEmpty {
            out.append(CCheck(id: "hidden.clear", title: "Nothing important under \(placement.app)'s buttons or caption", level: .good, chip: "Good"))
        }
        return out
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: - readable on a phone

enum Readable {
    /// How tall the creative is on a phone, in points, at 390 points wide.
    static func shownHeight(_ file: CreativeFile) -> Double {
        AdPlacements.phoneWidth * Double(file.height) / Double(max(1, file.width))
    }

    /// A text block's height on a phone, in points. Vision's box is a line's
    /// height; a block of several lines is shared between them.
    static func points(_ item: CreativeItem, _ file: CreativeFile) -> Double {
        let lines = max(1, item.text.components(separatedBy: "\n").count)
        return item.rect.h * shownHeight(file) / Double(lines)
    }

    /// Share of the image under text, from the boxes' union.
    static func coverage(_ found: [CreativeItem]) -> Double {
        let boxes = found.filter { $0.kind == .text }.map(\.rect)
        guard !boxes.isEmpty else { return 0 }
        let n = 120
        var hit = 0
        for row in 0..<n {
            let y = (Double(row) + 0.5) / Double(n)
            for col in 0..<n {
                let x = (Double(col) + 0.5) / Double(n)
                if boxes.contains(where: { $0.contains(x: x, y: y) }) { hit += 1 }
            }
        }
        return Double(hit) / Double(n * n)
    }

    static func checks(_ found: [CreativeItem], _ file: CreativeFile) -> [CCheck] {
        let texts = unique(found.filter { $0.kind == .text })
        guard !texts.isEmpty else {
            return [CCheck(id: "read.none", title: "No text found on the creative", level: .info, chip: "No text")]
        }
        var out: [CCheck] = []
        let share = coverage(found)
        let pct = CreativeText.percent(share)
        if share > ReadRules.crowdedText {
            out.append(CCheck(id: "read.coverage", title: "Text covers \(pct) of the image", level: .bad, chip: "Too much",
                              fix: "Cut the text: it covers \(pct) of the image, and busy ads reach fewer people."))
        } else if share > ReadRules.busyText {
            out.append(CCheck(id: "read.coverage", title: "Text covers \(pct) of the image", level: .warn, chip: "Busy",
                              fix: "Use fewer words: text covers \(pct) of the image."))
        } else {
            out.append(CCheck(id: "read.coverage", title: "Text covers \(pct) of the image", level: .good, chip: "Good"))
        }
        if let smallest = texts.min(by: { points($0, file) < points($1, file) }) {
            let pt = points(smallest, file)
            let px = Int(pt.rounded())
            let wantPx = Int((ReadRules.small / max(0.1, pt) * smallest.rect.h * Double(file.height)).rounded())
            if pt < ReadRules.tooSmall {
                out.append(CCheck(id: "read.size", title: "\(smallest.name) is \(px) pt tall on a phone", level: .bad, chip: "Too small",
                                  fix: "Make \(smallest.name) at least \(Int(ReadRules.small)) pt on a phone, about \(wantPx) px tall in this file.",
                                  time: smallest.time, rect: smallest.rect))
            } else if pt < ReadRules.small {
                out.append(CCheck(id: "read.size", title: "\(smallest.name) is \(px) pt tall on a phone", level: .warn, chip: "Too small",
                                  fix: "Make \(smallest.name) bigger: about \(wantPx) px tall in this file reads on a phone.",
                                  time: smallest.time, rect: smallest.rect))
            } else {
                out.append(CCheck(id: "read.size", title: "Smallest text is \(px) pt tall on a phone", level: .good, chip: "Good"))
            }
        }
        let measured = texts.filter { $0.contrast != nil }
        if let faint = measured.min(by: { $0.contrast! < $1.contrast! }), let ratio = faint.contrast {
            let value = String(format: "%.1f:1", ratio)
            if ratio < ReadRules.leastContrast {
                out.append(CCheck(id: "read.contrast", title: "\(faint.name) contrast \(value)", level: .bad, chip: "Low contrast",
                                  fix: "Give \(faint.name) more contrast: a solid band behind it, or darker text.",
                                  time: faint.time, rect: faint.rect))
            } else if ratio < ReadRules.goodContrast {
                out.append(CCheck(id: "read.contrast", title: "\(faint.name) contrast \(value)", level: .warn, chip: "Needs work",
                                  fix: "Raise the contrast of \(faint.name) to at least 4.5:1.", time: faint.time, rect: faint.rect))
            } else {
                out.append(CCheck(id: "read.contrast", title: "Text contrast", level: .good, chip: "Good"))
            }
        }
        return out
    }

    /// Each text once, the first time it was seen.
    static func unique(_ found: [CreativeItem]) -> [CreativeItem] {
        var seen = Set<String>()
        return found.filter { seen.insert(CreativeText.key($0.text)).inserted }
    }
}

// MARK: - glance

struct GlanceLine: Equatable, Sendable {
    let text: String
    let read: Bool
    let why: String
}

enum GlanceTest {
    /// Which blocks read in one second at phone size: big enough, with
    /// enough contrast, and short enough to take in at once.
    static func lines(_ found: [CreativeItem], _ file: CreativeFile) -> [GlanceLine] {
        Readable.unique(found.filter { $0.kind == .text })
            .sorted { $0.rect.h > $1.rect.h }
            .prefix(8)
            .map { item in
                let pt = Readable.points(item, file)
                let words = CreativeText.words(item.text)
                let price = item.role == .price
                if pt < ReadRules.glance { return GlanceLine(text: item.text, read: false, why: "\(Int(pt.rounded())) pt: too small for a glance") }
                if let c = item.contrast, c < ReadRules.leastContrast { return GlanceLine(text: item.text, read: false, why: "too little contrast") }
                if !price, words > ReadRules.glanceWords { return GlanceLine(text: item.text, read: false, why: "\(words) words: too many for a glance") }
                return GlanceLine(text: item.text, read: true, why: "")
            }
    }
}

// MARK: - attention

struct AttentionShare: Equatable, Sendable, Identifiable {
    let label: String
    let share: Double
    let rect: UnitRect?
    var id: String { label }
}

enum Attention {
    /// How much of the predicted attention falls on the product, the
    /// headline, the price and the logo. Each is measured on its own box
    /// (boxes may overlap); what is left is everything else.
    static func shares(heat: Grid?, found: [CreativeItem], objects: [UnitRect]) -> [AttentionShare] {
        let texts = found.filter { $0.kind == .text }
        let headline = texts.first { $0.role == .headline }?.rect
        let price = texts.first { $0.role == .price }?.rect
        let logo = found.first { $0.kind == .logo }?.rect ?? CreativeRoles.guessLogo(objects: objects, found: found)?.rect
        // The product: the largest salient object that isn't mostly text.
        let product = objects.filter { object in
            !texts.contains { $0.rect.covered(by: object) > 0.5 && $0.rect.area > object.area * 0.4 }
        }.filter { $0 != logo }.max { $0.area < $1.area }
        let regions: [(String, UnitRect?)] = [("Product", product), ("Headline", headline), ("Price", price), ("Logo", logo)]
        guard let heat, heat.total > 0 else {
            return regions.map { AttentionShare(label: $0.0, share: 0, rect: $0.1) }
        }
        let total = heat.total
        return regions.map { label, rect in
            AttentionShare(label: label, share: rect.map { heat.sum(in: $0) / total } ?? 0, rect: rect)
        }
    }

    /// Where attention is centred, for a crop to follow.
    static func focus(_ heat: Grid?) -> (x: Double, y: Double) {
        guard let heat, heat.total > 0 else { return (0.5, 0.5) }
        var sx = 0.0, sy = 0.0, sum = 0.0
        for y in 0..<heat.height {
            for x in 0..<heat.width {
                let v = Double(heat.at(x, y))
                sx += v * (Double(x) + 0.5) / Double(heat.width)
                sy += v * (Double(y) + 0.5) / Double(heat.height)
                sum += v
            }
        }
        return (sx / sum, sy / sum)
    }

    /// 0–100: the product and headline should hold most of it, the price
    /// and logo some, and little should fall under the app.
    static func score(_ shares: [AttentionShare], heat: Grid?, zones: [DangerZone]) -> Int? {
        guard let heat, heat.total > 0 else { return nil }
        func share(_ label: String) -> Double { shares.first { $0.label == label }?.share ?? 0 }
        let key = min(1, (share("Product") + share("Headline")) / 0.55)
        let seen = (share("Price") > 0.03 || shares.first { $0.label == "Price" }?.rect == nil ? 1.0 : 0.5)
        let logo = (share("Logo") > 0.01 || shares.first { $0.label == "Logo" }?.rect == nil ? 1.0 : 0.6)
        let underUI = zones.reduce(0.0) { $0 + heat.sum(in: $1.rect) } / heat.total
        let lost = max(0, 1 - max(0, underUI - 0.15) * 1.5)
        return Int((100 * (0.55 * key + 0.15 * seen + 0.1 * logo + 0.2 * lost)).rounded()).clamped(0, 100)
    }

    /// Share of attention under the app's zones.
    static func underUI(heat: Grid?, zones: [DangerZone]) -> Double {
        guard let heat, heat.total > 0 else { return 0 }
        return min(1, zones.reduce(0.0) { $0 + heat.sum(in: $1.rect) } / heat.total)
    }
}

extension Comparable {
    func clamped(_ low: Self, _ high: Self) -> Self { min(max(self, low), high) }
}

// MARK: - feed

enum FeedLook {
    /// A feed's background: white, and a dark mode's near black (#18191A).
    static let light = 1.0
    static let dark = 0.0097

    static func contrast(_ a: Double, _ b: Double) -> Double {
        (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// Whether the creative's edge stands out from the feed around it.
    static func checks(edge: Double?) -> [CCheck] {
        guard let edge else { return [] }
        let light = contrast(edge, FeedLook.light), dark = contrast(edge, FeedLook.dark)
        return [
            light < 1.25
                ? CCheck(id: "feed.light", title: "Light mode: the edge melts into the white feed", level: .warn, chip: "Add a border",
                         fix: "In light mode the ad's light edge melts into the feed: add a thin border or a darker background.")
                : CCheck(id: "feed.light", title: "Light mode", level: .good, chip: "Stands out"),
            dark < 1.25
                ? CCheck(id: "feed.dark", title: "Dark mode: the edge melts into the dark feed", level: .warn, chip: "Add a border",
                         fix: "In dark mode the ad's dark edge melts into the feed: add a light border or a lighter background.")
                : CCheck(id: "feed.dark", title: "Dark mode", level: .good, chip: "Stands out"),
        ]
    }
}

// MARK: - the whole report

struct CreativeReport: Sendable {
    var placement: AdPlacement
    var fits: [CCheck]
    var crops: [CropSuggestion]
    var hidden: [CCheck]
    var readable: [CCheck]
    var feed: [CCheck]
    var glance: [GlanceLine]
    var attention: [AttentionShare]
    var underUI: Double
    var policy: PolicyResult
    var video: VideoReport?
    var ready: Int
    var attentionScore: Int?
    var policyScore: Int
    /// Sero's own top three, when Apple Intelligence doesn't write them.
    var fixes: [String]

    var allChecks: [CCheck] { fits + hidden + readable + feed + policy.checks + (video?.checks ?? []) }

    static func build(_ facts: CreativeFacts, placement: AdPlacement, chosen: [AdPlacement], adText: AdText,
                      category: PolicyCategory, india: Bool, brand: String) -> CreativeReport {
        let first = CreativeRoles.assign(facts.found, brand: brand)
        let found = facts.video.map { video in video.samples.flatMap { CreativeRoles.assign($0.found, brand: brand) } } ?? first
        let fits = Fit.checks(facts.file, placement)
        let crops = Fit.crops(facts.file, for: chosen.contains(placement) ? chosen : chosen + [placement], focus: Attention.focus(facts.heat))
        var fitsShown = fits
        if !crops.isEmpty {
            let names = crops.map(\.placement)
            let list = names.count <= 2 ? names.joined(separator: " and ") : names.dropLast().joined(separator: ", ") + " and " + names.last!
            fitsShown.append(CCheck(id: "fit.crops", title: "\(list) need\(names.count == 1 ? "s" : "") a crop", level: .info,
                                    chip: names.count == 1 ? "1 crop" : "\(names.count) crops"))
        }
        let hidden = Hidden.checks(found, placement)
        let readable = Readable.checks(found, facts.file)
        let feed = placement.fullScreen ? [] : FeedLook.checks(edge: facts.luma?.edgeMean())
        let shares = Attention.shares(heat: facts.heat, found: first, objects: facts.objects)
        let text = (Readable.unique(found.filter { $0.kind == .text }).map(\.text)
                    + (facts.video?.speech.map(\.text) ?? [])).joined(separator: "\n")
        let policy = AdPolicy.check(creativeText: text, adText: adText, placement: placement, category: category, india: india)
        let video = facts.video.map { VideoReport.build($0, file: facts.file, placement: placement, brand: brand, chosen: chosen) }
        var ready = fits + hidden + readable + feed
        if let video { ready += video.checks }
        let fixes = CreativeScore.fixFirst(ready + policy.checks).map(\.fix)
        return CreativeReport(placement: placement, fits: fitsShown, crops: crops, hidden: hidden, readable: readable, feed: feed,
                              glance: GlanceTest.lines(first.isEmpty ? found : first, facts.file), attention: shares,
                              underUI: Attention.underUI(heat: facts.heat, zones: placement.zones),
                              policy: policy, video: video, ready: CreativeScore.score(ready) ?? 100,
                              attentionScore: Attention.score(shares, heat: facts.heat, zones: placement.zones),
                              policyScore: policy.score, fixes: fixes)
    }

    /// Plain text for a designer or a client.
    func text(file: CreativeFile, space: String, aiFixes: [String]? = nil) -> String {
        var lines: [String] = []
        lines.append("Creative check: \(file.name)")
        lines.append(file.summary)
        lines.append("Placement: \(placement.title)" + (space.isEmpty ? "" : " · Space: \(space)"))
        lines.append("Ready \(ready) · Attention \(attentionScore.map(String.init) ?? "–") · Policy \(policyScore)")
        lines.append("")
        let top = aiFixes ?? fixes
        if !top.isEmpty {
            lines.append("Fix these first")
            for (index, fix) in top.enumerated() { lines.append("\(index + 1). \(fix)") }
            lines.append("")
        }
        func section(_ title: String, _ checks: [CCheck]) {
            guard !checks.isEmpty else { return }
            lines.append(title)
            for check in checks { lines.append("- \(check.title): \(check.chip)") }
            lines.append("")
        }
        section("Fits this placement", fits)
        if !crops.isEmpty {
            lines.append("Suggested crops")
            for crop in crops { lines.append("- " + crop.line) }
            lines.append("")
        }
        section("Hidden by the app", hidden)
        section("Readable on a phone", readable)
        section("In the feed", feed)
        if attention.contains(where: { $0.share > 0 }) {
            lines.append("Where eyes go first (a prediction, not eye-tracking)")
            for share in attention where share.rect != nil { lines.append("- \(share.label): \(CreativeText.percent(share.share))") }
            lines.append("")
        }
        if let video {
            for card in video.cards { section("\(card.letter) · \(card.title)", card.checks) }
        }
        section("Rejection risk (\(policy.risk.label))", policy.checks)
        lines.append("A risk warning, not a guarantee. Checked on this Mac by Sero; nothing was uploaded.")
        return lines.joined(separator: "\n")
    }
}

// MARK: - contrast and the first frame

enum Contrast {
    /// sRGB 0–1 to linear light.
    static func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }

    static func luminance(r: Double, g: Double, b: Double) -> Double {
        0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    /// Text against its background, from the luminance under its box: the
    /// darkest and lightest tenths stand for the two (one is the letters,
    /// the other what is behind them). WCAG's ratio, 1–21.
    static func ratio(_ cells: [Swift.Float]) -> Double? {
        guard cells.count >= 4 else { return nil }
        let sorted = cells.sorted()
        let low = Double(sorted[Int(Double(sorted.count - 1) * 0.08)])
        let high = Double(sorted[Int(Double(sorted.count - 1) * 0.92)])
        return (high + 0.05) / (low + 0.05)
    }
}

enum OpeningFrame {
    /// 0–1: how strongly a still frame stops the eye. Half from attention
    /// gathered on one subject (the hottest tenth of the map holding much of
    /// it), half from contrast (the spread of luminance).
    static func strength(heat: Grid?, luma: Grid?) -> Double {
        var focus = 0.0
        if let heat, heat.total > 0 {
            let sorted = heat.values.sorted(by: >)
            let top = sorted.prefix(max(1, sorted.count / 10)).reduce(0) { $0 + Double($1) }
            focus = min(1, (top / heat.total - 0.1) / 0.35)
        }
        var spread = 0.0
        if let luma, !luma.values.isEmpty {
            let mean = luma.values.reduce(0) { $0 + Double($1) } / Double(luma.values.count)
            let variance = luma.values.reduce(0) { $0 + pow(Double($1) - mean, 2) } / Double(luma.values.count)
            spread = min(1, sqrt(variance) / 0.25)
        }
        return max(0, 0.5 * focus + 0.5 * spread)
    }
}
