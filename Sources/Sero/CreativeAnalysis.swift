import AppKit
import AVFoundation
import CoreImage
import ImageIO
import Speech
import UniformTypeIdentifiers
import Vision

// Sero 1.4: the Creative Checker's eyes and ears, all on this Mac: Vision
// reads the text (in Hindi too where this macOS can), finds faces and the
// salient objects and predicts attention; AVFoundation samples a video's
// frames and reads its sound; Speech transcribes it on device. Nothing is
// uploaded and nothing goes on the network. Everything here runs off the
// main thread and stops when its task is cancelled; what it finds goes to
// CreativeLogic.swift, which makes it into findings.

enum CreativeAnalysis {
    typealias Progress = @Sendable (Double, String) -> Void

    enum Failure: Error, Equatable {
        case unreadable
        case tooLarge
        var message: String {
            switch self {
            case .unreadable: return "Sero can't read this file as an image or a video."
            case .tooLarge: return "This picture is too large to check."
            }
        }
    }

    static let videoTypes: Set<String> = ["mp4", "mov", "m4v", "webm", "avi", "mkv", "3gp"]
    static let imageTypes: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp"]

    /// Set by the tests: no speech (it would ask for permission).
    nonisolated(unsafe) static var hearing = true

    // MARK: - the file

    static func isVideo(_ url: URL) -> Bool {
        let type = url.pathExtension.lowercased()
        if videoTypes.contains(type) { return true }
        if imageTypes.contains(type) { return false }
        return UTType(filenameExtension: type)?.conforms(to: .movie) ?? false
    }

