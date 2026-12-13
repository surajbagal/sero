import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Sero 1.4: the Creative Checker's window, as the approved mockup has it:
// the file and its three score rings on Sero's soft aurora, the placement
// chips with their pass/fail dots, the preview with its four views (Safe
// zones, Attention, Feed, Glance) on the left and the cards on the right,
// each line with a Good, Needs work or Problem chip. A video adds its
// timeline and the ABCD cards. Every colour is a Palette pair.

private enum CLook {
    static func colour(_ level: SEOCheck.Level) -> Color {
        switch level {
        case .good: return Palette.safe
        case .warn: return Palette.unsafe
        case .bad: return Palette.danger
        case .info: return Palette.accent
        }
    }

    static let aurora: LinearGradient = {
        let strengths = [0.16, 0.11, 0.16]
        let colours = SpaceGradient.aurora.colours.enumerated().map { index, hex -> Color in
            let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
            let value = UInt32(digits, radix: 16) ?? 0x808080
            return Color(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                         blue: Double(value & 0xFF) / 255).opacity(strengths[min(index, strengths.count - 1)])
        }
        return LinearGradient(colors: colours, startPoint: .topLeading, endPoint: .bottomTrailing)
    }()

    static let title = Font.system(size: 12.5, weight: .semibold, design: .rounded)
    static let body = Font.system(size: 12)
    static let small = Font.system(size: 11)
    static let cardRadius: CGFloat = 14
    static let zone = Color(red: 0.94, green: 0.27, blue: 0.27)
}

private struct CChip: View {
    let text: String
    let level: SEOCheck.Level
    init(_ text: String, _ level: SEOCheck.Level) { self.text = text; self.level = level }

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(CLook.colour(level))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(CLook.colour(level).opacity(0.14), in: Capsule())
            .fixedSize()
    }
}

/// "✦ Apple Intelligence", as the 1.3 panels badge what the model wrote.
private struct CSpark: View {
    var text = "✦ Apple Intelligence"
    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(Palette.accent)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Palette.accent.opacity(0.1), in: Capsule())
            .fixedSize()
    }
}

private struct CCard<Content: View>: View {
    var title: String? = nil
    var outlined = false
    var accessory: AnyView? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if title != nil || accessory != nil {
                HStack(alignment: .center, spacing: 8) {
                    if let title { Text(title).font(CLook.title).foregroundStyle(Palette.ink) }
                    Spacer(minLength: 6)
                    accessory
                }
            }
            content
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: CLook.cardRadius, style: .continuous).fill(Palette.ground)
            .shadow(color: .black.opacity(0.06), radius: 1.5, y: 1))
        .overlay(RoundedRectangle(cornerRadius: CLook.cardRadius, style: .continuous)
            .strokeBorder(outlined ? Palette.accent.opacity(0.35) : Palette.hairline, lineWidth: outlined ? 1.5 : 1))
    }
}

private struct CAction: View {
    let title: String
    var done: String? = nil
    let action: () -> Void
    @State private var shown = false

    var body: some View {
        Button {
            action()
            guard done != nil else { return }
            shown = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { shown = false }
        } label: {
            Text(shown ? (done ?? title) : title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.accent)
        }
        .buttonStyle(.plain)
    }
}

private struct CButton: View {
    let title: String
    var primary = false
    var done: String? = nil
    let action: () -> Void
    @State private var shown = false

    var body: some View {
        Button {
            action()
            guard done != nil else { return }
            shown = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { shown = false }
        } label: {
            Text(shown ? (done ?? title) : title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(primary ? Color.white : Palette.ink)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background {
                    if primary {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.accentRun)
                    } else {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.ground)
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct CRow: View {
    let check: CCheck
    var jump: ((Double) -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(check.title).font(CLook.body).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 6)
            if let time = check.time, let jump, check.level == .bad || check.level == .warn {
                Button { jump(time) } label: {
                    Image(systemName: "arrow.right.circle").font(.system(size: 11)).foregroundStyle(Palette.muted)
                }
                .buttonStyle(.plain)
                .help("Jump to \(CreativeText.clock(time))")
            }
            CChip(check.chip, check.level)
        }
        .padding(.vertical, 3)
    }
}

private struct CRows: View {
    let checks: [CCheck]
    var jump: ((Double) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(checks.enumerated()), id: \.offset) { index, check in
                if index > 0 { Rectangle().fill(Palette.hairline).frame(height: 1) }
                CRow(check: check, jump: jump)
            }
        }
    }
}

