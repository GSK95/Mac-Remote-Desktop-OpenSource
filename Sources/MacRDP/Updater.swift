import AppKit
import CryptoKit
import Foundation

/// Opis jedne verzije na serveru (update.json).
/// Fajlovi se na Hostinger šalju preko FTP-a (scripts/publish_update.sh), a aplikacija ih čita preko HTTPS-a
/// sa istog domena. Svaki paket ima SHA-256 i Ed25519 potpis, pa ni provaljen FTP nalog ne može da podmetne verziju.
struct UpdateManifest: Codable, Equatable {
    var version: String
    var build: Int
    var url: String
    var sha256: String
    var size: Int64
    var signature: String
    var notes: String
    var minimumSystemVersion: String?
    var date: String?
    var critical: Bool?

    /// Tačno ono što je potpisano (ista formula kao u scripts/sign_update.swift).
    var signedMessage: Data { Data("MacRDP-update\n\(version)\n\(build)\n\(sha256.lowercased())".utf8) }
}

/// Upoređivanje verzija "1.2.10" > "1.2.9".
func compareVersions(_ a: String, _ b: String) -> ComparisonResult {
    let pa = a.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
    let pb = b.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
    for i in 0..<max(pa.count, pb.count) {
        let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
        if x != y { return x < y ? .orderedAscending : .orderedDescending }
    }
    return .orderedSame
}

