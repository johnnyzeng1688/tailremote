import Foundation
import Network

/// Minimal Direct Network host: the auth rules of macos/Sources/TailRemote/Server.swift in
/// front of the repository's real `web/` viewer page.
final class MockHost: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "mock-host")
    private let web = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("web")
    private var _token: String
    private var _rateLimited = false
    private var _attempts: [String] = []
    private var _paths: [String] = []

    init(token: String) throws {
        _token = token
        listener = try NWListener(using: .tcp, on: .any)
    }

    var token: String {
        get { queue.sync { _token } }
        set { queue.sync { _token = newValue } }
    }
    var rateLimited: Bool {
        get { queue.sync { _rateLimited } }
        set { queue.sync { _rateLimited = newValue } }
    }
    /// Tokens posted to /api/auth, in order.
    var attempts: [String] { queue.sync { _attempts } }
    var paths: [String] { queue.sync { _paths } }
    var url: URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)")! }

    func start() async throws {
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            self.receive(connection, Data())
        }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            listener.stateUpdateHandler = { if case .ready = $0 { done.resume() } }
            listener.start(queue: queue)
        }
    }

    func stop() { listener.cancel() }

    private func receive(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, ended, error in
            guard let self, error == nil, let data else { connection.cancel(); return }
            let buffer = buffer + data
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let lines = String(decoding: buffer[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
                var headers: [String: String] = [:]
                for line in lines.dropFirst() {
                    let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                    if parts.count == 2 { headers[parts[0].lowercased()] = parts[1] }
                }
                let body = buffer[end.upperBound...]
                if body.count >= Int(headers["content-length"] ?? "0") ?? 0 {
                    let request = lines[0].split(separator: " ").map(String.init)
                    let reply = self.respond(request[0], request[1], headers, Data(body))
                    connection.send(content: reply, completion: .contentProcessed { _ in connection.cancel() })
                    return
                }
            }
            if ended { connection.cancel() } else { self.receive(connection, buffer) }
        }
    }

    private func respond(_ method: String, _ target: String, _ headers: [String: String], _ body: Data) -> Data {
        let path = target.components(separatedBy: "?")[0]
        _paths.append(target)
        if path == "/api/auth", method == "POST" {
            let token = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["token"] as? String ?? ""
            _attempts.append(token)
            if _rateLimited { return json(429, #"{"error":"Too many failed attempts. Try again in a minute.","authRequired":true}"#) }
            guard headers["origin"] == "http://" + (headers["host"] ?? "") else { return json(403, #"{"error":"origin"}"#) }
            guard token == _token else { return json(401, #"{"error":"Incorrect passcode.","authRequired":true}"#) }
            // Same attributes as makeDirectCookie: no Max-Age or Expires.
            return json(200, #"{"ok":true}"#, "Set-Cookie: tr_direct=\(_token); HttpOnly; SameSite=Lax; Path=/\r\n")
        }
        let authenticated = (headers["cookie"] ?? "").components(separatedBy: "; ").contains("tr_direct=" + _token)
        if path.hasPrefix("/api/") {
            guard authenticated else { return json(401, #"{"error":"Authentication required.","authRequired":true}"#) }
            // sameDevice makes the page stop with a message before it would open WebRTC.
            return json(200, #"{"name":"Mock","platform":"macos","sameDevice":true,"screenRecording":true,"codecs":[],"displays":[{"id":"1","name":"One","width":1920,"height":1080,"primary":true},{"id":"2","name":"Two","width":1280,"height":720}]}"#)
        }
        let name = path == "/" || path.hasPrefix("/display/") ? "index.html" : String(path.dropFirst())
        guard !name.contains(".."), let data = try? Data(contentsOf: web.appendingPathComponent(name)) else {
            return json(404, "{}")
        }
        let types = ["html": "text/html; charset=utf-8", "js": "text/javascript", "css": "text/css", "svg": "image/svg+xml"]
        return http(200, types[(name as NSString).pathExtension] ?? "application/octet-stream", data, "")
    }

    private func json(_ status: Int, _ body: String, _ extra: String = "") -> Data {
        http(status, "application/json", Data(body.utf8), extra)
    }

    private func http(_ status: Int, _ type: String, _ body: Data, _ extra: String) -> Data {
        Data("HTTP/1.1 \(status) X\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\(extra)\r\n".utf8) + body
    }
}
