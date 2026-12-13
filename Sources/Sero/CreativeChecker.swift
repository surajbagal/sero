import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import WebKit

// Sero 1.4: the Creative Checker. Check an ad before money goes on it: a
// picture or a video dropped, pasted or opened in its window, or right-
// clicked on any page (Drive, Canva, a client's site, the Ad Library) and
// fetched through that tab's own data store, signed in as the tab is. It
// shows the space it is checking in. Everything runs on this Mac: nothing
// is uploaded and the page gets no script of the checker's (a video's
// address comes from WebKit's own Copy Video Address).
//
// The window and its model are here, the views in CreativeViews.swift, the
// rules in CreativeSpecs.swift and CreativePolicy.swift, the logic in
// CreativeLogic.swift and CreativeVideoLogic.swift, and the frameworks'
// part in CreativeAnalysis.swift.

@MainActor
final class CreativeModel: ObservableObject {
    static let shared = CreativeModel()

    enum Mode: String, CaseIterable, Identifiable {
        case safe = "Safe zones", attention = "Attention", feed = "Feed", glance = "Glance"
        var id: String { rawValue }
    }

    @Published private(set) var url: URL?
    @Published private(set) var facts: CreativeFacts?
    @Published private(set) var report: CreativeReport?
    @Published private(set) var picture: NSImage?
    @Published private(set) var working = false
    @Published private(set) var progress = 0.0
    @Published private(set) var step = ""
    @Published private(set) var failure: String?
    @Published var mode: Mode = .safe
    @Published var placementID: AdPlacement.ID {
        didSet { store.set(placementID.rawValue, forKey: "creative.placement"); rebuild() }
    }
    @Published var chosen: [AdPlacement.ID] {
        didSet { store.set(chosen.map(\.rawValue), forKey: "creative.placements"); rebuild() }
    }
    @Published var adText = AdText() { didSet { if adText != oldValue { rebuild(); safer.cancel() } } }
    @Published var category: PolicyCategory = .general { didSet { if category != oldValue { rebuild() } } }
    /// Whether the category was picked by hand; otherwise Sero guesses it.
    @Published var categoryPicked = false
    @Published var india: Bool {
        didSet { store.set(india, forKey: "creative.india"); rebuild() }
    }
    @Published var brand = "" {
        didSet { if brand != oldValue { store.set(brand, forKey: brandKey); rebuild() } }
    }
    @Published private(set) var space = ""
    private var spaceID = ""
    /// A video's moment on the preview.
    @Published var time = 0.0 { didSet { if time != oldValue { showFrame() } } }
    @Published private(set) var frame: NSImage?

    let fixes = AIJob<[String]>()
    let safer = AIJob<[String]>()

    private let store = Store.settings
    private var task: Task<Void, Never>?
    private var frameTask: Task<Void, Never>?
    /// A streamed video's frames read from its page (record): no sound.
    private var pageClip: URL?
    private var brandKey: String { "creative.brand." + spaceID }

    init() {
        placementID = Store.settings.string(forKey: "creative.placement").flatMap(AdPlacement.ID.init(rawValue:)) ?? .metaReels
        let saved = (Store.settings.stringArray(forKey: "creative.placements") ?? []).compactMap(AdPlacement.ID.init(rawValue:))
        chosen = saved.isEmpty ? AdPlacements.defaultChosen : saved
        india = Store.settings.object(forKey: "creative.india") as? Bool ?? true
    }

    var placement: AdPlacement { AdPlacements.placement(placementID) }
    var chosenPlacements: [AdPlacement] { chosen.map(AdPlacements.placement) }
    var isVideo: Bool { facts?.file.isVideo ?? false }

    /// The space the checker works in: its name on the window, and its
    /// brand name remembered with it.
    func inSpace(of browser: Browser?) {
        guard let browser else { return }
        space = browser.space.name
        spaceID = browser.spaceID.uuidString
        let kept = store.string(forKey: brandKey) ?? ""
        if brand != kept { brand = kept }
    }

