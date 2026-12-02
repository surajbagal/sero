import Foundation
import WebKit
#if canImport(FoundationModels)
import FoundationModels
#endif

// Sero 1.3: Apple Intelligence, on this Mac. The model built into macOS 26
// (Foundation Models) writes better titles and descriptions, a summary and
// an FAQ for AI search, ad copy and posts, summarises and answers questions
// about the page in front, and suggests tab groups. Nothing leaves the Mac,
// there is no key and no account, and nothing it writes is applied or sent
// by itself: everything is a suggestion with a ✦ badge, to copy or apply.
//
// Where Apple Intelligence isn't there (an Intel Mac, macOS 14 or 15, or
// turned off) none of it shows. The model is behind a protocol
// (IntelligenceModel) so the tests use a fake; the logic that needs no
// model is in IntelligenceLogic.swift, the views in IntelligenceViews.swift.

enum Intelligence {
    /// Whether the model can be used, and why not.
    enum Status: Equatable {
        case available
        /// Too old a macOS, or a Mac that can't run it.
        case notEligible
        /// Off in System Settings › Apple Intelligence & Siri.
        case notEnabled
        /// Turned on, still downloading.
        case downloading
    }

    /// Set by the tests: as if this Mac had Apple Intelligence.
    nonisolated(unsafe) static var faking = false

    static var status: Status {
        if faking { return .available }
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return .available
            case .unavailable(.appleIntelligenceNotEnabled): return .notEnabled
            case .unavailable(.modelNotReady): return .downloading
            case .unavailable: return .notEligible
            }
        }
        #endif
        return .notEligible
    }

    /// The ✦ features show only while this is true.
    static var available: Bool { status == .available }

    /// Whether the Apple Intelligence section and its switches are offered:
    /// on a Mac that could run it, even while it is off or downloading.
    static var offered: Bool { status != .notEligible }

    /// One switch each in Settings › Browsing › Apple Intelligence.
    enum Feature: String, CaseIterable, Identifiable {
        case seo, geo, write, summary, ask, groups
        var id: String { rawValue }
        var key: String { "intelligence." + rawValue }
    }

    /// A feature shows when Apple Intelligence is there and its switch is on.
    @MainActor static func on(_ feature: Feature, _ prefs: Preferences? = nil) -> Bool {
        let prefs = prefs ?? Shared.prefs
        return available && !prefs.intelligenceOff.contains(feature.rawValue)
    }

    /// The model the features ask. The tests put a fake here.
    nonisolated(unsafe) static var model: IntelligenceModel = {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) { return AppleIntelligenceModel() }
        #endif
        return NoModel()
    }()

    /// The digest's budgets, in tokens: the marketing features need the
    /// page's gist; Summarise and Ask read more of it. Too long anyway, the
    /// next, smaller one is tried.
    static let shortBudgets = [1_700, 900]
    static let longBudgets = [2_400, 1_300]

    /// `work` off the main thread with the digest cut to each budget in
    /// turn until it fits. Cancelling the task that awaits this cancels the
    /// model's work too.
    static func ask<T: Sendable>(_ digest: PageDigest, budgets: [Int] = shortBudgets,
                                 _ work: @escaping @Sendable (String) async throws -> T) async throws -> T {
        var last: Error = IntelligenceError.failed
        for budget in budgets {
            let text = digest.text(budget: budget)
            do {
                return try await offMain { try await work(text) }
            } catch IntelligenceError.tooLong {
                last = IntelligenceError.tooLong
                continue
            }
        }
        throw last
    }

    static func offMain<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let inner = Task.detached(priority: .userInitiated) { try await work() }
        return try await withTaskCancellationHandler { try await inner.value } onCancel: { inner.cancel() }
    }

    /// One line of what the model wrote: no quotes around it, no list
    /// mark or full stop it added, no line breaks.
    static func oneLine(_ text: String) -> String {
        var line = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        // Markdown the model sometimes adds: **bold**, __bold__, `code`.
        for mark in ["**", "__", "`"] { line = line.replacingOccurrences(of: mark, with: "") }
        line = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        while let first = line.first, "-•*".contains(first) { line = line.dropFirst().trimmingCharacters(in: .whitespaces) }
        line = line.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’«» "))
        return line
    }

    /// Several lines, tidied, without repeats or empty ones.
    static func lines(_ texts: [String]) -> [String] {
        var seen = Set<String>()
        return texts.map(oneLine).filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// The page in `tab`, as the model reads it. Nil when there's no page.
    @MainActor static func digest(of tab: Tab) async -> PageDigest? {
        guard let web = tab.built, tab.isWeb else { return nil }
        let value: Any? = await withCheckedContinuation { done in
            web.callAsyncJavaScript(PageDigest.script, arguments: [:], in: nil, in: Web.world) { result in
                done.resume(returning: try? result.get())
            }
        }
        guard let found = value as? [String: Any] else { return nil }
        let digest = PageDigest.from(found)
        return digest.isEmpty ? nil : digest
    }
}

