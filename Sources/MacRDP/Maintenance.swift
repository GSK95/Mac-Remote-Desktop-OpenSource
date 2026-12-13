import AppKit
import Foundation
import Security
import ServiceManagement

/// Ponovno pokretanje aplikacije (posle promene jezika, reseta, vraćanja kopije…).
enum Relauncher {
    static func relaunch() {
        let path = Bundle.main.bundlePath
        guard path.hasSuffix(".app") else { NSApp.terminate(nil); return }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1; /usr/bin/open -n \"$0\"", path]
        try? task.run()
        NSApp.terminate(nil)
    }
}

// MARK: - Provera integriteta

enum Integrity {
    enum Status: Equatable { case ok, warning, error }

    enum Fix: Equatable {
        case restoreBackup(file: String)       // vrati JSON iz .bak
        case resetFile(file: String)           // oštećen i bez kopije: skloni ga (sačuva se kao .corrupt)
        case reinstallApp                      // preuzmi i ponovo instaliraj aplikaciju sa servera
        case installFreeRDP
        case fixPermissions
        case clearCaches
    }

    struct Check: Identifiable, Equatable {
        let id = UUID()
        let name: String
        let status: Status
        let detail: String
        var fix: Fix? = nil
        var fixTitle: String {
            switch fix {
            case .restoreBackup: return L("Vrati iz rezervne kopije")
            case .resetFile: return L("Skloni oštećen fajl")
            case .reinstallApp: return L("Ponovo instaliraj sa servera")
            case .installFreeRDP: return L("Instaliraj FreeRDP")
            case .fixPermissions: return L("Popravi dozvole")
            case .clearCaches: return L("Očisti keš")
            case nil: return ""
            }
        }
        static func == (a: Check, b: Check) -> Bool { a.id == b.id }
    }

    static let dataFiles = ["connections.json", "settings.json", "shares.json"]