    // MARK: - checking

    func open(_ url: URL) {
        task?.cancel()
        frameTask?.cancel()
        fixes.cancel()
        safer.cancel()
        self.url = url
        facts = nil
        report = nil
        failure = nil
        frame = nil
        time = 0
        categoryPicked = false
        picture = CreativeAnalysis.isVideo(url) ? nil : NSImage(contentsOf: url)
        working = true
        progress = 0
        step = "Starting"
        let started = Date()
        task = Task { [weak self] in
            do {
                let read = try await Intelligence.offMain {
                    try await CreativeAnalysis.analyse(url) { fraction, step in
                        Task { @MainActor in
                            guard let self, self.url == url, self.working else { return }
                            self.progress = fraction
                            self.step = step
                        }
                    }
                }
                guard let self, !Task.isCancelled, self.url == url else { return }
                var facts = read
                if url == self.pageClip {
                    // Read from the page: the frames came, the sound didn't.
                    facts.video?.hasAudio = true
                    facts.video?.speechNote = "Sound isn't read from a streamed video: drop the file here to hear the voice"
                }
                self.facts = facts
                self.working = false
                PerfLog.mark("creative.check \(Int(Date().timeIntervalSince(started) * 1000)) ms")
                if facts.file.isVideo { self.showFrame() }
                self.rebuild()
                self.writeFixes()
            } catch {
                guard let self, self.url == url else { return }
                self.working = false
                if error is CancellationError || Task.isCancelled { self.failure = "Stopped."; return }
                self.failure = (error as? CreativeAnalysis.Failure)?.message ?? "Sero couldn't check this file."
            }
        }
    }

