import AppKit
import AVFoundation
import WebKit
import XCTest
@testable import Sero

/// Sero 1.4's Creative Checker: the rules, geometry, scores, policy
/// matching, timeline and report as logic, then Vision and AVFoundation on
/// pictures and a short video made here, with text drawn in known places.
final class CreativeCheckerTests: XCTestCase {
    private let reels = AdPlacements.placement(.metaReels)
    private let feed = AdPlacements.placement(.metaFeedPortrait)

    private func file(_ w: Int, _ h: Int, type: String = "png", bytes: Int = 1_800_000, video: Bool = false, duration: Double? = nil) -> CreativeFile {
        CreativeFile(name: "ad.\(type)", type: type, bytes: bytes, width: w, height: h, isVideo: video, duration: duration)
    }

    private func text(_ id: Int, _ words: String, _ rect: UnitRect, contrast: Double? = 7, time: Double? = nil) -> CreativeItem {
        CreativeItem(id: id, kind: .text, rect: rect, text: words, contrast: contrast, time: time)
    }

    // MARK: - the rules

    func testEveryPlacementHasItsNumbersAndZonesInsideTheFrame() {
        XCTAssertEqual(Set(AdPlacements.all.map(\.id)), Set(AdPlacement.ID.allCases))
        for placement in AdPlacements.all {
            for zone in placement.zones {
                XCTAssertGreaterThanOrEqual(zone.rect.x, 0, placement.title)
                XCTAssertLessThanOrEqual(zone.rect.maxX, 1.0001, placement.title)
                XCTAssertLessThanOrEqual(zone.rect.maxY, 1.0001, placement.title)
            }
            XCTAssertGreaterThan(placement.headlineLimit, 0)
        }
        // Meta Reels: 14 % top, 35 % bottom.
        XCTAssertEqual(reels.zones.first { $0.kind == .top }?.rect.h, 0.14)
        XCTAssertEqual(reels.zones.first { $0.kind == .caption }?.rect.y, 0.65)
        XCTAssertTrue(feed.zones.isEmpty)
    }

    func testGeometry() {
        let a = UnitRect(0, 0, 0.5, 0.5)
        XCTAssertEqual(a.covered(by: UnitRect(0.25, 0, 1, 1)), 0.5, accuracy: 1e-9)
        XCTAssertNil(a.intersection(UnitRect(0.6, 0.6, 0.1, 0.1)))
        XCTAssertEqual(CreativeText.clock(7.9), "0:07")
        XCTAssertEqual(CreativeText.bytes(1_800_000), "1.8 MB")
        XCTAssertEqual(file(1080, 1920).ratioLabel, "9:16")
        XCTAssertEqual(file(1080, 1920).summary, "1080 × 1920 · 9:16 · PNG · 1.8 MB")
    }

    // MARK: - fits

    func testFitsAPlacementAndSuggestsCrops() {
        let tall = file(1080, 1920)
        XCTAssertTrue(Fit.checks(tall, reels).allSatisfy { $0.level == .good })
        let square = file(1080, 1080)
        XCTAssertEqual(Fit.checks(square, reels).first { $0.id == "fit.size" }?.level, .bad)
        let crops = Fit.crops(tall, for: [reels, feed, AdPlacements.placement(.linkedinImage)], focus: (0.5, 0.5))
        XCTAssertEqual(crops.map(\.ratio), ["4:5", "1.91:1"])
        XCTAssertEqual(crops[0].width, 1080)
        XCTAssertEqual(crops[0].height, 1350)
        XCTAssertEqual(crops[0].rect.y, (1920 - 1350) / 2 / 1920.0, accuracy: 0.001)
        // A crop follows attention, within the frame.
        let low = Fit.crop(width: 1080, height: 1920, to: .portrait, focus: (0.5, 0.95), placement: "x")
        XCTAssertEqual(low.rect.maxY, 1, accuracy: 0.001)
    }