    static func codesignVerify(_ path: String) -> (Bool, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        p.arguments = ["--verify", "--deep", "--strict", path]
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        do { try p.run() } catch { return (false, error.localizedDescription) }
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return (p.terminationStatus == 0, out.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func decodes(_ url: URL) -> Bool? {
        guard let d = try? Data(contentsOf: url) else { return nil }   // nil = ne postoji
        switch url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: ".json", with: "") {
        case "connections": return (try? JSONDecoder().decode([Connection].self, from: d)) != nil
        case "shares": return (try? JSONDecoder().decode([NetworkShare].self, from: d)) != nil
        case "settings": return (try? JSONDecoder().decode(AppSettings.self, from: d)) != nil
        default: return (try? JSONSerialization.jsonObject(with: d)) != nil
        }
    }

    /// `quick`: samo brze provere (pri pokretanju) — bez codesign-a i pokretanja FreeRDP-a.
    static func run(quick: Bool = false) -> [Check] {
        var out: [Check] = []
        let fm = FileManager.default
        let bundle = Bundle.main.bundleURL

        // 1. Potpis i celovitost aplikacije
        if !quick {
            if bundle.pathExtension == "app" {
                let (ok, log) = codesignVerify(bundle.path)
                out.append(Check(name: L("Potpis aplikacije"), status: ok ? .ok : .error,
                                 detail: ok ? L("Svi fajlovi aplikacije su netaknuti.") : L("Fajlovi aplikacije su izmenjeni ili oštećeni.") + "\n" + log,
                                 fix: ok ? nil : (Updater.isConfigured ? .reinstallApp : nil)))
            } else {
                out.append(Check(name: L("Potpis aplikacije"), status: .warning, detail: L("Razvojna verzija (nije .app paket) — provera preskočena.")))
            }
        }

        // 2. Resursi u paketu
        if bundle.pathExtension == "app" {
            let res = bundle.appendingPathComponent("Contents/Resources")
            let need = ["AppIcon.icns", "en.lproj/Localizable.strings", "sr.lproj/Localizable.strings"]
            let missing = need.filter { !fm.fileExists(atPath: res.appendingPathComponent($0).path) }
            out.append(Check(name: L("Resursi aplikacije"), status: missing.isEmpty ? .ok : .error,
                             detail: missing.isEmpty ? L("Prevodi i ikonice su na mestu.") : LF("Nedostaje: %@", missing.joined(separator: ", ")),
                             fix: missing.isEmpty ? nil : (Updater.isConfigured ? .reinstallApp : nil)))
        }

        // 3. Podaci (konekcije, podešavanja, share-ovi)
        for name in dataFiles {
            let url = Store.supportDir.appendingPathComponent(name)
            let bak = url.appendingPathExtension("bak")
            switch decodes(url) {
            case nil:
                out.append(Check(name: name, status: .ok, detail: L("Još ne postoji (biće napravljen po potrebi).")))
            case true?:
                out.append(Check(name: name, status: .ok, detail: L("Ispravan.")))
            case false?:
                if decodes(bak) == true {
                    out.append(Check(name: name, status: .error, detail: L("Oštećen, ali postoji ispravna rezervna kopija (.bak)."),
                                     fix: .restoreBackup(file: name)))
                } else {
                    out.append(Check(name: name, status: .error, detail: L("Oštećen i bez ispravne rezervne kopije."),
                                     fix: .resetFile(file: name)))
                }
            }
        }

        // 4. Dozvole nad folderom podataka
        let writable = fm.isWritableFile(atPath: Store.supportDir.path)
        out.append(Check(name: L("Folder podataka"), status: writable ? .ok : .error,
                         detail: writable ? Store.supportDir.path : LF("Nema prava upisa: %@", Store.supportDir.path),
                         fix: writable ? nil : .fixPermissions))

        // 5. RDP motor
        if !quick {
            if let bin = FreeRDP.binaryPath() {
                let v = FreeRDP.runSync(bin, ["/version"], timeout: 10)
                let ok = v.lowercased().contains("version")
                out.append(Check(name: "FreeRDP", status: ok ? .ok : .error,
                                 detail: ok ? bin + "\n" + (v.components(separatedBy: "\n").first ?? "") : LF("Ne pokreće se: %@", bin) + "\n" + v.prefix(300),
                                 fix: ok ? nil : .installFreeRDP))
            } else {
                out.append(Check(name: "FreeRDP", status: .warning, detail: L("Nije pronađen — FreeRDP konekcije neće raditi."), fix: .installFreeRDP))
            }
        }

        // 6. Keš ažuriranja (veliki ostaci)
        let cacheSize = directorySize(Updater.updatesDir)
        if cacheSize > 300 * 1024 * 1024 {
            out.append(Check(name: L("Keš ažuriranja"), status: .warning,
                             detail: ByteCountFormatter.string(fromByteCount: cacheSize, countStyle: .file), fix: .clearCaches))
        }
        return out
    }

    static func directorySize(_ url: URL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let f as URL in e { total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return total
    }

    /// Primena popravke; vraća poruku za prikaz.
    static func apply(_ fix: Fix) -> String {
        let fm = FileManager.default
        switch fix {
        case .restoreBackup(let file):
            let url = Store.supportDir.appendingPathComponent(file)
            try? fm.removeItem(at: url.appendingPathExtension("corrupt"))
            try? fm.moveItem(at: url, to: url.appendingPathExtension("corrupt"))
            do {
                try fm.copyItem(at: url.appendingPathExtension("bak"), to: url)
                Store.shared.reloadFromDisk()
                return LF("%@ je vraćen iz rezervne kopije.", file)
            } catch { return error.localizedDescription }
        case .resetFile(let file):
            let url = Store.supportDir.appendingPathComponent(file)
            try? fm.removeItem(at: url.appendingPathExtension("corrupt"))
            try? fm.moveItem(at: url, to: url.appendingPathExtension("corrupt"))
            Store.shared.reloadFromDisk()
            return LF("Oštećen fajl je sačuvan kao %@.corrupt i počinje se iz početka.", file)
        case .reinstallApp:
            Updater.shared.check(interactive: true, force: true)
            return L("Preuzimam ispravnu verziju sa servera…")
        case .installFreeRDP:
            Installer.shared.start("freerdp")
            return L("Pokrenuta je instalacija FreeRDP-a (Podešavanja → Alati).")
        case .fixPermissions:
            let out = FreeRDP.runSync("/bin/chmod", ["-R", "u+rwX", Store.supportDir.path], timeout: 30)
            return out.isEmpty ? L("Dozvole su popravljene.") : out
        case .clearCaches:
            Updater.shared.clearCache()
            return L("Keš je očišćen.")
        }
    }
}

// MARK: - Rezervne kopije i fabrička podešavanja

enum FactoryReset {
    struct Options {
        var settings = true          // podešavanja, tema, jezik, traka menija
        var connections = true       // konekcije + lozinke u Keychain-u
        var shares = true            // mrežni diskovi + njihove lozinke
        var certificates = false     // uvezeni CA i zapamćeni serverski sertifikati (FreeRDP)
        var logsAndCache = true
        var tools = false            // FreeRDP/rclone instalirani u ~/.local/macrdp
    }

    static var backupsDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("MacRDP Backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// Kopija podataka (bez lozinki — one ostaju u Keychain-u) i podešavanja iz UserDefaults.
    @discardableResult
    static func makeBackup(reason: String) -> URL? {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let dest = backupsDir.appendingPathComponent("\(fmt.string(from: Date()))_\(reason)", isDirectory: true)
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dest, withIntermediateDirectories: true)
            for name in Integrity.dataFiles + ["CA"] {
                let src = Store.supportDir.appendingPathComponent(name)
                if fm.fileExists(atPath: src.path) { try fm.copyItem(at: src, to: dest.appendingPathComponent(name)) }
            }
            if let id = Bundle.main.bundleIdentifier, let defaults = UserDefaults.standard.persistentDomain(forName: id) {
                let clean = defaults.filter { PropertyListSerialization.propertyList($0.value, isValidFor: .binary) }
                (clean as NSDictionary).write(to: dest.appendingPathComponent("defaults.plist"), atomically: true)
            }
            return dest
        } catch { return nil }
    }

    static func backups() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: backupsDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.hasDirectoryPath }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Vraća podatke iz kopije i ponovo pokreće aplikaciju.
    static func restore(_ backup: URL) {
        makeBackup(reason: "pre-vracanja")
        let fm = FileManager.default
        for name in Integrity.dataFiles + ["CA"] {
            let src = backup.appendingPathComponent(name)
            guard fm.fileExists(atPath: src.path) else { continue }
            let dst = Store.supportDir.appendingPathComponent(name)
            try? fm.removeItem(at: dst)
            try? fm.copyItem(at: src, to: dst)
        }
        if let id = Bundle.main.bundleIdentifier,
           let d = NSDictionary(contentsOf: backup.appendingPathComponent("defaults.plist")) as? [String: Any] {
            UserDefaults.standard.setPersistentDomain(d, forName: id)
            UserDefaults.standard.synchronize()
        }
        Relauncher.relaunch()
    }