    /// A creative made first, then checked: a streamed video's frames,
    /// read from its page into a clip in the checker's own folder.
    func record(_ make: @escaping @MainActor (@escaping CreativeAnalysis.Progress) async throws -> URL) {
        task?.cancel()
        frameTask?.cancel()
        fixes.cancel()
        safer.cancel()
        url = nil
        facts = nil
        report = nil
        picture = nil
        frame = nil
        failure = nil
        working = true
        progress = 0
        step = "Reading the video from the page"
        task = Task { [weak self] in
            do {
                let file = try await make { fraction, step in
                    Task { @MainActor in
                        guard let self, self.working, self.url == nil else { return }
                        self.progress = fraction
                        self.step = step
                    }
                }
                try Task.checkCancellation()
                self?.pageClip = file
                self?.open(file)
            } catch {
                guard let self, self.url == nil else { return }
                self.working = false
                if error is CancellationError || Task.isCancelled { self.failure = "Stopped."; return }
                self.failure = (error as? StreamedVideo.Failure)?.message ?? "Sero couldn't read this video from the page."
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        working = false
        failure = "Stopped."
    }

    func clear() {
        task?.cancel()
        url = nil
        facts = nil
        report = nil
        picture = nil
        frame = nil
        failure = nil
        working = false
    }

    /// The findings again for the placement, the ad text, the category:
    /// all logic, quick, on the main thread.
    func rebuild() {
        guard let facts else { report = nil; return }
        if !categoryPicked {
            let words = (facts.video.map { $0.samples.flatMap(\.found) } ?? facts.found).map(\.text)
                + (facts.video?.speech.map(\.text) ?? []) + [adText.primary, adText.headline]
            let guess = PolicyCategory.suggest(words.joined(separator: " "))
            if guess != category { category = guess; return }
        }
        report = CreativeReport.build(facts, placement: placement, chosen: chosenPlacements, adText: adText,
                                      category: category, india: india, brand: brand)
    }

    /// The dot on a placement's chip: whether this creative passes there.
    func passes(_ id: AdPlacement.ID) -> Bool? {
        guard let facts else { return nil }
        let placement = AdPlacements.placement(id)
        let found = facts.video.map { $0.samples.flatMap(\.found) } ?? facts.found
        return Fit.passes(facts.file, placement, hidden: Hidden.items(found, in: placement))
    }

    // MARK: - Apple Intelligence

    /// "Fix these first" in Apple Intelligence's words, from the findings.
    func writeFixes() {
        guard CreativeAI.on, let report, let facts else { return }
        let problems = CreativeScore.fixFirst(report.allChecks, count: 8).map { "- \($0.fix)" }
        guard !problems.isEmpty else { fixes.cancel(); return }
        let findings = "Creative: \(facts.file.summary), for \(report.placement.title).\n" + problems.joined(separator: "\n")
        fixes.run { try await Intelligence.offMain { try await CreativeAI.writer.fixes(findings: findings) } }
    }

    func writeSafer() {
        guard CreativeAI.on, let report else { return }
        let flagged = report.policy.hits.map(\.phrase)
        let text = ([adText.headline, adText.primary] + (facts?.found.filter { $0.kind == .text }.map(\.text) ?? []))
            .filter { !$0.isEmpty }.joined(separator: "\n")
        let category = self.category.title
        safer.run { try await Intelligence.offMain { try await CreativeAI.writer.safer(text: text, flagged: flagged, category: category) } }
    }

    // MARK: - a video's frame

    func jump(to seconds: Double) {
        mode = .safe
        time = max(0, min(seconds, facts?.video?.duration ?? seconds))
    }

    /// The sampled frame nearest the moment, for its overlays.
    var frameFacts: FrameFacts? {
        guard let samples = facts?.video?.samples, !samples.isEmpty else { return nil }
        return samples.min { abs($0.time - time) < abs($1.time - time) }
    }

    /// What the preview outlines: the image's items, or the frame's.
    var shownItems: [CreativeItem] {
        let items = isVideo ? (frameFacts?.found ?? []) : (facts?.found ?? [])
        return CreativeRoles.assign(items, brand: brand)
    }

    private func showFrame() {
        guard let url, isVideo else { return }
        frameTask?.cancel()
        let at = time
        frameTask = Task { [weak self] in
            let image = await Self.frame(of: url, at: at, side: 1_080)
            guard let self, !Task.isCancelled, self.url == url else { return }
            self.frame = image.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        }
    }

    nonisolated static func frame(of url: URL, at seconds: Double, side: CGFloat) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: side, height: side)
        let tolerance = CMTime(seconds: 0.05, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        return try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
    }

    /// The picture on the preview: the image, or the video's frame.
    var shown: NSImage? { isVideo ? frame : picture }

    // MARK: - output

    func reportText() -> String {
        guard let report, let facts else { return "" }
        return report.text(file: facts.file, space: space, aiFixes: fixes.value)
    }

    func copyReport() {
        let text = reportText()
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// The preview with its overlay, as a PNG.
    func savePreview() {
        guard let image = renderPreview() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let base = (url?.deletingPathExtension().lastPathComponent ?? "creative")
        panel.nameFieldStringValue = "\(base) – \(placement.title) check.png"
        guard panel.runModal() == .OK, let target = panel.url else { return }
        try? image.write(to: target)
    }

    func renderPreview() -> Data? {
        guard let shown, let facts else { return nil }
        let width = min(1_080.0, Double(facts.file.width))
        let height = width * Double(facts.file.height) / Double(max(1, facts.file.width))
        let view = CreativeOverlayStack(image: shown, placement: placement, items: shownItems, report: report,
                                        heat: mode == .attention ? facts.heat : nil, mode: mode == .attention ? .attention : .safe)
            .frame(width: width, height: height)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }

    /// A video's frames at its issues (or every scene), as PNGs in a folder.
    func saveFrames() {
        guard let url, let report, let video = report.video else { return }
        var times = video.timeline.marks.map(\.time) + video.checks.filter { $0.level != .good }.compactMap(\.time)
        if times.isEmpty { times = [0] + (facts?.video?.sceneChanges ?? []) }
        let unique = Array(Set(times.map { ($0 * 10).rounded() / 10 })).sorted().prefix(24)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Save Frames Here"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let base = url.deletingPathExtension().lastPathComponent
        Task.detached(priority: .userInitiated) {
            for seconds in unique {
                guard let image = await Self.frame(of: url, at: seconds, side: 4_096) else { continue }
                let rep = NSBitmapImageRep(cgImage: image)
                let name = "\(base) \(CreativeText.clock(seconds).replacingOccurrences(of: ":", with: "."))\(seconds.truncatingRemainder(dividingBy: 1) >= 0.05 ? String(format: "+%.1f", seconds.truncatingRemainder(dividingBy: 1)).replacingOccurrences(of: "+0", with: "") : "").png"
                try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name))
            }
        }
    }

