import AppKit
import Foundation
import SwiftUI

/// Instalacija alata (FreeRDP, rclone) preko Homebrew-a sa stvarnim napretkom:
///  • broj zavisnosti već prisutnih u Cellar-u / ukupan broj potrebnih
///  • trenutni korak (parsiran iz brew izlaza) i log uživo
///  • detekcija aktivnog kompajliranja (da se vidi da proces nije zaglavljen)
///  • otkazivanje; ako brew već radi instalaciju (npr. pokrenut iz Terminala), samo je prati
final class Installer: ObservableObject {
    static let shared = Installer()

    enum Phase: Equatable {
        case idle, preparing, running, attached, finished(Bool, String), cancelled
    }

    @Published var formula = ""
    @Published var phase: Phase = .idle
    @Published var log: [String] = []
    @Published var step = ""
    @Published var required: [String] = []
    @Published var installedCount = 0
    @Published var startedAt = Date()
    @Published var lastOutputAt = Date()
    @Published var activeBuild = ""        // npr. "clang, cmake" kad se nešto kompajlira
    @Published var currentFormula = ""
    @Published var scriptMode = false     // brza instalacija (skripta) umesto Homebrew-a

    /// Skripta za brzu instalaciju bez kompajliranja celog Homebrew lanca zavisnosti.
    static func script(for formula: String) -> URL? {
        let name = formula == "freerdp" ? "build_freerdp.sh" : (formula == "rclone" ? "install_rclone.sh" : "")
        guard !name.isEmpty else { return nil }
        let candidates = [Bundle.main.resourceURL?.appendingPathComponent("scripts/\(name)"),
                          URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("scripts/\(name)")]
        return candidates.compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private var process: Process?
    private var timer: Timer?
    private let cellar: String = {
        FileManager.default.fileExists(atPath: "/opt/homebrew/Cellar") ? "/opt/homebrew/Cellar" : "/usr/local/Cellar"
    }()

    var isBusy: Bool {
        switch phase { case .preparing, .running, .attached: return true; default: return false }
    }

    var fraction: Double {
        guard !required.isEmpty else { return 0 }
        return min(1, Double(installedCount) / Double(required.count))
    }

    // MARK: Start

    func start(_ formula: String) {
        guard !isBusy else { return }
        if let script = Self.script(for: formula) {
            startScript(formula, script: script)
            return
        }
        scriptMode = false
        guard let brew = FreeRDP.brewPath() else {
            phase = .finished(false, L("Homebrew nije instaliran (https://brew.sh).")); return
        }
        self.formula = formula
        log = []
        step = L("Računam zavisnosti…")
        required = []
        installedCount = 0
        startedAt = Date()
        lastOutputAt = Date()
        currentFormula = ""
        phase = .preparing
        startTimer()

        DispatchQueue.global(qos: .userInitiated).async {
            let deps = self.computeRequired(brew: brew, formula: formula)
            let existing = Self.runningBrewInstall()
            DispatchQueue.main.async {
                self.required = deps
                self.refreshCounts()
                if let pid = existing {
                    // Brew već radi (drugi proces drži lock) — ne pokrećemo novu instalaciju, samo pratimo.
                    self.phase = .attached
                    self.step = LF("Instalacija je već u toku (proces %d) — pratim napredak.", Int(pid))
                    self.append("[MacRDP] " + self.step)
                } else {
                    self.launch(brew: brew, formula: formula)
                }
            }
        }
    }

    private func startScript(_ formula: String, script: URL) {
        self.formula = formula
        scriptMode = true
        log = []
        step = L("Pokrećem brzu instalaciju…")
        required = formula == "freerdp"
            ? ["CMake", "OpenSSL", "SDL3", "SDL3_ttf", "FFmpeg", "FreeRDP", L("Provera")]
            : [L("Lista verzija"), L("Preuzimanje"), L("Instalacija")]
        installedCount = 0
        startedAt = Date()
        lastOutputAt = Date()
        currentFormula = ""
        startTimer()
        run(executable: "/bin/zsh", args: [script.path], formula: formula)
    }

    private func launch(brew: String, formula: String) {
        run(executable: brew, args: ["install", formula], formula: formula)
    }

    private func run(executable: String, args: [String], formula: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["HOMEBREW_NO_INSTALL_CLEANUP"] = "1"
        env["HOMEBREW_COLOR"] = "0"
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty else { h.readabilityHandler = nil; return }
            let text = String(decoding: d, as: UTF8.self)
            DispatchQueue.main.async {
                for line in text.split(whereSeparator: \.isNewline) { self?.append(String(line)) }
            }
        }
        p.terminationHandler = { [weak self] proc in
            pipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async { self?.processEnded(code: proc.terminationStatus) }
        }
        do {
            try p.run()
            process = p
            phase = .running
            append("[MacRDP] " + ([executable] + args).joined(separator: " "))
        } catch {
            phase = .finished(false, error.localizedDescription)
            stopTimer()
        }
    }