private struct CRing: View {
    let label: String
    let score: Int?

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle().stroke(Palette.hairline, lineWidth: 5)
                if let score {
                    Circle()
                        .trim(from: 0, to: CGFloat(max(2, score)) / 100)
                        .stroke(CLook.colour(MarketingScore.band(score)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(score)").font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(Palette.ink)
                } else {
                    Text("–").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.muted)
                }
            }
            .frame(width: 46, height: 46)
            .padding(2)
            Text(label).font(CLook.small).foregroundStyle(Palette.muted).lineLimit(1)
        }
        .frame(width: 74)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.ground)
            .shadow(color: .black.opacity(0.06), radius: 1.5, y: 1))
        .animation(Motion.settle, value: score)
    }
}

// MARK: - the window

struct CreativeView: View {
    @ObservedObject var model: CreativeModel
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 0) {
            Header(model: model)
            PlacementChips(model: model)
            Rectangle().fill(Palette.hairline).frame(height: 1)
            Group {
                if model.url == nil && !model.working && model.failure == nil {
                    DropZone(model: model, targeted: targeted)
                } else if model.working {
                    Working(model: model)
                } else if let failure = model.failure, model.report == nil {
                    Failed(model: model, message: failure)
                } else if let report = model.report {
                    Checked(model: model, report: report)
                } else {
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Palette.frame)
        .onDrop(of: [.fileURL, .image], isTargeted: $targeted) { providers in
            drop(providers)
        }
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, CreativeChecker.takes(url) else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { model.open(url) } }
            }
            return true
        }
        provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
            guard let data else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let file = CreativeChecker.keep(data, name: "Dropped image.png") { model.open(file) }
                }
            }
        }
        return true
    }
}

private struct Header: View {
    @ObservedObject var model: CreativeModel

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if let facts = model.facts {
                Group {
                    if let image = model.picture ?? model.frame {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Palette.wash
                    }
                }
                .frame(width: 36, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(facts.file.name).font(.system(size: 13.5, weight: .semibold, design: .rounded)).foregroundStyle(Palette.ink).lineLimit(1)
                    Text(facts.file.summary).font(CLook.small).foregroundStyle(Palette.muted).lineLimit(1)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Creative Checker").font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(Palette.ink)
                    Text("Check an ad before you spend money on it. Everything runs on this Mac.").font(CLook.small).foregroundStyle(Palette.muted)
                }
            }
            if !model.space.isEmpty {
                Text("Space: \(model.space)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Palette.accent.opacity(0.1), in: Capsule())
                    .help("Checking in this space; its brand name is kept with it")
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                CRing(label: "Ready", score: model.report?.ready)
                CRing(label: "Attention", score: model.report?.attentionScore)
                CRing(label: "Policy", score: model.report?.policyScore)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 30)
        .padding(.bottom, 12)
        .background(CLook.aurora)
    }
}

private struct PlacementChips: View {
    @ObservedObject var model: CreativeModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.chosen, id: \.self) { id in
                    chip(id)
                }
                Menu {
                    ForEach(AdPlacements.all) { placement in
                        Button {
                            if let index = model.chosen.firstIndex(of: placement.id) {
                                if model.chosen.count > 1 { model.chosen.remove(at: index) }
                            } else {
                                model.chosen.append(placement.id)
                            }
                        } label: {
                            Text((model.chosen.contains(placement.id) ? "✓ " : "") + placement.title)
                        }
                    }
                } label: {
                    Text("+ Add").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Palette.muted)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .overlay(Capsule().strokeBorder(Palette.hairline, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
        }
        .background(Palette.ground.opacity(0.6))
    }

    private func chip(_ id: AdPlacement.ID) -> some View {
        let on = model.placementID == id
        let pass = model.passes(id)
        return Button { model.placementID = id } label: {
            HStack(spacing: 5) {
                if let pass {
                    Circle().fill(pass ? Palette.safe : Palette.danger).frame(width: 6, height: 6)
                }
                Text(AdPlacements.placement(id).title).font(.system(size: 11.5, weight: on ? .semibold : .medium))
            }
            .foregroundStyle(on ? Color.white : Palette.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background {
                if on { Capsule().fill(Palette.accentRun) } else { Capsule().fill(Palette.ground).overlay(Capsule().strokeBorder(Palette.hairline)) }
            }
        }
        .buttonStyle(.plain)
        .help(pass == nil ? "" : pass! ? "Passes \(AdPlacements.placement(id).title)" : "Doesn't pass \(AdPlacements.placement(id).title) yet")
    }
}

