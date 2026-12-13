import SwiftUI

// MARK: - Sesije

@available(macOS 13.0, *)
struct SessionsView: View {
    @EnvironmentObject var sessions: SessionManager
    @State private var selected: Session.ID?

    var body: some View {
        HSplitView {
            List(selection: $selected) {
                ForEach(sessions.sessions) { s in
                    SessionRow(session: s).tag(s.id)
                }
            }
            .frame(minWidth: 260)
            if let s = sessions.sessions.first(where: { $0.id == selected }) {
                SessionLogView(session: s)
            } else {
                Text(sessions.sessions.isEmpty ? L("Nema sesija") : L("Izaberi sesiju za detalje i log"))
                    .foregroundColor(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .toolbar {
            Button("Očisti završene") { sessions.clearFinished() }
            Button("Prekini sve") { sessions.disconnectAll() }.disabled(sessions.active.isEmpty)
        }
    }
}

@available(macOS 13.0, *)
struct SessionRow: View {
    @ObservedObject var session: Session
    var color: Color {
        switch session.state {
        case .connected: return .green
        case .connecting, .preparing, .reconnecting: return .orange
        case .ended: return .gray
        case .failed: return .red
        }
    }
    var body: some View {
        HStack {
            Circle().fill(color).frame(width: 10, height: 10)
            VStack(alignment: .leading) {
                Text(session.connection.name).bold()
                Text(session.state.label).font(.caption).foregroundColor(.secondary).lineLimit(2)
            }
        }
    }
}

@available(macOS 13.0, *)
struct SessionLogView: View {
    @ObservedObject var session: Session
    @EnvironmentObject var sessions: SessionManager
    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                VStack(alignment: .leading) {
                    Text(session.connection.name).font(.title2.bold())
                    Text(LF("%@ · započeto %@ · %@", session.connection.displayHost, session.startedAt.formatted(date: .omitted, time: .standard), session.state.label))
                        .foregroundColor(.secondary)
                }
                Spacer()
                if session.state.isActive {
                    Button("Prikaži") { sessions.bringToFront(session) }
                    Button("Prekini", role: .destructive) { sessions.disconnect(session) }
                } else {
                    Button("Poveži ponovo") { sessions.connect(session.connection) }
                }
                Button { NSWorkspace.shared.open(Store.logsDir) } label: { Image(systemName: "folder") }.help("Otvori folder sa logovima")
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(session.log.enumerated()), id: \.offset) { i, line in
                            Text(line).font(.caption.monospaced())
                                .foregroundColor(line.contains("[ERROR]") || line.contains("✗") ? .red :
                                                 (line.contains("[WARN]") ? .orange : (line.hasPrefix("[MacRDP]") ? .accentColor : .primary)))
                                .textSelection(.enabled).id(i)
                        }
                    }.padding(6)
                }
                .background(Color(nsColor: .textBackgroundColor))
                .onChange(of: session.log.count) { n in proxy.scrollTo(n - 1, anchor: .bottom) }
            }
        }.padding()
    }
}

// MARK: - Mrežni diskovi

@available(macOS 13.0, *)
struct SharesView: View {
    @EnvironmentObject var store: Store
    @State private var editing: NetworkShare?
    @State private var status: [UUID: String] = [:]
    @State private var toDelete: NetworkShare?

