import AppKit
import Foundation
import UserNotifications

enum SessionState: Equatable {
    case preparing, connecting, connected, reconnecting(Int), ended(String), failed(String)
    var label: String {
        switch self {
        case .preparing: return L("Priprema (share-ovi)…")
        case .connecting: return L("Povezivanje…")
        case .connected: return L("Povezano")
        case .reconnecting(let n): return LF("Ponovno povezivanje (%d)…", n)
        case .ended(let s): return s
        case .failed(let s): return s
        }
    }
    var isActive: Bool {
        switch self { case .ended, .failed: return false; default: return true }
    }
}

final class Session: ObservableObject, Identifiable {
    let id = UUID()
    let connection: Connection
    @Published var state: SessionState = .preparing
    @Published var log: [String] = []
    let startedAt = Date()
    fileprivate var process: Process?
    fileprivate var userStopped = false
    fileprivate var travel = false
    var relaunches = 0
    fileprivate var lastLaunch = Date()
    fileprivate var mounted: [NetworkShare] = []
    private var logFile: FileHandle?

    init(connection: Connection) {
        self.connection = connection
        if Store.shared.settings.keepSessionLogs {
            let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
            let url = Store.logsDir.appendingPathComponent("\(connection.name.replacingOccurrences(of: "/", with: "_"))-\(f.string(from: Date())).log")
            FileManager.default.createFile(atPath: url.path, contents: nil)
            logFile = try? FileHandle(forWritingTo: url)
        }
    }

    func append(_ line: String) {
        let clean = line.replacingOccurrences(of: #"/p:[^\s,]*"#, with: "/p:********", options: .regularExpression)
        logFile?.write(Data((clean + "\n").utf8))
        DispatchQueue.main.async {
            self.log.append(clean)
            if self.log.count > 3000 { self.log.removeFirst(self.log.count - 3000) }
            self.inspect(clean)
        }
    }

    /// Prepoznaje stanje iz FreeRDP loga.
    private func inspect(_ l: String) {
        let s = l.lowercased()
        if s.contains("auto-reconnect") || s.contains("autoreconnect") || s.contains("reconnecting") {
            if case .connected = state { state = .reconnecting(1) }
            else if case .reconnecting(let n) = state { state = .reconnecting(n + 1) }
        } else if s.contains("connected to") || s.contains("gdi_init") || s.contains("rdpgfx") || s.contains("channel") && s.contains("connected") {
            if case .connecting = state { state = .connected }
            if case .reconnecting = state { state = .connected }
        }
    }

    deinit { try? logFile?.close() }
}

final class SessionManager: ObservableObject {
    static let shared = SessionManager()
    @Published var sessions: [Session] = []

    var active: [Session] { sessions.filter { $0.state.isActive } }

    func isConnected(_ c: Connection) -> Bool { active.contains { $0.connection.id == c.id } }

    // MARK: Connect

    func connect(_ c: Connection, passwordOverride: String? = nil) {
        Store.shared.markConnected(c.id)
        if c.engine == .windowsApp {
            launchWindowsApp(c)
            return
        }
        guard FreeRDP.binaryPath() != nil else {
            alert(L("FreeRDP nije instaliran"), L("Otvori Podešavanja → Alati i klikni 'Instaliraj FreeRDP', ili izaberi Microsoft Windows App kao motor za ovu konekciju."))
            return
        }
        // Ako je ista konekcija već aktivna — dovedi je napred umesto duple sesije
        if let existing = active.first(where: { $0.connection.id == c.id }), let p = existing.process {
            NSRunningApplication(processIdentifier: p.processIdentifier)?.activate(options: [.activateAllWindows])
            return
        }
        var password = passwordOverride ?? (c.savePassword ? Keychain.get(account: c.keychainAccount) : nil)
        if password == nil || password!.isEmpty, !c.username.isEmpty, c.security != .aad {
            guard let p = promptPassword(for: c) else { return }
            password = p.password
            if p.save { Keychain.set(p.password, account: c.keychainAccount) }
        }
        let gwPass = c.gatewaySameCredentials ? nil : Keychain.get(account: c.gatewayKeychainAccount)

        let session = Session(connection: c)
        sessions.insert(session, at: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            self.prepareAndLaunch(session, password: password, gwPass: gwPass)
        }
    }

