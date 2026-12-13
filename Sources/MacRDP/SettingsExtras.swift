import AppKit
import SwiftUI

// MARK: - Izgled i jezik

@available(macOS 13.0, *)
struct AppearanceSettings: View {
    @AppStorage(ThemeStyle.key) private var theme: ThemeStyle = .glossy
    @AppStorage(Accent.key) private var accent: Accent = .ocean
    @AppStorage(AppearanceMode.key) private var mode: AppearanceMode = .system
    @AppStorage(ThemeKeys.customAccent) private var customHex = "#3A7BFF"
    @AppStorage(ThemeKeys.solidGlass) private var solidGlass = false
    @State private var language = AppLanguage.current

    var body: some View {
        Form {
            Section("Tema") {
                Picker("Stil", selection: $theme) {
                    ForEach(ThemeStyle.allCases) { Text($0.name).tag($0) }
                }.pickerStyle(.segmented)
                Picker("Izgled", selection: $mode) {
                    ForEach(AppearanceMode.allCases) { Text($0.name).tag($0) }
                }.pickerStyle(.segmented)
                    .onChange(of: mode) { $0.apply() }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Boja")
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(64), spacing: 10), count: 5), alignment: .leading, spacing: 10) {
                        ForEach(Accent.allCases) { a in swatch(a) }
                    }
                }
                if accent == .custom {
                    ColorPicker("Moja boja", selection: Binding(
                        get: { Color(hex: customHex) ?? .blue },
                        set: { customHex = $0.hex }), supportsOpacity: false)
                }
                if theme == .glossy {
                    Toggle("Manje providnosti (bolja čitljivost, manje opterećenje grafike)", isOn: $solidGlass)
                }
                HStack(spacing: 12) {
                    Button("Primer dugmeta") {}.primaryButton()
                    Text("Pregled").padding(10).glass(cornerRadius: 12)
                    Spacer()
                    Button("Podrazumevani izgled") { ThemeKeys.resetAppearance(); mode = .system; theme = .glossy; accent = .ocean }
                }
            }
            Section("Jezik / Language") {
                Picker("Jezik / Language", selection: $language) {
                    ForEach(AppLanguage.allCases) { Text($0.name).tag($0) }
                }
                if language != AppLanguage.current {
                    HStack {
                        Text("Aplikacija će se ponovo pokrenuti. / The app will restart.").font(.caption)
                        Spacer()
                        Button("Primeni / Apply") { AppLanguage.switchTo(language) }.primaryButton()
                    }
                }
            }
        }.formStyle(.grouped)
    }

    func swatch(_ a: Accent) -> some View {
        Button { accent = a } label: {
            VStack(spacing: 4) {
                ZStack {
                    Circle().fill(LinearGradient(colors: a.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    if a == .custom { Image(systemName: "eyedropper").foregroundColor(.white).font(.caption) }
                }
                .frame(width: 28, height: 28)
                .overlay(Circle().strokeBorder(Color.primary.opacity(accent == a ? 0.9 : 0), lineWidth: 2).padding(-3))
                Text(a.name).font(.caption2).lineLimit(1)
            }.frame(width: 64)
        }.buttonStyle(.plain).id(a == .custom ? customHex : a.rawValue)
    }
}

// MARK: - Ažuriranja

@available(macOS 13.0, *)
struct UpdateSettings: View {
    @ObservedObject var updater = Updater.shared
    @AppStorage(Updater.Keys.auto) private var auto = true

    var body: some View {
        Form {
            Section("Verzija") {
                LabeledContent("Instalirana", value: "\(Updater.currentVersion) (\(Updater.currentBuild))")
                LabeledContent("Poslednja provera", value: updater.lastCheck.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "—")
                LabeledContent("Stanje", value: stateText)
                HStack {
                    Button("Proveri ažuriranja sada") { updater.check(interactive: true) }
                        .disabled(updater.isBusy).primaryButton()
                    if case .ready = updater.state {
                        Button("Instaliraj preuzetu verziju") { UpdatePrompt.show() }
                    }
                }
            }
            Section("Automatski") {
                Toggle("Automatski proveravaj ažuriranja (pri pokretanju i na 6 sati)", isOn: $auto)
                    .onChange(of: auto) { _ in updater.startAutomaticChecks() }
                if let s = UserDefaults.standard.string(forKey: Updater.Keys.skipped), !s.isEmpty {
                    HStack {
                        Text(LF("Preskočena verzija: %@", s)).foregroundColor(.secondary)
                        Spacer()
                        Button("Poništi") { UserDefaults.standard.removeObject(forKey: Updater.Keys.skipped); updater.objectWillChange.send() }
                    }
                }
            }
            Section {
                Text("Nove verzije se preuzimaju bezbedno (HTTPS) i instaliraju samo ako imaju ispravan digitalni potpis.")
                    .font(.caption).foregroundColor(.secondary)
            }
        }.formStyle(.grouped)
    }

    var stateText: String {
        switch updater.state {
        case .idle: return "—"
        case .checking: return L("Proveravam…")
        case .upToDate: return L("Ažurno")
        case .available(let m): return LF("Dostupna verzija %@", m.version)
        case .downloading(_, let f): return LF("Preuzimam (%d%%)", Int(f * 100))
        case .verifying: return L("Proveravam paket…")
        case .ready(let m, _): return LF("Verzija %@ spremna za instalaciju", m.version)
        case .installing: return L("Instaliram…")
        case .failed(let e): return e
        }
    }
}

// MARK: - Održavanje: integritet, rezervne kopije, fabrička podešavanja

@available(macOS 13.0, *)
struct MaintenanceSettings: View {
    @EnvironmentObject var store: Store
    @State private var checks: [Integrity.Check] = []
    @State private var running = false
    @State private var message = ""
    @State private var backups: [URL] = []
    @State private var options = FactoryReset.Options()
    @State private var confirmReset = false
    @State private var restoreTarget: URL?

    var body: some View {
        Form {
            Section("Provera integriteta") {
                HStack {
                    Button(running ? L("Proveravam…") : L("Pokreni proveru")) { runChecks() }
                        .disabled(running).primaryButton()
                    if running { ProgressView().controlSize(.small) }
                    Spacer()
                    if !checks.isEmpty {
                        let bad = checks.filter { $0.status == .error }.count
                        Text(bad == 0 ? L("Sve je u redu") : LF("Problema: %d", bad))
                            .foregroundColor(bad == 0 ? .green : .red).bold()
                    }
                }
                ForEach(checks) { c in
                    HStack(alignment: .top) {
                        Image(systemName: c.status == .ok ? "checkmark.circle.fill" : (c.status == .warning ? "exclamationmark.triangle.fill" : "xmark.octagon.fill"))
                            .foregroundColor(c.status == .ok ? .green : (c.status == .warning ? .orange : .red))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.name).bold()
                            Text(c.detail).font(.caption).foregroundColor(.secondary).textSelection(.enabled).lineLimit(4)
                        }
                        Spacer()
                        if let f = c.fix {
                            Button(c.fixTitle) { message = Integrity.apply(f); runChecks() }
                        }
                    }
                }
                if !message.isEmpty { Text(message).font(.caption) }
            }

            Section("Rezervne kopije") {
                HStack {
                    Button("Napravi kopiju sada") {
                        message = FactoryReset.makeBackup(reason: "rucno") != nil ? L("Kopija je napravljena.") : L("Kopija nije uspela.")
                        reloadBackups()
                    }
                    Button("Otvori folder") { NSWorkspace.shared.open(FactoryReset.backupsDir) }
                }
                if backups.isEmpty { Text("Nema rezervnih kopija.").foregroundColor(.secondary) }
                ForEach(backups.prefix(6), id: \.self) { b in
                    HStack {
                        Image(systemName: "clock.arrow.circlepath")
                        Text(b.lastPathComponent).font(.callout.monospaced())
                        Spacer()
                        Button("Vrati") { restoreTarget = b }
                    }
                }
                Text("Kopija sadrži konekcije, share-ove, podešavanja, temu i CA sertifikate. Lozinke ostaju u macOS Keychain-u. Kopija se pravi automatski pre svakog reseta.")
                    .font(.caption).foregroundColor(.secondary)
            }

            Section("Fabrička podešavanja") {
                Toggle("Podešavanja, tema, jezik i traka menija", isOn: $options.settings)
                Toggle("Konekcije i njihove sačuvane lozinke", isOn: $options.connections)
                Toggle("Mrežni diskovi i njihove lozinke", isOn: $options.shares)
                Toggle("Sertifikati (uvezeni CA i zapamćeni serverski)", isOn: $options.certificates)
                Toggle("Logovi i keš", isOn: $options.logsAndCache)
                Toggle("Alati instalirani u ~/.local/macrdp (FreeRDP, rclone)", isOn: $options.tools)
                HStack {
                    Spacer()
                    Button("Vrati na fabrička podešavanja…", role: .destructive) { confirmReset = true }
                        .disabled(!(options.settings || options.connections || options.shares || options.certificates || options.logsAndCache || options.tools))
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { reloadBackups(); if checks.isEmpty { runChecks() } }
        .alert("Vratiti MacRDP na fabrička podešavanja?", isPresented: $confirmReset) {
            Button("Resetuj i ponovo pokreni", role: .destructive) { FactoryReset.perform(options) }
            Button("Otkaži", role: .cancel) {}
        } message: {
            Text(L("Izabrane stavke biće obrisane, a aktivne sesije prekinute. Pre brisanja pravi se rezervna kopija (bez lozinki — obrisane lozinke se ne mogu vratiti)."))
        }
        .alert("Vratiti podatke iz kopije?", isPresented: Binding(get: { restoreTarget != nil }, set: { if !$0 { restoreTarget = nil } })) {
            Button("Vrati i ponovo pokreni") { if let b = restoreTarget { FactoryReset.restore(b) } }
            Button("Otkaži", role: .cancel) { restoreTarget = nil }
        } message: {
            Text(LF("Trenutni podaci biće zamenjeni kopijom %@ (pre toga se pravi nova kopija).", restoreTarget?.lastPathComponent ?? ""))
        }
    }

    func runChecks() {
        running = true
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Integrity.run()
            DispatchQueue.main.async { checks = r; running = false }
        }
    }

    func reloadBackups() { backups = FactoryReset.backups() }
}