    static func bytes(_ url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    /// The picture, at most `side` pixels on its longer side, the right way up.
    static func picture(_ url: URL, side: Int = 2_048) throws -> (CGImage, width: Int, height: Int) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { throw Failure.unreadable }
        var w = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        var h = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        if let orientation = properties[kCGImagePropertyOrientation] as? Int, orientation >= 5 { swap(&w, &h) }
        guard w > 0, h > 0 else { throw Failure.unreadable }
        guard w * h <= 200_000_000 else { throw Failure.tooLarge }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: min(side, max(w, h)), kCGImageSourceShouldCacheImmediately: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw Failure.unreadable }
        return (image, w, h)
    }

    // MARK: - one picture

    struct Seen: Sendable {
        var found: [CreativeItem] = []
        var heat: Grid? = nil
        var luma: Grid? = nil
        var objects: [UnitRect] = []
    }

    /// The text recognition languages: English, and Hindi where this macOS
    /// reads it.
    static func languages(for request: VNRecognizeTextRequest) -> [String] {
        let supported = (try? request.supportedRecognitionLanguages()) ?? ["en-US"]
        return ["en-US", "hi-IN"].filter(supported.contains)
    }

    /// Text, faces, objects and attention on one picture. `full` adds
    /// attention and the luminance map; a video's later frames need only
    /// text (and objects in the first five seconds, for a logo).
    static func see(_ image: CGImage, firstID: Int = 0, time: Double? = nil, full: Bool = true, objects wantsObjects: Bool = true) throws -> Seen {
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.usesLanguageCorrection = true
        text.recognitionLanguages = languages(for: text)
        let faces = VNDetectFaceRectanglesRequest()
        let objectness = VNGenerateObjectnessBasedSaliencyImageRequest()
        let attention = VNGenerateAttentionBasedSaliencyImageRequest()
        var requests: [VNRequest] = [text]
        if full || wantsObjects { requests += [faces, objectness] }
        if full { requests.append(attention) }
        try VNImageRequestHandler(cgImage: image, options: [:]).perform(requests)
        try Task.checkCancellation()

        var seen = Seen()
        let luma = lumaGrid(image, side: full ? 640 : 200)
        if full { seen.luma = lumaGrid(image, side: 160) }
        var id = firstID
        for line in text.results ?? [] {
            guard let best = line.topCandidates(1).first, best.confidence >= 0.3 else { continue }
            let words = CreativeText.cleanRead(best.string.trimmingCharacters(in: .whitespacesAndNewlines))
            guard words.count >= 2 || words.first?.isNumber == true else { continue }
            let rect = unit(line.boundingBox)
            seen.found.append(CreativeItem(id: id, kind: .text, rect: rect, text: words,
                                    contrast: luma.flatMap { Contrast.ratio($0.cells(in: rect)) }, time: time))
            id += 1
        }
        for face in faces.results ?? [] {
            seen.found.append(CreativeItem(id: id, kind: .face, rect: unit(face.boundingBox), time: time))
            id += 1
        }
        if let observation = objectness.results?.first {
            seen.objects = (observation.salientObjects ?? []).map { unit($0.boundingBox) }
        }
        if full, let observation = attention.results?.first {
            seen.heat = grid(observation.pixelBuffer)
        }
        // The logo: a small mark at an edge, a wordmark or an object.
        let roled = CreativeRoles.assign(seen.found)
        if let logo = CreativeRoles.guessLogo(objects: seen.objects, found: roled),
           !seen.found.contains(where: { $0.kind == .face && $0.rect.covered(by: logo.rect) > 0.5 }) {
            if let index = seen.found.firstIndex(where: { $0.id == logo.textID }) {
                seen.found[index].kind = .logo
                seen.found[index].rect = logo.rect
            } else {
                seen.found.append(CreativeItem(id: id, kind: .logo, rect: logo.rect, time: time))
            }
        }
        return seen
    }

    /// Vision's rectangle (origin bottom left) as the checker's (top left).
    static func unit(_ box: CGRect) -> UnitRect {
        UnitRect(Double(box.minX), Double(1 - box.maxY), Double(box.width), Double(box.height))
    }

    /// The attention map as a grid, its hottest cell 1.
    static func grid(_ buffer: CVPixelBuffer) -> Grid? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent32Float,
              let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        var values = [Swift.Float](repeating: 0, count: w * h)
        for y in 0..<h {
            let line = base.advanced(by: y * row).assumingMemoryBound(to: Swift.Float.self)
            for x in 0..<w { values[y * w + x] = max(0, line[x]) }
        }
        let top = values.max() ?? 0
        if top > 0 { values = values.map { $0 / top } }
        return Grid(width: w, height: h, values: values)
    }

    /// Relative luminance, at most `side` cells on the longer side.
    static func lumaGrid(_ image: CGImage, side: Int) -> Grid? {
        let scale = min(1, Double(side) / Double(max(image.width, image.height)))
        let w = max(1, Int(Double(image.width) * scale)), h = max(1, Int(Double(image.height) * scale))
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = context.data else { return nil }
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        // A lookup for the sRGB curve: 256 values, not a pow per pixel.
        let curve = (0..<256).map { Contrast.linear(Double($0) / 255) }
        var values = [Swift.Float](repeating: 0, count: w * h)
        // CGContext's memory is top row first.
        for i in 0..<(w * h) {
            let r = curve[Int(pixels[i * 4])], g = curve[Int(pixels[i * 4 + 1])], b = curve[Int(pixels[i * 4 + 2])]
            values[i] = Swift.Float(0.2126 * r + 0.7152 * g + 0.0722 * b)
        }
        return Grid(width: w, height: h, values: values)
    }

    /// A 16 × 9 luminance thumbnail, for scene changes.
    static func thumb(_ image: CGImage) -> [Swift.Float] {
        guard let small = lumaGrid(image, side: 16) else { return [] }
        // Resampled to a fixed 12 × 12 so every frame's compares.
        var out: [Swift.Float] = []
        for y in 0..<12 {
            for x in 0..<12 {
                let cells = small.cells(in: UnitRect(Double(x) / 12, Double(y) / 12, 1.0 / 12, 1.0 / 12))
                out.append(cells.isEmpty ? 0 : cells.reduce(0, +) / Swift.Float(cells.count))
            }
        }
        // Gamma back, so a change in the darks counts as the eye sees it.
        return out.map { pow($0, 1 / 2.2) }
    }

    // MARK: - an image

    static func image(_ url: URL, progress: Progress) async throws -> CreativeFacts {
        progress(0.1, "Reading the picture")
        let (image, w, h) = try picture(url)
        let type = url.pathExtension.lowercased()
        var file = CreativeFile(name: url.lastPathComponent, type: type == "jpeg" ? "jpg" : type, bytes: bytes(url), width: w, height: h, isVideo: false)
        if file.type.isEmpty { file.type = "png" }
        progress(0.35, "Reading text, faces and attention")
        let seen = try see(image)
        progress(1, "Done")
        var facts = CreativeFacts(file: file, found: seen.found, heat: seen.heat, luma: seen.luma, objects: seen.objects)
        facts.languages = languages(for: VNRecognizeTextRequest())
        return facts
    }

    // MARK: - a video

    static func video(_ url: URL, progress: @escaping Progress) async throws -> CreativeFacts {
        let asset = AVURLAsset(url: url)
        progress(0.02, "Opening the video")
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0, let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw Failure.unreadable
        }
        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let shown = natural.applying(transform)
        let w = Int(abs(shown.width).rounded()), h = Int(abs(shown.height).rounded())
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let type = url.pathExtension.lowercased()
        let file = CreativeFile(name: url.lastPathComponent, type: type, bytes: bytes(url), width: w, height: h, isVideo: true, duration: duration)

        var video = VideoFacts(duration: duration, hasAudio: !audioTracks.isEmpty)
        var facts = CreativeFacts(file: file, video: video)
        facts.languages = languages(for: VNRecognizeTextRequest())

        // The sound, and speech in it, while the frames are read.
        let hearingTask: Task<(AudioLevels?, [Heard], String?), Never>? = audioTracks.isEmpty ? nil : Task.detached(priority: .userInitiated) {
            await listen(asset: asset, track: audioTracks[0], duration: duration)
        }
        defer { hearingTask?.cancel() }

        let times = VideoSampling.times(duration: duration)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1_080, height: 1_080)
        let tolerance = CMTime(seconds: 0.1, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        var nextID = 0
        var done = 0
        let cmTimes = times.map { CMTime(seconds: $0, preferredTimescale: 600) }
        try await withTaskCancellationHandler {
            for await result in generator.images(for: cmTimes) {
                try Task.checkCancellation()
                done += 1
                guard let image = try? result.image else { continue }
                let time = result.requestedTime.seconds
                let first = video.samples.isEmpty
                let seen = try see(image, firstID: nextID, time: time, full: first, objects: time < 5)
                nextID += seen.found.count + 1
                if first {
                    facts.found = seen.found
                    facts.heat = seen.heat
                    facts.luma = seen.luma
                    facts.objects = seen.objects
                    video.firstFrameStrength = OpeningFrame.strength(heat: seen.heat, luma: seen.luma)
                }
                video.samples.append(FrameFacts(time: time, found: CreativeRoles.assign(seen.found), thumb: thumb(image)))
                progress(0.05 + 0.8 * Double(done) / Double(times.count), "Reading frame \(done) of \(times.count)")
            }
        } onCancel: {
            generator.cancelAllCGImageGeneration()
        }
        try Task.checkCancellation()
        video.samples.sort { $0.time < $1.time }
        video.sceneChanges = VideoSampling.sceneChanges(video.samples)
        if let hearingTask {
            progress(0.9, "Listening to the voice")
            let (levels, heard, note) = await hearingTask.value
            video.audio = levels
            video.speech = heard
            video.speechNote = note
        }
        try Task.checkCancellation()
        facts.video = video
        progress(1, "Done")
        return facts
    }

    /// The audio track's levels, and its speech, on this Mac.
    static func listen(asset: AVAsset, track: AVAssetTrack, duration: Double) async -> (AudioLevels?, [Heard], String?) {
        let rate = 16_000.0
        guard let reader = try? AVAssetReader(asset: asset) else { return (nil, [], "Couldn't read the sound") }
        // At most half an hour: enough for any ad.
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: min(duration, 1_800), preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ])
        guard reader.canAdd(output) else { return (nil, [], "Couldn't read the sound") }
        reader.add(output)
        guard reader.startReading() else { return (nil, [], "Couldn't read the sound") }
        var samples: [Swift.Float] = []
        samples.reserveCapacity(Int(rate * min(duration, 1_800)))
        while let buffer = output.copyNextSampleBuffer() {
            if Task.isCancelled { reader.cancelReading(); return (nil, [], nil) }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Swift.Float](repeating: 0, count: length / 4)
            chunk.withUnsafeMutableBytes { raw in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
            }
            samples.append(contentsOf: chunk)
        }
        let levels = AudioMeter.levels(samples, rate: rate)
        guard hearing else { return (levels, [], "Speech wasn't checked this time") }
        let (heard, note) = await transcribe(samples, rate: rate)
        return (levels, heard, note)
    }

    /// Speech to text, on this Mac only: nothing is sent to Apple.
    static func transcribe(_ samples: [Swift.Float], rate: Double) async -> ([Heard], String?) {
        guard !samples.isEmpty else { return ([], nil) }
        // Asking is only safe for Sero opened as an app: started from a
        // shell, macOS asks on the shell's behalf, finds no reason in its
        // Info.plist and ends the process.
        let asYourself = getppid() == 1 && Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") != nil
        let now = SFSpeechRecognizer.authorizationStatus()
        if now == .notDetermined, !asYourself {
            return ([], "Speech wasn't checked: open Sero from the Finder or the Dock to hear the voice")
        }
        let status = await withCheckedContinuation { (done: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            guard now == .notDetermined else { done.resume(returning: now); return }
            SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0) }
        }
        guard status == .authorized else {
            return ([], "Speech recognition is off for Sero (System Settings › Privacy & Security › Speech Recognition)")
        }
        let recognizer = [Locale(identifier: "en-IN"), Locale(identifier: "en-US")].lazy
            .compactMap { SFSpeechRecognizer(locale: $0) }.first { $0.supportsOnDeviceRecognition }
        guard let recognizer, recognizer.isAvailable else { return ([], "On-device speech recognition isn't ready on this Mac") }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = false
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false) else { return ([], nil) }
        let chunk = Int(rate)
        var offset = 0
        while offset < samples.count {
            let count = min(chunk, samples.count - offset)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { break }
            buffer.frameLength = AVAudioFrameCount(count)
            samples.withUnsafeBufferPointer { source in
                buffer.floatChannelData![0].update(from: source.baseAddress! + offset, count: count)
            }
            request.append(buffer)
            offset += count
        }
        request.endAudio()
        final class Box: @unchecked Sendable { var task: SFSpeechRecognitionTask?; var finished = false }
        let box = Box()
        let heard: [Heard] = await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<[Heard], Never>) in
                box.task = recognizer.recognitionTask(with: request) { result, error in
                    guard !box.finished else { return }
                    if let result, result.isFinal {
                        box.finished = true
                        done.resume(returning: result.bestTranscription.segments.map {
                            Heard(text: $0.substring, start: $0.timestamp, end: $0.timestamp + $0.duration)
                        })
                    } else if error != nil {
                        box.finished = true
                        done.resume(returning: [])
                    }
                }
            }
        } onCancel: {
            box.task?.cancel()
        }
        return (heard, nil)
    }

    // MARK: - either

    static func analyse(_ url: URL, progress: @escaping Progress) async throws -> CreativeFacts {
        isVideo(url) ? try await video(url, progress: progress) : try await image(url, progress: progress)
    }
}

