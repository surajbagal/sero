import AppKit
import SwiftUI
import WebKit

// Sero 1.3's Apple Intelligence, drawn: the ✦ badge, the cards with their
// violet-to-blue edge, options with their lengths and a Copy button, and
// the three places they go — the Marketing panel's SEO, GEO and Write tabs,
// the page panel the site card opens (Summarise and Ask this page), and
// Group my tabs. As the approved 1.3 mockup has them.

// MARK: - pieces

enum AILook {
    static let edge = LinearGradient(colors: [Color(red: 0.42, green: 0.36, blue: 1.0), Color(red: 0.23, green: 0.51, blue: 0.96),
                                              Color(red: 0.75, green: 0.52, blue: 0.99)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
    static let title = Font.system(size: 12.5, weight: .semibold)
    static let body = Font.system(size: 12)
    static let small = Font.system(size: 11)
    static let note = "Written on this Mac. The page never leaves it."
}

/// ✦ Apple Intelligence: on everything it writes.
struct Spark: View {
    var text = "Apple Intelligence"

    var body: some View {
        Text("✦ " + text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(Palette.accent)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Palette.accent.opacity(0.11), in: Capsule())
            .fixedSize()
    }
}

/// A card of the Marketing panel's kind, its edge in Sero's aurora.
struct AICard<Content: View>: View {
    let title: String
    var badge = "Apple Intelligence"
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title).font(AILook.title).foregroundStyle(Palette.ink)
                Spark(text: badge)
                Spacer(minLength: 0)
            }
            content
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.ground)
            .shadow(color: .black.opacity(0.06), radius: 1.5, y: 1))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(AILook.edge, lineWidth: 1.5))
    }
}

/// A small violet text button that says Copied for a moment.
struct AICopy: View {
    var title = "Copy"
    let value: () -> String
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value(), forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { copied = false }
        } label: {
            Text(copied ? "Copied" : title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(copied ? Palette.safe : Palette.accent)
                .fixedSize()
        }
        .buttonStyle(.plain)
    }
}

/// One suggestion: its text, its length checked, and Copy.
struct AIOption: View {
    let text: String
    var caption: String? = nil
    var rule: LengthRule? = nil
    /// The length as "22 ✓" beside it, for a limit, rather than under it.
    var compact = false
    var extra: AnyView? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                if let caption { Text(caption).font(AILook.small).foregroundStyle(Palette.muted) }
                Text(text).font(AILook.body).foregroundStyle(Palette.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if let rule, !compact {
                    let check = LengthCheck(text, rule)
                    Text(check.label).font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(check.fits ? Palette.safe : Palette.unsafe)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 4) {
                if let rule, compact {
                    let check = LengthCheck(text, rule)
                    Text(check.short).font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(check.fits ? Palette.safe : Palette.danger)
                        .fixedSize()
                }
                AICopy { text }
                if let extra { extra }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline))
    }
}

/// The card's buttons: plain, or Sero's violet-to-blue for the main one.
struct AIButton: View {
    let title: String
    var primary = false
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(primary ? Color.white : Palette.ink)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(primary ? AnyShapeStyle(Palette.accentRun) : AnyShapeStyle(Palette.ground), in: Capsule())
                .overlay(Capsule().strokeBorder(primary ? Color.clear : Palette.hairline))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
    }
}

/// A row of choices as small pills: formats, tones.
struct AISegments<Choice: Hashable & Identifiable>: View {
    let choices: [Choice]
    let title: (Choice) -> String
    @Binding var selection: Choice