    var body: some View {
        Group {
            if store.shares.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "externaldrive.connected.to.line.below").font(.system(size: 50)).foregroundColor(.secondary)
                    Text("Nema mrežnih diskova").font(.title2)
                    Text("Dodaj SMB, FTP, SFTP ili WebDAV share. Pri povezivanju na PC biće automatski montiran\ni prosleđen u Windows kao disk (\\\\tsclient\\Ime).")
                        .multilineTextAlignment(.center).foregroundColor(.secondary)
                    Button("Dodaj share") { editing = NetworkShare() }.primaryButton()
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(store.shares) { s in
                        HStack {
                            Image(systemName: s.proto == .smb ? "server.rack" : "network")
                            VStack(alignment: .leading) {
                                Text("\(s.name)").bold()
                                Text("\(s.proto.scheme)://\(s.username.isEmpty ? "" : s.username + "@")\(s.host)\(s.path.hasPrefix("/") ? "" : "/")\(s.path)")
                                    .font(.caption).foregroundColor(.secondary)
                                if let st = status[s.id] { Text(st).font(.caption).foregroundColor(st.hasPrefix("✓") ? .green : .red) }
                            }
                            Spacer()
                            if ShareMounter.isMounted(ShareMounter.shared.mountPoint(for: s)) {
                                Button("Otvori u Finder-u") { NSWorkspace.shared.open(ShareMounter.shared.mountPoint(for: s)) }
                                Button("Demontiraj") {
                                    DispatchQueue.global().async {
                                        ShareMounter.shared.unmount(s)
                                        DispatchQueue.main.async { status[s.id] = L("Demontirano") }
                                    }
                                }
                            } else {
                                Button("Testiraj / montiraj") {
                                    status[s.id] = L("Montiram…")
                                    DispatchQueue.global().async {
                                        let r: String
                                        do { r = "✓ " + L("Montirano:") + " " + (try ShareMounter.shared.mount(s)) }
                                        catch { r = "✗ " + error.localizedDescription }
                                        DispatchQueue.main.async { status[s.id] = r }
                                    }
                                }
                            }
                            Button("Izmeni") { editing = s }
                            Button(role: .destructive) { toDelete = s } label: { Image(systemName: "trash") }
                        }.padding(.vertical, 4)
                    }
                }
            }
        }
        .toolbar { Button { editing = NetworkShare() } label: { Label("Dodaj share", systemImage: "plus") } }
        .sheet(item: $editing) { s in
            ShareEditor(share: s) { saved in
                if let s = saved { store.upsert(s) }
                editing = nil
            }
        }
        .confirmationDialog(LF("Obrisati share „%@“?", toDelete?.name ?? ""), isPresented: Binding(
            get: { toDelete != nil }, set: { if !$0 { toDelete = nil } })) {
            Button("Obriši", role: .destructive) {
                if let s = toDelete { ShareMounter.shared.unmount(s); store.delete(s) }
                toDelete = nil
            }
        }
    }
}

@available(macOS 13.0, *)
struct ShareEditor: View {
    @State var share: NetworkShare
    let done: (NetworkShare?) -> Void
    @State private var password = ""

    init(share: NetworkShare, done: @escaping (NetworkShare?) -> Void) {
        _share = State(initialValue: share)
        self.done = done
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Share") {
                    TextField("Ime (vidi se u Windows-u)", text: $share.name)
                    Picker("Protokol", selection: $share.proto) {
                        ForEach(ShareProtocol.allCases) { Text($0.title).tag($0) }
                    }
                    TextField("Server", text: $share.host, prompt: Text("nas.local ili 192.168.1.10"))
                    TextField(LF("Port (0 = podrazumevani %d)", share.proto.defaultPort), value: $share.port, format: .number.grouping(.never))
                    TextField(share.proto == .smb ? L("Ime share-a / putanja") : L("Putanja"), text: $share.path,
                              prompt: Text(share.proto == .smb ? L("Projekti") : "/home/user"))
                    if share.proto == .ftp || share.proto == .webdav {
                        Toggle(share.proto == .ftp ? "FTPS (TLS)" : "HTTPS", isOn: $share.useTLS)
                    }
                    if share.proto == .ftp {
                        Toggle("Čitanje i pisanje preko rclone (preporučeno)", isOn: $share.preferRclone)
                        if share.preferRclone && ShareMounter.rclonePath() == nil {
                            Text("rclone nije instaliran — instaliraj ga u Podešavanja → Alati. Bez njega FTP je samo za čitanje.")
                                .font(.caption).foregroundColor(.orange)
                        } else if !share.preferRclone {
                            Text("macOS ugrađeni FTP mount je samo za čitanje.").font(.caption).foregroundColor(.secondary)
                        }
                    }
                    if share.proto == .sftp && ShareMounter.rclonePath() == nil {
                        Text("SFTP zahteva rclone — instaliraj ga u Podešavanja → Alati.").font(.caption).foregroundColor(.orange)
                    }
                }
                Section("Prijava") {
                    TextField("Korisnik (prazno = gost)", text: $share.username)
                    if share.proto == .smb { TextField("Domen / radna grupa", text: $share.domain) }
                    SecureField("Lozinka", text: $password)
                    Toggle("Zapamti lozinku (Keychain)", isOn: $share.savePassword)
                }
                Section {
                    Toggle("Demontiraj posle završetka sesije", isOn: $share.unmountAfterSession)
                }
            }.formStyle(.grouped).themedBackground()
            Divider()
            HStack {
                Spacer()
                Button("Otkaži") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Sačuvaj") {
                    if share.savePassword && !password.isEmpty { Keychain.set(password, account: share.keychainAccount) }
                    if !share.savePassword { Keychain.delete(account: share.keychainAccount) }
                    done(share)
                }.keyboardShortcut(.defaultAction).disabled(share.host.isEmpty)
            }.padding()
        }
        .frame(width: 520, height: 560)
        .onAppear { password = Keychain.get(account: share.keychainAccount) ?? "" }
    }
}