    // MARK: - in

    /// From the pasteboard: a file, or a picture's bytes.
    @discardableResult
    func paste(_ board: NSPasteboard = .general) -> Bool {
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let file = urls.first(where: CreativeChecker.takes) {
            open(file)
            return true
        }
        for type in [NSPasteboard.PasteboardType.png, .tiff, NSPasteboard.PasteboardType("public.jpeg")] {
            if let data = board.data(forType: type) {
                let ext = type == .png ? "png" : type == .tiff ? "tiff" : "jpg"
                guard let file = CreativeChecker.keep(data, name: "Pasted image.\(ext)") else { return false }
                open(file)
                return true
            }
        }
        return false
    }

    func openPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .movie]
        panel.allowsMultipleSelection = false
        panel.message = "Choose an ad: an image or a video. It stays on this Mac."
        guard panel.runModal() == .OK, let file = panel.url else { return }
        open(file)
    }
}

@MainActor
enum CreativeChecker {
    private static var window: NSWindow?
    private static var pasting: Any?

    /// Window › Creative Checker… and its key.
    static func show(for browser: Browser?) {
        CreativeModel.shared.inSpace(of: browser)
        guard !Store.testing || benchWindow else { return }
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let made = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1_060, height: 780),
                            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                            backing: .buffered, defer: false)
        made.title = "Creative Checker"
        made.titlebarAppearsTransparent = true
        made.isReleasedWhenClosed = false
        made.minSize = NSSize(width: 880, height: 620)
        made.contentView = NSHostingView(rootView: CreativeView(model: .shared))
        if Store.testing {
            // A test world keeps its windows off every screen.
            made.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
        } else {
            made.center()
            made.setFrameAutosaveName("SeroCreativeChecker")
        }
        made.makeKeyAndOrderFront(nil)
        window = made
        // ⌘V with no text field in charge: a picture or a file to check.
        pasting = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.window === window, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  event.charactersIgnoringModifiers == "v", !(window?.firstResponder is NSText) else { return event }
            return CreativeModel.shared.paste() ? nil : event
        }
    }

    /// The window's content, for the bench to draw.
    static var shownView: NSView? { window?.contentView }

    /// Set by the bench: the window comes up in a test world too.
    nonisolated(unsafe) static var benchWindow = false

    static func show(_ file: URL, for browser: Browser?) {
        show(for: browser)
        CreativeModel.shared.open(file)
    }

    static func takes(_ url: URL) -> Bool {
        let type = url.pathExtension.lowercased()
        return CreativeAnalysis.imageTypes.contains(type) || CreativeAnalysis.videoTypes.contains(type)
            || (UTType(filenameExtension: type).map { $0.conforms(to: .image) || $0.conforms(to: .movie) } ?? false)
    }

    /// Where fetched and pasted creatives are kept while checked: Sero's own
    /// temporary folder, emptied by macOS.
    static let folder: URL = {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Creative Checker", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    static func keep(_ data: Data, name: String) -> URL? {
        let place = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let file = place.appendingPathComponent(name)
        return (try? data.write(to: file)) == nil ? nil : file
    }

    /// WebKit's Copy Video Address has put the address on the pasteboard
    /// (since `count`): `then` gets it.
    static func fromCopiedLink(since count: Int, tries: Int = 20, then: @escaping @MainActor (URL) -> Void) {
        let board = NSPasteboard.general
        guard board.changeCount != count else {
            if tries > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    MainActor.assumeIsolated { fromCopiedLink(since: count, tries: tries - 1, then: then) }
                }
            }
            return
        }
        let text = board.string(forType: .URL) ?? board.string(forType: .string)
        guard let text, let link = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        then(link)
    }
}

