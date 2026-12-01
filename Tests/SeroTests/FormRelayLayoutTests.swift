import AppKit
import Foundation
import WebKit
import XCTest
@testable import Sero

/// Forms.script on a page that is not a sign-in, as a to-do list is: a box
/// typed into with Enter adding each item, then every item's Delete pressed.
/// What the script does there should cost the page nothing it can feel. It
/// used to lay the page out again on every key and every typed letter
/// (texty's size check, asked before the cheap tests), and to queue one
/// look through the whole page for each button pressed: Speedometer's
/// to-do lists ran at a third of their speed (PERFORMANCE.md). Run in
/// Sero's own world as a tab runs it; counted from that world, where the
/// script's own calls go.
@MainActor
final class FormRelayLayoutTests: XCTestCase {
    private var holding: [NSObject] = []
    private var listening: Heard?

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    override func tearDown() async throws {
        holding = []
        try await super.tearDown()
    }

    private static let todo = """
    <!doctype html><meta charset="utf-8">
    <input class="new-todo" placeholder="What needs to be done?">
    <ul id="list"></ul>
    <script>
    var box = document.querySelector('.new-todo'), list = document.getElementById('list');
    box.addEventListener('keydown', function (e) {
      if (e.key !== 'Enter' || !box.value) return;
      var li = document.createElement('li');
      li.innerHTML = '<input class="toggle" type="checkbox"><label></label><button class="destroy">×</button>';
      li.querySelector('label').textContent = box.value;
      li.querySelector('button').addEventListener('click', function () { li.remove(); });
      list.appendChild(li);
      box.value = '';
    });
    </script>
    """

    /// The script's own calls, counted in Sero's world from here on.
    private static let count = """
    var n = { rects: 0, looks: 0 };
    var rect = Element.prototype.getBoundingClientRect;
    Element.prototype.getBoundingClientRect = function () { n.rects++; return rect.call(this); };
    var all = Document.prototype.querySelectorAll;
    Document.prototype.querySelectorAll = function (s) { n.looks++; return all.call(this, s); };
    window.__counted = n;
    return true;
    """

    func testTypingIntoAToDoListAndDeletingItsItemsNeverLaysThePageOut() async throws {
        let web = try await load(Self.todo, at: "https://todo.example/")
        _ = try await call(web, Self.count)
        _ = try await call(web, """
        var box = document.querySelector('.new-todo');
        box.focus();
        for (var i = 0; i < 100; i++) {
          box.value = 'Something to do ' + i;
          box.dispatchEvent(new Event('input', { bubbles: true }));
          box.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', keyCode: 13, bubbles: true }));
        }
        return document.getElementById('list').children.length;
        """)
        let typed = try await call(web, "return window.__counted.rects;") as? Int
        XCTAssertEqual(typed, 0, "a hundred items typed in: the page never laid out for the script")
        let searched = try await call(web, "return window.__counted.looks;") as? Int
        XCTAssertLessThanOrEqual(searched ?? .max, 1,
                                 "looked through for password boxes once, as the box was focused, not on every Enter")

        _ = try await call(web, """
        window.__counted.rects = 0; window.__counted.looks = 0;
        document.querySelectorAll('button.destroy').forEach(function (b) { b.click(); });
        await new Promise(function (r) { setTimeout(r, 50); });
        return true;
        """)
        let counted = try await call(web, "return window.__counted;") as? [String: Any]
        let left = try await call(web, "return document.querySelectorAll('#list li').length;") as? Int
        XCTAssertEqual(left, 0)
        let looks = counted?["looks"] as? Int ?? .max
        XCTAssertLessThanOrEqual(looks, 4, "a hundred Deletes pressed: one look after them, not a hundred")
    }

    /// The same keys and buttons on a sign-in still say what was sent, the
    /// account and its password.
    func testEnterInASignInAndItsButtonStillOfferTheAccount() async throws {
        let page = """
        <!doctype html><meta charset="utf-8">
        <form action="/session"><input name="username" autocomplete="username">
        <input type="password" name="password" autocomplete="current-password"></form>
        <div role="button" id="go">Sign in</div>
        """
        let web = try await load(page, at: "https://login.example/signin")
        _ = try await call(web, """
        var user = document.querySelector('[name=username]'), pass = document.querySelector('[type=password]');
        user.value = 'ada'; user.dispatchEvent(new Event('input', { bubbles: true }));
        pass.focus();
        pass.value = 'hunter2'; pass.dispatchEvent(new Event('input', { bubbles: true }));
        pass.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', keyCode: 13, bubbles: true }));
        return true;
        """)
        var sent = listening?.heard.filter { $0["kind"] as? String == "submit" } ?? []
        XCTAssertEqual(sent.count, 1, "Enter in the password box sends the sign-in")
        XCTAssertEqual(sent.first?["user"] as? String, "ada")
        XCTAssertEqual(sent.first?["password"] as? String, "hunter2")

        _ = try await call(web, """
        var go = document.getElementById('go');
        go.click(); go.click(); go.click();
        await new Promise(function (r) { setTimeout(r, 50); });
        return true;
        """)
        sent = listening?.heard.filter { $0["kind"] as? String == "submit" } ?? []
        XCTAssertEqual(sent.count, 2, "three presses of a sign-in button outside the form: told once more")
    }

    private func load(_ html: String, at address: String) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let heard = Heard()
        listening = heard
        configuration.userContentController.add(heard, contentWorld: Web.world, name: FormRelay.name)
        configuration.userContentController.addUserScript(
            WKUserScript(source: FormRelay.script, injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: Web.world))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 900), configuration: configuration)
        let loaded = Loaded()
        holding += [loaded, heard, web]
        web.navigationDelegate = loaded
        web.loadHTMLString(html, baseURL: URL(string: address))
        try await loaded.wait()
        return web
    }

    private func call(_ web: WKWebView, _ body: String) async throws -> Any? {
        try await withCheckedThrowingContinuation { continuation in
            web.callAsyncJavaScript(body, arguments: [:], in: nil, in: Web.world) { (result: Result<Any, Error>) in
                continuation.resume(with: result.map { $0 is NSNull ? nil : $0 })
            }
        }
    }

    private final class Heard: NSObject, WKScriptMessageHandler {
        private(set) var heard: [[String: Any]] = []

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if let body = message.body as? [String: Any] { heard.append(body) }
        }
    }

    private final class Loaded: NSObject, WKNavigationDelegate {
        private var continuation: CheckedContinuation<Void, Error>?
        private var done = false

        func wait() async throws {
            if done { return }
            try await withCheckedThrowingContinuation { self.continuation = $0 }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(action.request.url?.scheme == "about" || !done ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            done = true
            continuation?.resume()
            continuation = nil
        }
    }
}