    func cancel() {
        switch phase {
        case .running:
            phase = .cancelled
            if let p = process {
                // Prekini i brew i sve procese koje je pokrenuo (kompajleri…)
                _ = FreeRDP.runSync("/usr/bin/pkill", ["-TERM", "-P", String(p.processIdentifier)], timeout: 5)
                p.terminate()
            }
            step = L("Otkazano.")
            stopTimer()
        case .attached, .preparing:
            phase = .cancelled
            step = L("Prestao sam da pratim instalaciju (ona nastavlja u pozadini).")
            stopTimer()
        default: break
        }
    }

    func reset() { if !isBusy { phase = .idle } }

    private func processEnded(code: Int32) {
        process = nil
        refreshCounts()
        if case .cancelled = phase { return }
        let ok = code == 0 && isInstalled(formula)
        if !ok && scriptMode {
            log.append("[MacRDP] " + LF("Ceo log: %@", Self.logPath))
            try? log.joined(separator: "\n").write(toFile: Self.logPath, atomically: true, encoding: .utf8)
        }
        finish(ok, ok ? L("Instalacija završena.") : LF("Instalacija nije uspela (kod %d). Pogledaj log.", Int(code)))
    }

    private func finish(_ ok: Bool, _ message: String) {
        stopTimer()
        if ok { installedCount = required.count }
        phase = .finished(ok, message)
        step = message
        activeBuild = ""
        append("[MacRDP] " + message)
        NotificationCenter.default.post(name: .toolsChanged, object: nil)
    }

    // MARK: Napredak