    var body: some View {
        HStack(spacing: 4) {
            ForEach(choices) { choice in
                let on = choice == selection
                Button { selection = choice } label: {
                    Text(title(choice))
                        .font(.system(size: 11.5, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? Palette.accent : Palette.muted)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(on ? Palette.accent.opacity(0.08) : Color.clear, in: Capsule())
                        .overlay(Capsule().strokeBorder(on ? Palette.accent : Palette.hairline))
                        .contentShape(Capsule())
                        .fixedSize()
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// While it writes: a spinner, what it is doing, and Cancel.
struct AIWorking: View {
    var text = "Writing on this Mac…"
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).font(AILook.body).foregroundStyle(Palette.muted)
            Spacer(minLength: 6)
            Button("Cancel", action: cancel).buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.accent)
        }
        .padding(.vertical, 2)
    }
}

struct AIFailure: View {
    let message: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.circle").font(.system(size: 11)).foregroundStyle(Palette.unsafe)
            Text(message).font(AILook.body).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct AINote: View {
    var body: some View {
        Text(AILook.note).font(AILook.small).foregroundStyle(Palette.muted)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}

// MARK: - the Marketing panel's

/// What the Marketing panel's ✦ cards have written for the page in front.
/// Forgotten when the page changes.
@MainActor
final class MarketingAI: ObservableObject {
    enum IdeaKind { case titles, descriptions }

    @Published var ideaKind: IdeaKind = .titles
    /// The options shown, kept while more are written.
    @Published private(set) var options: [String] = []
    let ideas = AIJob<[String]>()
    let overview = AIJob<PageOverview>()
    let faq = AIJob<[QAPair]>()
    let writing = AIJob<[WriteSection]>()
    @Published var format: WriteFormat = .ads { didSet { if format != oldValue { writing.cancel() } } }
    @Published var tone: WriteTone = .friendly { didSet { if tone != oldValue { writing.cancel() } } }

    weak var marketing: MarketingModel?
    private var digested: (page: URL?, digest: PageDigest)?

    func reset() {
        ideas.cancel(); overview.cancel(); faq.cancel(); writing.cancel()
        options = []
        digested = nil
    }

    private func digest() async throws -> PageDigest {
        guard let tab = marketing?.frontTab else { throw IntelligenceError.nothing }
        if let digested, digested.page == tab.pageAddress { return digested.digest }
        guard let digest = await Intelligence.digest(of: tab) else { throw IntelligenceError.nothing }
        digested = (tab.pageAddress, digest)
        return digest
    }

    /// Better titles or Better descriptions; `more`: three more under them.
    func writeIdeas(_ kind: IdeaKind, more: Bool = false) {
        if kind != ideaKind || !more { options = [] }
        ideaKind = kind
        let avoiding = options
        let current = marketing?.checkValue(kind == .titles ? "title" : "description") ?? ""
        ideas.run { [weak self] in
            guard let self else { throw CancellationError() }
            let digest = try await self.digest()
            let model = Intelligence.model
            let made = try await Intelligence.ask(digest) { page in
                kind == .titles ? try await model.titles(page: page, current: current, avoiding: avoiding)
                    : try await model.descriptions(page: page, current: current, avoiding: avoiding)
            }
            let fresh = made.filter { line in !avoiding.contains { $0.caseInsensitiveCompare(line) == .orderedSame } }
            guard !fresh.isEmpty else { throw IntelligenceError.nothing }
            self.options = avoiding + fresh
            return self.options
        }
    }

    func writeOverview() {
        overview.run { [weak self] in
            guard let self else { throw CancellationError() }
            let digest = try await self.digest()
            let model = Intelligence.model
            return try await Intelligence.ask(digest) { try await model.overview(page: $0) }
        }
    }

    func writeFAQ() {
        faq.run { [weak self] in
            guard let self else { throw CancellationError() }
            let digest = try await self.digest()
            let model = Intelligence.model
            let made = try await Intelligence.ask(digest) { try await model.faq(page: $0) }
            return MarketingAI.grounded(made, in: digest)
        }
    }

    /// The questions the page answers: the model's own word for it, and
    /// every number and most words of the answer found on the page.
    static func grounded(_ made: [(pair: QAPair, answered: Bool)], in digest: PageDigest) -> [QAPair] {
        let source = digest.text(budget: 100_000)
        var seen = Set<String>()
        return made.filter { item in
            item.answered && !item.pair.question.isEmpty && !item.pair.answer.isEmpty
                && Grounding.supported(item.pair.answer, by: source) && seen.insert(item.pair.question.lowercased()).inserted
        }.map(\.pair).prefix(5).map { $0 }
    }

    func write() {
        let format = format, tone = tone
        writing.run { [weak self] in
            guard let self else { throw CancellationError() }
            let digest = try await self.digest()
            let model = Intelligence.model
            let draft = try await Intelligence.ask(digest) { try await model.write(format, tone: tone, page: $0) }
            let sections = format.sections(of: draft).filter { !$0.lines.isEmpty }
            guard !sections.isEmpty else { throw IntelligenceError.nothing }
            return sections
        }
    }
}

/// SEO tab: Better titles / Better descriptions, under the title and
/// description checks.
struct SEOIdeasCard: View {
    @ObservedObject var ai: MarketingAI
    @ObservedObject var job: AIJob<[String]>

    init(ai: MarketingAI) {
        self.ai = ai
        job = ai.ideas
    }

    private var titles: Bool { ai.ideaKind == .titles }

    var body: some View {
        AICard(title: titles ? "Better titles" : "Better descriptions") {
            if ai.options.isEmpty, case .idle = job.state {
                Text("Three options within Google's limits, written from this page.")
                    .font(AILook.body).foregroundStyle(Palette.muted)
            }
            ForEach(ai.options, id: \.self) { option in
                AIOption(text: option, rule: titles ? .title : .description)
            }
            if job.working {
                AIWorking { job.cancel() }
            } else if let failure = job.failure {
                AIFailure(message: failure)
            }
            HStack(spacing: 8) {
                if ai.options.isEmpty {
                    AIButton(title: "Better titles", primary: titles, enabled: !job.working) { ai.writeIdeas(.titles) }
                    AIButton(title: "Better descriptions", primary: !titles, enabled: !job.working) { ai.writeIdeas(.descriptions) }
                } else {
                    AIButton(title: "Write 3 more", enabled: !job.working) { ai.writeIdeas(ai.ideaKind, more: true) }
                    AIButton(title: titles ? "Better descriptions" : "Better titles", primary: true, enabled: !job.working) {
                        ai.writeIdeas(titles ? .descriptions : .titles)
                    }
                }
            }
            .padding(.top, 2)
        }
        AINote()
    }
}

/// GEO tab: how an AI tool reads the page, and a summary for its top.
struct GEOOverviewCard: View {
    @ObservedObject var job: AIJob<PageOverview>
    let ai: MarketingAI

    init(ai: MarketingAI) {
        self.ai = ai
        job = ai.overview
    }

    var body: some View {
        AICard(title: "How AI sees this page") {
            switch job.state {
            case .idle:
                Text("A two-sentence summary as AI search would put it, and one for the top of the page.")
                    .font(AILook.body).foregroundStyle(Palette.muted)
                AIButton(title: "See how AI reads this page", primary: true) { ai.writeOverview() }
            case .working:
                AIWorking { job.cancel() }
            case .failed(let message):
                AIFailure(message: message)
                AIButton(title: "Try again") { ai.writeOverview() }
            case .done(let overview):
                Text(overview.summary).font(AILook.body).foregroundStyle(Palette.ink)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if !overview.suggested.isEmpty {
                    AIOption(text: overview.suggested, caption: "Suggested summary for the top of the page")
                }
                AIButton(title: "Write again") { ai.writeOverview() }
            }
        }
    }
}

/// GEO tab: an FAQ answered from the page alone, and its FAQPage schema.
struct GEOFAQCard: View {
    @ObservedObject var job: AIJob<[QAPair]>
    let ai: MarketingAI

    init(ai: MarketingAI) {
        self.ai = ai
        job = ai.faq
    }

    var body: some View {
        let pairs = job.value ?? []
        AICard(title: "FAQ for this page", badge: pairs.isEmpty ? "Apple Intelligence" : "\(pairs.count) question\(pairs.count == 1 ? "" : "s")") {
            switch job.state {
            case .idle:
                Text("Up to five questions, answered only with what the page says, with FAQ schema to paste.")
                    .font(AILook.body).foregroundStyle(Palette.muted)
                AIButton(title: "Write FAQ", primary: true) { ai.writeFAQ() }
            case .working:
                AIWorking { job.cancel() }
            case .failed(let message):
                AIFailure(message: message)
                AIButton(title: "Try again") { ai.writeFAQ() }
            case .done(let pairs):
                if pairs.isEmpty {
                    Text("The page doesn't say enough to answer questions about it. Add the facts visitors ask about, then try again.")
                        .font(AILook.body).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    AIButton(title: "Write again") { ai.writeFAQ() }
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(pairs.enumerated()), id: \.offset) { index, pair in
                            if index > 0 { Rectangle().fill(Palette.hairline).frame(height: 1) }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pair.question).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.ink)
                                Text(pair.answer).font(AILook.body).foregroundStyle(Palette.muted)
                            }
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 6)
                        }
                    }
                    Text(FAQSchema.json(pairs).split(separator: "\n").prefix(6).joined(separator: "\n") + "\n  …")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(Palette.frame, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    HStack(spacing: 8) {
                        CopyPill(title: "Copy questions") { FAQSchema.text(pairs) }
                        CopyPill(title: "Copy FAQ schema", primary: true) { FAQSchema.script(pairs) }
                    }
                    HStack {
                        Text("Answers use only the page's own words. Check them before you publish.")
                            .font(AILook.small).foregroundStyle(Palette.muted)
                        Spacer(minLength: 6)
                        Button("Write again") { ai.writeFAQ() }.buttonStyle(.plain)
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.accent)
                    }
                }
            }
        }
    }
}

