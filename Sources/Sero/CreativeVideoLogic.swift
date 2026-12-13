import Foundation

// Sero 1.4: a video creative, as logic: when to sample frames, where the
// scenes change, the timeline's lanes (voice, text on screen, text hidden
// by the app) and the ABCD cards, after Google's ABCD framework for
// effective video ads (Attract, Brand, Connect, Direct). The frames, the
// speech and the audio levels come from CreativeAnalysis.swift.

/// A word or phrase heard, with its time.
struct Heard: Equatable, Sendable {
    let text: String
    let start: Double
    let end: Double
}

/// One sampled frame.
struct FrameFacts: Equatable, Sendable {
    let time: Double
    var found: [CreativeItem]
    /// A small luminance thumbnail, for scene changes.
    var thumb: [Swift.Float]
}

/// Loudness from the audio track.
struct AudioLevels: Equatable, Sendable {
    /// Mean of the loud parts, in dBFS.
    let meanDB: Double
    let peakDB: Double
    /// Share of samples at full scale.
    let clipped: Double
    /// RMS per 100 ms window, in dBFS.
    var windows: [Double] = []
}

struct VideoFacts: Sendable {
    var duration: Double
    var samples: [FrameFacts] = []
    var speech: [Heard] = []
    /// Why there is no speech lane, when there isn't: no audio, not allowed…
    var speechNote: String? = nil
    var audio: AudioLevels? = nil
    var hasAudio = true
    /// Saliency and contrast of the first frame, 0–1.
    var firstFrameStrength: Double = 0
    var sceneChanges: [Double] = []
}

/// A run of time on a lane.
struct Segment: Equatable, Sendable {
    var start: Double
    var end: Double
    var length: Double { max(0, end - start) }
}

struct TimelineMark: Equatable, Sendable, Identifiable {
    let time: Double
    let label: String
    let bad: Bool
    var id: String { "\(time)-\(label)" }
}

struct Timeline: Equatable, Sendable {
    let duration: Double
    let voice: [Segment]
    let text: [Segment]
    let hidden: [Segment]
    let marks: [TimelineMark]
}

enum VideoSampling {
    /// When to take a frame: densely through the hook, then sparser the
    /// longer the video, never more than `most`.
    static func times(duration: Double, most: Int = 120) -> [Double] {
        guard duration > 0 else { return [0] }
        let step: Double = duration <= 15 ? 0.5 : duration <= 60 ? 1 : duration <= 180 ? 2 : max(2, duration / Double(most - 8))
        var times = Set<Double>()
        // The first three seconds: every half second.
        var t = 0.0
        while t <= min(3, duration - 0.05) { times.insert(t); t += 0.5 }
        t = 0
        while t < duration { times.insert((t * 100).rounded() / 100); t += step }
        // The last frame, where the call to action is.
        times.insert(max(0, ((duration - 0.1) * 100).rounded() / 100))
        let sorted = times.sorted()
        guard sorted.count > most else { return sorted }
        let stride = Double(sorted.count) / Double(most)
        return (0..<most).map { sorted[min(sorted.count - 1, Int(Double($0) * stride))] }
    }

    /// Scene changes: where one frame's thumbnail differs from the last by
    /// more than `threshold` on average.
    static func sceneChanges(_ frames: [FrameFacts], threshold: Swift.Float = 0.08) -> [Double] {
        guard frames.count > 1 else { return [] }
        var out: [Double] = []
        for i in 1..<frames.count {
            let a = frames[i - 1].thumb, b = frames[i].thumb
            guard a.count == b.count, !a.isEmpty else { continue }
            var diff: Swift.Float = 0
            for j in 0..<a.count { diff += abs(a[j] - b[j]) }
            if diff / Swift.Float(a.count) > threshold { out.append(frames[i].time) }
        }
        return out
    }
}

enum TimelineMerge {
    /// Times where something is true, as runs: each time stands for the
    /// span to the next sample; runs closer than `gap` join.
    static func segments(_ times: [Double], present: [Bool], duration: Double, gap: Double = 0.01) -> [Segment] {
        guard times.count == present.count, !times.isEmpty else { return [] }
        var out: [Segment] = []
        for (i, t) in times.enumerated() where present[i] {
            let end = i + 1 < times.count ? times[i + 1] : duration
            out.append(Segment(start: t, end: max(t, end)))
        }
        return merge(out, gap: gap)
    }

    static func merge(_ segments: [Segment], gap: Double) -> [Segment] {
        var out: [Segment] = []
        for seg in segments.sorted(by: { $0.start < $1.start }) {
            if let last = out.last, seg.start <= last.end + gap {
                out[out.count - 1].end = max(last.end, seg.end)
            } else {
                out.append(seg)
            }
        }
        return out
    }