private struct DropZone: View {
    @ObservedObject var model: CreativeModel
    let targeted: Bool

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 34, weight: .light)).foregroundStyle(Palette.accent)
            Text("Drop an image or a video here").font(.system(size: 17, weight: .semibold, design: .rounded)).foregroundStyle(Palette.ink)
            Text("Or paste one (⌘V), open a file, or right-click an ad on any page › ✦ Check as Ad Creative.\nClient creatives never leave this Mac.")
                .font(CLook.body).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
            CButton(title: "Open…", primary: true) { model.openPanel() }.frame(width: 160)
        }
        .padding(40)
        .frame(maxWidth: 560, maxHeight: 320)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(targeted ? Palette.accent.opacity(0.08) : Palette.ground))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(targeted ? Palette.accent : Palette.faint, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
        .padding(30)
    }
}

private struct Working: View {
    @ObservedObject var model: CreativeModel

    var body: some View {
        VStack(spacing: 12) {
            ProgressView(value: model.progress).frame(width: 300).tint(Palette.accent)
            Text(model.step).font(CLook.body).foregroundStyle(Palette.muted).monospacedDigit()
            Button("Cancel") { model.cancel() }.keyboardShortcut(.cancelAction)
        }
    }
}

private struct Failed: View {
    @ObservedObject var model: CreativeModel
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Text(message).font(CLook.body).foregroundStyle(Palette.ink)
            HStack {
                if let url = model.url { Button("Check Again") { model.open(url) } }
                Button("Open…") { model.openPanel() }
            }
        }
    }
}

// MARK: - checked

private struct Checked: View {
    @ObservedObject var model: CreativeModel
    let report: CreativeReport

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                Stage(model: model, report: report)
                    .frame(width: 380)
                ScrollView {
                    VStack(spacing: 10) {
                        Cards(model: model, report: report)
                    }
                    .padding(.vertical, 2)
                    .padding(.trailing, 2)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            HStack(spacing: 10) {
                CButton(title: "Save preview PNG") { model.savePreview() }
                if let video = report.video {
                    if let first = video.firstIssue {
                        CButton(title: "Jump to \(CreativeText.clock(first))") { model.jump(to: first) }
                    }
                    CButton(title: "Save frames") { model.saveFrames() }
                }
                CButton(title: "Check another") { model.openPanel() }
                CButton(title: "Copy report", primary: true, done: "Copied") { model.copyReport() }
            }
            .padding(16)
        }
    }
}

private struct Stage: View {
    @ObservedObject var model: CreativeModel
    let report: CreativeReport

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(CreativeModel.Mode.allCases) { mode in
                    Button { model.mode = mode } label: {
                        Text(mode.rawValue)
                            .font(.system(size: 11.5, weight: model.mode == mode ? .semibold : .medium))
                            .foregroundStyle(model.mode == mode ? Palette.ink : Palette.muted)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(model.mode == mode ? Palette.ground : Color.clear, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Palette.wash, in: Capsule())

            Group {
                switch model.mode {
                case .safe, .attention:
                    Preview(model: model, report: report)
                case .feed:
                    FeedPreview(model: model)
                case .glance:
                    GlancePreview(model: model, report: report)
                }
            }
            .frame(maxHeight: .infinity)

            if let duration = model.facts?.video?.duration, model.mode == .safe || model.mode == .attention {
                HStack(spacing: 8) {
                    Slider(value: $model.time, in: 0...max(0.1, duration))
                    Text(CreativeText.clock(model.time)).font(CLook.small.monospacedDigit()).foregroundStyle(Palette.muted)
                }
            }
            Text(legend).font(CLook.small).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var legend: String {
        switch model.mode {
        case .safe:
            return report.placement.zones.isEmpty ? "\(report.placement.title) draws nothing over the ad."
                : "Red = covered by \(report.placement.app)'s buttons and caption · Sero's own neutral drawing"
        case .attention: return "Predicted from Apple's on-device saliency. A prediction, not eye-tracking."
        case .feed: return "The ad between neutral sample posts at real phone size, in light and dark mode."
        case .glance: return "The thumb-stop test: if it can't be read in one second, people scroll past."
        }
    }
}

/// The creative, at phone proportions, with the chosen view drawn over it.
private struct Preview: View {
    @ObservedObject var model: CreativeModel
    let report: CreativeReport

    var body: some View {
        GeometryReader { space in
            let file = model.facts?.file
            let ratio = CGFloat(file?.width ?? 9) / CGFloat(max(1, file?.height ?? 16))
            let fit = fitted(ratio: ratio, in: space.size)
            ZStack {
                if let image = model.shown {
                    CreativeOverlayStack(image: image, placement: report.placement, items: model.shownItems, report: report,
                                         heat: model.mode == .attention && !model.isVideo ? model.facts?.heat : nil,
                                         mode: model.mode == .attention ? .attention : .safe, labels: true)
                } else {
                    Palette.wash.overlay(ProgressView().controlSize(.small))
                }
            }
            .frame(width: fit.width, height: fit.height)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.ink.opacity(0.8), lineWidth: 3))
            .position(x: space.size.width / 2, y: space.size.height / 2)
        }
    }