/// A card button that copies, and says so.
struct CopyPill: View {
    let title: String
    var primary = false
    let value: () -> String
    @State private var copied = false

    var body: some View {
        AIButton(title: copied ? "Copied" : title, primary: primary) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value(), forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { copied = false }
        }
    }
}

/// The Write tab: ad copy, posts, captions and campaign names from the page.
struct WritePane: View {
    @ObservedObject var ai: MarketingAI
    @ObservedObject var job: AIJob<[WriteSection]>
    /// Use in UTM: the name into the UTM tab's campaign.
    let useCampaign: (String) -> Void

    init(ai: MarketingAI, useCampaign: @escaping (String) -> Void) {
        self.ai = ai
        job = ai.writing
        self.useCampaign = useCampaign
    }

    var body: some View {
        AICard(title: "Write from this page") {
            AISegments(choices: WriteFormat.allCases, title: \.rawValue, selection: $ai.format)
            AISegments(choices: WriteTone.allCases, title: \.rawValue, selection: $ai.tone)
            switch job.state {
            case .idle:
                Text(intro).font(AILook.body).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                AIButton(title: "Write", primary: true) { ai.write() }
            case .working:
                AIWorking { job.cancel() }
            case .failed(let message):
                AIFailure(message: message)
                AIButton(title: "Try again") { ai.write() }
            case .done(let sections):
                ForEach(sections) { section in
                    Text(section.title).font(AILook.small).foregroundStyle(Palette.muted).padding(.top, 2)
                    ForEach(Array(section.lines.enumerated()), id: \.offset) { _, line in
                        AIOption(text: line, rule: section.rule, compact: true,
                                 extra: ai.format == .campaigns ? AnyView(
                                    Button("Use in UTM") { useCampaign(line) }.buttonStyle(.plain)
                                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.accent).fixedSize()
                                 ) : nil)
                    }
                }
                HStack(spacing: 8) {
                    AIButton(title: "Write again") { ai.write() }
                    CopyPill(title: "Copy all", primary: true) { WriteFormat.copyAll(sections) }
                }
                .padding(.top, 2)
            }
        }
        AINote()
    }

    private var intro: String {
        switch ai.format {
        case .ads: return "Five headlines of up to 30 characters and two descriptions of up to 90, from this page."
        case .linkedIn: return "A LinkedIn post about this page, with a hook and a call to action."
        case .instagram: return "An Instagram caption about this page, with hashtags."
        case .campaigns: return "Campaign names in lowercase-hyphen form, ready for the UTM tab."
        }
    }
}

