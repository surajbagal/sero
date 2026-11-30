// The baseline for PERFORMANCE.md: a plain window holding a WKWebView with
// WebKit's default configuration and nothing of Sero's in it — no user
// scripts, no content rules, no message handlers, no delegates. Whatever a
// page scores here is what WebKit itself gives; the gap to the same page in
// Sero is Sero's.
//
//   swift run -c release WebBaseline URL [JS] [SECONDS]
//
// Loads URL in an 1280×800 window on screen (a page out of sight gets no
// animation frames, and Speedometer waits on them). With JS, evaluates it
// every second until it returns something other than null, undefined or
// an empty string, prints that on one line and quits; SECONDS (default 1800)
// is how long to wait before giving up with exit status 1.
import AppKit
import WebKit

let args = CommandLine.arguments.dropFirst()
guard let first = args.first, let url = URL(string: first) else {
    FileHandle.standardError.write("usage: WebBaseline URL [JS] [SECONDS]\n".data(using: .utf8)!)
    exit(2)
}
let probe = args.dropFirst().first
let limit = args.dropFirst(2).first.flatMap(Double.init) ?? 1800

let app = NSApplication.shared
app.setActivationPolicy(.regular)

let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 1280, height: 800),
                      styleMask: [.titled, .closable, .resizable, .miniaturizable],
                      backing: .buffered, defer: false)
window.title = "WebBaseline"
let web = WKWebView(frame: window.contentView!.bounds, configuration: WKWebViewConfiguration())
web.autoresizingMask = [.width, .height]
window.contentView!.addSubview(web)
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)
web.load(URLRequest(url: url))

if let probe {
    let started = Date()
    Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
        MainActor.assumeIsolated {
            if Date().timeIntervalSince(started) > limit {
                FileHandle.standardError.write("WebBaseline: gave up after \(Int(limit)) s\n".data(using: .utf8)!)
                exit(1)
            }
            web.evaluateJavaScript(probe) { value, _ in
                guard let value, !(value is NSNull) else { return }
                let text = "\(value)"
                guard !text.isEmpty else { return }
                print(text)
                fflush(stdout)
                exit(0)
            }
        }
    }
}
app.run()