// MARK: - fetching from a page

extension Browser {
    /// "✦ Check as Ad Creative": the picture or video at `url`, fetched by
    /// the tab's own web view (its cookies and sign-ins, so a Drive or a
    /// client's private page works), into the checker. A blob: picture is
    /// read inside the page that made it.
    func checkCreative(at url: URL, in tab: Tab, video: Bool) {
        CreativeChecker.show(for: self)
        let model = CreativeModel.shared
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "blob" {
            guard !video else {
                announce("This video streams in pieces. Download it, then drop the file on the Creative Checker.")
                return
            }
            Task {
                guard let data = await imageData(at: url, in: tab), let file = CreativeChecker.keep(data, name: "Image from \(tab.address?.host() ?? "page").png") else {
                    announce("Couldn't fetch that image")
                    return
                }
                model.open(file)
            }
            return
        }
        if scheme == "data", let data = try? Data(contentsOf: url) {
            if let file = CreativeChecker.keep(data, name: video ? "Video.mp4" : "Image.png") { model.open(file) }
            return
        }
        guard ["http", "https"].contains(scheme), let web = tab.built else { return }
        announce(video ? "Fetching the video for the Creative Checker…" : "Fetching the image for the Creative Checker…")
        web.startDownload(using: URLRequest(url: url)) { [weak self] download in
            CreativeFetch.start(download, video: video) { file in
                guard let file else {
                    self?.announce(video ? "Couldn't fetch that video" : "Couldn't fetch that image")
                    return
                }
                model.open(file)
            }
        }
    }
}

/// One creative fetched by a tab's web view, to the checker's folder, let
/// go of past its limit.
@MainActor
final class CreativeFetch: NSObject, WKDownloadDelegate {
    private static var running: Set<CreativeFetch> = []
    private let video: Bool
    private let done: (URL?) -> Void
    private var target: URL?

    private init(video: Bool, done: @escaping (URL?) -> Void) {
        self.video = video
        self.done = done
    }

    static func start(_ download: WKDownload, video: Bool, done: @escaping (URL?) -> Void) {
        let fetch = CreativeFetch(video: video, done: done)
        running.insert(fetch)
        download.delegate = fetch
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let limit: Int64 = video ? 2_000_000_000 : 60_000_000
        if response.expectedContentLength > limit {
            finish(nil)
            return nil
        }
        var name = suggestedFilename.isEmpty ? (video ? "Video" : "Image") : suggestedFilename
        if URL(fileURLWithPath: name).pathExtension.isEmpty,
           let ext = response.mimeType.flatMap({ UTType(mimeType: $0)?.preferredFilenameExtension }) {
            name += "." + ext
        }
        let place = CreativeChecker.folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        target = place.appendingPathComponent(name)
        return target
    }

    func downloadDidFinish(_ download: WKDownload) { finish(target) }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) { finish(nil) }

    private func finish(_ file: URL?) {
        guard CreativeFetch.running.remove(self) != nil else { return }
        done(file)
    }
}

// MARK: - a streamed video, read from its page