// MARK: - Summarise and Ask this page

/// The page panel's: a summary of the page in front and answers about it.
@MainActor
final class PageAIModel: ObservableObject {
    static let shared = PageAIModel()

    @Published private(set) var site = ""
    @Published private(set) var minutes = 0
    @Published var question = ""
    @Published private(set) var asked = ""
    @Published private(set) var shownOnPage: Bool?
    let summary = AIJob<[String]>()
    let answer = AIJob<PageAnswer>()

    private(set) weak var tab: Tab?
    private var page: URL?
    private var digested: PageDigest?

    func use(_ tab: Tab) {
        guard tab !== self.tab || tab.pageAddress != page else { return }
        summary.cancel(); answer.cancel()
        self.tab = tab
        page = tab.pageAddress
        site = tab.pageAddress.map(SiteCard.site) ?? ""
        digested = nil
        minutes = 0
        question = ""
        asked = ""
        shownOnPage = nil
    }

    private func digest() async throws -> PageDigest {
        if let digested { return digested }
        guard let tab, let digest = await Intelligence.digest(of: tab) else { throw IntelligenceError.nothing }
        digested = digest
        minutes = digest.readMinutes
        return digest
    }

    func summarise() {
        summary.run { [weak self] in
            guard let self else { throw CancellationError() }
            let digest = try await self.digest()
            let model = Intelligence.model
            let bullets = try await Intelligence.ask(digest, budgets: Intelligence.longBudgets) { try await model.summary(page: $0) }
            guard !bullets.isEmpty else { throw IntelligenceError.nothing }
            return Array(bullets.prefix(3))
        }
    }

