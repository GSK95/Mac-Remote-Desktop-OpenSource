import Foundation
import Network

/// Prati mrežu (NWPathMonitor je vođen događajima — ne troši CPU dok miruje).
/// "Mobilna" mreža = macOS je označi kao skupu (iPhone/Android hotspot, USB tethering)
/// ili ograničenu (Low Data Mode).
final class NetworkWatch {
    static let shared = NetworkWatch()

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "macrdp.network")
    private let lock = NSLock()
    private var _path: NWPath?
    private var waiters: [() -> Void] = []

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            self.lock.lock()
            self._path = path
            var run: [() -> Void] = []
            if path.status == .satisfied { run = self.waiters; self.waiters = [] }
            self.lock.unlock()
            run.forEach { $0() }
        }
        monitor.start(queue: queue)
    }

    var path: NWPath? { lock.lock(); defer { lock.unlock() }; return _path }
    var isOnline: Bool { path.map { $0.status == .satisfied } ?? true }
    var isMobile: Bool { path.map { $0.isExpensive || $0.isConstrained } ?? false }

    /// Kratak opis za log.
    var summary: String {
        guard let p = path else { return "?" }
        var kind = "?"
        if p.usesInterfaceType(.wifi) { kind = "Wi-Fi" }
        else if p.usesInterfaceType(.wiredEthernet) { kind = "Ethernet" }
        else if p.usesInterfaceType(.cellular) { kind = "Cellular" }
        else if p.usesInterfaceType(.other) { kind = "Other" }
        var flags: [String] = []
        if p.isExpensive { flags.append(L("mobilna/skupa")) }
        if p.isConstrained { flags.append("Low Data Mode") }
        if p.status != .satisfied { flags.append(L("bez veze")) }
        return flags.isEmpty ? kind : kind + " (" + flags.joined(separator: ", ") + ")"
    }

    /// Poziva `block` čim mreža proradi (odmah ako već radi), najduže posle `timeout` s.
    func whenOnline(timeout: TimeInterval, _ block: @escaping () -> Void) {
        var fired = false
        let once: () -> Void = { [lock] in
            lock.lock(); let go = !fired; fired = true; lock.unlock()
            if go { block() }
        }
        lock.lock()
        let online = _path.map { $0.status == .satisfied } ?? true
        if !online { waiters.append(once) }
        lock.unlock()
        if online { once(); return }
        queue.asyncAfter(deadline: .now() + timeout, execute: once)
    }

    /// Da li za ovu konekciju treba primeniti putni (hotspot) profil.
    func travelActive(for c: Connection) -> Bool {
        switch c.travelMode {
        case .always: return true
        case .off: return false
        case .auto: return isMobile
        }
    }
}