    private func prepareAndLaunch(_ s: Session, password: String?, gwPass: String?) {
        var mountedPaths: [(String, String)] = []
        for sid in s.connection.shareIDs {
            guard let share = Store.shared.share(sid) else { continue }
            s.append("[MacRDP] " + LF("Montiram %@ share '%@' (%@)…", share.proto.rawValue, share.name, share.host))
            do {
                let path = try ShareMounter.shared.mount(share)
                mountedPaths.append((share.redirectName, path))
                s.mounted.append(share)
                s.append("[MacRDP] ✓ " + LF("'%@' montiran na %@ — u Windows-u: %@", share.name, path, "\\\\tsclient\\" + share.redirectName))
            } catch {
                s.append("[MacRDP] ✗ \(error.localizedDescription) — " + L("nastavljam bez ovog share-a."))
                notify(L("Share nije montiran"), error.localizedDescription)
            }
        }
        let travel = NetworkWatch.shared.travelActive(for: s.connection)
        s.travel = travel
        s.append("[MacRDP] " + L("Mreža:") + " " + NetworkWatch.shared.summary)
        if travel { s.append("[MacRDP] " + L("Putni režim (hotspot) uključen: štedljiva grafika, duži timeout, neograničeno ponovno povezivanje.")) }
        let args = FreeRDP.arguments(for: s.connection, password: password, gatewayPassword: gwPass,
                                     mountedShares: mountedPaths.map { (name: $0.0, path: $0.1) }, travel: travel)
        DispatchQueue.main.async { s.state = .connecting }
        launch(s, args: args)
    }