    func ask() {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        asked = question
        shownOnPage = nil
        answer.run { [weak self] in
            guard let self else { throw CancellationError() }
            let digest = try await self.digest()
            let model = Intelligence.model
            return try await Intelligence.ask(digest, budgets: Intelligence.longBudgets) { try await model.answer(question, page: $0) }
        }
    }

    /// Show on page: the page's sentence that best matches the answer,
    /// scrolled to and highlighted. Matched in Sero's world, once.
    func show() {
        guard let tab, let web = tab.built, let found = answer.value else { return }
        web.callAsyncJavaScript(Self.showScript, arguments: ["quote": found.quote, "answer": found.text], in: nil, in: Web.world) { [weak self] result in
            MainActor.assumeIsolated { self?.shownOnPage = (try? result.get()) as? Bool ?? false }
        }
    }

    static let showScript = #"""
    const words = t => (String(t || "").toLowerCase().match(/[\p{L}\p{N}]{3,}/gu) || []);
    const target = new Set(words(quote).length >= 3 ? words(quote) : words(quote + " " + answer));
    if (!target.size || !document.body) return false;
    document.querySelectorAll("mark.sero-answer").forEach(m => m.replaceWith(...m.childNodes));
    try { if (window.CSS && CSS.highlights) CSS.highlights.delete("sero-answer"); } catch (e) {}
    const skip = /^(SCRIPT|STYLE|NOSCRIPT|TEXTAREA|INPUT|SELECT|OPTION|TEMPLATE)$/;
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, { acceptNode: n => {
        const p = n.parentElement;
        if (!p || skip.test(p.tagName) || !n.data.trim()) return NodeFilter.FILTER_REJECT;
        return NodeFilter.FILTER_ACCEPT;
    } });
    const blocks = new Map();
    const blockOf = n => {
        let e = n.parentElement;
        while (e && e !== document.body) {
            if (!blocks.has(e)) blocks.set(e, !getComputedStyle(e).display.startsWith("inline"));
            if (blocks.get(e)) return e;
            e = e.parentElement;
        }
        return document.body;
    };
    const groups = [];
    let current = null, n, count = 0;
    while ((n = walker.nextNode()) && count++ < 30000) {
        const block = blockOf(n);
        if (!current || current.block !== block) { current = { block, nodes: [], text: "" }; groups.push(current); }
        current.nodes.push({ node: n, start: current.text.length });
        current.text += n.data;
    }
    let best = null;
    for (const g of groups) {
        if (!g.block.getClientRects().length) continue;
        const re = /[^.!?。！？]+[.!?。！？]*/g;
        let m;
        while ((m = re.exec(g.text))) {
            const ws = new Set(words(m[0]));
            if (ws.size < 2) continue;
            let hit = 0;
            for (const w of ws) if (target.has(w)) hit++;
            const score = 2 * hit / (target.size + ws.size);
            if (!best || score > best.score) best = { score, g, start: m.index, end: m.index + m[0].length };
        }
    }
    if (!best || best.score < 0.2) return false;
    const g = best.g;
    while (best.start < best.end && /\s/.test(g.text[best.start])) best.start++;
    while (best.end > best.start && /\s/.test(g.text[best.end - 1])) best.end--;
    const at = off => {
        for (let i = g.nodes.length - 1; i >= 0; i--) {
            if (g.nodes[i].start <= off) return [g.nodes[i].node, Math.min(off - g.nodes[i].start, g.nodes[i].node.data.length)];
        }
        return [g.nodes[0].node, 0];
    };
    const range = document.createRange();
    range.setStart(...at(best.start));
    range.setEnd(...at(best.end));
    let marked = false;
    try {
        if (window.CSS && CSS.highlights && window.Highlight) {
            if (!document.getElementById("sero-answer-style")) {
                const style = document.createElement("style");
                style.id = "sero-answer-style";
                style.textContent = "::highlight(sero-answer){background-color:rgba(124,108,255,.32);color:inherit}";
                document.documentElement.appendChild(style);
            }
            CSS.highlights.set("sero-answer", new Highlight(range));
            marked = true;
        }
    } catch (e) {}
    const anchor = range.startContainer.parentElement || g.block;
    if (!marked) {
        try {
            const mark = document.createElement("mark");
            mark.className = "sero-answer";
            mark.style.cssText = "background:rgba(124,108,255,.32);color:inherit;border-radius:3px";
            mark.appendChild(range.extractContents());
            range.insertNode(mark);
        } catch (e) {}
    }
    anchor.scrollIntoView({ block: "center", behavior: "smooth" });
    return true;
    """#
}

struct PageAIView: View {
    @ObservedObject var model: PageAIModel
    @ObservedObject var summary: AIJob<[String]>
    @ObservedObject var answer: AIJob<PageAnswer>
    let summaryOn: Bool
    let askOn: Bool
    @FocusState private var typing: Bool

    init(model: PageAIModel, summaryOn: Bool, askOn: Bool) {
        self.model = model
        summary = model.summary
        answer = model.answer
        self.summaryOn = summaryOn
        self.askOn = askOn
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(model.site.isEmpty ? "This page" : model.site)
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                if summaryOn { summaryCard }
                if askOn { askBox }
                AINote().padding(.top, 2)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Palette.frame)
        .frame(minWidth: 340, minHeight: 260)
    }

    private var summaryCard: some View {
        AICard(title: "Summary") {
            switch summary.state {
            case .idle:
                AIButton(title: "Summarise this page", primary: true) { model.summarise() }
            case .working:
                AIWorking(text: "Reading the page on this Mac…") { summary.cancel() }
            case .failed(let message):
                AIFailure(message: message)
                AIButton(title: "Try again") { model.summarise() }
            case .done(let bullets):
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(bullets, id: \.self) { bullet in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("•").foregroundStyle(Palette.accent)
                            Text(bullet).font(.system(size: 12.5)).foregroundStyle(Palette.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .textSelection(.enabled)
                HStack {
                    if model.minutes > 0 {
                        Text("\(model.minutes) min read → 20 s").font(AILook.small).foregroundStyle(Palette.muted)
                    }
                    Spacer()
                    AICopy { bullets.map { "• " + $0 }.joined(separator: "\n") }
                }
            }
        }
    }

    @ViewBuilder private var askBox: some View {
        HStack(spacing: 8) {
            Text("✦").foregroundStyle(Palette.accent)
            TextField("Ask this page…", text: $model.question)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(Palette.ink)
                .focused($typing)
                .onSubmit { model.ask() }
            if answer.working {
                Button("Cancel") { answer.cancel() }.buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.accent)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Palette.ground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.accent, lineWidth: 1.5))
        .onAppear { typing = true }
        switch answer.state {
        case .idle:
            EmptyView()
        case .working:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Looking through the page…").font(AILook.body).foregroundStyle(Palette.muted)
            }
        case .failed(let message):
            AIFailure(message: message)
        case .done(let found):
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(model.asked).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Palette.ink)
                    Spacer(minLength: 6)
                    Spark()
                }
                if found.found {
                    Text(found.text).font(.system(size: 12.5)).foregroundStyle(Palette.ink)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    if !found.quote.isEmpty {
                        Text("“\(found.quote)”").font(.system(size: 12))
                            .foregroundStyle(Palette.ink.opacity(0.85))
                            .padding(.horizontal, 4).padding(.vertical, 2)
                            .background(Palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        if model.shownOnPage == false {
                            Text("Couldn't find it on the page.").font(AILook.small).foregroundStyle(Palette.muted)
                        }
                        Spacer()
                        Button("Show on page") { model.show() }.buttonStyle(.plain)
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.accent)
                    }
                } else {
                    Text(found.text.isEmpty ? "The page doesn't say." : found.text)
                        .font(.system(size: 12.5)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.ground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

/// Summarise this page / Ask this page, from the site card or the View
/// menu: a small floating panel for the tab in front, which takes typing.
@MainActor
enum PageAIPanel {
    private static var panel: NSPanel?

    static func show(for tab: Tab, in browser: Browser, summarise: Bool) {
        let model = PageAIModel.shared
        model.use(tab)
        let prefs = browser.prefs
        let summaryOn = Intelligence.on(.summary, prefs), askOn = Intelligence.on(.ask, prefs)
        guard summaryOn || askOn else { return }
        if summarise, summaryOn, case .idle = model.summary.state { model.summarise() }
        guard !Store.testing else { return }
        let view = PageAIView(model: model, summaryOn: summaryOn, askOn: askOn)
        if let panel {
            (panel.contentView as? NSHostingView<PageAIView>)?.rootView = view
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let made = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 420),
                           styleMask: [.titled, .closable, .resizable, .utilityWindow],
                           backing: .buffered, defer: false)
        made.title = "This Page"
        made.isFloatingPanel = true
        made.hidesOnDeactivate = true
        made.isReleasedWhenClosed = false
        made.contentView = NSHostingView(rootView: view)
        made.minSize = NSSize(width: 340, height: 260)
        if let window = browser.window {
            let frame = window.frame
            made.setFrameTopLeftPoint(NSPoint(x: max(frame.minX, frame.maxX - 400), y: frame.maxY - 60))
        } else {
            made.center()
        }
        made.makeKeyAndOrderFront(nil)
        panel = made
    }
}

// MARK: - Group my tabs

@MainActor
final class TabGroupsModel: ObservableObject {
    static let shared = TabGroupsModel()

    let job = AIJob<[GroupPlan]>()
    private(set) var listed: [Tab] = []
    weak var browser: Browser?

    func suggest(for browser: Browser) {
        self.browser = browser
        let tabs = browser.groupableTabs
        listed = tabs
        job.run {
            guard tabs.count >= 3 else { throw IntelligenceError.fewTabs }
            let list = TabGrouping.list(tabs.map { ($0.label, $0.pageAddress?.host().map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? "") })
            let model = Intelligence.model
            let raw = try await Intelligence.offMain { try await model.groups(list: list) }
            let plans = TabGrouping.plan(raw, count: tabs.count)
            guard !plans.isEmpty else { throw IntelligenceError.nothing }
            return plans
        }
    }

    func title(of index: Int) -> String {
        listed.indices.contains(index) ? listed[index].label : ""
    }

    func apply() {
        guard let browser, let plans = job.value else { return }
        browser.apply(plans, to: listed)
        job.cancel()
        listed = []
    }
}

struct TabGroupsView: View {
    @ObservedObject var model: TabGroupsModel
    @ObservedObject var job: AIJob<[GroupPlan]>
    let groupsOn: Bool
    let close: () -> Void

    init(model: TabGroupsModel, groupsOn: Bool, close: @escaping () -> Void) {
        self.model = model
        job = model.job
        self.groupsOn = groupsOn
        self.close = close
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AICard(title: "Suggested groups") {
                switch job.state {
                case .idle, .working:
                    AIWorking(text: "Sorting your tabs on this Mac…") { job.cancel(); close() }
                case .failed(let message):
                    AIFailure(message: message)
                case .done(let plans):
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(plans) { plan in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(plan.name).font(.system(size: 12, weight: .bold)).foregroundStyle(Palette.ink)
                                    ForEach(plan.members, id: \.self) { index in
                                        Text(model.title(of: index)).font(AILook.body).foregroundStyle(Palette.muted).lineLimit(1)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 320)
                    if !groupsOn {
                        Text("Turn on tab groups in Settings › Tabs to apply these.")
                            .font(AILook.small).foregroundStyle(Palette.unsafe)
                    }
                }
                HStack(spacing: 8) {
                    AIButton(title: "Ignore") { job.cancel(); close() }
                    AIButton(title: "Apply", primary: true, enabled: groupsOn && job.value != nil) { model.apply(); close() }
                }
            }
            AINote()
        }
        .padding(14)
        .frame(width: 360)
        .background(Palette.frame)
    }
}

/// Group my tabs: the suggestion as a sheet on the window, applied or ignored.
@MainActor
enum TabGroupsPanel {
    private static var sheet: NSWindow?

    static func show(for browser: Browser) {
        guard Intelligence.on(.groups, browser.prefs) else { return }
        let model = TabGroupsModel.shared
        model.suggest(for: browser)
        guard !Store.testing, let window = browser.window else { return }
        if let sheet { window.endSheet(sheet) }
        let made = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        let close = { [weak window] in
            guard let sheet = TabGroupsPanel.sheet else { return }
            window?.endSheet(sheet)
            TabGroupsPanel.sheet = nil
        }
        let host = NSHostingView(rootView: TabGroupsView(model: model, groupsOn: browser.prefs.usesTabGroups, close: close))
        host.sizingOptions = [.minSize, .maxSize]
        made.contentView = host
        made.setContentSize(host.fittingSize)
        sheet = made
        window.beginSheet(made)
    }
}
