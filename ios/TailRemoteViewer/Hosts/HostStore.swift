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

    /// The access token in a host link: /T/<token>, /t/<token> or ?token=<token>.
    static func token(in url: URL) -> String? {
        let parts = url.path.split(separator: "/", omittingEmptySubsequences: true)
        if parts.count == 2, parts[0].lowercased() == "t" { return String(parts[1]) }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        return items?.first { $0.name == "token" }?.value.flatMap { $0.isEmpty ? nil : $0 }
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
    private let installedKey = "tailremote.installed"
    private let limit = 12
    private let defaults: UserDefaults
    let tokens: TokenStoring

    init(defaults: UserDefaults = .standard, tokens: TokenStoring = KeychainTokenStore()) {
        self.defaults = defaults
        self.tokens = tokens
        // The Keychain outlives the app. After a reinstall, drop tokens for hosts that are
        // no longer listed, so there is nothing stored that can't be removed in the app.
        if !defaults.bool(forKey: installedKey) {
            tokens.removeAll()
            defaults.set(true, forKey: installedKey)
        }
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode([HostEntry].self, from: data) {
            hosts = saved.sorted { $0.lastUsed > $1.lastUsed }
        }
    }

    /// Records a connection. Only the origin goes into UserDefaults. An access token in the
    /// URL is kept in the Keychain by TokenSession once the host has accepted it.
    func remember(_ url: URL) {
        guard let origin = HostEntry.origin(of: url) else { return }
        let address = origin.absoluteString
        if let index = hosts.firstIndex(where: { $0.url == address }) {
            hosts[index].lastUsed = Date()
        } else {
            hosts.append(HostEntry(url: address, name: origin.host ?? address))
        }
        hosts.sort { $0.lastUsed > $1.lastUsed }
        while hosts.count > limit { tokens.remove(for: hosts.removeLast().url) }
        save()
    }

    func rename(_ entry: HostEntry, to name: String) {
        guard let index = hosts.firstIndex(where: { $0.id == entry.id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        hosts[index].name = trimmed.isEmpty ? (URL(string: entry.url)?.host ?? entry.url) : trimmed
        save()
    }

    func remove(_ entry: HostEntry) {
        hosts.removeAll { $0.id == entry.id }
        tokens.remove(for: entry.url)
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(hosts) {
            defaults.set(data, forKey: key)
        }
    }
}