/// What went wrong, said plainly.
enum IntelligenceError: Error, Equatable {
    case unavailable(Intelligence.Status)
    case refused
    case tooLong
    case language
    case busy
    case nothing
    case fewTabs
    case failed

    var message: String {
        switch self {
        case .unavailable(.downloading): return "Apple Intelligence is still downloading. Try again in a few minutes."
        case .unavailable(.notEnabled): return "Turn on Apple Intelligence in System Settings to use this."
        case .unavailable: return "Apple Intelligence isn't available on this Mac."
        case .refused: return "Apple Intelligence won't write about this page."
        case .tooLong: return "This page is too long for Apple Intelligence."
        case .language: return "Apple Intelligence doesn't read this page's language yet."
        case .busy: return "Apple Intelligence is busy. Try again in a moment."
        case .nothing: return "Nothing useful came back. Try again."
        case .fewTabs: return "Open a few more tabs in this space first."
        case .failed: return "Something went wrong. Try again."
        }
    }

    static func message(for error: Error) -> String {
        (error as? IntelligenceError ?? .failed).message
    }
}

/// What the page panel shows for a question.
struct PageAnswer: Equatable, Sendable {
    let text: String
    /// The page's own sentence that says it, for Show on page.
    let quote: String
    /// False: the page doesn't say.
    let found: Bool
}

struct PageOverview: Equatable, Sendable {
    let summary: String
    let suggested: String
}

/// The model, as the features see it. Every call is given the page's
/// digest as text already cut to fit, and throws IntelligenceError.
protocol IntelligenceModel: Sendable {
    func titles(page: String, current: String, avoiding: [String]) async throws -> [String]
    func descriptions(page: String, current: String, avoiding: [String]) async throws -> [String]
    func overview(page: String) async throws -> PageOverview
    /// Questions with answers, and whether the page states each answer.
    func faq(page: String) async throws -> [(pair: QAPair, answered: Bool)]
    func write(_ format: WriteFormat, tone: WriteTone, page: String) async throws -> WriteDraft
    func summary(page: String) async throws -> [String]
    func answer(_ question: String, page: String) async throws -> PageAnswer
    func groups(list: String) async throws -> [(name: String, tabs: [Int])]
}

/// Where there is no Foundation Models framework at all.
struct NoModel: IntelligenceModel {
    private func no<T>() throws -> T { throw IntelligenceError.unavailable(.notEligible) }
    func titles(page: String, current: String, avoiding: [String]) async throws -> [String] { try no() }
    func descriptions(page: String, current: String, avoiding: [String]) async throws -> [String] { try no() }
    func overview(page: String) async throws -> PageOverview { try no() }
    func faq(page: String) async throws -> [(pair: QAPair, answered: Bool)] { try no() }
    func write(_ format: WriteFormat, tone: WriteTone, page: String) async throws -> WriteDraft { try no() }
    func summary(page: String) async throws -> [String] { try no() }
    func answer(_ question: String, page: String) async throws -> PageAnswer { try no() }
    func groups(list: String) async throws -> [(name: String, tabs: [Int])] { try no() }
}

// MARK: - a piece of work, for a view

/// One thing being written: idle, working (with Cancel), done or failed.
@MainActor
final class AIJob<Value>: ObservableObject {
    enum State {
        case idle, working, done(Value), failed(String)
    }

    @Published private(set) var state: State = .idle
    private var task: Task<Void, Never>?

    var value: Value? { if case .done(let value) = state { return value } else { return nil } }
    var working: Bool { if case .working = state { return true } else { return false } }
    var failure: String? { if case .failed(let message) = state { return message } else { return nil } }

    /// Starts `body` (on the main actor; the model's part goes off it
    /// through Intelligence.ask), cancelling whatever was going.
    func run(_ body: @escaping @MainActor () async throws -> Value) {
        task?.cancel()
        state = .working
        task = Task { @MainActor [weak self] in
            do {
                let value = try await body()
                guard !Task.isCancelled else { return }
                self?.state = .done(value)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.state = .failed(IntelligenceError.message(for: error))
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        state = .idle
    }

    /// Sets the result outright (the panel keeps earlier options when it
    /// writes more).
    func set(_ value: Value) {
        state = .done(value)
    }
}