extension StreamedVideo {
    /// The video the right-click found, or, when the page has swapped it
    /// (YouTube's player does), the biggest loaded one in view now.
    static let find = """
    function seroVideo() {
      var v = window.__seroCreativeVideo;
      if (v && v.isConnected && v.getClientRects().length) return v;
      var best = null, most = 0;
      document.querySelectorAll('video').forEach(function (c) {
        var r = c.getBoundingClientRect();
        var w = Math.min(r.right, innerWidth) - Math.max(r.left, 0), h = Math.min(r.bottom, innerHeight) - Math.max(r.top, 0);
        var seen = Math.max(0, w) * Math.max(0, h) * (c.readyState >= 2 ? 2 : 1);
        if (seen > most) { most = seen; best = c; }
      });
      if (best) window.__seroCreativeVideo = best;
      return best;
    }
    function seroInView(b) {
      return b.width > 0 && b.height > 0 && b.top >= -1 && b.left >= -1 && b.bottom <= innerHeight + 1 && b.right <= innerWidth + 1;
    }

    """

    /// The video the right-click found (ImageRelay keeps it in Sero's world),
    /// paused, with the page's own layers over it set aside so its frames
    /// read clean. Runs once, on your click: no script stays behind.
    static let ready = find + """
    var v = seroVideo();
    if (!v) return null;
    var was = { t: v.currentTime, paused: v.paused };
    // Not started yet: played for a moment, silently, so it loads and its
    // player puts it in its box; put back below as it was.
    if (v.readyState < 2 || !isFinite(v.duration)) {
      var muted = v.muted;
      v.muted = true;
      try { await v.play(); } catch (error) {}
      for (var w = 0; w < 80 && (v.readyState < 2 || !isFinite(v.duration)); w++) await new Promise(function (done) { setTimeout(done, 50); });
      await new Promise(function (done) { setTimeout(done, 300); });
      v.pause();
      v.muted = muted;
    }
    v.pause();
    // Never scrolled here: a feed of Shorts snaps to the next one. A player
    // that kept the video out of its box until it played is waited for.
    var box = v.getBoundingClientRect();
    for (var k = 0; k < 40 && !seroInView(box); k++) {
      await new Promise(function (done) { setTimeout(done, 50); });
      box = v.getBoundingClientRect();
    }
    var hidden = [];
    for (var n = v; n && n.parentElement && n !== document.body; n = n.parentElement) {
      var kids = n.parentElement.children;
      for (var i = 0; i < kids.length; i++) {
        var k = kids[i];
        if (k === n || k.contains(v)) continue;
        var r = k.getBoundingClientRect();
        if (r.right <= box.left || r.left >= box.right || r.bottom <= box.top || r.top >= box.bottom) continue;
        hidden.push([k, k.style.getPropertyValue('visibility'), k.style.getPropertyPriority('visibility')]);
        k.style.setProperty('visibility', 'hidden', 'important');
      }
    }
    window.__seroCreativeKept = { was: was, hidden: hidden };
    return { duration: isFinite(v.duration) ? v.duration : 0, live: v.duration === Infinity, w: v.videoWidth, h: v.videoHeight, cover: getComputedStyle(v).objectFit === 'cover' };
    """

    /// To the moment `t`, its picture on screen: where the video's box is.
    static let seek = find + """
    var v = seroVideo();
    if (!v) return null;
    if (Math.abs(v.currentTime - t) > 0.01) {
      await new Promise(function (done) {
        var timer = setTimeout(done, 4000);
        v.addEventListener('seeked', function () { clearTimeout(timer); done(); }, { once: true });
        v.currentTime = t;
      });
    }
    for (var i = 0; i < 40 && v.readyState < 2; i++) await new Promise(function (done) { setTimeout(done, 50); });
    await new Promise(function (done) { setTimeout(done, 60); });
    var r = v.getBoundingClientRect();
    for (var k = 0; k < 30 && !seroInView(r); k++) {
      await new Promise(function (done) { setTimeout(done, 50); });
      r = v.getBoundingClientRect();
    }
    return { x: r.left, y: r.top, w: r.width, h: r.height };
    """