    /// Speech as runs: words closer than 0.6 s are one run.
    static func voice(_ heard: [Heard]) -> [Segment] {
        merge(heard.map { Segment(start: $0.start, end: max($0.end, $0.start + 0.2)) }, gap: 0.6)
    }

    /// Seconds where both lanes run.
    static func overlap(_ a: [Segment], _ b: [Segment]) -> Double {
        var total = 0.0
        for x in a { for y in b { total += max(0, min(x.end, y.end) - max(x.start, y.start)) } }
        return total
    }

    static func total(_ segments: [Segment]) -> Double { segments.reduce(0) { $0 + $1.length } }

    /// Whether anything of the lane falls inside start..<end.
    static func any(_ segments: [Segment], from start: Double, to end: Double) -> Bool {
        segments.contains { $0.end > start && $0.start < end }
    }
}

struct ABCDCard: Equatable, Sendable, Identifiable {
    let letter: String
    let title: String
    let checks: [CCheck]
    var id: String { letter }
    var level: SEOCheck.Level {
        // Nothing but notes (sound not checked): no verdict, not "Good".
        if !checks.isEmpty, checks.allSatisfy({ $0.level == .info }) { return .info }
        return checks.contains { $0.level == .bad } ? (checks.filter { $0.level == .bad }.count > 1 ? .bad : .warn)
            : checks.contains { $0.level == .warn } ? .warn : .good
    }
}

struct VideoReport: Equatable, Sendable {
    let timeline: Timeline
    let cards: [ABCDCard]
    /// The first problem's time, for Jump to.
    let firstIssue: Double?

    var checks: [CCheck] { cards.flatMap(\.checks) }

