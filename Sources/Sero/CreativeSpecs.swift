import Foundation

// Sero 1.4: the Creative Checker's rules, every one of them, in this one
// file: each placement's sizes and ratios, file types and limits, video
// length, ad text limits and its danger zones (where the app's own buttons,
// caption and profile row sit over the ad). Change a number here and the
// whole checker follows; nothing else in Sero knows these numbers.
//
// Geometry is in fractions of the creative, origin top left, x to the right
// and y down, so one rule fits a 1080 × 1920 file and a 720 × 1280 one.
//
// Sources, read 7 December 2026 (the platforms change these; check them
// again before a release):
// - Meta Reels and Stories safe zones: Meta Business Help Center, "About
//   safe zones for Reels and Stories ads"
//   (https://www.facebook.com/business/help/980593475366490). Reels: keep
//   the top 14 %, the bottom 35 % and 6 % at each side free of text and
//   logos; Stories: the top and bottom 14 % (about 250 px of 1920).
//   Meta's page states the rule in words and in its Ads Manager overlay; the
//   percentages are the ones its overlay and every major guide use.
// - Meta image and video specs: Meta Ads Guide
//   (https://www.facebook.com/business/ads-guide). Feed 1:1 and 4:5, Stories
//   and Reels 9:16 at 1080 × 1920; images JPG or PNG up to 30 MB; video MP4
//   or MOV up to 4 GB; Reels ads play best under 90 s.
// - YouTube Shorts: Google Ads Help, "Your guide to YouTube Shorts ads"
//   (https://support.google.com/google-ads/answer/16041697) and "About video
//   ad specs" (https://support.google.com/google-ads/answer/13547298), and
//   Google's 1080 × 1920 vertical safe-zone guide
//   (https://services.google.com/fh/files/misc/universalsafezones-youtube.pdf):
//   48 px left, 192 px right, 288 px top and 672 px bottom kept clear.
// - LinkedIn: LinkedIn Help, "Single image ads advertising specifications"
//   (https://www.linkedin.com/help/lms/answer/a426534): JPG, PNG or GIF up
//   to 5 MB, 1.91:1, 1:1 or 1:1.91 (vertical, mobile only), headline up to
//   70 characters shown, introductory text 150 before "see more". "Video ads
//   advertising specifications" (https://www.linkedin.com/help/lms/answer/85306):
//   MP4, 75 KB to 500 MB, 3 s to 30 min, 16:9, 1:1, 4:5 or 9:16.
// - Google Display: Google Ads Help, "Uploaded display ads specifications"
//   (https://support.google.com/google-ads/answer/1722096): GIF, JPG or PNG
//   up to 150 KB, in the listed sizes. Responsive display text: Google Ads
//   Help, "About responsive display ads" (headline 30, description 90).
//
// The drawings Sero puts over a preview are its own neutral shapes (circles,
// bars and lines), never any app's artwork or logos.

/// A rectangle in fractions of the creative: origin top left, y down.
struct UnitRect: Equatable, Hashable, Sendable, Codable {
    var x: Double
    var y: Double
    var w: Double
    var h: Double

    init(_ x: Double, _ y: Double, _ w: Double, _ h: Double) {
        self.x = x
        self.y = y
        self.w = w
        self.h = h
    }

    var maxX: Double { x + w }
    var maxY: Double { y + h }
    var area: Double { max(0, w) * max(0, h) }
    var midX: Double { x + w / 2 }
    var midY: Double { y + h / 2 }

    func intersection(_ other: UnitRect) -> UnitRect? {
        let left = max(x, other.x), top = max(y, other.y)
        let right = min(maxX, other.maxX), bottom = min(maxY, other.maxY)
        guard right > left, bottom > top else { return nil }
        return UnitRect(left, top, right - left, bottom - top)
    }

    /// How much of this rectangle lies inside `other`, 0–1.
    func covered(by other: UnitRect) -> Double {
        guard area > 0, let both = intersection(other) else { return 0 }
        return both.area / area
    }

    func contains(x px: Double, y py: Double) -> Bool { px >= x && px < maxX && py >= y && py < maxY }

    static let whole = UnitRect(0, 0, 1, 1)
}

/// An aspect ratio, width to height.
struct AdRatio: Equatable, Sendable {
    let w: Double
    let h: Double
    let label: String

    var value: Double { w / h }

    /// Within 3 %: 1080 × 1350 and 1080 × 1349 are both 4:5.
    func matches(width: Int, height: Int, tolerance: Double = 0.03) -> Bool {
        guard width > 0, height > 0 else { return false }
        return abs(Double(width) / Double(height) - value) / value <= tolerance
    }

    static let square = AdRatio(w: 1, h: 1, label: "1:1")
    static let portrait = AdRatio(w: 4, h: 5, label: "4:5")
    static let vertical = AdRatio(w: 9, h: 16, label: "9:16")
    static let wide = AdRatio(w: 16, h: 9, label: "16:9")
    static let landscape = AdRatio(w: 1.91, h: 1, label: "1.91:1")
    static let tall = AdRatio(w: 1, h: 1.91, label: "1:1.91")
}

