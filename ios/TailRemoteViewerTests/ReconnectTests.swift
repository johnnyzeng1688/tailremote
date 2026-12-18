import UIKit
import WebKit
import XCTest
@testable import TailRemoteViewer

/// The app's real web view, bridge and Keychain against the host's real page.
@MainActor
final class ReconnectTests: XCTestCase {
    private let tokens = KeychainTokenStore(service: "tailremote.viewer.reconnect-tests")
    private var host: MockHost!
    private var models: [ViewerModel] = []
    private var origin: String { host.url.absoluteString }

    override func setUp() async throws {
        tokens.removeAll()
        await endProcess()
        host = try MockHost(token: "ABC123")
        try await host.start()
    }

    override func tearDown() async throws {
        for model in models { model.webView.removeFromSuperview() }
        models = []
        host.stop()
        tokens.removeAll()
    }

    /// What WebKit does to cookies without an expiry when the app's process ends.
    private func endProcess() async {
        let cookies = WKWebsiteDataStore.default().httpCookieStore
        for cookie in await cookies.allCookies() where cookie.isSessionOnly { await cookies.deleteCookie(cookie) }
    }

    private func open(_ url: URL, language: AppLanguage = .simplifiedChinese) -> ViewerModel {
        let model = ViewerModel(url: url, tokenStore: tokens, language: language)
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first }.first
        model.webView.frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        window?.addSubview(model.webView)
        models.append(model)
        model.start()
        return model
    }

    private func wait(_ what: String, _ condition: () async -> Bool) async {
        for _ in 0..<300 { // the first web view on a cold simulator is slow
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Timed out waiting for: \(what)")
    }

    private func js(_ model: ViewerModel, _ script: String) async -> String {
        (try? await model.webView.evaluateJavaScript(script)) as? String ?? ""
    }

    private func waitForPrompt(_ model: ViewerModel) async {
        await wait("token prompt") {
            await js(model, "String(document.getElementById('authForm')?.hidden)") == "false"
        }
    }

    private func connected(_ model: ViewerModel) async {
        await wait("connection") { model.hostName == "Mock" }
        let hidden = await js(model, "String(document.getElementById('authForm').hidden)")
        XCTAssertEqual(hidden, "true")
        XCTAssertNil(model.authNotice)
    }

    private func typeToken(_ token: String, in model: ViewerModel) async {
        _ = await js(model, """
            document.getElementById('authToken').value = '\(token)';
            document.getElementById('authForm').requestSubmit(); ''
            """)
    }

    func testScanThenReopenAfterRestartNeedsNoToken() async {
        await connected(open(URL(string: origin + "/T/ABC123")!))
        XCTAssertEqual(tokens.token(for: origin), "ABC123")
        XCTAssertFalse(host.paths.contains { $0.contains("ABC123") }, "token must not be in a URL")
        // The cause of the bug: the login cookie has no expiry.
        let cookie = await WKWebsiteDataStore.default().httpCookieStore.allCookies().first { $0.name == "tr_direct" }
        XCTAssertEqual(cookie?.isSessionOnly, true)

        await endProcess()
        await connected(open(host.url))
        XCTAssertEqual(host.attempts, ["ABC123", "ABC123"])
    }

    func testWithoutSavedTokenThePageAsksAndTheTypedTokenIsRemembered() async {
        let model = open(host.url)
        await waitForPrompt(model)
        XCTAssertEqual(host.attempts, [])
        XCTAssertNil(model.authNotice)

        await typeToken("WRONG1", in: model)
        await wait("Chinese error") {
            await js(model, "document.getElementById('authError').textContent") == "访问令牌不正确。"
        }
        XCTAssertNil(tokens.token(for: origin))

        await typeToken("ABC123", in: model)
        await wait("typed token saved") { tokens.token(for: origin) == "ABC123" }
        await endProcess()
        await connected(open(host.url))
    }

    func testRotatedTokenShowsOneNoticeWithoutRetrying() async throws {
        await connected(open(URL(string: origin + "/T/ABC123")!))
        host.token = "NEW999" // the old cookie is still there and gets refused too
        let model = open(host.url)
        await wait("notice") { model.authNotice == .rejected }
        await waitForPrompt(model)
        model.authNotice = nil
        model.refreshStatus()
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(host.attempts, ["ABC123", "ABC123"], "first login, then exactly one refused attempt")
        XCTAssertNil(model.authNotice)
        XCTAssertNil(tokens.token(for: origin))

        await connected(open(URL(string: origin + "/T/NEW999")!))
        XCTAssertEqual(tokens.token(for: origin), "NEW999")
    }

    func testRateLimitKeepsTheToken() async {
        tokens.set("ABC123", for: origin)
        host.rateLimited = true
        let model = open(host.url)
        await wait("notice") { model.authNotice == .rateLimited }
        XCTAssertEqual(tokens.token(for: origin), "ABC123")
    }

    func testPageFollowsTheAppLanguage() async {
        tokens.set("ABC123", for: origin)
        let title = "document.getElementById('connectionTitle').textContent"
        let chinese = open(host.url)
        await connected(chinese)
        await wait("Chinese page") { await js(chinese, title).contains("本机桌面") }
        let english = open(host.url, language: .english)
        await connected(english)
        await wait("English page") { await js(english, title).hasPrefix("This is your own desktop") }
    }
}