// MARK: - Sertifikati

@available(macOS 13.0, *)
struct CertificatesView: View {
    @State private var hosts: [Certificates.KnownHost] = []
    @State private var cas: [URL] = []
    @State private var message = ""
    @State private var syncing = false

    var body: some View {
        Form {
            Section("Poverenje (CA) — sinhronizacija sa macOS Keychain-om") {
                Text("FreeRDP koristi svoj OpenSSL skup poverenih sertifikata. Sinhronizacija prenosi sve CA iz macOS Keychain-a (uključujući firmine sertifikate instalirane preko MDM-a) da bi RD Gateway i serveri sa firmenim sertifikatima radili bez upozorenja.")
                    .font(.caption).foregroundColor(.secondary)
                HStack {
                    Button(syncing ? L("Sinhronizujem…") : L("Sinhronizuj CA iz Keychain-a")) {
                        syncing = true
                        DispatchQueue.global().async {
                            let r = Certificates.syncKeychainCAs()
                            DispatchQueue.main.async { message = r.message; syncing = false }
                        }
                    }.disabled(syncing)
                    Button("Uvezi CA sertifikat…") { if let m = Certificates.importCA() { message = m; reload() } }
                    if let d = UserDefaults.standard.object(forKey: "caSyncDate") as? Date {
                        Text(LF("Poslednja: %@", d.formatted(date: .abbreviated, time: .shortened))).font(.caption).foregroundColor(.secondary)
                    }
                }
                ForEach(cas, id: \.self) { u in
                    HStack {
                        Image(systemName: "doc.badge.gearshape")
                        Text(u.lastPathComponent)
                        Spacer()
                        Button(role: .destructive) {
                            try? FileManager.default.removeItem(at: u)
                            message = Certificates.syncKeychainCAs().message
                            reload()
                        } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                    }
                }
                if !message.isEmpty { Text(message).font(.caption) }
            }
            Section("Zapamćeni serverski sertifikati") {
                if hosts.isEmpty { Text("Nema zapamćenih sertifikata.").foregroundColor(.secondary) }
                ForEach(hosts) { h in
                    HStack(alignment: .top) {
                        Image(systemName: "lock.shield")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(h.host):\(h.port)").bold()
                            Text(h.fingerprint).font(.caption.monospaced()).textSelection(.enabled)
                            if !h.subject.isEmpty { Text(h.subject).font(.caption).foregroundColor(.secondary) }
                        }
                        Spacer()
                        Button("Zaboravi") { Certificates.remove(h); reload() }
                    }
                }
                Text("Zaboravi sertifikat ako je server dobio novi — pri sledećem povezivanju biće ponovo ponuđen/zapamćen.")
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        .formStyle(.grouped)
        .toolbar { Button { reload() } label: { Label("Osveži", systemImage: "arrow.clockwise") } }
        .onAppear(perform: reload)
    }

    func reload() {
        hosts = Certificates.knownHosts()
        cas = Certificates.importedCAs()
    }
}

// MARK: - Podešavanja

@available(macOS 13.0, *)
struct SettingsView: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var installer = Installer.shared
    @State private var showProgress = false
    @State private var refresh = 0

