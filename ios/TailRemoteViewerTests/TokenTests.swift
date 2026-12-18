import XCTest
@testable import TailRemoteViewer

final class MemoryTokenStore: TokenStoring {
    var items: [String: String] = [:]
    var writable = true
    func token(for origin: String) -> String? { items[origin] }
    func set(_ token: String, for origin: String) -> Bool {
        if writable { items[origin] = token }
        return writable
    }
    func remove(for origin: String) { items[origin] = nil }
    func removeAll() { items = [:] }
}

@MainActor
final class TokenSessionTests: XCTestCase {
    private let origin = "http://192.168.1.20:7444"
    private let store = MemoryTokenStore()
    private var notices: [TokenSession.Notice] = []

    private func session(scanned: String? = nil) -> TokenSession {
        let session = TokenSession(origin: origin, scanned: scanned, store: store)
        session.onNotice = { [weak self] in self?.notices.append($0) }
        return session
    }

    func testScannedTokenIsSavedOnlyOnceAccepted() {
        let first = session(scanned: "AAA111")
        XCTAssertEqual(first.nextCandidate(), "AAA111")
        XCTAssertNil(store.items[origin])
        XCTAssertNil(first.finished("AAA111", status: 200))
        XCTAssertEqual(store.items[origin], "AAA111")
        XCTAssertEqual(session().nextCandidate(), "AAA111")
        XCTAssertEqual(notices, [])
    }

    func testRotatedTokenIsDeletedAndNeverOfferedAgain() {
        store.items[origin] = "OLD111"
        let current = session()
        XCTAssertNil(current.finished("OLD111", status: 401))
        XCTAssertNil(current.nextCandidate())
        XCTAssertNil(store.items[origin])
        XCTAssertNil(session().nextCandidate())
        XCTAssertEqual(notices, [.rejected])
    }

    func testOldQRCodeFallsBackToWorkingSavedToken() {
        store.items[origin] = "GOOD11"
        let current = session(scanned: "OLD111")
        XCTAssertEqual(current.finished("OLD111", status: 401), "GOOD11")
        XCTAssertNil(current.finished("GOOD11", status: 200))
        XCTAssertEqual(store.items[origin], "GOOD11")
        XCTAssertEqual(notices, [])
    }

    func testRateLimitAndNetworkFailureKeepTheToken() {
        store.items[origin] = "AAA111"
        let current = session()
        XCTAssertNil(current.finished("AAA111", status: 429))
        XCTAssertNil(current.finished("AAA111", status: 0))
        XCTAssertEqual(current.nextCandidate(), "AAA111")
        XCTAssertEqual(notices, [.rateLimited])
    }

    func testTypedTokenReplacesSavedOneAndFailureToSaveIsReported() {
        store.items[origin] = "OLD111"
        let current = session()
        current.accepted("NEW222")
        XCTAssertEqual(store.items[origin], "NEW222")
        store.writable = false
        current.accepted("NEW333")
        XCTAssertEqual(notices, [.notSaved])
    }
}

@MainActor
final class HostStoreTests: XCTestCase {
    private let suite = "host-store-tests"
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private let tokens = MemoryTokenStore()

    override func setUp() async throws { defaults.removePersistentDomain(forName: suite) }

    func testTokenInLinks() {
        for link in ["HTTP://192.168.1.20:7444/T/ABC123", "http://h:1/t/ABC123", "http://h:1/?token=ABC123"] {
            XCTAssertEqual(HostEntry.token(in: HostEntry.parse(link)!), "ABC123", link)
        }
        for link in ["http://h:1", "http://h:1/display/2", "http://h:1/?token=", "http://h:1/T/"] {
            XCTAssertNil(HostEntry.token(in: HostEntry.parse(link)!), link)
        }
    }

    func testTokenNeverReachesUserDefaultsAndIsDeletedWithTheHost() throws {
        let store = HostStore(defaults: defaults, tokens: tokens)
        store.remember(HostEntry.parse("HTTP://192.168.1.20:7444/T/SECRET")!)
        let host = try XCTUnwrap(store.hosts.first)
        XCTAssertEqual(host.url, "http://192.168.1.20:7444")
        let saved = try XCTUnwrap(defaults.data(forKey: "tailremote.recentHosts"))
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("SECRET"))
        tokens.items = [host.url: "SECRET", "http://other:1": "KEEP"]
        store.remove(host)
        XCTAssertEqual(tokens.items, ["http://other:1": "KEEP"])
    }

    func testHostsPushedOffTheListLoseTheirToken() {
        let store = HostStore(defaults: defaults, tokens: tokens)
        store.remember(URL(string: "http://first:1")!)
        tokens.items["http://first:1"] = "X"
        for index in 1...12 { store.remember(URL(string: "http://h\(index):1")!) }
        XCTAssertEqual(store.hosts.count, 12)
        XCTAssertNil(tokens.items["http://first:1"])
    }

    func testReinstallClearsTokensButUpdateAndRelaunchKeepThem() {
        tokens.items["http://a:1"] = "X"
        _ = HostStore(defaults: defaults, tokens: tokens)
        XCTAssertEqual(tokens.items, [:])
        tokens.items["http://a:1"] = "Y"
        _ = HostStore(defaults: defaults, tokens: tokens)
        XCTAssertEqual(tokens.items["http://a:1"], "Y")
    }
}

final class KeychainTests: XCTestCase {
    private let store = KeychainTokenStore(service: "tailremote.viewer.tests")

    override func setUp() { store.removeAll() }
    override func tearDown() { store.removeAll() }

    func testSaveReplaceAndDeletePerHost() {
        XCTAssertNil(store.token(for: "http://a:1"))
        XCTAssertTrue(store.set("ONE", for: "http://a:1"))
        XCTAssertTrue(store.set("TWO", for: "http://a:1"))
        XCTAssertTrue(store.set("B", for: "http://b:1"))
        XCTAssertEqual(KeychainTokenStore(service: "tailremote.viewer.tests").token(for: "http://a:1"), "TWO")
        store.remove(for: "http://a:1")
        XCTAssertNil(store.token(for: "http://a:1"))
        XCTAssertEqual(store.token(for: "http://b:1"), "B")
    }
}

final class LanguageTests: XCTestCase {
    func testChineseByDefaultAndChoiceIsKept() async {
        let defaults = UserDefaults(suiteName: "language-tests")!
        defaults.removePersistentDomain(forName: "language-tests")
        XCTAssertEqual(AppLanguage.saved(in: defaults), .simplifiedChinese)
        await MainActor.run { LanguageSettings(defaults: defaults).language = .english }
        XCTAssertEqual(AppLanguage.saved(in: defaults), .english)
    }

    func testBothLanguagesLoadFromTheBundle() {
        XCTAssertEqual(AppLanguage.simplifiedChinese.string("hosts.connect"), "连接")
        XCTAssertEqual(AppLanguage.english.string("hosts.connect"), "Connect")
    }
}
