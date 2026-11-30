import Foundation

/// Diagnostic switches for PERFORMANCE.md's measurements (Tests/perf/):
/// each takes one of Sero's own costs off a page, so a benchmark run shows
/// what that one costs. Read only on a test run (SERO_PROBE); in the Sero
/// people use, every switch is off and nothing here changes anything.
///
///   SERO_PERF_OFF=forms,page,sero,all,L1317,…
///       scripts `Tab.arm` leaves out of every page: `all` of them, `page`
///       (those in the page's own world), `sero` (those in Sero's world),
///       or one by the line in Tab.swift that adds it (L1317)
///   SERO_PERF_SHOWN=1
///       the test run may put its window on a screen: Speedometer is
///       measured in a window someone could see, as people run it
enum PerfSwitches {
    static var off: Set<String> {
        guard Store.testing, let raw = ProcessInfo.processInfo.environment["SERO_PERF_OFF"] else { return [] }
        return Set(raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
    }

    static var shown: Bool {
        Store.testing && ProcessInfo.processInfo.environment["SERO_PERF_SHOWN"] != nil
    }

    /// Whether `Tab.arm` leaves out the script it adds at `line`, in
    /// Sero's world or the page's.
    static func leavesOut(line: UInt, inPage: Bool, off: Set<String>) -> Bool {
        guard !off.isEmpty else { return false }
        return off.contains("all") || off.contains(inPage ? "page" : "sero") || off.contains("l\(line)")
    }
}