    func testGoogleDisplayWantsExactSizesUnder150KB() {
        let display = AdPlacements.placement(.googleDisplay)
        XCTAssertTrue(Fit.checks(file(300, 250, type: "png", bytes: 90_000), display).allSatisfy { $0.level == .good })
        XCTAssertTrue(Fit.checks(file(600, 500, type: "png", bytes: 90_000), display).allSatisfy { $0.level == .good }, "2× counts")
        XCTAssertEqual(Fit.checks(file(300, 250, bytes: 400_000), display).first { $0.id == "fit.type" }?.chip, "Too big")
        XCTAssertEqual(Fit.checks(file(310, 250), display).first { $0.id == "fit.size" }?.level, .bad)
        XCTAssertEqual(Fit.checks(file(1080, 1920, type: "mp4", video: true, duration: 10), display).first?.chip, "Image only")
    }

    func testVideoLengthPerPlacement() {
        let long = file(1080, 1920, type: "mp4", bytes: 9_000_000, video: true, duration: 95)
        XCTAssertEqual(Fit.checks(long, reels).first { $0.id == "fit.length" }?.chip, "Too long")
        XCTAssertEqual(Fit.checks(long, AdPlacements.placement(.metaStories)).first { $0.id == "fit.length" }?.level, .bad)
        let short = file(1080, 1920, type: "mp4", bytes: 9_000_000, video: true, duration: 24)
        XCTAssertEqual(Fit.checks(short, AdPlacements.placement(.youtubeShorts)).first { $0.id == "fit.length" }?.chip, "Fits")
        XCTAssertEqual(Fit.checks(file(1080, 1920), AdPlacements.placement(.youtubeShorts)).first?.chip, "Video only")
    }

    // MARK: - hidden and readable

    func testTextUnderTheCaptionIsHiddenAndTheHeadlineIsSafe() {
        let items = CreativeRoles.assign([
            text(1, "Diwali Skin Care Offer", UnitRect(0.1, 0.22, 0.8, 0.06)),
            text(2, "₹499 consult", UnitRect(0.08, 0.78, 0.35, 0.035)),
            CreativeItem(id: 3, kind: .logo, rect: UnitRect(0.86, 0.5, 0.1, 0.06)),
        ])
        XCTAssertEqual(items.first { $0.id == 2 }?.role, .price)
        XCTAssertEqual(items.first { $0.id == 1 }?.role, .headline)
        let hidden = Hidden.items(items, in: reels)
        XCTAssertEqual(Set(hidden.map(\.found.id)), [2, 3])
        let checks = Hidden.checks(items, reels)
        XCTAssertEqual(checks.filter { $0.level == .bad }.count, 2)
        XCTAssertTrue(checks.contains { $0.title == "Headline in the safe area" && $0.level == .good })
        let price = checks.first { $0.title.contains("₹499") }!
        XCTAssertTrue(price.fix.contains("Move it up by about 19%"), price.fix)
        // In the feed nothing is drawn over it.
        XCTAssertTrue(Hidden.items(items, in: feed).isEmpty)
        XCTAssertFalse(Fit.passes(file(1080, 1920), reels, hidden: hidden))
    }

    func testRupeeMisreadsAndShortNumbersArePrices() {
        XCTAssertEqual(CreativeText.cleanRead("·499 consult"), "₹499 consult")
        XCTAssertEqual(CreativeText.cleanRead("• Gentle care"), "• Gentle care")
        XCTAssertEqual(CreativeText.cleanRead("Only ·499"), "Only ₹499")
        XCTAssertEqual(CreativeText.cleanRead("Pune · 3 BHK"), "Pune · 3 BHK")
        XCTAssertTrue(CreativeText.isPrice("499 consult"))
        XCTAssertFalse(CreativeText.isPrice("Book your 2 sessions with us this Diwali"))
        // A wordmark at the edge is the logo; a price band isn't.
        let items = CreativeRoles.assign([text(1, "DR", UnitRect(0.88, 0.58, 0.06, 0.02)), text(2, "₹499 consult", UnitRect(0.07, 0.75, 0.37, 0.03))])
        let logo = CreativeRoles.guessLogo(objects: [UnitRect(0.06, 0.74, 0.21, 0.05), UnitRect(0.86, 0.56, 0.1, 0.06)], found: items)
        XCTAssertEqual(logo?.textID, 1)
        XCTAssertEqual(logo?.rect, UnitRect(0.86, 0.56, 0.1, 0.06))
        XCTAssertNil(CreativeRoles.guessLogo(objects: [UnitRect(0.06, 0.74, 0.21, 0.05)], found: [items[1]]))
    }