final class Updater: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = Updater()

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(UpdateManifest)
        case downloading(UpdateManifest, Double)
        case verifying(UpdateManifest)
        case ready(UpdateManifest, URL)       // raspakovana i proverena nova .app
        case installing(UpdateManifest)
        case failed(String)
    }

    @Published var state: State = .idle
    @Published var lastCheck: Date? = UserDefaults.standard.object(forKey: Keys.lastCheck) as? Date

    enum Keys {
        static let auto = "MacRDPAutoUpdateCheck"
        static let autoDownload = "MacRDPAutoUpdateDownload"
        static let feedOverride = "MacRDPUpdateFeedOverride"
        static let skipped = "MacRDPSkippedVersion"
        static let lastCheck = "MacRDPLastUpdateCheck"
    }

    static var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    static var currentBuild: Int { Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0 }

    /// Adresa update.json: ručna (Podešavanja → Ažuriranja) ili ugrađena u Info.plist pri build-u.
    static var feedURLString: String {
        let o = (UserDefaults.standard.string(forKey: Keys.feedOverride) ?? "").trimmingCharacters(in: .whitespaces)
        if !o.isEmpty { return o }
        return FeedCodec.decode(Bundle.main.object(forInfoDictionaryKey: "MRUF") as? String ?? "")
    }
    /// Adresa servera se korisniku nikad ne prikazuje; u Info.plist nije čitljiv tekst.
    enum FeedCodec {
        private static let key: [UInt8] = [0x6D, 0x52, 0x9B, 0x71, 0x37, 0x5A, 0x63, 0x04, 0xE1, 0x54]
        static func decode(_ s: String) -> String {
            guard let d = Data(base64Encoded: s.trimmingCharacters(in: .whitespaces)) else { return "" }
            let bytes = d.enumerated().map { $0.element ^ key[$0.offset % key.count] }
            return String(decoding: bytes, as: UTF8.self)
        }
    }

    static var isConfigured: Bool { URL(string: feedURLString)?.scheme == "https" }
    static var autoCheck: Bool { UserDefaults.standard.object(forKey: Keys.auto) as? Bool ?? true }

    private var timer: Timer?
    private var downloadTask: URLSessionDownloadTask?
    private var downloadingManifest: UpdateManifest?
    private var interactive = false
    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 30
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg, delegate: self, delegateQueue: .main)
    }()

    static var updatesDir: URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacRDP/Updates", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    // MARK: Raspored

    /// Pri pokretanju: provera posle 20 s, zatim na svakih 6 sati (samo ako je uključena automatska provera).
    func startAutomaticChecks() {
        timer?.invalidate()
        guard Self.autoCheck, Self.isConfigured else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.check(interactive: false) }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            guard Self.autoCheck else { return }
            self?.check(interactive: false)
        }
        timer?.tolerance = 600
    }

    var isBusy: Bool {
        switch state {
        case .checking, .downloading, .verifying, .installing: return true
        default: return false
        }
    }

    // MARK: Provera

    /// `interactive`: korisnik je kliknuo "Proveri" — prikaži i "nema novih" i greške, ignoriši "preskoči verziju".
    /// `force`: ponovo preuzmi i instaliraj poslednju verziju i kad je ista (popravka oštećene aplikacije).
    func check(interactive: Bool, force: Bool = false) {
        guard !isBusy else { if interactive { UpdatePrompt.show() }; return }
        self.interactive = interactive
        guard Self.isConfigured, let url = URL(string: Self.feedURLString) else {
            state = .failed(L("Ažuriranja trenutno nisu dostupna."))
            if interactive { UpdatePrompt.show() }
            return
        }
        state = .checking
        if interactive { UpdatePrompt.show() }
        var req = URLRequest(url: url)
        req.setValue("MacRDP/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        session.dataTask(with: req) { [weak self] data, resp, err in
            DispatchQueue.main.async { self?.handleFeed(data: data, response: resp, error: err, force: force) }
        }.resume()
    }

    private func handleFeed(data: Data?, response: URLResponse?, error: Error?, force: Bool) {
        lastCheck = Date()
        UserDefaults.standard.set(lastCheck, forKey: Keys.lastCheck)
        if let error {
            fail(L("Server za ažuriranja trenutno nije dostupan. Proveri internet vezu i pokušaj kasnije.")); return
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            fail(L("Server za ažuriranja trenutno nije dostupan. Proveri internet vezu i pokušaj kasnije.")); return
        }
        guard let data, let m = try? JSONDecoder().decode(UpdateManifest.self, from: data) else {
            fail(L("Podaci o ažuriranju nisu ispravni.")); return
        }
        guard verifySignature(m) else {
            fail(L("Potpis na serveru nije ispravan — ažuriranje je odbijeno (moguće da je fajl podmetnut).")); return
        }
        if let min = m.minimumSystemVersion, compareVersions(Self.systemVersion, min) == .orderedAscending {
            fail(LF("Verzija %@ zahteva macOS %@ ili noviji.", m.version, min)); return
        }
        let newer = compareVersions(m.version, Self.currentVersion) == .orderedDescending
            || (compareVersions(m.version, Self.currentVersion) == .orderedSame && m.build > Self.currentBuild)
        if !newer && !force {
            state = .upToDate
            return
        }
        if !interactive && !force && UserDefaults.standard.string(forKey: Keys.skipped) == m.version && m.critical != true {
            state = .idle
            return
        }
        state = .available(m)
        if force {
            download(m)
        } else {
            UpdatePrompt.show()
        }
    }

    private func fail(_ msg: String) {
        state = .failed(msg)
        if interactive { UpdatePrompt.show() }
    }

    static var systemVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    func skip(_ m: UpdateManifest) {
        UserDefaults.standard.set(m.version, forKey: Keys.skipped)
        state = .idle
    }

    func later() {
        if case .available = state { state = .idle }
        if case .failed = state { state = .idle }
        if case .upToDate = state { state = .idle }
    }

    // MARK: Potpis

    func verifySignature(_ m: UpdateManifest) -> Bool {
        guard let keyData = Data(base64Encoded: UpdateKey.publicKeyBase64),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              let sig = Data(base64Encoded: m.signature) else { return false }
        return key.isValidSignature(sig, for: m.signedMessage)
    }

    // MARK: Preuzimanje

    func download(_ m: UpdateManifest) {
        guard let url = URL(string: m.url), url.scheme == "https" else {
            fail(L("Podaci o ažuriranju nisu ispravni.")); return
        }
        interactive = true
        downloadingManifest = m
        state = .downloading(m, 0)
        UpdatePrompt.show()
        downloadTask?.cancel()
        downloadTask = session.downloadTask(with: url)
        downloadTask?.resume()
    }

    func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        state = .idle
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let m = downloadingManifest else { return }
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : m.size
        state = .downloading(m, total > 0 ? Double(totalBytesWritten) / Double(total) : 0)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let m = downloadingManifest else { return }
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
            fail(L("Preuzimanje nije uspelo. Proveri internet vezu i pokušaj ponovo.")); return
        }
        // Fajl mora da se premesti pre izlaska iz ove metode.
        let zip = Self.updatesDir.appendingPathComponent("MacRDP-\(m.version).zip")
        try? FileManager.default.removeItem(at: zip)
        do { try FileManager.default.moveItem(at: location, to: zip) } catch {
            fail(error.localizedDescription); return
        }
        state = .verifying(m)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Self.verifyAndUnpack(zip: zip, manifest: m)
            DispatchQueue.main.async {
                switch result {
                case .success(let app): self.state = .ready(m, app)
                case .failure(let e): self.fail(e.message)
                }
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, (error as NSError).code != NSURLErrorCancelled else { return }
        if task is URLSessionDownloadTask { fail(L("Preuzimanje nije uspelo. Proveri internet vezu i pokušaj ponovo.")) }
    }

    struct UpdateError: Error { let message: String }

    /// SHA-256 → raspakivanje → provera identiteta, verzije i potpisa koda nove aplikacije.
    static func verifyAndUnpack(zip: URL, manifest m: UpdateManifest) -> Result<URL, UpdateError> {
        guard let digest = sha256(of: zip) else { return .failure(.init(message: L("Ne mogu da pročitam preuzeti fajl."))) }
        guard digest == m.sha256.lowercased() else {
            try? FileManager.default.removeItem(at: zip)
            return .failure(.init(message: L("SHA-256 preuzetog paketa se ne poklapa — fajl je oštećen ili izmenjen.")))
        }
        let dest = updatesDir.appendingPathComponent("unpacked-\(m.version)", isDirectory: true)
        try? FileManager.default.removeItem(at: dest)
        try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let out = FreeRDP.runSync("/usr/bin/ditto", ["-x", "-k", zip.path, dest.path], timeout: 300)
        let app = dest.appendingPathComponent("MacRDP.app")
        guard FileManager.default.fileExists(atPath: app.path) else {
            return .failure(.init(message: L("Paket ne sadrži MacRDP.app.") + " " + out))
        }
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier ?? "com.macrdp.app",
              info["CFBundleShortVersionString"] as? String == m.version else {
            return .failure(.init(message: L("Nova aplikacija nema očekivani identitet ili verziju.")))
        }
        let (ok, log) = Integrity.codesignVerify(app.path)
        guard ok else { return .failure(.init(message: L("Potpis koda nove aplikacije nije ispravan.") + "\n" + log)) }
        _ = FreeRDP.runSync("/usr/bin/xattr", ["-dr", "com.apple.quarantine", app.path], timeout: 30)
        return .success(app)
    }

    static func sha256(of url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        while true {
            let chunk = h.readData(ofLength: 1 << 20)
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Instalacija

    /// Zamenjuje aplikaciju novom verzijom i ponovo je pokreće. Stara verzija se čuva u Caches/MacRDP/Updates
    /// (vraća se automatski ako zamena ne uspe).
    func installAndRelaunch() {
        guard case .ready(let m, let newApp) = state else { return }
        let active = SessionManager.shared.active
        if !active.isEmpty {
            let a = NSAlert()
            a.messageText = LF("Aktivno je %d sesija", active.count)
            a.informativeText = L("Instalacija ažuriranja prekida sve sesije. Nastaviti?")
            a.addButton(withTitle: L("Prekini sesije i instaliraj"))
            a.addButton(withTitle: L("Otkaži"))
            guard a.runModal() == .alertFirstButtonReturn else { return }
            SessionManager.shared.disconnectAll()
        }
        let target = Bundle.main.bundleURL
        guard target.pathExtension == "app" else {
            fail(L("Aplikacija nije pokrenuta iz .app paketa (razvojna verzija) — instaliraj ručno.")); return
        }
        state = .installing(m)
        let backup = Self.updatesDir.appendingPathComponent("MacRDP-\(Self.currentVersion)-backup.app")
        let script = Self.swapScript(pid: ProcessInfo.processInfo.processIdentifier,
                                     newApp: newApp.path, target: target.path, backup: backup.path,
                                     log: Store.logsDir.appendingPathComponent("update.log").path)
        let parentWritable = FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path)
            && FileManager.default.isWritableFile(atPath: target.path)
        let scriptURL = Self.updatesDir.appendingPathComponent("install.sh")
        do {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
        } catch { fail(error.localizedDescription); return }

        let p = Process()
        if parentWritable {
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = [scriptURL.path]
        } else {
            // /Applications bez prava upisa: macOS traži lozinku administratora (sistemski dijalog).
            let esc = scriptURL.path.replacingOccurrences(of: "'", with: "'\\''")
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", "do shell script \"/bin/sh '\(esc)' >/dev/null 2>&1 &\" with administrator privileges"]
        }
        do { try p.run() } catch { fail(error.localizedDescription); return }
        if !parentWritable {
            p.waitUntilExit()
            if p.terminationStatus != 0 { fail(L("Instalacija je otkazana (nije data lozinka administratora).")); return }
        }
        ShareMounter.shared.unmountAll()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
    }

    /// Shell skripta: čeka da se MacRDP zatvori, menja .app atomski (mv), vraća staru ako nešto pođe naopako.
    static func swapScript(pid: Int32, newApp: String, target: String, backup: String, log: String) -> String {
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        return """
        #!/bin/sh
        exec >>\(q(log)) 2>&1
        echo "=== MacRDP update $(date)"
        i=0; while kill -0 \(pid) 2>/dev/null && [ $i -lt 120 ]; do sleep 0.5; i=$((i+1)); done
        rm -rf \(q(backup))
        if ! mv \(q(target)) \(q(backup)); then echo "Ne mogu da sklonim staru verziju"; /usr/bin/open \(q(target)); exit 1; fi
        if mv \(q(newApp)) \(q(target)); then
          /usr/bin/xattr -dr com.apple.quarantine \(q(target)) 2>/dev/null
          echo "Instalirano"
        else
          echo "Zamena nije uspela — vraćam staru verziju"; mv \(q(backup)) \(q(target))
        fi
        /usr/bin/open \(q(target))
        """
    }

    /// Prethodna verzija sačuvana pri poslednjem ažuriranju (za vraćanje unazad).
    static var previousBackup: URL? {
        let items = (try? FileManager.default.contentsOfDirectory(at: updatesDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return items.filter { $0.lastPathComponent.hasSuffix("-backup.app") }
            .sorted { ($0.path) > ($1.path) }.first
    }

    func clearCache() {
        try? FileManager.default.removeItem(at: Self.updatesDir)
        _ = Self.updatesDir
    }
}