    /// Briše sve stavke Keychain-a koje je napravio MacRDP (servis com.macrdp.credentials), opciono samo za date naloge.
    static func deleteKeychainItems(accounts: [String]? = nil) {
        if let accounts {
            accounts.forEach { Keychain.delete(account: $0) }
            return
        }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: Keychain.service]
        for _ in 0..<1000 where SecItemDelete(q as CFDictionary) == errSecSuccess {}
    }

    /// Vraća MacRDP na fabrička podešavanja (prvo pravi rezervnu kopiju), pa ga ponovo pokreće.
    static func perform(_ o: Options) {
        makeBackup(reason: "pre-reseta")
        SessionManager.shared.disconnectAll()
        ShareMounter.shared.unmountAll()
        let fm = FileManager.default
        let store = Store.shared
        let sup = Store.supportDir

        if o.connections && o.shares {
            deleteKeychainItems()
        } else if o.connections {
            deleteKeychainItems(accounts: store.connections.flatMap { [$0.keychainAccount, $0.gatewayKeychainAccount] })
        } else if o.shares {
            deleteKeychainItems(accounts: store.shares.map { $0.keychainAccount })
        }
        func rm(_ names: [String]) {
            for n in names {
                let u = sup.appendingPathComponent(n)
                try? fm.removeItem(at: u)
                try? fm.removeItem(at: u.appendingPathExtension("bak"))
            }
        }
        if o.connections { rm(["connections.json", "RDPFiles"]) }
        if o.shares { rm(["shares.json", "Mounts"]) }
        if o.settings {
            rm(["settings.json"])
            if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
            UserDefaults.standard.synchronize()
            if #available(macOS 13.0, *) { try? SMAppService.mainApp.unregister() }
        }
        if o.certificates {
            rm(["CA", "ca-bundle.pem"])
            try? fm.removeItem(at: Certificates.bundleURL)
            let fr = fm.homeDirectoryForCurrentUser.appendingPathComponent(".config/freerdp")
            try? fm.removeItem(at: fr.appendingPathComponent("server"))
            try? fm.removeItem(at: fr.appendingPathComponent("known_hosts2"))
        }
        if o.logsAndCache {
            rm(["Logs", "Cache"])
            try? fm.removeItem(at: Updater.updatesDir)
            try? fm.removeItem(at: fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("MacRDP"))
        }
        if o.tools {
            try? fm.removeItem(at: URL(fileURLWithPath: FreeRDP.localPrefix))
        }
        Relauncher.relaunch()
    }
}
