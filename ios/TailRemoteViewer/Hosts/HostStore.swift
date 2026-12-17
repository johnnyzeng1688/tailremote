import Foundation

struct HostEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    /// Base address without any pairing token, e.g. https://mac.tailnet.ts.net:7443
    var url: String
    var name: String
    var lastUsed = Date()

    /// Parses what the user typed or scanned. Adds a scheme when missing: `https` for
    /// Tailscale names (*.ts.net), `http` otherwise (Direct Network LAN listener).
    static func parse(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") {
            let hostPart = text.split(separator: "/").first.map(String.init) ?? text
            let bare = hostPart.split(separator: ":").first.map { String($0).lowercased() } ?? ""
            text = (bare.hasSuffix(".ts.net") ? "https://" : "http://") + text
        }
        guard var components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else { return nil }
        // Host QR codes use an upper-case scheme ("HTTP://…/T/<token>") to fit QR alphanumeric mode.
        components.scheme = scheme
        components.host = host.lowercased()
        return components.url
    }

    /// scheme://host[:port] of a URL, dropping paths like /T/<token> and ?token=.
    static func origin(of url: URL) -> URL? {
        var components = URLComponents()
        components.scheme = url.scheme
        components.host = url.host
        components.port = url.port
        return components.url
    }
}

@MainActor
final class HostStore: ObservableObject {
    @Published private(set) var hosts: [HostEntry] = []

    private let key = "tailremote.recentHosts"
    private let limit = 12

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode([HostEntry].self, from: data) {
            hosts = saved.sorted { $0.lastUsed > $1.lastUsed }
        }
    }

    /// Records a connection. Only the origin is saved; the pairing token (if the URL
    /// had one) is exchanged by the host for a cookie on first load and never stored.
    func remember(_ url: URL) {
        guard let origin = HostEntry.origin(of: url) else { return }
        let address = origin.absoluteString
        if let index = hosts.firstIndex(where: { $0.url == address }) {
            hosts[index].lastUsed = Date()
        } else {
            hosts.append(HostEntry(url: address, name: origin.host ?? address))
        }
        hosts.sort { $0.lastUsed > $1.lastUsed }
        if hosts.count > limit { hosts.removeLast(hosts.count - limit) }
        save()
    }

    func rename(_ entry: HostEntry, to name: String) {
        guard let index = hosts.firstIndex(where: { $0.id == entry.id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        hosts[index].name = trimmed.isEmpty ? (URL(string: entry.url)?.host ?? entry.url) : trimmed
        save()
    }

    func remove(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) where hosts.indices.contains(index) {
            hosts.remove(at: index)
        }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(hosts) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