    var body: some View {
        TabView {
            Form {
                Picker("Podrazumevani motor za nove konekcije", selection: $store.settings.defaultEngine) {
                    ForEach(Engine.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Potvrdi pre brisanja konekcije", isOn: $store.settings.confirmDelete)
                Toggle("Čuvaj logove sesija na disku", isOn: $store.settings.keepSessionLogs)
                HStack {
                    Text("Podaci aplikacije")
                    Spacer()
                    Button("Otvori folder") { NSWorkspace.shared.open(Store.supportDir) }
                }
            }.formStyle(.grouped).tabItem { Label("Opšte", systemImage: "gear") }

            AppearanceSettings().tabItem { Label("Izgled i jezik", systemImage: "paintbrush") }

            TraySettings().tabItem { Label("Traka menija", systemImage: "menubar.rectangle") }

            UpdateSettings().tabItem { Label("Ažuriranja", systemImage: "arrow.triangle.2.circlepath") }

            MaintenanceSettings().environmentObject(store)
                .tabItem { Label("Održavanje", systemImage: "cross.case") }

            Form {
                Section("FreeRDP (RDP motor)") {
                    LabeledContent("Pronađen", value: FreeRDP.binaryPath() ?? "—")
                    LabeledContent("Verzija", value: FreeRDP.version)
                    TextField("Ručna putanja (opciono)", text: $store.settings.freerdpPath, prompt: Text("/usr/local/bin/sdl-freerdp"))
                }
                Section("rclone (FTP/SFTP čitanje i pisanje)") {
                    LabeledContent("Pronađen", value: ShareMounter.rclonePath() ?? "—")
                    TextField("Ručna putanja (opciono)", text: $store.settings.rclonePath)
                }
                Section {
                    HStack {
                        Button("Instaliraj / ažuriraj FreeRDP") { install("freerdp") }
                        Button("Instaliraj rclone") { install("rclone") }
                    }.disabled(installer.isBusy)
                    if installer.isBusy {
                        HStack {
                            ProgressView(value: installer.fraction).frame(maxWidth: 220)
                            Text(LF("%@: paketi %d / %d", installer.formula, installer.installedCount, installer.required.count)).font(.caption)
                            Button("Prikaži napredak") { showProgress = true }
                        }
                    }
                }
            }.formStyle(.grouped).tabItem { Label("Alati", systemImage: "wrench.and.screwdriver") }
        }
        .frame(width: 680, height: 540)
        .sheet(isPresented: $showProgress) { InstallProgressView() }
        .id(refresh)
        .onReceive(NotificationCenter.default.publisher(for: .toolsChanged)) { _ in
            FreeRDP.resetVersionCache(); refresh += 1
        }
    }

    func install(_ f: String) {
        installer.start(f)
        showProgress = true
    }
}

@available(macOS 13.0, *)
struct TraySettings: View {
    @AppStorage(Tray.showKey) private var showInMenuBar = true
    @AppStorage(Tray.keepRunningKey) private var keepRunning = true
    @State private var loginItem = Tray.launchAtLogin

    var body: some View {
        Form {
            Section {
                Toggle("Prikaži ikonicu u traci menija", isOn: $showInMenuBar)
                Toggle("Ostani pokrenut u traci kad se zatvori prozor", isOn: $keepRunning)
                    .disabled(!showInMenuBar)
                Toggle("Pokreni pri prijavi na Mac", isOn: $loginItem)
                    .onChange(of: loginItem) { Tray.setLaunchAtLogin($0) }
            }
            Section {
                Text("Kada je prozor zatvoren, MacRDP nestaje iz Dock-a i čeka u traci menija. Ne koristi procesor i troši vrlo malo memorije dok ne pokreneš sesiju.")
                    .font(.caption).foregroundColor(.secondary)
            }
        }.formStyle(.grouped)
    }
}