    private func launch(_ s: Session, args: [String]) {
        guard let bin = FreeRDP.binaryPath() else { return }
        s.append("[MacRDP] " + L("Pokrećem:") + " \(bin) " + FreeRDP.redacted(args).joined(separator: " "))
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        // Svi argumenti (uključujući lozinku) idu kroz stdin — lozinka se ne vidi u `ps`.
        p.arguments = ["/args-from:stdin"]
        var env = Certificates.freerdpEnvironment()
        env["WLOG_LEVEL"] = "INFO"
        p.environment = env
        let out = Pipe(), inp = Pipe()
        p.standardOutput = out
        p.standardError = out
        p.standardInput = inp
        out.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            guard !d.isEmpty else { h.readabilityHandler = nil; return }
            for line in String(decoding: d, as: UTF8.self).split(whereSeparator: \.isNewline) {
                s.append(String(line))
            }
        }
        p.terminationHandler = { [weak self] proc in
            out.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async { self?.handleExit(s, proc: proc, args: args) }
        }
        do {
            try p.run()
            s.process = p
            s.lastLaunch = Date()
            let payload = args.joined(separator: "\n") + "\n"
            inp.fileHandleForWriting.write(Data(payload.utf8))
            try? inp.fileHandleForWriting.close()
            // Ako proces i dalje radi posle 8 s, smatramo da je povezan
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                if p.isRunning, case .connecting = s.state { s.state = .connected }
            }
        } catch {
            DispatchQueue.main.async { s.state = .failed(L("Ne mogu da pokrenem FreeRDP:") + " \(error.localizedDescription)") }
        }
    }

    private func handleExit(_ s: Session, proc: Process, args: [String]) {
        let code = proc.terminationStatus
        let crashed = proc.terminationReason == .uncaughtSignal
        let msg = crashed ? LF("FreeRDP se srušio (signal %d)", Int(code)) : FreeRDP.describe(exitCode: code)
        s.append("[MacRDP] " + LF("Proces završen: %@ [kod %d]", msg, Int(code)))

        let ranLong = Date().timeIntervalSince(s.lastLaunch) > 15
        // Na putu: veza puca i pri samom povezivanju (tunel, promena tornja), pa se ne traži da je sesija dugo radila.
        let drop = FreeRDP.isNetworkDrop(code) || !NetworkWatch.shared.isOnline
        let maxTries = s.travel ? 1000 : 20
        if !s.userStopped, (s.connection.appRelaunchOnDrop || s.travel), ranLong || (s.travel && drop),
           crashed || drop, s.relaunches < maxTries {
            s.relaunches += 1
            let delay = s.travel ? min(15.0, 2.0 + Double(s.relaunches)) : min(30.0, pow(2.0, Double(min(s.relaunches, 5))))
            s.state = .reconnecting(s.relaunches)
            s.append("[MacRDP] " + LF("Veza pukla — ponovo pokrećem sesiju za %d s (pokušaj %d)…", Int(delay), s.relaunches))
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard !s.userStopped else { return }
                if !NetworkWatch.shared.isOnline {
                    s.append("[MacRDP] " + L("Nema mreže — čekam da se veza vrati…"))
                }
                // Pokreni čim mreža proradi (bez besmislenih pokušaja dok nema signala).
                NetworkWatch.shared.whenOnline(timeout: 600) {
                    DispatchQueue.main.async {
                        guard !s.userStopped else { return }
                        DispatchQueue.global().async { self.launch(s, args: args) }
                    }
                }
            }
            return
        }

        let ok = code == 0 || code == 1 || code == 2 || code == 11 || code == 12 || s.userStopped
        s.state = ok ? .ended(msg) : .failed(msg)
        if !ok { notify(s.connection.name + ": " + L("veza neuspešna"), msg) }
        for share in s.mounted where share.unmountAfterSession {
            let stillUsed = active.contains { $0.id != s.id && $0.connection.shareIDs.contains(share.id) }
            if !stillUsed { DispatchQueue.global().async { ShareMounter.shared.unmount(share) } }
        }
    }

    func disconnect(_ s: Session) {
        s.userStopped = true
        s.process?.terminate()
        if !(s.process?.isRunning ?? false) { s.state = .ended(L("Prekinuto")) }
    }

    func disconnectAll() { active.forEach(disconnect) }

    func clearFinished() { sessions.removeAll { !$0.state.isActive } }

    func bringToFront(_ s: Session) {
        if let p = s.process, p.isRunning {
            NSRunningApplication(processIdentifier: p.processIdentifier)?.activate(options: [.activateAllWindows])
        }
    }

    // MARK: Windows App

    private func launchWindowsApp(_ c: Connection) {
        let url = Store.rdpDir.appendingPathComponent("\(c.id.uuidString).rdp")
        do {
            try RDPFile.export(c).write(to: url, atomically: true, encoding: .utf8)
            let ws = NSWorkspace.shared
            if let app = ws.urlForApplication(withBundleIdentifier: "com.microsoft.rdc.macos") {
                ws.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            } else {
                ws.open(url)
            }
        } catch {
            alert(L("Greška"), error.localizedDescription)
        }
    }

    // MARK: UI helpers

    struct PasswordResult { let password: String; let save: Bool }

    func promptPassword(for c: Connection) -> PasswordResult? {
        let a = NSAlert()
        a.messageText = L("Lozinka za") + " \(c.domain.isEmpty ? "" : c.domain + "\\")\(c.username)"
        a.informativeText = L("Server") + ": \(c.displayHost)"
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 28, width: 280, height: 24))
        let save = NSButton(checkboxWithTitle: L("Zapamti lozinku u Keychain-u"), target: nil, action: nil)
        save.frame = NSRect(x: 0, y: 0, width: 280, height: 20)
        save.state = .on
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 54))
        box.addSubview(field); box.addSubview(save)
        a.accessoryView = box
        a.addButton(withTitle: L("Poveži"))
        a.addButton(withTitle: L("Otkaži"))
        a.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        return PasswordResult(password: field.stringValue, save: save.state == .on)
    }

    func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    func notify(_ title: String, _ body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }
}