    private func fitted(ratio: CGFloat, in size: CGSize) -> CGSize {
        let height = min(size.height, size.width / ratio)
        return CGSize(width: height * ratio, height: height)
    }
}

/// The picture with the danger zones, Sero's neutral drawing of the app,
/// the flagged items outlined, and the attention heatmap. Also what Save
/// preview PNG renders.
struct CreativeOverlayStack: View {
    enum Mode { case safe, attention }

    let image: NSImage
    let placement: AdPlacement
    let items: [CreativeItem]
    let report: CreativeReport?
    let heat: Grid?
    let mode: Mode
    var labels = false

    var body: some View {
        GeometryReader { space in
            let size = space.size
            ZStack(alignment: .topLeading) {
                Image(nsImage: image).resizable().interpolation(.high).frame(width: size.width, height: size.height)
                if mode == .safe {
                    ForEach(placement.zones) { zone in
                        Rectangle().fill(CLook.zone.opacity(0.3))
                            .overlay(Rectangle().strokeBorder(CLook.zone.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                            .frame(width: size.width * zone.rect.w, height: size.height * zone.rect.h)
                            .offset(x: size.width * zone.rect.x, y: size.height * zone.rect.y)
                    }
                    if placement.fullScreen { AppDrawing(placement: placement, size: size) }
                    let hidden = Hidden.items(items, in: placement)
                    ForEach(Array(hidden.enumerated()), id: \.offset) { index, item in
                        let r = item.found.rect
                        RoundedRectangle(cornerRadius: 4).strokeBorder(item.serious ? CLook.zone : Palette.unsafe, lineWidth: 2)
                            .background(RoundedRectangle(cornerRadius: 4).fill(CLook.zone.opacity(0.12)))
                            .frame(width: max(8, size.width * r.w + 6), height: max(8, size.height * r.h + 6))
                            .offset(x: size.width * r.x - 3, y: size.height * r.y - 3)
                        if labels, index < 3 {
                            Text(flag(item))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(CLook.zone, in: RoundedRectangle(cornerRadius: 5))
                                .fixedSize()
                                .offset(x: min(size.width * r.x, size.width - 150), y: max(0, size.height * r.y - 20))
                        }
                    }
                } else if let heat {
                    HeatImage(heat: heat).frame(width: size.width, height: size.height)
                    if let report {
                        ForEach(report.attention.filter { $0.rect != nil }) { share in
                            let r = share.rect!
                            RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                                .frame(width: size.width * r.w, height: size.height * r.h)
                                .offset(x: size.width * r.x, y: size.height * r.y)
                        }
                    }
                }
            }
        }
    }

    private func flag(_ item: HiddenItem) -> String {
        let what: String
        switch item.found.kind {
        case .text: what = item.found.role == .price ? "Price" : item.found.role == .headline ? "Headline" : "Text"
        case .logo: what = "Logo"
        case .face: what = "Face"
        case .object: what = "Product"
        }
        return "\(what) hidden by \(item.zone.under.replacingOccurrences(of: "the ", with: ""))"
    }
}

/// Sero's own neutral drawing of an app's buttons, caption and profile
/// row: circles, bars and lines, never any app's artwork.
private struct AppDrawing: View {
    let placement: AdPlacement
    let size: CGSize

    var body: some View {
        let w = size.width, h = size.height
        let ink = Color.white.opacity(0.85)
        ZStack(alignment: .topLeading) {
            // The top row: a mark and a title bar.
            HStack(spacing: w * 0.02) {
                Circle().fill(ink).frame(width: w * 0.06, height: w * 0.06)
                Capsule().fill(ink).frame(width: w * 0.22, height: h * 0.012)
            }
            .offset(x: w * 0.05, y: h * 0.045)
            if let buttons = placement.zones.first(where: { $0.kind == .buttons }) {
                VStack(spacing: h * 0.022) {
                    ForEach(0..<4, id: \.self) { _ in Circle().strokeBorder(ink, lineWidth: 2).frame(width: w * 0.075, height: w * 0.075) }
                }
                .frame(width: w * buttons.rect.w)
                .offset(x: w * buttons.rect.x, y: h * (buttons.rect.y + 0.01))
            }
            if let caption = placement.zones.first(where: { $0.kind == .caption }) {
                VStack(alignment: .leading, spacing: h * 0.012) {
                    HStack(spacing: w * 0.02) {
                        Circle().fill(ink).frame(width: w * 0.07, height: w * 0.07)
                        Capsule().fill(ink).frame(width: w * 0.25, height: h * 0.012)
                    }
                    if caption.rect.h > 0.2 {
                        Capsule().fill(ink.opacity(0.75)).frame(width: w * 0.70, height: h * 0.01)
                        Capsule().fill(ink.opacity(0.75)).frame(width: w * 0.48, height: h * 0.01)
                        RoundedRectangle(cornerRadius: 5).fill(ink.opacity(0.35)).frame(width: w * 0.86, height: h * 0.035)
                    }
                }
                .offset(x: w * 0.05, y: h * (caption.rect.y + 0.03))
            }
        }
        .shadow(color: .black.opacity(0.35), radius: 2)
        .allowsHitTesting(false)
    }
}

private struct HeatImage: View {
    let heat: Grid

    var body: some View {
        if let image = Self.render(heat) {
            Image(decorative: image, scale: 1).resizable().interpolation(.high).blur(radius: 6).opacity(0.8)
        }
    }

    /// Cool to hot, see-through where nothing draws the eye.
    static func render(_ heat: Grid) -> CGImage? {
        var pixels = [UInt8](repeating: 0, count: heat.width * heat.height * 4)
        for i in 0..<(heat.width * heat.height) {
            let v = Double(heat.values[i])
            let r = min(1, v * 2), g = v < 0.5 ? v * 1.6 : max(0, 1.6 - v * 1.4), b = max(0, 1 - v * 2.5)
            let a = min(0.85, v * 1.1)
            pixels[i * 4] = UInt8(r * a * 255)
            pixels[i * 4 + 1] = UInt8(g * a * 255)
            pixels[i * 4 + 2] = UInt8(b * a * 255)
            pixels[i * 4 + 3] = UInt8(a * 255)
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: heat.width, height: heat.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: heat.width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

private struct FeedPreview: View {
    @ObservedObject var model: CreativeModel

    var body: some View {
        HStack(spacing: 14) {
            phone(dark: false)
            phone(dark: true)
        }
    }

    private func phone(dark: Bool) -> some View {
        let ground = dark ? Color(red: 0.094, green: 0.098, blue: 0.102) : Color.white
        let placeholder = dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08)
        let file = model.facts?.file
        let ratio = CGFloat(file?.width ?? 1) / CGFloat(max(1, file?.height ?? 1))
        return VStack(alignment: .leading, spacing: 10) {
            post(placeholder, height: 48)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Circle().fill(placeholder).frame(width: 14, height: 14)
                    Capsule().fill(placeholder).frame(width: 52, height: 5)
                }
                if let image = model.shown {
                    Image(nsImage: image).resizable().aspectRatio(ratio, contentMode: .fit)
                }
                Capsule().fill(placeholder).frame(width: 90, height: 5)
            }
            post(placeholder, height: 60)
        }
        .padding(10)
        .frame(width: 170, height: 340, alignment: .top)
        .clipped()
        .background(ground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.ink.opacity(0.8), lineWidth: 3))
    }

    private func post(_ fill: Color, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Circle().fill(fill).frame(width: 14, height: 14)
                Capsule().fill(fill).frame(width: 52, height: 5)
            }
            RoundedRectangle(cornerRadius: 4).fill(fill).frame(height: height)
        }
    }
}