    static func build(_ video: VideoFacts, file: CreativeFile, placement: AdPlacement, brand: String, chosen: [AdPlacement]) -> VideoReport {
        let times = video.samples.map(\.time)
        let duration = max(video.duration, times.last ?? 0)
        let textLane = TimelineMerge.segments(times, present: video.samples.map { !$0.found.filter { $0.kind == .text }.isEmpty }, duration: duration)
        let hiddenPerFrame = video.samples.map { frame in
            Hidden.items(frame.found.filter { $0.kind == .text || $0.kind == .logo }, in: placement).contains { $0.serious }
        }
        let hiddenLane = TimelineMerge.segments(times, present: hiddenPerFrame, duration: duration)
        let voiceLane = TimelineMerge.voice(video.speech)

        var marks: [TimelineMark] = []
        // Attract: the sound-off hook.
        let hookEnd = min(3, duration)
        let talksEarly = TimelineMerge.any(voiceLane, from: 0, to: hookEnd)
        let textEarly = TimelineMerge.any(textLane, from: 0, to: hookEnd)
        var attract: [CCheck] = []
        if !video.hasAudio {
            attract.append(CCheck(id: "a.hook", title: "No sound track: made for sound off", level: textEarly ? .good : .warn,
                                  chip: textEarly ? "Good" : "Add text", fix: textEarly ? "" : "Put words on screen in the first 3 s: there is no sound to carry it.", time: 0))
        } else if talksEarly && !textEarly {
            attract.append(CCheck(id: "a.hook", title: "Sound-off hook: talking, no text, 0–\(Int(hookEnd)) s", level: .bad, chip: "Problem",
                                  fix: "Most people watch with the sound off: put the opening line on screen in the first 3 s.", time: 0))
            marks.append(TimelineMark(time: 0, label: "0:00–0:0\(Int(hookEnd)) voice, no text", bad: true))
        } else if textEarly {
            attract.append(CCheck(id: "a.hook", title: "Sound-off hook: text on screen in the first 3 s", level: .good, chip: "Good", time: 0))
        } else if video.speechNote != nil {
            attract.append(CCheck(id: "a.hook", title: "No text on screen in the first 3 s (voice not checked)", level: .warn, chip: "Needs work",
                                  fix: "Put a hook on screen in the first 3 s: most people watch with the sound off.", time: 0))
        } else {
            attract.append(CCheck(id: "a.hook", title: "Nothing said or written in the first 3 s", level: .warn, chip: "Needs work",
                                  fix: "Open with words on screen: a hook in the first 3 s stops the scroll.", time: 0))
        }
        let strong = video.firstFrameStrength >= 0.5
        attract.append(CCheck(id: "a.first", title: "First frame (before it plays)", level: strong ? .good : video.firstFrameStrength >= 0.3 ? .warn : .bad,
                              chip: strong ? "Strong" : "Weak", fix: strong ? "" : "Start on a bolder first frame: one clear subject with strong contrast.", time: 0))
        if let change = video.sceneChanges.first {
            attract.append(CCheck(id: "a.scene", title: "First scene change at \(CreativeText.seconds(change))", level: change <= 3 ? .good : .warn,
                                  chip: change <= 3 ? "Good" : "Slow", fix: change <= 3 ? "" : "Cut sooner: the first change comes at \(CreativeText.seconds(change)); within 3 s holds attention.",
                                  time: change))
        } else if duration > 3 {
            attract.append(CCheck(id: "a.scene", title: "No scene change", level: .warn, chip: "Slow",
                                  fix: "Add movement or a cut in the first 3 s.", time: nil))
        }

        // Brand: a logo or the brand's name in the first 5 s, on screen or said.
        var brandChecks: [CCheck] = []
        let brandKey = CreativeText.key(brand)
        let early = video.samples.filter { $0.time < 5 }
        let logoAt = early.first { frame in frame.found.contains { $0.kind == .logo || $0.role == .brand } }?.time
        if let logoAt {
            brandChecks.append(CCheck(id: "b.logo", title: "Brand seen at \(CreativeText.clock(logoAt))", level: .good, chip: "In first 5 s", time: logoAt))
        } else {
            let later = video.samples.first { frame in frame.found.contains { $0.kind == .logo || $0.role == .brand } }?.time
            brandChecks.append(CCheck(id: "b.logo", title: later.map { "Brand first seen at \(CreativeText.clock($0))" } ?? "No logo or brand name seen",
                                      level: .warn, chip: "Show it sooner",
                                      fix: brandKey.isEmpty ? "Show the logo in the first 5 s (type the brand's name in the checker to find it)."
                                          : "Show the logo or \(brand) in the first 5 s.", time: later))
        }
        if !brandKey.isEmpty, let said = video.speech.first(where: { CreativeText.key($0.text).contains(brandKey) }) {
            brandChecks.append(CCheck(id: "b.voice", title: "\(brand) named in the voice at \(CreativeText.clock(said.start))", level: said.start < 5 ? .good : .info,
                                      chip: said.start < 5 ? "Good" : "Later", time: said.start))
        }

        // Connect: captions for the speech, and the sound itself.
        var connect: [CCheck] = []
        let spoken = TimelineMerge.total(voiceLane)
        if spoken > 0.5 {
            let covered = TimelineMerge.overlap(voiceLane, textLane) / spoken
            let level: SEOCheck.Level = covered >= 0.8 ? .good : covered >= 0.5 ? .warn : .bad
            connect.append(CCheck(id: "c.captions", title: "Captions for \(CreativeText.percent(covered)) of speech", level: level,
                                  chip: level == .good ? "Good" : "Add more",
                                  fix: level == .good ? "" : "Caption the speech: only \(CreativeText.percent(covered)) of it has words on screen."))
        } else if let note = video.speechNote {
            connect.append(CCheck(id: "c.captions", title: note, level: .info, chip: "Not checked"))
        } else if video.hasAudio {
            connect.append(CCheck(id: "c.captions", title: "No speech heard", level: .info, chip: "Music only"))
        }
        if let audio = video.audio {
            if audio.clipped > 0.001 {
                connect.append(CCheck(id: "c.audio", title: "Audio clips (\(String(format: "%.1f", audio.clipped * 100))% of samples at full scale)", level: .bad, chip: "Distorted",
                                      fix: "The audio clips: lower its level and export again."))
            } else if audio.meanDB < -30 {
                connect.append(CCheck(id: "c.audio", title: "Audio level \(Int(audio.meanDB.rounded())) dB: quiet", level: .warn, chip: "Too quiet",
                                      fix: "Raise the audio: it averages \(Int(audio.meanDB.rounded())) dBFS; aim for about −16."))
            } else if audio.meanDB > -9 {
                connect.append(CCheck(id: "c.audio", title: "Audio level \(Int(audio.meanDB.rounded())) dB: loud", level: .warn, chip: "Too loud",
                                      fix: "Lower the audio a little: it averages \(Int(audio.meanDB.rounded())) dBFS."))
            } else {
                connect.append(CCheck(id: "c.audio", title: "Audio level", level: .good, chip: "Good"))
            }
        }

        // Direct: a call to action near the end, on screen or said.
        var direct: [CCheck] = []
        let endStart = max(0, min(duration - 5, duration * 0.75))
        let ctaFrame = video.samples.last { frame in frame.time >= endStart && frame.found.contains { $0.kind == .text && CreativeText.isCTA($0.text) } }
        let ctaSaid = video.speech.last { $0.start >= endStart && CreativeText.isCTA($0.text) }
        if let ctaFrame, let text = ctaFrame.found.first(where: { $0.kind == .text && CreativeText.isCTA($0.text) })?.text {
            direct.append(CCheck(id: "d.cta", title: "\"\(CreativeText.short(text))\" on screen at \(CreativeText.clock(ctaFrame.time))", level: .good, chip: "Good", time: ctaFrame.time))
        } else if let ctaSaid {
            direct.append(CCheck(id: "d.cta", title: "Call to action said at \(CreativeText.clock(ctaSaid.start)), not on screen", level: .warn, chip: "Show it",
                                 fix: "Put the call to action on screen at the end too (\"Book now\", \"Shop\", \"WhatsApp us\").", time: ctaSaid.start))
        } else {
            direct.append(CCheck(id: "d.cta", title: "No call to action near the end", level: .bad, chip: "Add one",
                                 fix: "End on a clear call to action on screen: \"Book now\", \"Shop\", \"Call\" or \"WhatsApp us\".", time: max(0, duration - 1)))
        }
        let fitting = chosen.filter { $0.takesVideo && ($0.seconds?.contains(duration) ?? false) }.map(\.app)
        var seen = Set<String>()
        let fitNames = fitting.filter { seen.insert($0).inserted }
        let fitsHere = placement.seconds?.contains(duration) ?? false
        direct.append(CCheck(id: "d.length", title: "Length \(CreativeText.seconds(duration))" + (fitNames.isEmpty ? "" : " · " + fitNames.joined(separator: ", ")),
                             level: fitsHere ? .good : .bad, chip: fitsHere ? "Fits" : "Too long",
                             fix: fitsHere ? "" : "Cut to \(Fit.lengthLabel(placement.seconds?.upperBound ?? 60)) for \(placement.title)."))

        for seg in hiddenLane {
            // Named after what covers it there: the top bar, the caption, the buttons.
            let frame = video.samples.min { abs($0.time - seg.start) < abs($1.time - seg.start) }
            let zone = frame.flatMap { Hidden.items($0.found, in: placement).first { $0.serious }?.zone }
                ?? placement.zones.first { $0.kind == .caption }
            marks.append(TimelineMark(time: seg.start, label: "\(CreativeText.clock(seg.start)) text under \(zone?.under ?? "the app")", bad: true))
        }
        let cards = [ABCDCard(letter: "A", title: "Attract", checks: attract), ABCDCard(letter: "B", title: "Brand", checks: brandChecks),
                     ABCDCard(letter: "C", title: "Connect", checks: connect), ABCDCard(letter: "D", title: "Direct", checks: direct)]
        let firstIssue = (marks.filter(\.bad).map(\.time) + cards.flatMap(\.checks).filter { $0.level == .bad }.compactMap(\.time)).min()
        return VideoReport(timeline: Timeline(duration: duration, voice: voiceLane, text: textLane, hidden: hiddenLane, marks: marks.sorted { $0.time < $1.time }),
                           cards: cards, firstIssue: firstIssue)
    }
}

