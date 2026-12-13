import Foundation
import SwiftUI

/// Trajno čuvanje konekcija, share-ova i podešavanja.
/// Sve se upisuje odmah pri izmeni (atomski upis + rezervna kopija).
final class Store: ObservableObject {
    static let shared = Store()

    @Published var connections: [Connection] = [] { didSet { saveConnections() } }
    @Published var shares: [NetworkShare] = [] { didSet { saveShares() } }
    @Published var settings = AppSettings() { didSet { saveSettings() } }

    static let supportDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("MacRDP", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    static var logsDir: URL { sub("Logs") }
    static var mountsDir: URL { sub("Mounts") }
    static var rdpDir: URL { sub("RDPFiles") }
    static var cacheDir: URL { sub("Cache") }

    private static func sub(_ name: String) -> URL {
        let d = supportDir.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    private var loading = true
    private let connURL = supportDir.appendingPathComponent("connections.json")
    private let sharesURL = supportDir.appendingPathComponent("shares.json")
    private let settingsURL = supportDir.appendingPathComponent("settings.json")

    init() {
        connections = Self.load([Connection].self, from: connURL) ?? []
        shares = Self.load([NetworkShare].self, from: sharesURL) ?? []
        settings = Self.load(AppSettings.self, from: settingsURL) ?? AppSettings()
        loading = false
    }

    /// Ponovo učitava podatke sa diska (posle popravke ili vraćanja rezervne kopije), bez upisivanja nazad.
    func reloadFromDisk() {
        loading = true
        connections = Self.load([Connection].self, from: connURL) ?? []
        shares = Self.load([NetworkShare].self, from: sharesURL) ?? []
        settings = Self.load(AppSettings.self, from: settingsURL) ?? AppSettings()
        loading = false
    }

    private static func load<T: Decodable>(_ t: T.Type, from url: URL) -> T? {
        for u in [url, url.appendingPathExtension("bak")] {
            if let d = try? Data(contentsOf: u), let v = try? JSONDecoder().decode(T.self, from: d) { return v }
        }
        return nil
    }

    private func write<T: Encodable>(_ value: T, to url: URL) {
        guard !loading else { return }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(value) else { return }
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            let bak = url.appendingPathExtension("bak")
            try? fm.removeItem(at: bak)
            try? fm.copyItem(at: url, to: bak)
        }
        try? data.write(to: url, options: .atomic)
    }

    private func saveConnections() { write(connections, to: connURL) }
    private func saveShares() { write(shares, to: sharesURL) }
    private func saveSettings() { write(settings, to: settingsURL) }

    // MARK: Connections

    func upsert(_ c: Connection) {
        if let i = connections.firstIndex(where: { $0.id == c.id }) { connections[i] = c } else { connections.append(c) }
    }

    func delete(_ c: Connection) {
        Keychain.delete(account: c.keychainAccount)
        Keychain.delete(account: c.gatewayKeychainAccount)
        connections.removeAll { $0.id == c.id }
    }

    func duplicate(_ c: Connection) -> Connection {
        var n = c
        n.id = UUID()
        n.name = c.name + " (kopija)"
        n.lastConnected = nil
        if let p = Keychain.get(account: c.keychainAccount) { Keychain.set(p, account: n.keychainAccount) }
        if let p = Keychain.get(account: c.gatewayKeychainAccount) { Keychain.set(p, account: n.gatewayKeychainAccount) }
        connections.append(n)
        return n
    }

    func markConnected(_ id: UUID) {
        if let i = connections.firstIndex(where: { $0.id == id }) { connections[i].lastConnected = Date() }
    }

    var groups: [String] {
        Array(Set(connections.map { $0.group }.filter { !$0.isEmpty })).sorted()
    }

    // MARK: Shares

    func upsert(_ s: NetworkShare) {
        if let i = shares.firstIndex(where: { $0.id == s.id }) { shares[i] = s } else { shares.append(s) }
    }

    func delete(_ s: NetworkShare) {
        Keychain.delete(account: s.keychainAccount)
        shares.removeAll { $0.id == s.id }
        for i in connections.indices { connections[i].shareIDs.removeAll { $0 == s.id } }
    }

    func share(_ id: UUID) -> NetworkShare? { shares.first { $0.id == id } }
}