private struct GlancePreview: View {
    @ObservedObject var model: CreativeModel
    let report: CreativeReport
    @State private var phase = 0 // 0 ready, 1 flashing, 2 done

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.wash)
                if phase == 1, let image = model.shown {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else if phase == 2 {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Read in 1 second").font(CLook.title).foregroundStyle(Palette.ink)
                        ForEach(Array(report.glance.enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(line.read ? "✓" : "✕").foregroundStyle(line.read ? Palette.safe : Palette.danger)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\"\(CreativeText.short(line.text, 44))\"").font(CLook.body).foregroundStyle(line.read ? Palette.ink : Palette.danger)
                                    if !line.why.isEmpty { Text(line.why).font(CLook.small).foregroundStyle(Palette.muted) }
                                }
                            }
                        }
                        if report.glance.isEmpty { Text("No text to read.").font(CLook.body).foregroundStyle(Palette.muted) }
                    }
                    .padding(16)
                } else {
                    Text("Press Play: the ad flashes for one second at phone size.").font(CLook.body).foregroundStyle(Palette.muted)
                        .multilineTextAlignment(.center).padding(20)
                }
            }
            .frame(width: 200, height: 356)
            CButton(title: phase == 1 ? "…" : "Play", primary: true) { play() }.frame(width: 140)
        }
    }

    private func play() {
        guard phase != 1 else { return }
        phase = 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { phase = 2 }
    }
}