/// What covers a part of the ad in the app, and how Sero draws it.
struct DangerZone: Equatable, Sendable, Identifiable {
    enum Kind: String, Sendable {
        /// The app's top row: back, the account, the camera.
        case top
        /// The caption, the account's name and the call-to-action button.
        case caption
        /// The column of like, comment and share buttons.
        case buttons
        /// A margin at the edge that some phones crop.
        case edge
    }

    let kind: Kind
    let rect: UnitRect
    /// Said in a finding: "under the caption".
    let under: String

    var id: String { "\(kind.rawValue)-\(rect.x)-\(rect.y)" }
}

/// One place an ad runs, with everything the checker holds it to.
struct AdPlacement: Identifiable, Equatable, Sendable {
    enum ID: String, CaseIterable, Sendable {
        case metaFeedSquare, metaFeedPortrait, metaStories, metaReels, youtubeShorts, linkedinImage, linkedinVideo, googleDisplay
    }

    let id: ID
    let title: String
    /// The ratios it takes; the first is the best one.
    let ratios: [AdRatio]
    /// The size to make, in pixels.
    let best: (w: Int, h: Int)
    /// Smaller than this looks soft.
    let least: (w: Int, h: Int)
    /// Exact sizes only (Google's uploaded display ads); empty: any size of
    /// the right ratio.
    let sizes: [(w: Int, h: Int)]
    let imageTypes: [String]
    let videoTypes: [String]
    let imageBytes: Int?
    let videoBytes: Int?
    let leastVideoBytes: Int
    /// Seconds; nil where videos don't run.
    let seconds: ClosedRange<Double>?
    let zones: [DangerZone]
    /// Full screen with the app drawn over it (Stories, Reels, Shorts).
    let fullScreen: Bool
    let headlineLimit: Int
    let textLimit: Int
    /// The app's name in a finding: "Hidden by Reels UI".
    let app: String

    var takesImages: Bool { !imageTypes.isEmpty }
    var takesVideo: Bool { !videoTypes.isEmpty }

    static func == (a: AdPlacement, b: AdPlacement) -> Bool { a.id == b.id }
}

enum AdPlacements {
    private static let mb = 1_000_000

    /// Meta Reels: 14 % top, 35 % bottom, 6 % each side. The buttons
    /// column is drawn inside the right margin and up from the caption,
    /// where Reels puts like, comment, share and the audio.
    static let reelsZones: [DangerZone] = [
        DangerZone(kind: .top, rect: UnitRect(0, 0, 1, 0.14), under: "the top row"),
        DangerZone(kind: .caption, rect: UnitRect(0, 0.65, 1, 0.35), under: "the caption"),
        DangerZone(kind: .buttons, rect: UnitRect(0.85, 0.40, 0.15, 0.25), under: "the like button"),
        DangerZone(kind: .edge, rect: UnitRect(0, 0.14, 0.06, 0.51), under: "the left edge"),
        DangerZone(kind: .edge, rect: UnitRect(0.94, 0.14, 0.06, 0.26), under: "the right edge"),
    ]

    /// Meta Stories: 14 % at the top and at the bottom.
    static let storiesZones: [DangerZone] = [
        DangerZone(kind: .top, rect: UnitRect(0, 0, 1, 0.14), under: "the top row"),
        DangerZone(kind: .caption, rect: UnitRect(0, 0.86, 1, 0.14), under: "the reply bar"),
    ]

    /// YouTube Shorts on 1080 × 1920: 288 px top, 672 bottom, 48 left, 192 right.
    static let shortsZones: [DangerZone] = [
        DangerZone(kind: .top, rect: UnitRect(0, 0, 1, 288.0 / 1920), under: "the top row"),
        DangerZone(kind: .caption, rect: UnitRect(0, 1 - 672.0 / 1920, 1, 672.0 / 1920), under: "the caption"),
        DangerZone(kind: .buttons, rect: UnitRect(1 - 192.0 / 1080, 288.0 / 1920, 192.0 / 1080, 1 - (288.0 + 672.0) / 1920),
                   under: "the like button"),
        DangerZone(kind: .edge, rect: UnitRect(0, 288.0 / 1920, 48.0 / 1080, 1 - (288.0 + 672.0) / 1920), under: "the left edge"),
    ]