    /// The page as it was: the layers back, the moment, playing or not.
    static let restore = """
    var v = window.__seroCreativeVideo, kept = window.__seroCreativeKept;
    if (!kept) return;
    kept.hidden.forEach(function (h) { h[0].style.setProperty('visibility', h[1], h[2]); });
    delete window.__seroCreativeKept;
    if (v) { v.currentTime = kept.was.t; if (!kept.was.paused) v.play().catch(function () {}); }
    """

    /// Reads the video's frames at the checker's times and writes them as a
    /// clip in the checker's folder.
    @MainActor
    static func record(web: PageView, frame: WKFrameInfo?, origin: CGPoint, name: String,
                       progress: @escaping CreativeAnalysis.Progress) async throws -> URL {
        guard let facts = try await web.callAsyncJavaScript(ready, arguments: [:], in: frame, contentWorld: Web.world) as? [String: Any] else {
            throw Failure.gone
        }
        defer { Task { @MainActor in _ = try? await web.callAsyncJavaScript(restore, arguments: [:], in: frame, contentWorld: Web.world) } }
        let duration = facts["duration"] as? Double ?? .nan
        if facts["live"] as? Bool == true { throw Failure.live }
        guard duration.isFinite, duration > 0 else { throw Failure.unloaded }
        let width = facts["w"] as? Double ?? 0, height = facts["h"] as? Double ?? 0
        let cover = facts["cover"] as? Bool ?? false
        let zoom = web.pageZoom * web.magnification
        let times = VideoSampling.times(duration: duration)
        var frames: [(time: Double, image: CGImage)] = []
        var blank = 0
        var size = CGSize.zero
        for (index, time) in times.enumerated() {
            try Task.checkCancellation()
            progress(0.9 * Double(index) / Double(times.count), "Reading frame \(index + 1) of \(times.count) from the page")
            guard let box = try await web.callAsyncJavaScript(seek, arguments: ["t": time], in: frame, contentWorld: Web.world) as? [String: Double] else {
                throw Failure.gone
            }
            let inFrame = shown(box: CGRect(x: box["x"] ?? 0, y: box["y"] ?? 0, width: box["w"] ?? 0, height: box["h"] ?? 0),
                                width: width, height: height, cover: cover)
            let rect = CGRect(x: origin.x + inFrame.minX * zoom, y: origin.y + inFrame.minY * zoom,
                              width: inFrame.width * zoom, height: inFrame.height * zoom)
            let seen = rect.intersection(web.bounds)
            guard rect.width >= 40, rect.height >= 40, seen.width * seen.height >= 0.9 * rect.width * rect.height else { throw Failure.unseen }
            if size == .zero { size = StreamedVideo.size(width: width, height: height, fallback: CGSize(width: rect.width * 2, height: rect.height * 2)) }
            let config = WKSnapshotConfiguration()
            config.rect = seen
            config.afterScreenUpdates = true
            let image: NSImage? = await withCheckedContinuation { done in
                web.takeSnapshot(with: config) { image, _ in done.resume(returning: image) }
            }
            guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            if isBlank(CreativeAnalysis.thumb(cg)) { blank += 1 }
            frames.append((time, cg))
        }
        guard !frames.isEmpty else { throw Failure.unseen }
        if blank == frames.count { throw Failure.protected }
        progress(0.95, "Making a clip of the frames")
        let place = CreativeChecker.folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let file = place.appendingPathComponent(name)
        try await FrameMovie.write(frames, size: size, duration: duration, to: file)
        return file
    }
}

extension Browser {
    /// "✦ Check as Ad Creative" on a video that streams: its frames read
    /// from the page, then checked like a file. No sound comes with them.
    func checkStreamed(in tab: Tab, frame: WKFrameInfo, origin: CGPoint) {
        guard let web = tab.built else { return }
        CreativeChecker.show(for: self)
        let host = tab.address?.host()?.replacingOccurrences(of: "www.", with: "") ?? "page"
        CreativeModel.shared.record { progress in
            try await StreamedVideo.record(web: web, frame: frame, origin: origin, name: "Video from \(host).mp4", progress: progress)
        }
    }
}