/// Loudness from samples, as logic: the tests give it a made-up wave.
enum AudioMeter {
    static func db(_ value: Double) -> Double { value > 0 ? 20 * log10(value) : -120 }

    static func levels(_ samples: [Swift.Float], rate: Double) -> AudioLevels? {
        guard !samples.isEmpty else { return nil }
        let window = max(1, Int(rate / 10))
        var windows: [Double] = []
        var peak: Swift.Float = 0
        var clipped = 0
        var start = 0
        while start < samples.count {
            let end = min(samples.count, start + window)
            var sum: Double = 0
            for i in start..<end {
                let v = samples[i]
                let a = abs(v)
                if a > peak { peak = a }
                if a >= 0.999 { clipped += 1 }
                sum += Double(v * v)
            }
            windows.append(db(sqrt(sum / Double(end - start))))
            start = end
        }
        // The loud parts only: silence between lines isn't "quiet audio".
        let loud = windows.filter { $0 > -50 }
        let mean = loud.isEmpty ? -120 : db(sqrt(loud.map { pow(10, $0 / 10) }.reduce(0, +) / Double(loud.count)))
        return AudioLevels(meanDB: mean, peakDB: db(Double(peak)), clipped: Double(clipped) / Double(samples.count), windows: windows)
    }
}

/// Frames, each held until the next, as an H.264 clip: a streamed video
/// read from its page, to check like any file.
enum FrameMovie {
    static func write(_ frames: [(time: Double, image: CGImage)], size: CGSize, duration: Double, to url: URL) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height)])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height)])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CreativeAnalysis.Failure.unreadable }
        writer.startSession(atSourceTime: .zero)
        var last = -1.0
        for frame in frames.sorted(by: { $0.time < $1.time }) where frame.time > last + 0.001 {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            var buffer: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool,
                  CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let pixels = buffer else { continue }
            CVPixelBufferLockBaseAddress(pixels, [])
            if let context = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: Int(size.width), height: Int(size.height),
                                       bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixels),
                                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) {
                context.interpolationQuality = .high
                context.draw(frame.image, in: CGRect(origin: .zero, size: size))
            }
            CVPixelBufferUnlockBaseAddress(pixels, [])
            adaptor.append(pixels, withPresentationTime: CMTime(seconds: max(0, frame.time), preferredTimescale: 600))
            last = frame.time
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: max(duration, last + 0.1), preferredTimescale: 600))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CreativeAnalysis.Failure.unreadable }
    }
}