// MARK: - the cards

private struct Cards: View {
    @ObservedObject var model: CreativeModel
    let report: CreativeReport

    var body: some View {
        FixCard(model: model, report: report)
        if let video = report.video {
            TimelineCard(model: model, report: report, video: video)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(video.cards) { card in
                    let level = card.level
                    CCard(title: "\(card.letter) · \(card.title)",
                          accessory: AnyView(CChip(level == .info ? "Not checked" : MarketingScore.label(level), level))) {
                        CRows(checks: card.checks, jump: { model.jump(to: $0) })
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
            }
        }
        if model.mode == .attention || report.attention.contains(where: { $0.share > 0 }) {
            AttentionCard(report: report)
        }
        let fit = CreativeScore.headline(report.fits)
        CCard(title: "Fits this placement", accessory: AnyView(CChip(fit.0, fit.1))) {
            CRows(checks: report.fits)
            ForEach(report.crops, id: \.placement) { crop in
                Text("Suggested: " + crop.line).font(CLook.small).foregroundStyle(Palette.muted)
            }
        }
        let hidden = CreativeScore.headline(report.hidden)
        CCard(title: "Hidden by the app", accessory: AnyView(CChip(hidden.0, hidden.1))) {
            CRows(checks: report.hidden, jump: { model.jump(to: $0) })
        }
        let readable = CreativeScore.headline(report.readable)
        CCard(title: "Readable on a phone", accessory: AnyView(CChip(readable.0, readable.1))) {
            CRows(checks: report.readable, jump: { model.jump(to: $0) })
        }
        if !report.feed.isEmpty, model.mode == .feed || report.feed.contains(where: { $0.level != .good }) {
            CCard(title: "In the feed") { CRows(checks: report.feed) }
        }
        if model.mode == .glance || !report.glance.isEmpty {
            let read = report.glance.filter(\.read).count
            CCard(title: "Glance test", accessory: AnyView(CChip("\(read) of \(report.glance.count) read",
                                                                 read == report.glance.count ? .good : read == 0 ? .bad : .warn))) {
                Text("Flashes for 1 second at phone size, then shows what was readable.").font(CLook.small).foregroundStyle(Palette.muted)
                if model.mode != .glance {
                    CAction(title: "Play the glance test") { model.mode = .glance }
                }
            }
        }
        PolicyCards(model: model, report: report)
    }
}

private struct FixCard: View {
    @ObservedObject var model: CreativeModel
    @ObservedObject var job: AIJob<[String]>
    let report: CreativeReport

    init(model: CreativeModel, report: CreativeReport) {
        self.model = model
        self.report = report
        _job = ObservedObject(wrappedValue: model.fixes)
    }