    func testReadableOnAPhone() {
        let tall = file(1080, 1920)
        // 0.016 of 693 pt is 11 pt: too small.
        let small = text(1, "Gentle homeopathy for the whole family", UnitRect(0.1, 0.4, 0.8, 0.016), contrast: 3.5)
        let big = text(2, "Diwali Offer", UnitRect(0.1, 0.2, 0.8, 0.06), contrast: 12)
        XCTAssertEqual(Readable.points(small, tall), 11.09, accuracy: 0.05)
        let checks = Readable.checks([small, big], tall)
        XCTAssertEqual(checks.first { $0.id == "read.size" }?.level, .warn)
        XCTAssertEqual(checks.first { $0.id == "read.contrast" }?.level, .warn)
        XCTAssertEqual(checks.first { $0.id == "read.coverage" }?.level, .good)
        XCTAssertEqual(Readable.coverage([text(1, "x", UnitRect(0, 0, 0.5, 0.5))]), 0.25, accuracy: 0.01)
        let glance = GlanceTest.lines(CreativeRoles.assign([small, big, text(3, "₹499", UnitRect(0.1, 0.5, 0.3, 0.04))]), tall)
        XCTAssertEqual(glance.map(\.read), [true, true, false])
        XCTAssertEqual(glance.last?.text, "Gentle homeopathy for the whole family")
    }

    func testContrastAndFeedEdges() {
        XCTAssertEqual(Contrast.ratio([0, 0, 0, 0, 1, 1, 1, 1])!, 21, accuracy: 0.01)
        XCTAssertEqual(Contrast.ratio([0.5, 0.5, 0.5, 0.5])!, 1, accuracy: 0.01)
        let white = FeedLook.checks(edge: 0.98)
        XCTAssertEqual(white.first { $0.id == "feed.light" }?.chip, "Add a border")
        XCTAssertEqual(white.first { $0.id == "feed.dark" }?.chip, "Stands out")
    }

    // MARK: - attention

