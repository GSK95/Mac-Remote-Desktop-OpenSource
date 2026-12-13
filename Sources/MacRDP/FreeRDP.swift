import AppKit
import Foundation

/// Pronalaženje FreeRDP klijenta i sastavljanje argumenata komandne linije.
enum FreeRDP {
    static let localPrefix = NSHomeDirectory() + "/.local/macrdp"
    /// FreeRDP ugrađen u MacRDP.app (universal, radi na Intel i Apple Silicon bez instalacije).
    static let bundledPath = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/sdl-freerdp").path
    static var isBundled: Bool { FileManager.default.isExecutableFile(atPath: bundledPath) }
    static let candidates = [
        bundledPath,
        localPrefix + "/bin/sdl-freerdp", localPrefix + "/bin/sdl-freerdp3",
        "/opt/homebrew/bin/sdl-freerdp3", "/opt/homebrew/bin/sdl-freerdp",
        "/usr/local/bin/sdl-freerdp3", "/usr/local/bin/sdl-freerdp",
        "/Applications/FreeRDP.app/Contents/MacOS/sdl-freerdp",
    ]

    /// Da li instalirani FreeRDP poznaje opciju (npr. "usb"); help se čita jednom i kešira.
    private static var helpCache: String?
    static func supports(_ option: String) -> Bool {
        if helpCache == nil, let bin = binaryPath() { helpCache = runSync(bin, ["/help"]) }
        guard let h = helpCache else { return false }
        return h.range(of: #"[/+\]]\#(option)\b"#, options: .regularExpression) != nil
    }

    static func binaryPath(refresh: Bool = false) -> String? {
        let custom = Store.shared.settings.freerdpPath
        if !custom.isEmpty, FileManager.default.isExecutableFile(atPath: custom) { return custom }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func brewPath() -> String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func resetVersionCache() { cachedVersion = nil }
    private static var cachedVersion: String?
    /// Verzija FreeRDP-a (keširano).
    static var version: String {
        if let v = cachedVersion { return v }
        let v = computeVersion()
        cachedVersion = v
        return v
    }
    private static func computeVersion() -> String {
        guard let bin = binaryPath() else { return L("nije instaliran") }
        let out = runSync(bin, ["/version"])
        return out.components(separatedBy: "\n").first { $0.lowercased().contains("version") }?
            .trimmingCharacters(in: .whitespaces) ?? out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    struct Monitor: Identifiable, Hashable {
        let id: Int
        let width: Int
        let height: Int
        let x: Int
        let y: Int
        let primary: Bool
        var label: String { "Monitor \(id)\(primary ? " " + L("(glavni)") : "") — \(width)×\(height) @ \(x),\(y)" }
    }

    /// Monitori onako kako ih FreeRDP numeriše (ti brojevi idu u /monitors:).
    static func monitors() -> [Monitor] {
        if let bin = binaryPath() {
            let out = runSync(bin, ["/list:monitor"])
            var result: [Monitor] = []
            let re = try! NSRegularExpression(pattern: #"(\*)?\s*\[(\d+)\]\s*(?:\[[^\]]*\]\s*)?\[?(\d+)x(\d+)\]?\s*\+?(-?\d+)?\+?(-?\d+)?"#)
            for line in out.components(separatedBy: "\n") {
                let ns = line as NSString
                guard let m = re.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
                func g(_ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i)) }
                result.append(Monitor(id: Int(g(2)!)!, width: Int(g(3)!)!, height: Int(g(4)!)!,
                                      x: Int(g(5) ?? "0") ?? 0, y: Int(g(6) ?? "0") ?? 0, primary: g(1) != nil))
            }
            if !result.isEmpty { return result }
        }
        // Rezervna varijanta: macOS ekrani
        return NSScreen.screens.enumerated().map { i, s in
            let scale = s.backingScaleFactor
            return Monitor(id: i, width: Int(s.frame.width * scale), height: Int(s.frame.height * scale),
                           x: Int(s.frame.minX), y: Int(s.frame.minY), primary: i == 0)
        }
    }

    @discardableResult
    static func runSync(_ path: String, _ args: [String], stdin: String? = nil,
                        environment: [String: String]? = nil, timeout: TimeInterval = 20) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        if let e = environment { p.environment = e }
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        let inPipe = Pipe()
        p.standardInput = inPipe
        do { try p.run() } catch { return L("Greška") + ": \(error.localizedDescription)" }
        if let s = stdin { inPipe.fileHandleForWriting.write(Data(s.utf8)) }
        try? inPipe.fileHandleForWriting.close()
        var data = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            data = pipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        if group.wait(timeout: .now() + timeout) == .timedOut { p.terminate() ; _ = group.wait(timeout: .now() + 2) }
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Argumenti

    /// Rezolucija lokalnog glavnog ekrana u pikselima koje šaljemo serveru.
    static func localSize(retina: Bool) -> (Int, Int) {
        guard let s = NSScreen.main else { return (1920, 1080) }
        let f = s.visibleFrame
        let scale = retina ? s.backingScaleFactor : 1
        return (Int(f.width * scale) & ~1, Int(f.height * scale) & ~1)
    }

    static func onOff(_ name: String, _ v: Bool) -> String { (v ? "+" : "-") + name }

    /// Sastavlja kompletnu listu argumenata. `password` i `gatewayPassword` idu preko stdin-a, ne kroz ps.
    /// Putni profil: štedljiv i otporan na prekide (mobilni hotspot, hotel, voz…).
    /// Ne menja sačuvanu konekciju — primenjuje se samo na argumente ove sesije.
    static func travelProfile(_ o: Connection) -> Connection {
        var c = o
        // Automatska detekcija meri protok i kašnjenje pa server sam prilagođava kvalitet i broj frejmova;
        // fiksni "broadband-low" je obarao frejmove i pri dobrom signalu.
        c.network = .auto
        // H.264 (AVC420) je daleko najštedljiviji za video; Mac ga dekodira hardverski (VideoToolbox).
        if c.codec == .auto || c.codec == .avc444 || c.codec == .progressive { c.codec = .avc420 }
        c.compression = true
        c.showWallpaper = false; c.desktopComposition = false; c.showWindowContents = false
        c.menuAnimations = false; c.visualStyles = false        // fontSmoothing ostaje zbog čitljivosti
        c.bitmapCache = true
        c.autoReconnect = true; c.reconnectRetries = max(c.reconnectRetries, 1000)
        c.appRelaunchOnDrop = true
        c.timeoutMs = max(c.timeoutMs, 60000)                   // hotspot ima skokove kašnjenja
        c.framesAck = true                                       // server ne gomila frejmove na sporoj vezi
        return c
    }

    static func arguments(for original: Connection, password: String?, gatewayPassword: String?,
                          mountedShares: [(name: String, path: String)], authOnly: Bool = false,
                          travel: Bool? = nil) -> [String] {
        let travelOn = travel ?? NetworkWatch.shared.travelActive(for: original)
        let c = travelOn ? travelProfile(original) : original
        var a: [String] = []
        let host = c.host.contains(":") && !c.host.hasPrefix("[") ? "[\(c.host)]" : c.host
        a.append("/v:\(host):\(c.port)")
        if !c.username.isEmpty { a.append("/u:\(c.username)") }
        if !c.domain.isEmpty { a.append("/d:\(c.domain)") }
        if let p = password, !p.isEmpty { a.append("/p:\(p)") }
        a.append("/t:\(c.name)")
        a.append("/client-hostname:\(Host.current().localizedName?.replacingOccurrences(of: " ", with: "-").prefix(15) ?? "Mac")")

        // --- Ekran
        if c.displayMode == .fullscreen { a.append("/f") }
        switch c.resolutionMode {
        case .fixed:
            a.append("/size:\(c.width)x\(c.height)")
        case .percent:
            a.append("/size:\(max(10, min(100, c.percent)))%")
        case .matchScreen:
            if c.displayMode == .window {
                let (w, h) = localSize(retina: c.retina)
                a.append("/size:\(w)x\(h)")
            }
        }
        // Sa samo jednim ekranom /multimon zbunjuje FreeRDP (pogrešna veličina), pa ga tada izostavljamo.
        let multi = NSScreen.screens.count > 1
        switch c.monitorMode {
        case .single: break
        case .all where !multi, .selected where !multi, .span where !multi: break
        case .all: a.append("/multimon")
        case .selected:
            a.append("/multimon")
            if !c.selectedMonitors.isEmpty {
                a.append("/monitors:" + c.selectedMonitors.sorted().map(String.init).joined(separator: ","))
            }
        case .span: a.append("/span")
        }
        if c.dynamicResolution && c.monitorMode != .span {
            a.append("/dynamic-resolution")
        } else if c.smartSizing {
            a.append("/smart-sizing")
        }
        if c.desktopScale != 100 {
            a.append("/scale-desktop:\(c.desktopScale)")
            let dev = c.desktopScale >= 170 ? 180 : (c.desktopScale >= 130 ? 140 : 100)
            a.append("/scale-device:\(dev)")
        }
        a.append("/bpp:\(c.colorDepth.rawValue)")
        if c.useWorkArea && c.displayMode == .window { a.append("/workarea") }
        if !c.windowDecorations { a.append("-decorations") }

        // --- Iskustvo / performanse
        a.append("/network:\(c.network.rawValue)")
        switch c.codec {
        case .auto: a.append("/gfx")
        // Progressive ostaje kao rezerva ako server nema H.264 (npr. bez GPU-a ili isključen AVC u politici).
        case .avc444: a.append("/gfx:AVC444,progressive")
        case .avc420: a.append("/gfx:AVC420,progressive")
        case .progressive: a.append("/gfx:progressive")
        case .rfx: a.append("-gfx"); a.append("/rfx")
        case .legacy: a.append("-gfx")
        }
        a.append(onOff("compression", c.compression))
        a.append(onOff("wallpaper", c.showWallpaper))
        a.append(onOff("fonts", c.fontSmoothing))
        a.append(onOff("aero", c.desktopComposition))
        a.append(onOff("window-drag", c.showWindowContents))
        a.append(onOff("menu-anims", c.menuAnimations))
        a.append(onOff("themes", c.visualStyles))
        var cache: [String] = ["bitmap:\(c.bitmapCache ? "on" : "off")"]
        // Trajni keš (persist) je isključen: Windows server odbija FreeRDP-ovu listu ključeva
        // (ERRINFO_PERSISTENT_KEY_PDU_TOO_MANY_CACHE_KEYS) i prekida vezu.
        a.append("/cache:" + cache.joined(separator: ","))
        if c.autoReconnect {
            a.append("/auto-reconnect")
            a.append("/auto-reconnect-max-retries:\(max(1, c.reconnectRetries))")
        }
        if c.timeoutMs > 0 { a.append("/timeout:\(c.timeoutMs)") }
        if !c.framesAck { a.append("/frame-ack:0") }

        // --- Lokalni resursi
        if c.clipboard == .off {
            a.append("-clipboard")
        } else {
            let files = c.clipboardFiles ? c.clipboard.freerdpValue : "off"
            a.append("/clipboard:direction-to:\(c.clipboard.freerdpValue),files-to:\(files)")
        }
        switch c.audio {
        case .local:
            // Bafer zvuka: mali bafer = seckanje čim mreža zakasni par desetina ms.
            a.append("/sound:sys:mac,latency:" + (travelOn ? "400" : "200")); a.append("/audio-mode:0")
        case .remote: a.append("/audio-mode:1")
        case .off: a.append("/audio-mode:2")
        }
        if c.microphone { a.append("/microphone:sys:mac") }
        if c.printers { a.append("/printer") }
        if c.smartcards { a.append("/smartcard") }
        if c.usbRedirection && supports("usb") { a.append("/usb:auto") }
        if c.redirectHome { a.append("+home-drive") }
        if c.redirectAllDrives { a.append("/drives") }
        for d in c.localDrives where !d.path.isEmpty {
            let n = d.name.replacingOccurrences(of: ",", with: "_")
            a.append("/drive:\(n.isEmpty ? "Mac" : n),\(d.path)")
        }
        for s in mountedShares { a.append("/drive:\(s.name),\(s.path)") }
        var kbd: [String] = []
        if !c.keyboardLayout.isEmpty { kbd.append("layout:\(c.keyboardLayout)") }
        if c.unicodeKeyboard { kbd.append("unicode:on") }
        if !kbd.isEmpty { a.append("/kbd:" + kbd.joined(separator: ",")) }
        a.append(onOff("grab-keyboard", c.grabKeyboard))

        // --- Gateway
        if c.gatewayUsage != .none && !c.gatewayHost.isEmpty {
            var g = ["g:\(c.gatewayHost):\(c.gatewayPort)"]
            if c.gatewaySameCredentials {
                if !c.username.isEmpty { g.append("u:\(c.username)") }
                if !c.domain.isEmpty { g.append("d:\(c.domain)") }
                if let p = password, !p.isEmpty { g.append("p:\(p)") }
            } else {
                if !c.gatewayUser.isEmpty { g.append("u:\(c.gatewayUser)") }
                if !c.gatewayDomain.isEmpty { g.append("d:\(c.gatewayDomain)") }
                if let p = gatewayPassword, !p.isEmpty { g.append("p:\(p)") }
            }
            g.append("usage-method:\(c.gatewayUsage == .always ? "direct" : "detect")")
            g.append("type:\(c.gatewayTransport.rawValue)")
            a.append("/gateway:" + g.joined(separator: ","))
        }

        // --- Bezbednost
        switch c.security {
        case .auto: break
        case .nla: a.append("/sec:nla")
        case .tls: a.append("/sec:tls")
        case .rdp: a.append("/sec:rdp")
        case .ext: a.append("/sec:ext")
        case .aad: a.append("/sec:aad")
        }
        switch c.certMode {
        case .ask: break
        case .tofu: a.append("/cert:tofu")
        case .ignore: a.append("/cert:ignore")
        case .deny: a.append("/cert:deny")
        case .pinned:
            let fp = c.pinnedFingerprint.trimmingCharacters(in: .whitespaces)
            if !fp.isEmpty {
                a.append("/cert:fingerprint:" + (fp.contains(":") && fp.lowercased().hasPrefix("sha") ? fp : "sha256:\(fp)"))
            } else {
                a.append("/cert:tofu")
            }
        }
        if c.tlsSecLevel >= 0 { a.append("/tls:seclevel:\(c.tlsSecLevel)") }
        if c.adminSession { a.append("/admin") }
        if c.restrictedAdmin { a.append("/restricted-admin") }

        // --- Napredno
        if !c.loadBalanceInfo.isEmpty { a.append("/load-balance-info:\(c.loadBalanceInfo)") }
        if !c.shell.isEmpty { a.append("/shell:\(c.shell)") }
        if !c.workingDir.isEmpty { a.append("/shell-dir:\(c.workingDir)") }
        if authOnly { a.append("+auth-only") }
        a.append("/log-level:INFO")
        a.append(contentsOf: splitArgs(c.extraArgs))
        return a
    }

    /// Deli dodatne argumente po razmacima uz poštovanje navodnika.
    static func splitArgs(_ s: String) -> [String] {
        var out: [String] = [], cur = "", quote: Character? = nil
        for ch in s {
            if let q = quote { if ch == q { quote = nil } else { cur.append(ch) } }
            else if ch == "\"" || ch == "'" { quote = ch }
            else if ch.isWhitespace { if !cur.isEmpty { out.append(cur); cur = "" } }
            else { cur.append(ch) }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    /// Za prikaz: lozinke zamenjene zvezdicama.
    static func redacted(_ args: [String]) -> [String] {
        args.map { arg in
            var s = arg
            if s.hasPrefix("/p:") { return "/p:********" }
            if s.hasPrefix("/gateway:") {
                s = s.replacingOccurrences(of: #"(?<=,|:)p:[^,]*"#, with: "p:********", options: .regularExpression)
            }
            return s
        }
    }

    // MARK: - Exit kodovi

    static func describe(exitCode: Int32) -> String {
        switch exitCode {
        case 0: return L("Sesija završena normalno")
        case 1: return L("Server je prekinuo sesiju")
        case 2: return L("Odjavljeni ste (logoff)")
        case 3: return L("Isteklo vreme neaktivnosti")
        case 4: return L("Isteklo vreme za prijavu")
        case 5: return L("Sesiju je preuzela druga konekcija")
        case 6: return L("Server nema dovoljno memorije")
        case 7: return L("Server je odbio konekciju")
        case 9: return L("Korisnik nema prava za Remote Desktop")
        case 10: return L("Potrebni su novi kredencijali")
        case 11, 12: return L("Prekinuto od strane korisnika")
        case 128: return L("Neispravni argumenti (proveri 'Dodatni argumenti')")
        case 130: return L("Greška u protokolu")
        case 131: return L("Konekcija nije uspela")
        case 132: return L("Autentifikacija nije uspela")
        case 133: return L("Pregovaranje bezbednosti nije uspelo (probaj drugi režim bezbednosti)")
        case 134: return L("Prijava nije uspela (pogrešno ime/lozinka?)")
        case 135: return L("Nalog je zaključan")
        case 139, 140: return L("Ime servera nije pronađeno (DNS)")
        case 141: return L("Ne mogu da se povežem na server (mreža/port/firewall)")
        case 143: return L("TLS konekcija nije uspela (sertifikat / TLS nivo)")
        case 144: return L("Nedovoljne privilegije")
        case 145: return L("Konekcija otkazana")
        case 147: return L("Transport nije uspeo (mreža)")
        case 148: return L("Lozinka je istekla")
        case 149: return L("Lozinka mora da se promeni")
        case 150: return L("Kerberos KDC nedostupan")
        case 151: return L("Nalog je onemogućen")
        case 154: return L("Pogrešna lozinka")
        case 155: return L("Pristup odbijen")
        case 157: return L("Nalog je istekao")
        case 159: return L("Nedostaju kredencijali")
        default: return LF("FreeRDP je završio sa kodom %d", Int(exitCode))
        }
    }

    /// Kodovi posle kojih ima smisla automatski ponovo pokrenuti sesiju (mrežni prekidi).
    static func isNetworkDrop(_ code: Int32) -> Bool {
        [130, 131, 137, 141, 143, 147, 255].contains(code)
    }
}