    var body: some View {
        let written = job.value
        let fixes = written ?? report.fixes
        CCard(title: "Fix these first", outlined: true,
              accessory: AnyView(HStack(spacing: 8) {
                  if written != nil { CSpark() } else if job.working { ProgressView().controlSize(.mini) }
                  CAction(title: "Copy report", done: "Copied") { model.copyReport() }
              })) {
            if fixes.isEmpty {
                Text("Nothing to fix: every check passes.").font(CLook.body).foregroundStyle(Palette.muted)
            }
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(fixes.enumerated()), id: \.offset) { index, fix in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(index + 1).").font(CLook.body.monospacedDigit()).foregroundStyle(Palette.accent)
                        Text(fix).font(CLook.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
            }
        }
    }
}

private struct AttentionCard: View {
    let report: CreativeReport

    var body: some View {
        CCard(title: "Where eyes go first", accessory: AnyView(Text("Prediction").font(CLook.small).foregroundStyle(Palette.muted))) {
            ForEach(report.attention) { share in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(share.label).font(CLook.body).foregroundStyle(Palette.ink)
                        Spacer()
                        if share.rect == nil {
                            Text("Not found").font(CLook.small).foregroundStyle(Palette.muted)
                        } else {
                            CChip(CreativeText.percent(share.share), share.share >= 0.2 ? .good : share.share >= 0.05 ? .warn : .bad)
                        }
                    }
                    GeometryReader { space in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.wash)
                            Capsule().fill(Palette.accentRun).frame(width: space.size.width * min(1, share.share))
                        }
                    }
                    .frame(height: 5)
                }
            }
            if report.underUI > 0.15 {
                Text("\(CreativeText.percent(report.underUI)) of the attention falls under \(report.placement.app)'s buttons and caption.")
                    .font(CLook.small).foregroundStyle(Palette.unsafe)
            }
        }
    }
}

private struct TimelineCard: View {
    @ObservedObject var model: CreativeModel
    let report: CreativeReport
    let video: VideoReport

    var body: some View {
        let t = video.timeline
        CCard(title: "Timeline") {
            lane("Voice", t.voice, Color(red: 0.78, green: 0.82, blue: 1.0), note: model.facts?.video?.speechNote)
            lane("Text on screen", t.text, Color(red: 0.73, green: 0.97, blue: 0.82))
            lane("Hidden by \(report.placement.app) UI", t.hidden, Color(red: 1.0, green: 0.79, blue: 0.79))
            GeometryReader { space in
                ZStack(alignment: .topLeading) {
                    Rectangle().fill(Palette.ink.opacity(0.5)).frame(width: 1.5, height: 10)
                        .offset(x: space.size.width * CGFloat(model.time / max(0.1, t.duration)))
                    ForEach(t.marks) { mark in
                        Button { model.jump(to: mark.time) } label: {
                            Image(systemName: "triangle.fill").font(.system(size: 8)).foregroundStyle(mark.bad ? Palette.danger : Palette.accent)
                        }
                        .buttonStyle(.plain)
                        .help(mark.label)
                        .offset(x: space.size.width * CGFloat(mark.time / max(0.1, t.duration)) - 4)
                    }
                }
            }
            .frame(height: 12)
            .padding(.leading, 112)
            HStack {
                Text("0:00")
                ForEach(t.marks.prefix(3)) { mark in
                    Spacer()
                    Button(mark.label) { model.jump(to: mark.time) }.buttonStyle(.plain)
                        .foregroundStyle(mark.bad ? Palette.danger : Palette.ink).fontWeight(.semibold)
                }
                Spacer()
                Text(CreativeText.clock(t.duration))
            }
            .font(CLook.small)
            .foregroundStyle(Palette.muted)
        }
    }

    private func lane(_ title: String, _ segments: [Segment], _ colour: Color, note: String? = nil) -> some View {
        HStack(spacing: 8) {
            Text(title).font(CLook.small).foregroundStyle(Palette.muted).frame(width: 104, alignment: .leading).lineLimit(1)
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4).fill(Palette.wash)
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                        let d = max(0.1, video.timeline.duration)
                        RoundedRectangle(cornerRadius: 3).fill(colour)
                            .frame(width: max(3, space.size.width * CGFloat(seg.length / d)))
                            .offset(x: space.size.width * CGFloat(seg.start / d))
                            .onTapGesture { model.jump(to: seg.start) }
                    }
                    if segments.isEmpty, let note {
                        Text(note).font(.system(size: 10)).foregroundStyle(Palette.muted).padding(.leading, 6).lineLimit(1)
                    }
                }
            }
            .frame(height: 14)
        }
    }
}