// MARK: - a streamed video

/// A video on a page that streams in pieces (YouTube, Instagram, Facebook,
/// LinkedIn): no file to fetch, so its frames are read from the page, on
/// your click, into a clip (CreativeChecker.swift). This is the logic.
enum StreamedVideo {
    struct Failure: Error, Equatable {
        let message: String
        static let gone = Failure(message: "The video isn't on the page any more. Right-click it again.")
        static let unloaded = Failure(message: "The video didn't load. Play it for a moment, then check it again.")
        static let live = Failure(message: "This is a live stream: there's no whole video to check.")
        static let unseen = Failure(message: "Keep the whole video in view while Sero reads it, then try again.")
        static let protected = Failure(message: "This video is protected, so its frames can't be read. Download it from your ad account and drop the file here.")
    }

    /// An address the tab can fetch as one file; anything else streams.
    static func isFile(_ url: URL) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return false }
        return !["m3u8", "mpd"].contains(url.pathExtension.lowercased())
    }

    /// Where the picture sits in the video's box: letterboxed, unless the
    /// page has it cover the box.
    static func shown(box: CGRect, width: Double, height: Double, cover: Bool) -> CGRect {
        guard width > 0, height > 0, box.width > 0, box.height > 0, !cover else { return box }
        let scale = min(box.width / width, box.height / height)
        let size = CGSize(width: width * scale, height: height * scale)
        return CGRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// The clip's size: the video's own, at most 1920 on the long side, even.
    static func size(width: Double, height: Double, fallback: CGSize) -> CGSize {
        var w = width > 0 ? width : fallback.width, h = height > 0 ? height : fallback.height
        let scale = min(1, 1_920 / max(w, h))
        w = (w * scale / 2).rounded() * 2
        h = (h * scale / 2).rounded() * 2
        return CGSize(width: max(2, w), height: max(2, h))
    }

    /// Whether a frame is all but black: a protected video reads as one.
    static func isBlank(_ thumb: [Swift.Float]) -> Bool {
        !thumb.isEmpty && (thumb.max() ?? 0) < 0.06
    }
}