    static let all: [AdPlacement] = [
        AdPlacement(id: .metaReels, title: "Meta Reels", ratios: [.vertical], best: (1080, 1920), least: (500, 888), sizes: [],
                  imageTypes: ["jpg", "jpeg", "png"], videoTypes: ["mp4", "mov"], imageBytes: 30 * mb, videoBytes: 4_000 * mb,
                  leastVideoBytes: 0, seconds: 1...90, zones: reelsZones, fullScreen: true, headlineLimit: 40, textLimit: 72, app: "Reels"),
        AdPlacement(id: .metaStories, title: "Meta Stories", ratios: [.vertical], best: (1080, 1920), least: (500, 888), sizes: [],
                  imageTypes: ["jpg", "jpeg", "png"], videoTypes: ["mp4", "mov"], imageBytes: 30 * mb, videoBytes: 4_000 * mb,
                  leastVideoBytes: 0, seconds: 1...60, zones: storiesZones, fullScreen: true, headlineLimit: 40, textLimit: 125, app: "Stories"),
        AdPlacement(id: .metaFeedPortrait, title: "Meta Feed 4:5", ratios: [.portrait], best: (1080, 1350), least: (600, 750), sizes: [],
                  imageTypes: ["jpg", "jpeg", "png"], videoTypes: ["mp4", "mov"], imageBytes: 30 * mb, videoBytes: 4_000 * mb,
                  leastVideoBytes: 0, seconds: 1...241 * 60, zones: [], fullScreen: false, headlineLimit: 40, textLimit: 125, app: "Feed"),
        AdPlacement(id: .metaFeedSquare, title: "Meta Feed 1:1", ratios: [.square], best: (1080, 1080), least: (600, 600), sizes: [],
                  imageTypes: ["jpg", "jpeg", "png"], videoTypes: ["mp4", "mov"], imageBytes: 30 * mb, videoBytes: 4_000 * mb,
                  leastVideoBytes: 0, seconds: 1...241 * 60, zones: [], fullScreen: false, headlineLimit: 40, textLimit: 125, app: "Feed"),
        AdPlacement(id: .youtubeShorts, title: "YouTube Shorts", ratios: [.vertical], best: (1080, 1920), least: (720, 1280), sizes: [],
                  imageTypes: [], videoTypes: ["mp4", "mov"], imageBytes: nil, videoBytes: 256_000 * mb,
                  leastVideoBytes: 0, seconds: 1...60, zones: shortsZones, fullScreen: true, headlineLimit: 40, textLimit: 90, app: "Shorts"),
        AdPlacement(id: .linkedinImage, title: "LinkedIn", ratios: [.landscape, .square, .tall, .portrait], best: (1200, 628), least: (640, 335), sizes: [],
                  imageTypes: ["jpg", "jpeg", "png", "gif"], videoTypes: [], imageBytes: 5 * mb, videoBytes: nil,
                  leastVideoBytes: 0, seconds: nil, zones: [], fullScreen: false, headlineLimit: 70, textLimit: 150, app: "LinkedIn"),
        AdPlacement(id: .linkedinVideo, title: "LinkedIn Video", ratios: [.wide, .square, .portrait, .vertical], best: (1920, 1080), least: (640, 360), sizes: [],
                  imageTypes: [], videoTypes: ["mp4"], imageBytes: nil, videoBytes: 500 * mb,
                  leastVideoBytes: 75_000, seconds: 3...1_800, zones: [], fullScreen: false, headlineLimit: 70, textLimit: 150, app: "LinkedIn"),
        AdPlacement(id: .googleDisplay, title: "Google Display", ratios: [], best: (300, 250), least: (0, 0),
                  sizes: [(300, 250), (336, 280), (728, 90), (300, 600), (320, 50), (320, 100), (160, 600), (970, 90), (970, 250), (468, 60), (250, 250), (200, 200)],
                  imageTypes: ["gif", "jpg", "jpeg", "png"], videoTypes: [], imageBytes: 150_000, videoBytes: nil,
                  leastVideoBytes: 0, seconds: nil, zones: [], fullScreen: false, headlineLimit: 30, textLimit: 90, app: "Display"),
    ]

    static func placement(_ id: AdPlacement.ID) -> AdPlacement { all.first { $0.id == id }! }

    /// The chips first offered: Meta's and YouTube's vertical ones, the
    /// feed, LinkedIn and Display.
    static let defaultChosen: [AdPlacement.ID] = [.metaReels, .metaStories, .metaFeedPortrait, .youtubeShorts, .linkedinImage, .googleDisplay]

    /// A phone's width in points, for "how tall is this text on a phone".
    static let phoneWidth = 390.0
}

/// Readability thresholds, in points on a 390-point-wide phone.
enum ReadRules {
    /// Below this, nobody reads it.
    static let tooSmall = 9.0
    /// Below this, it needs a second look.
    static let small = 12.0
    /// Readable in a one-second glance from here.
    static let glance = 14.0
    /// WCAG's ratios: 4.5 for body text, 3 for large.
    static let goodContrast = 4.5
    static let leastContrast = 3.0
    /// Text covering more than this much of the image reads as busy.
    static let busyText = 0.25
    static let crowdedText = 0.40
    /// A glance reads at most this many words of one block.
    static let glanceWords = 7
    /// How much of an item must be under a zone to count as hidden.
    static let hiddenShare = 0.3
}