private struct PolicyCards: View {
    @ObservedObject var model: CreativeModel
    @ObservedObject var safer: AIJob<[String]>
    let report: CreativeReport

    init(model: CreativeModel, report: CreativeReport) {
        self.model = model
        self.report = report
        _safer = ObservedObject(wrappedValue: model.safer)
    }

    var body: some View {
        let policy = report.policy
        CCard(title: policy.hits.isEmpty ? "Rejection risk" : "Could be rejected or limited",
              accessory: AnyView(CChip(policy.risk.label, policy.risk.level))) {
            if policy.hits.isEmpty {
                Text("No common rejection phrases found in the creative's words or the ad text.").font(CLook.body).foregroundStyle(Palette.muted)
            } else {
                CRows(checks: policy.checks.filter { $0.id.hasPrefix("policy.") })
            }
        }
        CCard(title: "Category", accessory: AnyView(CSpark(text: model.category.title + (model.india ? " · India" : "")))) {
            HStack(spacing: 10) {
                Picker("", selection: Binding(get: { model.category }, set: { model.categoryPicked = true; model.category = $0 })) {
                    ForEach(PolicyCategory.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(width: 170)
                Toggle("India's rules", isOn: $model.india).toggleStyle(.checkbox).font(CLook.body)
                Spacer()
            }
            if !model.categoryPicked {
                Text("Suggested from the ad's words.").font(CLook.small).foregroundStyle(Palette.muted)
            }
            CRows(checks: policy.category)
            if model.india {
                Text("Real estate ads: RERA number · Finance: risk disclaimer · Health: no cure claims (DMR Act) · Offers: T&C")
                    .font(CLook.small).foregroundStyle(Palette.muted)
            }
            CField(label: "Brand name, for the logo check", text: $model.brand, placeholder: model.space.isEmpty ? "Brand" : model.space)
        }
        CCard(title: "Ad text", accessory: AnyView(Text("Optional").font(CLook.small).foregroundStyle(Palette.muted))) {
            CField(label: "Headline", text: $model.adText.headline, placeholder: "Paste the headline")
            CField(label: "Primary text", text: $model.adText.primary, placeholder: "Paste the primary text", lines: 3)
            CRows(checks: policy.lengths)
        }
        if !policy.hits.isEmpty {
            CCard(title: "Safer wording", accessory: AnyView(CreativeAI.on ? AnyView(CSpark()) : AnyView(EmptyView()))) {
                if CreativeAI.on {
                    if let lines = safer.value {
                        ForEach(lines, id: \.self) { line in
                            HStack(alignment: .firstTextBaseline) {
                                Text("\"\(line)\"").font(CLook.body).foregroundStyle(Palette.ink).textSelection(.enabled)
                                Spacer()
                                CAction(title: "Copy", done: "Copied") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(line, forType: .string)
                                }
                            }
                        }
                    } else if safer.working {
                        HStack { ProgressView().controlSize(.small); Text("Writing…").font(CLook.body).foregroundStyle(Palette.muted) }
                    } else if let failure = safer.failure {
                        Text(failure).font(CLook.small).foregroundStyle(Palette.muted)
                    }
                    CAction(title: safer.value == nil ? "Write safer wording" : "Write again") { model.writeSafer() }
                } else {
                    ForEach(Array(Set(policy.hits.map(\.instead)).filter { !$0.isEmpty }.sorted()), id: \.self) { line in
                        Text(line).font(CLook.body).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        Text("A risk warning based on common rejection reasons, not a guarantee.")
            .font(CLook.small).foregroundStyle(Palette.muted).frame(maxWidth: .infinity).padding(.bottom, 6)
    }
}

private struct CField: View {
    var label = ""
    @Binding var text: String
    var placeholder = ""
    var lines = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(CLook.small).foregroundStyle(Palette.muted)
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder).foregroundStyle(Palette.muted.opacity(0.75)).lineLimit(1).allowsHitTesting(false)
                }
                TextField("", text: $text, axis: .vertical)
                    .lineLimit(lines...max(lines, 6))
                    .textFieldStyle(.plain)
                    .foregroundStyle(Palette.ink)
            }
            .font(.system(size: 12.5))
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.ground))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline))
        }
    }
}