    private func append(_ line: String) {
        lastOutputAt = Date()
        log.append(line)
        if log.count > 4000 { log.removeFirst(log.count - 4000) }
        // Korak iz brew izlaza: "==> Installing freerdp dependency: ffmpeg", "==> Fetching x", "==> cmake ..." itd.
        // Skripta: "==> [3/6] SDL3 3.4.22"
        if scriptMode, line.hasPrefix("==> ["), let close = line.firstIndex(of: "]") {
            let nums = line[line.index(line.startIndex, offsetBy: 5)..<close].split(separator: "/")
            if nums.count == 2, let n = Int(nums[0]) {
                installedCount = n - 1
                currentFormula = String(line[line.index(after: close)...]).trimmingCharacters(in: .whitespaces)
                step = LF("Korak %d od %d: %@", n, required.count, currentFormula)
            }
            return
        }
        if line.hasPrefix("==> ") {
            let s = String(line.dropFirst(4))
            step = s
            if let r = s.range(of: "dependency: ") {
                currentFormula = String(s[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            } else if s.hasPrefix("Installing ") || s.hasPrefix("Fetching ") || s.hasPrefix("Pouring ") {
                currentFormula = s.split(separator: " ").dropFirst().first.map(String.init) ?? currentFormula
            }
            refreshCounts()
        }
    }

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func stopTimer() { timer?.invalidate(); timer = nil }

    private func tick() {
        refreshCounts()
        DispatchQueue.global(qos: .utility).async {
            let still = Self.runningBrewInstall()
            let root = self.process?.processIdentifier ?? still
            let busy = root.map(Self.treeActivity) ?? ""
            DispatchQueue.main.async {
                self.activeBuild = busy
                if case .attached = self.phase {
                    if let pid = still {
                        self.step = LF("Instalacija je već u toku (proces %d) — pratim napredak.", Int(pid))
                        if let cur = Self.currentlyBuilding() { self.currentFormula = cur }
                    } else {
                        let ok = self.isInstalled(self.formula)
                        self.finish(ok, ok ? L("Instalacija završena.") : L("Brew proces je završen, ali paket nije instaliran."))
                    }
                }
            }
        }
    }

    /// Paket je gotov tek kada brew upiše INSTALL_RECEIPT.json (folder u Cellar-u nastaje već na početku gradnje).
    private func isComplete(_ name: String) -> Bool {
        let dir = "\(cellar)/\(name)"
        guard let versions = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return false }
        return versions.contains { FileManager.default.fileExists(atPath: "\(dir)/\($0)/INSTALL_RECEIPT.json") }
    }

    private func refreshCounts() {
        guard !scriptMode else { return }
        installedCount = required.filter(isComplete).count
    }

    private func isInstalled(_ f: String) -> Bool {
        if f == "freerdp" { return FreeRDP.binaryPath(refresh: true) != nil || isComplete("freerdp") }
        if f == "rclone" { return ShareMounter.rclonePath() != nil }
        return isComplete(f)
    }

    /// Paketi koji moraju da postoje: runtime zavisnosti (rekurzivno) + direktne build zavisnosti + sam paket.
    private func computeRequired(brew: String, formula: String) -> [String] {
        var env = ProcessInfo.processInfo.environment
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        let runtime = FreeRDP.runSync(brew, ["deps", "--topological", formula], environment: env, timeout: 120)
        let build = FreeRDP.runSync(brew, ["deps", "--include-build", "--1", formula], environment: env, timeout: 120)
        var list: [String] = []
        for out in [build, runtime] {
            for l in out.split(whereSeparator: \.isNewline) {
                let n = l.trimmingCharacters(in: .whitespaces)
                if !n.isEmpty, !n.contains(" "), !n.contains(":"), !list.contains(n) { list.append(n) }
            }
        }
        list.append(formula)
        return list
    }

    /// PID brew procesa koji već radi `install` (drži lock), ako postoji.
    static func runningBrewInstall() -> Int32? {
        let out = FreeRDP.runSync("/bin/ps", ["-axo", "pid=,command="], timeout: 5)
        for l in out.split(whereSeparator: \.isNewline) {
            let s = l.trimmingCharacters(in: .whitespaces)
            guard s.contains("Homebrew/brew.rb") || s.contains("/brew.rb ") else { continue }
            guard s.contains(" install") || s.contains(" upgrade") || s.contains(" reinstall") else { continue }
            if let pid = Int32(s.split(separator: " ").first ?? "") { return pid }
        }
        // Ruby proces brew-a u nekim verzijama nema argumente u imenu: proveri lock fajlove
        return nil
    }

    /// Ime paketa koji se trenutno gradi (iz putanje privremenog build foldera).
    static func currentlyBuilding() -> String? {
        let out = FreeRDP.runSync("/bin/ps", ["-axo", "command="], timeout: 5)
        let re = try! NSRegularExpression(pattern: #"/([a-z0-9@+_.-]+)-\d{8}-\d+-[a-z0-9]+/"#)
        for l in out.split(whereSeparator: \.isNewline) {
            let s = String(l)
            let ns = s as NSString
            if let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) {
                return ns.substring(with: m.range(at: 1))
            }
        }
        return nil
    }

    /// Aktivnost celog stabla procesa ispod brew-a (kompajleri se kroz brew omotače vide kao sh/bash,
    /// pa se meri ukupan CPU svih potomaka). Prazno = trenutno ništa ne radi.
    static func treeActivity(_ root: Int32) -> String {
        let out = FreeRDP.runSync("/bin/ps", ["-axo", "pid=,ppid=,%cpu=,comm="], timeout: 5)
        var children: [Int32: [Int32]] = [:]
        var info: [Int32: (cpu: Double, name: String)] = [:]
        for l in out.split(whereSeparator: \.isNewline) {
            let p = l.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard p.count == 4, let pid = Int32(p[0]), let ppid = Int32(p[1]), let cpu = Double(p[2]) else { continue }
            children[ppid, default: []].append(pid)
            info[pid] = (cpu, (String(p[3]) as NSString).lastPathComponent)
        }
        var stack = [root], count = 0, total = 0.0
        var tools = Set<String>()
        while let pid = stack.popLast() {
            for c in children[pid] ?? [] {
                stack.append(c)
                count += 1
                if let i = info[c] {
                    total += i.cpu
                    if ["make", "gmake", "ninja", "cmake", "meson", "cargo", "go", "curl", "clang", "ld"].contains(i.name) { tools.insert(i.name) }
                }
            }
        }
        guard total >= 2 else { return "" }
        let t = tools.isEmpty ? "" : " (" + tools.sorted().joined(separator: ", ") + ")"
        return LF("%d procesa, %d%% CPU", count, Int(total)) + t
    }
}

extension Installer {
    static var logPath: String { Store.logsDir.appendingPathComponent("install.log").path }
}

extension Notification.Name {
    static let toolsChanged = Notification.Name("MacRDP.toolsChanged")
}

// MARK: - Prozor sa napretkom

@available(macOS 13.0, *)
struct InstallProgressView: View {
    @ObservedObject var installer = Installer.shared
    @Environment(\.dismiss) private var dismiss
    @State private var now = Date()
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var elapsed: String { Self.fmt(now.timeIntervalSince(installer.startedAt)) }
    var sinceOutput: Int { Int(now.timeIntervalSince(installer.lastOutputAt)) }

