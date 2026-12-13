import AppKit
import Foundation
import UniformTypeIdentifiers

/// Upravljanje sertifikatima:
///  • zapamćeni serverski sertifikati FreeRDP-a (pregled / brisanje / ponovno preuzimanje)
///  • sinhronizacija poverenih CA sertifikata iz macOS Keychain-a (uključujući firmine/MDM CA)
///    u bundle koji FreeRDP koristi (SSL_CERT_FILE) – bitno za RD Gateway i servere sa firmenim sertifikatima.
enum Certificates {
    struct KnownHost: Identifiable, Hashable {
        var id: String { source + "|" + host + ":" + String(port) }
        let host: String
        let port: Int
        let fingerprint: String
        let subject: String
        let source: String     // putanja fajla
        let line: String?      // za known_hosts2 unos
    }

    static var freerdpConfigDirs: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var dirs = [home.appendingPathComponent(".config/freerdp")]
        if let xdg = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"] {
            dirs.insert(URL(fileURLWithPath: xdg).appendingPathComponent("freerdp"), at: 0)
        }
        dirs.append(home.appendingPathComponent("Library/Application Support/freerdp"))
        return dirs
    }

    static var caDir: URL {
        let d = Store.supportDir.appendingPathComponent("CA", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static var bundleURL: URL { Store.supportDir.appendingPathComponent("ca-bundle.pem") }

    // MARK: Known hosts

    static func knownHosts() -> [KnownHost] {
        var out: [KnownHost] = []
        let fm = FileManager.default
        for dir in freerdpConfigDirs {
            // FreeRDP 3: server/<host>_<port>.pem
            let serverDir = dir.appendingPathComponent("server")
            if let files = try? fm.contentsOfDirectory(at: serverDir, includingPropertiesForKeys: nil) {
                for f in files where f.pathExtension == "pem" {
                    let base = f.deletingPathExtension().lastPathComponent
                    var host = base, port = 3389
                    if let r = base.range(of: "_", options: .backwards), let p = Int(base[r.upperBound...]) {
                        host = String(base[..<r.lowerBound]); port = p
                    }
                    let info = certInfo(path: f.path)
                    out.append(KnownHost(host: host, port: port, fingerprint: info.fp, subject: info.subject, source: f.path, line: nil))
                }
            }
            // FreeRDP 2/3: known_hosts2 — "host port fingerprint subject issuer"
            let kh = dir.appendingPathComponent("known_hosts2")
            if let text = try? String(contentsOf: kh, encoding: .utf8) {
                for line in text.components(separatedBy: .newlines) where !line.isEmpty && !line.hasPrefix("#") {
                    let p = line.split(separator: " ")
                    guard p.count >= 3 else { continue }
                    out.append(KnownHost(host: String(p[0]), port: Int(p[1]) ?? 3389, fingerprint: String(p[2]),
                                         subject: p.count > 3 ? String(p[3]) : "", source: kh.path, line: line))
                }
            }
        }
        return out.sorted { $0.host < $1.host }
    }

    static func remove(_ k: KnownHost) {
        if let line = k.line {
            guard let text = try? String(contentsOfFile: k.source, encoding: .utf8) else { return }
            let kept = text.components(separatedBy: .newlines).filter { $0 != line }
            try? kept.joined(separator: "\n").write(toFile: k.source, atomically: true, encoding: .utf8)
        } else {
            try? FileManager.default.removeItem(atPath: k.source)
        }
    }

    static func removeAll(host: String, port: Int) {
        knownHosts().filter { $0.host.caseInsensitiveCompare(host) == .orderedSame && $0.port == port }.forEach(remove)
    }

    static func certInfo(path: String) -> (fp: String, subject: String) {
        let out = FreeRDP.runSync("/usr/bin/openssl", ["x509", "-in", path, "-noout", "-fingerprint", "-sha256", "-subject", "-enddate"])
        var fp = "", subject = ""
        for l in out.components(separatedBy: .newlines) {
            if l.lowercased().contains("fingerprint=") { fp = String(l.split(separator: "=", maxSplits: 1).last ?? "") }
            if l.hasPrefix("subject") { subject = l.replacingOccurrences(of: "subject=", with: "").trimmingCharacters(in: .whitespaces) }
            if l.hasPrefix("notAfter") { subject += "  ·  " + L("važi do") + " " + l.replacingOccurrences(of: "notAfter=", with: "") }
        }
        return (fp, subject)
    }

    /// Preuzima (i pamti) sertifikat servera: autentifikacija bez otvaranja sesije, /cert:tofu.
    static func fetchServerCertificate(for c: Connection, password: String?, completion: @escaping (String) -> Void) {
        guard let bin = FreeRDP.binaryPath() else { completion(L("FreeRDP nije instaliran.")); return }
        DispatchQueue.global().async {
            removeAll(host: c.host, port: c.port)
            var conn = c
            conn.certMode = .tofu
            conn.shareIDs = []
            conn.extraArgs = ""
            let args = FreeRDP.arguments(for: conn, password: password, gatewayPassword: nil, mountedShares: [], authOnly: true)
            let out = FreeRDP.runSync(bin, ["/args-from:stdin"], stdin: args.joined(separator: "\n") + "\n",
                                      environment: freerdpEnvironment(), timeout: 40)
            let found = knownHosts().first { $0.host.caseInsensitiveCompare(c.host) == .orderedSame && $0.port == c.port }
            DispatchQueue.main.async {
                if let f = found {
                    completion(L("Sertifikat sačuvan.") + "\n" + L("Otisak (SHA-256):") + " \(f.fingerprint)\n\(f.subject)")
                } else {
                    let tail = out.components(separatedBy: .newlines).suffix(12).joined(separator: "\n")
                    completion(L("Sertifikat nije sačuvan. Poslednji redovi loga:") + "\n\(tail)")
                }
            }
        }
    }

    // MARK: CA sync

    /// Spaja CA sertifikate iz macOS Keychain-a i ručno uvezene CA u jedan PEM bundle.
    @discardableResult
    static func syncKeychainCAs() -> (count: Int, message: String) {
        var pem = ""
        let keychains = [
            "/System/Library/Keychains/SystemRootCertificates.keychain",
            "/Library/Keychains/System.keychain",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Keychains/login.keychain-db").path,
        ]
        for kc in keychains where FileManager.default.fileExists(atPath: kc) {
            pem += FreeRDP.runSync("/usr/bin/security", ["find-certificate", "-a", "-p", kc], timeout: 30)
        }
        // Homebrew OpenSSL bundle kao baza
        for p in ["/usr/local/etc/ca-certificates/cert.pem", "/opt/homebrew/etc/ca-certificates/cert.pem"]
        where FileManager.default.fileExists(atPath: p) {
            pem += (try? String(contentsOfFile: p, encoding: .utf8)) ?? ""
            break
        }
        if let files = try? FileManager.default.contentsOfDirectory(at: caDir, includingPropertiesForKeys: nil) {
            for f in files { pem += "\n" + ((try? String(contentsOf: f, encoding: .utf8)) ?? "") }
        }
        // ukloni duplikate
        var seen = Set<String>(), blocks: [String] = []
        let re = try! NSRegularExpression(pattern: "-----BEGIN CERTIFICATE-----[\\s\\S]*?-----END CERTIFICATE-----")
        let ns = pem as NSString
        for m in re.matches(in: pem, range: NSRange(location: 0, length: ns.length)) {
            let b = ns.substring(with: m.range)
            if seen.insert(b).inserted { blocks.append(b) }
        }
        do {
            try (blocks.joined(separator: "\n") + "\n").write(to: bundleURL, atomically: true, encoding: .utf8)
            UserDefaults.standard.set(Date(), forKey: "caSyncDate")
            return (blocks.count, LF("Sinhronizovano %d CA sertifikata iz macOS Keychain-a.", blocks.count))
        } catch {
            return (0, L("Greška") + ": \(error.localizedDescription)")
        }
    }

    static func importCA() -> String? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.setAllowedExtensions(["pem", "crt", "cer", "der"])
        panel.message = L("Izaberi CA sertifikat(e) kojima FreeRDP treba da veruje")
        guard panel.runModal() == .OK else { return nil }
        var n = 0
        for url in panel.urls {
            let dest = caDir.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".pem")
            var text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            if !text.contains("BEGIN CERTIFICATE") {   // DER → PEM
                text = FreeRDP.runSync("/usr/bin/openssl", ["x509", "-inform", "der", "-in", url.path, "-outform", "pem"])
            }
            if text.contains("BEGIN CERTIFICATE") { try? text.write(to: dest, atomically: true, encoding: .utf8); n += 1 }
        }
        let r = syncKeychainCAs()
        return LF("Uvezeno %d sertifikat(a).", n) + " " + r.message
    }

    static func importedCAs() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: caDir, includingPropertiesForKeys: nil))?.sorted { $0.path < $1.path } ?? []
    }

    /// Okruženje za FreeRDP proces.
    static func freerdpEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        if FileManager.default.fileExists(atPath: bundleURL.path) { env["SSL_CERT_FILE"] = bundleURL.path }
        return env
    }
}