    func testAttentionShares() {
        // A hot square top left, where the product is.
        var values = [Swift.Float](repeating: 0, count: 100)
        for y in 0..<5 { for x in 0..<5 { values[y * 10 + x] = 1 } }
        let heat = Grid(width: 10, height: 10, values: values)
        let items = CreativeRoles.assign([text(1, "Big headline here", UnitRect(0.5, 0.6, 0.5, 0.1))])
        let shares = Attention.shares(heat: heat, found: items, objects: [UnitRect(0, 0, 0.5, 0.5)])
        XCTAssertEqual(shares.first { $0.label == "Product" }?.share ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(shares.first { $0.label == "Headline" }?.share ?? 1, 0, accuracy: 0.001)
        XCTAssertNil(shares.first { $0.label == "Price" }?.rect)
        let focus = Attention.focus(heat)
        XCTAssertEqual(focus.x, 0.25, accuracy: 0.001)
        XCTAssertNotNil(Attention.score(shares, heat: heat, zones: reels.zones))
        XCTAssertGreaterThan(OpeningFrame.strength(heat: heat, luma: Grid(width: 2, height: 1, values: [0, 1])), 0.6)
    }

    // MARK: - policy

    func testCommonRejectionPatterns() {
        let result = AdPolicy.check(creativeText: "Permanent cure for acne\nAre you suffering from pimples?\nFlat 50% off this Diwali",
                                    adText: AdText(), placement: reels, category: .health, india: true)
        let rules = Set(result.hits.map(\.rule))
        XCTAssertTrue(rules.contains("health.cure"))
        XCTAssertTrue(rules.contains("personal.are-you"))
        XCTAssertTrue(rules.contains("offer.terms"))
        XCTAssertEqual(result.risk, .high)
        XCTAssertLessThan(result.score, 50)
        let clean = AdPolicy.check(creativeText: "Gentle care for clearer skin\nFlat 50% off. T&C apply", adText: AdText(), placement: reels, category: .health, india: true)
        XCTAssertTrue(clean.hits.isEmpty, "\(clean.hits)")
        XCTAssertEqual(clean.risk, .low)
        XCTAssertFalse(AdPolicy.check(creativeText: "Guaranteed results in 7 days", adText: AdText(), placement: reels, category: .general, india: false).hits.isEmpty)
        XCTAssertEqual(AdPolicy.check(creativeText: "Before & after", adText: AdText(), placement: reels, category: .health, india: false).category.first?.level, .bad)
    }

    func testIndiaPacks() {
        let dmr = AdPolicy.check(creativeText: "Ayurvedic treatment for diabetes", adText: AdText(), placement: reels, category: .health, india: true)
        XCTAssertTrue(dmr.hits.contains { $0.rule == "india.dmr" })
        XCTAssertFalse(AdPolicy.check(creativeText: "Ayurvedic treatment for diabetes", adText: AdText(), placement: reels, category: .health, india: false)
            .hits.contains { $0.rule == "india.dmr" })
        let flats = "2 & 3 BHK flats, possession 2027"
        XCTAssertEqual(AdPolicy.check(creativeText: flats, adText: AdText(), placement: reels, category: .realEstate, india: true).category.first?.level, .bad)
        XCTAssertEqual(AdPolicy.check(creativeText: flats + "\nMahaRERA No. P51800012345", adText: AdText(), placement: reels, category: .realEstate, india: true)
            .category.first?.level, .good)
        let fund = AdPolicy.check(creativeText: "Start a SIP in our mutual fund", adText: AdText(), placement: reels, category: .finance, india: true)
        XCTAssertEqual(fund.category.first?.level, .bad)
        XCTAssertEqual(AdPolicy.check(creativeText: "Start a SIP. Mutual fund investments are subject to market risks", adText: AdText(),
                                      placement: reels, category: .finance, india: true).category.first?.level, .good)
        XCTAssertTrue(AdPolicy.check(creativeText: "Assured returns of 12%", adText: AdText(), placement: reels, category: .finance, india: true)
            .hits.contains { $0.rule == "finance.returns" })
    }

    func testCategoryGuessAndTextLengths() {
        XCTAssertEqual(PolicyCategory.suggest("Dr Akshata's homeopathy clinic: skin and hair treatment"), .health)
        XCTAssertEqual(PolicyCategory.suggest("3 BHK flats with possession in 2027"), .realEstate)
        XCTAssertEqual(PolicyCategory.suggest("Start your SIP, mutual fund returns"), .finance)
        XCTAssertEqual(PolicyCategory.suggest("Hello there"), .general)
        let lengths = AdPolicy.lengths(AdText(primary: String(repeating: "a", count: 130), headline: "Book your consultation"), AdPlacements.placement(.metaFeedPortrait))
        XCTAssertEqual(lengths.first { $0.id == "len.headline" }?.level, .good)
        XCTAssertEqual(lengths.first { $0.id == "len.primary" }?.chip, "Cut off")
        XCTAssertEqual(AdPolicy.lengths(AdText(headline: String(repeating: "b", count: 31)), AdPlacements.placement(.googleDisplay)).first?.level, .warn)
    }

    // MARK: - video logic

    func testSamplingIsDenseThroughTheHookAndCapped() {
        let short = VideoSampling.times(duration: 10)
        XCTAssertEqual(Array(short.prefix(7)), [0, 0.5, 1, 1.5, 2, 2.5, 3])
        XCTAssertEqual(short.last ?? 0, 9.9, accuracy: 0.01)
        XCTAssertLessThanOrEqual(VideoSampling.times(duration: 3_600).count, 120)
        XCTAssertTrue(VideoSampling.times(duration: 3_600).contains(0.5))
    }

    func testTimelineMergingAndSceneChanges() {
        let segments = TimelineMerge.segments([0, 1, 2, 3, 4], present: [true, true, false, true, false], duration: 5)
        XCTAssertEqual(segments, [Segment(start: 0, end: 2), Segment(start: 3, end: 4)])
        XCTAssertEqual(TimelineMerge.voice([Heard(text: "a", start: 0, end: 0.4), Heard(text: "b", start: 0.8, end: 1.2), Heard(text: "c", start: 3, end: 3.5)]),
                       [Segment(start: 0, end: 1.2), Segment(start: 3, end: 3.5)])
        XCTAssertEqual(TimelineMerge.overlap([Segment(start: 0, end: 4)], [Segment(start: 2, end: 10)]), 2)
        let frames = [FrameFacts(time: 0, found: [], thumb: [0, 0, 0, 0]), FrameFacts(time: 0.5, found: [], thumb: [0, 0, 0.05, 0]),
                      FrameFacts(time: 1.4, found: [], thumb: [1, 1, 1, 1])]
        XCTAssertEqual(VideoSampling.sceneChanges(frames), [1.4])
        // A cut in the same room (a real Short's: 0.085 on average) counts;
        // a still shot's grain (0.02) doesn't.
        let room = [FrameFacts(time: 0, found: [], thumb: [0.5, 0.5]), FrameFacts(time: 0.5, found: [], thumb: [0.585, 0.415]),
                    FrameFacts(time: 1, found: [], thumb: [0.6, 0.43])]
        XCTAssertEqual(VideoSampling.sceneChanges(room), [0.5])
    }

    func testABCDSoundOffHookCaptionsBrandAndCTA() {
        let duration = 24.0
        var samples: [FrameFacts] = []
        for t in stride(from: 0.0, to: duration, by: 1) {
            var found: [CreativeItem] = []
            if t >= 4 && t < 9 { found.append(text(Int(t), "Glow this Diwali", UnitRect(0.1, 0.3, 0.8, 0.05), time: t)) }
            if t == 7 { found.append(text(100, "Only ₹499", UnitRect(0.1, 0.8, 0.4, 0.04), time: t)) }
            if t == 2 { found.append(CreativeItem(id: 200, kind: .logo, rect: UnitRect(0.05, 0.16, 0.1, 0.05), time: t)) }
            if t >= 20 { found.append(text(300 + Int(t), "Book on WhatsApp", UnitRect(0.1, 0.4, 0.8, 0.05), time: t)) }
            samples.append(FrameFacts(time: t, found: found, thumb: []))
        }
        let video = VideoFacts(duration: duration, samples: samples,
                               speech: [Heard(text: "Hello", start: 0.2, end: 0.8), Heard(text: "friends", start: 0.9, end: 2.5),
                                        Heard(text: "glow", start: 5, end: 8)],
                               audio: AudioLevels(meanDB: -18, peakDB: -3, clipped: 0), hasAudio: true,
                               firstFrameStrength: 0.7, sceneChanges: [1.4])
        let report = VideoReport.build(video, file: file(1080, 1920, type: "mp4", video: true, duration: duration), placement: reels,
                                       brand: "", chosen: [reels, AdPlacements.placement(.metaStories), AdPlacements.placement(.youtubeShorts)])
        let checks = Dictionary(uniqueKeysWithValues: report.checks.map { ($0.id, $0) })
        XCTAssertEqual(checks["a.hook"]?.level, .bad)
        XCTAssertEqual(checks["a.first"]?.chip, "Strong")
        XCTAssertEqual(checks["a.scene"]?.title, "First scene change at 1.4 s")
        XCTAssertEqual(checks["b.logo"]?.title, "Brand seen at 0:02")
        XCTAssertEqual(checks["c.captions"]?.level, .warn, checks["c.captions"]?.title ?? "")
        XCTAssertEqual(checks["c.audio"]?.level, .good)
        XCTAssertEqual(checks["d.cta"]?.level, .good)
        XCTAssertEqual(checks["d.length"]?.title, "Length 24 s · Reels, Stories, Shorts")
        XCTAssertEqual(report.timeline.hidden, [Segment(start: 7, end: 8)])
        XCTAssertTrue(report.timeline.marks.contains { $0.label == "0:07 text under the caption" })
        XCTAssertEqual(report.firstIssue, 0)
    }

    func testACardOfNotesOnlyHasNoVerdictAndMarksNameWhatCoversTheText() {
        let note = CCheck(id: "c.captions", title: "Sound isn't read", level: .info, chip: "Not checked")
        XCTAssertEqual(ABCDCard(letter: "C", title: "Connect", checks: [note]).level, .info)
        // Text under Reels' top row at 0:00 is named as under the top row.
        let top = FrameFacts(time: 0, found: [text(1, "1st year of college", UnitRect(0.2, 0.05, 0.6, 0.05))], thumb: [])
        let video = VideoFacts(duration: 2, samples: [top, FrameFacts(time: 1, found: [], thumb: [])], speechNote: "not checked")
        let report = VideoReport.build(video, file: file(1080, 1920, type: "mp4", video: true, duration: 2), placement: reels, brand: "", chosen: [reels])
        XCTAssertTrue(report.timeline.marks.contains { $0.label == "0:00 text under the top row" }, "\(report.timeline.marks)")
    }

    func testAudioMeter() {
        let rate = 16_000.0
        let sine = (0..<16_000).map { Swift.Float(0.1 * sin(Double($0) * 2 * .pi * 440 / rate)) }
        let levels = AudioMeter.levels(sine, rate: rate)!
        XCTAssertEqual(levels.meanDB, -23, accuracy: 0.5)
        XCTAssertEqual(levels.clipped, 0)
        let clipped = AudioMeter.levels(sine.map { $0 * 20 > 1 ? 1 : $0 * 20 }, rate: rate)!
        XCTAssertGreaterThan(clipped.clipped, 0.1)
    }

    // MARK: - the report

    func testReportTextAndFixesFirst() {
        var facts = CreativeFacts(file: file(1080, 1920))
        facts.found = [text(1, "Diwali Skin Care Offer", UnitRect(0.1, 0.22, 0.8, 0.06)),
                       text(2, "₹499 consult", UnitRect(0.08, 0.78, 0.35, 0.035)),
                       text(3, "Permanent cure for acne", UnitRect(0.1, 0.4, 0.8, 0.02))]
        let report = CreativeReport.build(facts, placement: reels, chosen: [reels, feed], adText: AdText(), category: .health, india: true, brand: "")
        XCTAssertEqual(report.fixes.count, 3)
        XCTAssertTrue(report.fixes[0].contains("₹499"), report.fixes[0])
        XCTAssertLessThan(report.ready, 100)
        XCTAssertLessThan(report.policyScore, 80)
        let text = report.text(file: facts.file, space: "Dr Akshata")
        XCTAssertTrue(text.hasPrefix("Creative check: ad.png\n1080 × 1920 · 9:16 · PNG · 1.8 MB\nPlacement: Meta Reels · Space: Dr Akshata"), text)
        XCTAssertTrue(text.contains("Meta Feed 4:5: crop to 1080 × 1350 (4:5)"))
        XCTAssertTrue(text.hasSuffix("A risk warning, not a guarantee. Checked on this Mac by Sero; nothing was uploaded."))
        XCTAssertTrue(report.fits.contains { $0.title == "Meta Feed 4:5 needs a crop" })
    }

    // MARK: - on generated pictures and video

    /// A 1080 × 1920 creative with dark text on light ground at known places.
    private func picture(lines: [(String, CGFloat, CGFloat)], size: CGSize = CGSize(width: 1080, height: 1920)) -> CGImage {
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.98, green: 0.96, blue: 0.9, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        for (words, top, points) in lines {
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: points), .foregroundColor: NSColor(white: 0.08, alpha: 1)]
            // `top` is from the top, as the checker measures.
            NSAttributedString(string: words, attributes: attributes).draw(at: NSPoint(x: 90, y: size.height - top - points * 1.2))
        }
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()!
    }

    private func save(_ image: CGImage, _ name: String) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + name)
        let rep = NSBitmapImageRep(cgImage: image)
        try! rep.representation(using: .png, properties: [:])!.write(to: url)
        return url
    }

    func testVisionFindsTextOnAGeneratedPictureAndFlagsWhatTheCaptionHides() async throws {
        let url = save(picture(lines: [("DIWALI SKIN CARE", 420, 96), ("Rs 499 consult", 1_560, 64)]), "ad.png")
        defer { try? FileManager.default.removeItem(at: url) }
        let facts = try await CreativeAnalysis.image(url) { _, _ in }
        XCTAssertEqual(facts.file.width, 1080)
        XCTAssertEqual(facts.file.height, 1920)
        let texts = facts.found.filter { $0.kind == .text }
        let headline = try XCTUnwrap(texts.first { $0.text.uppercased().contains("DIWALI") }, "\(texts.map(\.text))")
        XCTAssertEqual(headline.rect.y, 420.0 / 1920, accuracy: 0.03)
        XCTAssertGreaterThan(headline.contrast ?? 0, 7)
        let price = try XCTUnwrap(texts.first { $0.text.contains("499") }, "\(texts.map(\.text))")
        XCTAssertGreaterThan(price.rect.y, 0.78)
        XCTAssertNotNil(facts.heat)
        let report = CreativeReport.build(facts, placement: reels, chosen: [reels], adText: AdText(), category: .general, india: true, brand: "")
        XCTAssertTrue(report.hidden.contains { $0.title.contains("499") && $0.level == .bad }, "\(report.hidden.map(\.title))")
        XCTAssertTrue(report.hidden.contains { $0.title == "Headline in the safe area" })
        XCTAssertTrue(report.attention.contains { $0.label == "Headline" && $0.rect != nil })
    }

    func testAGeneratedVideoGetsATimeline() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-ad.mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let size = CGSize(width: 540, height: 960)
        let blank = picture(lines: [], size: size)
        let worded = picture(lines: [("BOOK NOW", 760, 72)], size: size)
        try await writeVideo(to: url, size: size, frames: [blank, blank, worded, worded], fps: 2)
        CreativeAnalysis.hearing = false
        defer { CreativeAnalysis.hearing = true }
        let facts = try await CreativeAnalysis.video(url) { _, _ in }
        let video = try XCTUnwrap(facts.video)
        XCTAssertEqual(video.duration, 2, accuracy: 0.1)
        XCTAssertFalse(video.hasAudio)
        XCTAssertGreaterThanOrEqual(video.samples.count, 4)
        let report = VideoReport.build(video, file: facts.file, placement: reels, brand: "", chosen: [reels])
        XCTAssertEqual(report.timeline.text.first?.start ?? 0, 1, accuracy: 0.01, "\(report.timeline.text)")
        XCTAssertFalse(report.timeline.hidden.isEmpty, "BOOK NOW sits under the Reels caption")
        XCTAssertEqual(report.cards.first { $0.letter == "D" }?.checks.first?.level, .good)
    }

    func testStreamedVideoGeometryAndWhatCountsAsAFile() {
        XCTAssertTrue(StreamedVideo.isFile(URL(string: "https://cdn.example.com/ad.mp4")!))
        XCTAssertFalse(StreamedVideo.isFile(URL(string: "blob:https://www.youtube.com/0b1c")!))
        XCTAssertFalse(StreamedVideo.isFile(URL(string: "https://example.com/live/index.m3u8")!))
        // A 9:16 video in a 16:9 box: letterboxed in the middle.
        let shown = StreamedVideo.shown(box: CGRect(x: 0, y: 0, width: 1600, height: 900), width: 1080, height: 1920, cover: false)
        XCTAssertEqual(shown.width, 506.25, accuracy: 0.01)
        XCTAssertEqual(shown.height, 900, accuracy: 0.01)
        XCTAssertEqual(shown.midX, 800, accuracy: 0.01)
        XCTAssertEqual(StreamedVideo.shown(box: CGRect(x: 5, y: 5, width: 100, height: 100), width: 1080, height: 1920, cover: true),
                       CGRect(x: 5, y: 5, width: 100, height: 100))
        XCTAssertEqual(StreamedVideo.size(width: 2160, height: 3840, fallback: .zero), CGSize(width: 1080, height: 1920))
        XCTAssertEqual(StreamedVideo.size(width: 0, height: 0, fallback: CGSize(width: 601, height: 1067)), CGSize(width: 602, height: 1068))
        XCTAssertTrue(StreamedVideo.isBlank([0.01, 0.02, 0.0]))
        XCTAssertFalse(StreamedVideo.isBlank([0.01, 0.5]))
    }

    func testFramesReadFromAPageBecomeAClipThatChecksLikeAFile() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-page.mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let size = CGSize(width: 540, height: 960)
        let blank = picture(lines: [], size: CGSize(width: 270, height: 480))
        let worded = picture(lines: [("BOOK NOW", 380, 36)], size: CGSize(width: 270, height: 480))
        // Frames at uneven times, smaller than the clip, as a page gives them.
        try await FrameMovie.write([(0, blank), (0.5, blank), (1.0, worded), (1.5, worded)], size: size, duration: 2, to: url)
        CreativeAnalysis.hearing = false
        defer { CreativeAnalysis.hearing = true }
        let facts = try await CreativeAnalysis.video(url) { _, _ in }
        let video = try XCTUnwrap(facts.video)
        XCTAssertEqual(facts.file.width, 540)
        XCTAssertEqual(facts.file.height, 960)
        XCTAssertEqual(video.duration, 2, accuracy: 0.1)
        let report = VideoReport.build(video, file: facts.file, placement: reels, brand: "", chosen: [reels])
        XCTAssertEqual(report.timeline.text.first?.start ?? 0, 1, accuracy: 0.26, "\(report.timeline.text)")
    }

    @MainActor
    func testAStreamedVideoOnAPageIsReadFrameByFrame() async throws {
        TestWorld.enter()
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = folder.appendingPathComponent("ad.mp4")
        let size = CGSize(width: 360, height: 640)
        let blank = picture(lines: [], size: size)
        let worded = picture(lines: [("BOOK NOW", 300, 44)], size: size)
        try await writeVideo(to: clip, size: size, frames: [blank, blank, worded, worded], fps: 2)
        // Played from a blob, as a streaming site's video is: no file to fetch.
        let page = folder.appendingPathComponent("page.html")
        try """
        <html><body style="margin:0;background:#000"><video muted playsinline style="width:270px;height:480px"></video>
        <div style="position:absolute;left:0;top:400px;width:270px;height:80px;background:red">a page's own layer</div>
        <script>
        var bytes = Uint8Array.from(atob('\(try Data(contentsOf: clip).base64EncodedString())'), c => c.charCodeAt(0));
        var v = document.querySelector('video'); v.preload = 'auto';
        v.src = URL.createObjectURL(new Blob([bytes], { type: 'video/mp4' })); v.load();
        </script>
        </body></html>
        """.write(to: page, atomically: true, encoding: .utf8)
        let web = PageView(frame: NSRect(x: 0, y: 0, width: 600, height: 600), configuration: WKWebViewConfiguration())
        let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 600, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = web
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        web.loadFileURL(page, allowingReadAccessTo: folder)
        var ready = false
        for _ in 0..<200 where !ready {
            try await Task.sleep(nanoseconds: 50_000_000)
            ready = (try? await web.evaluateJavaScript("var v = document.querySelector('video'); v && v.readyState >= 2 && v.src.startsWith('blob:')", in: nil, contentWorld: Web.world)) as? Bool == true
        }
        let state = try? await web.evaluateJavaScript("var v = document.querySelector('video'); [v.src.slice(0, 5), v.readyState, v.networkState, v.error && v.error.code].join(' ')", in: nil, contentWorld: .page)
        XCTAssertTrue(ready, "the blob video never loaded: \(String(describing: state))")
        _ = try await web.evaluateJavaScript("window.__seroCreativeVideo = document.querySelector('video'); true", in: nil, contentWorld: Web.world)
        let made = try await StreamedVideo.record(web: web, frame: nil, origin: .zero, name: "page.mp4") { _, _ in }
        CreativeAnalysis.hearing = false
        defer { CreativeAnalysis.hearing = true }
        let facts = try await CreativeAnalysis.video(made) { _, _ in }
        let video = try XCTUnwrap(facts.video)
        XCTAssertEqual(facts.file.width, 360)
        XCTAssertEqual(facts.file.height, 640)
        XCTAssertEqual(video.duration, 2, accuracy: 0.1)
        let words = video.samples.filter { $0.time >= 1.1 }.flatMap(\.found).map(\.text).joined(separator: " ")
        XCTAssertTrue(words.uppercased().contains("BOOK"), "frames after 1 s: \(words)")
        XCTAssertFalse(video.samples.filter { $0.time < 0.9 }.flatMap(\.found).contains { $0.text.uppercased().contains("BOOK") })
        XCTAssertFalse(words.contains("layer"), "the page's own layer was read: \(words)")
        // The page as it was: its layer back.
        let back = try await web.evaluateJavaScript("document.querySelector('div').style.visibility", in: nil, contentWorld: Web.world) as? String
        XCTAssertEqual(back ?? "", "")
    }

    private func writeVideo(to url: URL, size: CGSize, frames: [CGImage], fps: Int32) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264,
                                                                           AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height)])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB, kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height)])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for (index, image) in frames.enumerated() {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 10_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            let context = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                    bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
            context.draw(image, in: CGRect(origin: .zero, size: size))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: fps))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames.count), timescale: fps))
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, writer.error?.localizedDescription ?? "")
    }
}