    static func fmt(_ t: TimeInterval) -> String {
        let s = Int(t); return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: icon).font(.largeTitle).foregroundColor(color)
                VStack(alignment: .leading) {
                    Text(LF("Instalacija: %@", installer.formula)).font(.title2.bold())
                    Text(installer.step).foregroundColor(.secondary).lineLimit(2).textSelection(.enabled)
                }
                Spacer()
            }

            if installer.required.isEmpty && installer.isBusy {
                ProgressView().progressViewStyle(.linear)
            } else {
                ProgressView(value: installer.fraction) {
                    HStack {
                        Text(installer.scriptMode ? LF("Koraci: %d / %d", installer.installedCount, installer.required.count)
                                                 : LF("Paketi: %d / %d", installer.installedCount, installer.required.count))
                        Spacer()
                        Text("\(Int(installer.fraction * 100))%").monospacedDigit()
                    }.font(.callout)
                }
            }

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                GridRow { Text("Proteklo vreme").foregroundColor(.secondary); Text(elapsed).monospacedDigit() }
                if !installer.currentFormula.isEmpty {
                    GridRow { Text("Trenutni paket").foregroundColor(.secondary); Text(installer.currentFormula).bold() }
                }
                if installer.isBusy {
                    GridRow {
                        Text("Aktivnost").foregroundColor(.secondary)
                        if !installer.activeBuild.isEmpty {
                            Label(LF("Radi: %@", installer.activeBuild), systemImage: "gearshape.2.fill").foregroundColor(.green)
                        } else if installer.phase == .running && sinceOutput > 600 {
                            Label(LF("Nema aktivnosti već %d min — moguće da je zaglavljeno.", sinceOutput / 60),
                                  systemImage: "exclamationmark.triangle.fill").foregroundColor(.orange)
                        } else {
                            Label("Čeka (preuzimanje / priprema)…", systemImage: "hourglass").foregroundColor(.secondary)
                        }
                    }
                    if installer.phase == .running {
                        GridRow { Text("Poslednji izlaz").foregroundColor(.secondary); Text(LF("pre %d s", sinceOutput)).monospacedDigit() }
                    }
                }
            }.font(.callout)

            if installer.phase == .attached {
                Text("Log nije dostupan jer je instalaciju pokrenuo drugi proces; napredak se meri po instaliranim paketima.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Text(installer.scriptMode
                 ? L("Brza instalacija: gradi se samo ono što RDP klijentu treba (OpenSSL, SDL3, FreeRDP) u ~/.local/macrdp. Na starijem Intel Mac-u traje oko 30–60 minuta; svaki završen korak se pamti, pa prekid ne gubi urađeno.")
                 : L("Na Intel Mac-u Homebrew često kompajlira pakete iz izvornog koda — instalacija FreeRDP-a tada može trajati i više od sat vremena. Napredak iznad je stvaran broj instaliranih paketa."))
                .font(.caption).foregroundColor(.secondary)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(installer.log.suffix(800).enumerated()), id: \.offset) { i, l in
                            Text(l).font(.caption.monospaced())
                                .foregroundColor(l.hasPrefix("==>") ? .accentColor : (l.lowercased().contains("error") ? .red : .primary))
                                .textSelection(.enabled).id(i)
                        }
                    }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Color(nsColor: .textBackgroundColor).opacity(0.6))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .onChange(of: installer.log.count) { _ in proxy.scrollTo(min(installer.log.count, 800) - 1, anchor: .bottom) }
            }

            HStack {
                Spacer()
                if installer.isBusy {
                    Button(installer.phase == .attached ? "Prestani da pratiš" : "Otkaži instalaciju", role: .destructive) {
                        installer.cancel()
                    }
                    Button("Sakrij (nastavlja u pozadini)") { dismiss() }
                } else {
                    if case .finished(false, _) = installer.phase {
                        Button("Pokušaj ponovo") { installer.start(installer.formula) }
                    }
                    Button("Zatvori") { installer.reset(); dismiss() }.keyboardShortcut(.defaultAction).primaryButton()
                }
            }
        }
        .padding(20)
        .frame(width: 640, height: 560)
        .themedBackground()
        .onReceive(clock) { now = $0 }
    }

    var icon: String {
        switch installer.phase {
        case .finished(true, _): return "checkmark.circle.fill"
        case .finished(false, _): return "xmark.octagon.fill"
        case .cancelled: return "stop.circle.fill"
        default: return "arrow.down.circle.fill"
        }
    }
    var color: Color {
        switch installer.phase {
        case .finished(true, _): return .green
        case .finished(false, _): return .red
        case .cancelled: return .orange
        default: return .accentColor
        }
    }
}
