import SwiftUI

@available(macOS 13.0, *)
struct ConnectionEditor: View {
    @EnvironmentObject var store: Store
    @State var connection: Connection
    let isNew: Bool
    let done: (Connection?) -> Void

    @State private var password = ""
    @State private var gwPassword = ""
    @State private var tab = 0
    @State private var monitors: [FreeRDP.Monitor] = []
    @State private var certMessage = ""
    @State private var fetchingCert = false

    init(connection: Connection, isNew: Bool, done: @escaping (Connection?) -> Void) {
        _connection = State(initialValue: connection)
        self.isNew = isNew
        self.done = done
    }

    var valid: Bool { !connection.host.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "display").font(.title)
                VStack(alignment: .leading) {
                    Text(isNew ? L("Dodaj PC") : LF("Izmeni: %@", connection.name)).font(.title2.bold())
                    Text(connection.host.isEmpty ? L("Unesi adresu servera") : connection.displayHost).foregroundColor(.secondary)
                }
                Spacer()
            }.padding()

            TabView(selection: $tab) {
                general.tabItem { Text("Opšte") }.tag(0)
                display.tabItem { Text("Ekran") }.tag(1)
                resources.tabItem { Text("Lokalni resursi") }.tag(2)
                experience.tabItem { Text("Iskustvo") }.tag(3)
                gateway.tabItem { Text("Gateway") }.tag(4)
                security.tabItem { Text("Bezbednost") }.tag(5)
                advanced.tabItem { Text("Napredno") }.tag(6)
            }
            .padding(.horizontal)

            Divider()
            HStack {
                if !isNew {
                    Button("Izvezi .rdp…") { RDPFile.exportFile(connection) }
                }
                Spacer()
                Button("Otkaži") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Sačuvaj i poveži") { save(); SessionManager.shared.connect(connection) }
                    .disabled(!valid)
                Button(isNew ? "Dodaj" : "Sačuvaj") { save() }
                    .keyboardShortcut(.defaultAction).disabled(!valid).primaryButton()
            }.padding()
        }
        .themedBackground()
        .frame(minWidth: 720, idealWidth: 720, minHeight: 480, idealHeight: 600, maxHeight: 900)
        .onAppear {
            password = Keychain.get(account: connection.keychainAccount) ?? ""
            gwPassword = Keychain.get(account: connection.gatewayKeychainAccount) ?? ""
            DispatchQueue.global().async {
                let m = FreeRDP.monitors()
                DispatchQueue.main.async { monitors = m }
            }
        }
    }

    func save() {
        connection.host = connection.host.trimmingCharacters(in: .whitespaces)
        if connection.name.isEmpty || connection.name == "Nova konekcija" || connection.name == L("Nova konekcija") { connection.name = connection.host }
        // "host:port" u polju adrese
        if !connection.host.contains("["), connection.host.filter({ $0 == ":" }).count == 1 {
            let p = connection.host.split(separator: ":")
            if let port = Int(p[1]) { connection.host = String(p[0]); connection.port = port }
        }
        if connection.savePassword && !password.isEmpty { Keychain.set(password, account: connection.keychainAccount) }
        else if !connection.savePassword { Keychain.delete(account: connection.keychainAccount) }
        if !gwPassword.isEmpty { Keychain.set(gwPassword, account: connection.gatewayKeychainAccount) }
        else { Keychain.delete(account: connection.gatewayKeychainAccount) }
        done(connection)
    }

    // MARK: - Tabovi

    var general: some View {
        Form {
            Section {
                TextField("Ime PC-a / adresa", text: $connection.host, prompt: Text("npr. 192.168.1.50 ili server.firma.local"))
                TextField("Port", value: $connection.port, format: .number.grouping(.never))
                TextField("Prikazano ime", text: $connection.name)
                Picker("Grupa", selection: $connection.group) {
                    Text("Bez grupe").tag("")
                    ForEach(store.groups, id: \.self) { Text($0).tag($0) }
                    if !connection.group.isEmpty && !store.groups.contains(connection.group) {
                        Text(connection.group).tag(connection.group)
                    }
                }
                TextField("Nova grupa", text: $connection.group, prompt: Text("ili upiši novu grupu"))
            }
            Section("Korisnički nalog") {
                TextField("Korisničko ime", text: $connection.username, prompt: Text("korisnik ili DOMEN\\korisnik ili user@domen"))
                    .onChange(of: connection.username) { v in
                        if let r = v.range(of: "\\") {
                            connection.domain = String(v[..<r.lowerBound])
                            connection.username = String(v[r.upperBound...])
                        }
                    }
                TextField("Domen", text: $connection.domain)
                SecureField("Lozinka", text: $password)
                Toggle("Zapamti lozinku (macOS Keychain)", isOn: $connection.savePassword)
            }
            Section("Motor") {
                Picker("Poveži pomoću", selection: $connection.engine) {
                    ForEach(Engine.allCases) { Text($0.title).tag($0) }
                }
                if connection.engine == .windowsApp {
                    Text("Konekcija se otvara u Microsoft Windows App preko .rdp fajla. Lozinku, mrežne diskove i sertifikate tada vodi Windows App.")
                        .font(.caption).foregroundColor(.secondary)
                }
                Toggle("Administratorska sesija (/admin, console)", isOn: $connection.adminSession)
            }
            Section("Beleške") {
                TextEditor(text: $connection.notes).frame(height: 50)
            }
        }.formStyle(.grouped).scrollContentBackground(.hidden)
    }

    var display: some View {
        Form {
            Section("Prikaz") {
                Picker("Režim", selection: $connection.displayMode) {
                    ForEach(DisplayMode.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
                Picker("Rezolucija", selection: $connection.resolutionMode) {
                    ForEach(ResolutionMode.allCases) { Text($0.title).tag($0) }
                }
                if connection.resolutionMode == .fixed {
                    Picker("Predefinisano", selection: Binding(
                        get: { "\(connection.width)x\(connection.height)" },
                        set: { v in let p = v.split(separator: "x"); connection.width = Int(p[0])!; connection.height = Int(p[1])! })) {
                        ForEach(Self.presets, id: \.self) { Text($0.replacingOccurrences(of: "x", with: " × ")).tag($0) }
                        if !Self.presets.contains("\(connection.width)x\(connection.height)") {
                            Text("Prilagođeno").tag("\(connection.width)x\(connection.height)")
                        }
                    }
                    HStack {
                        TextField("Širina", value: $connection.width, format: .number.grouping(.never))
                        Text("×")
                        TextField("Visina", value: $connection.height, format: .number.grouping(.never))
                    }
                }
                if connection.resolutionMode == .percent {
                    Stepper(LF("Veličina: %d%% ekrana", connection.percent), value: $connection.percent, in: 30...100, step: 5)
                }
                Toggle("Retina / HiDPI (puna rezolucija piksela)", isOn: $connection.retina)
                Picker("Dubina boja", selection: $connection.colorDepth) {
                    ForEach(ColorDepth.allCases) { Text($0.label).tag($0) }
                }
            }
            Section("Prilagođavanje rezolucije") {
                Toggle("Dinamička rezolucija (Windows prati veličinu prozora)", isOn: $connection.dynamicResolution)
                    .onChange(of: connection.dynamicResolution) { if $0 { connection.smartSizing = false } }
                Toggle("Smart sizing (skaliraj sliku umesto promene rezolucije)", isOn: $connection.smartSizing)
                    .disabled(connection.dynamicResolution)
                Picker("Skaliranje Windows desktopa", selection: $connection.desktopScale) {
                    ForEach([100, 125, 150, 175, 200, 250, 300], id: \.self) { Text("\($0)%").tag($0) }
                }
                Text("Za Retina ekrane: 200% daje oštar tekst normalne veličine; 100% daje maksimalan radni prostor.")
                    .font(.caption).foregroundColor(.secondary)
                if connection.displayMode == .window {
                    Toggle("Koristi samo radnu površinu (bez Dock-a i menija)", isOn: $connection.useWorkArea)
                    Toggle("Okvir prozora", isOn: $connection.windowDecorations)
                }
            }
            Section("Monitori") {
                Picker("Monitori", selection: $connection.monitorMode) {
                    ForEach(MonitorMode.allCases) { Text($0.title).tag($0) }
                }
                if connection.monitorMode == .selected {
                    if monitors.isEmpty { ProgressView().controlSize(.small) }
                    ForEach(monitors) { m in
                        Toggle(m.label, isOn: Binding(
                            get: { connection.selectedMonitors.contains(m.id) },
                            set: { on in
                                connection.selectedMonitors.removeAll { $0 == m.id }
                                if on { connection.selectedMonitors.append(m.id) }
                            }))
                    }
                } else if !monitors.isEmpty {
                    Text(L("Detektovano:") + " " + monitors.map { "\($0.width)×\($0.height)" }.joined(separator: ", "))
                        .font(.caption).foregroundColor(.secondary)
                }
                if connection.monitorMode != .single && connection.displayMode == .window {
                    Text("Više monitora radi samo u režimu Pun ekran — biće uključen automatski.")
                        .font(.caption).foregroundColor(.orange)
                }
            }
        }
        .formStyle(.grouped).scrollContentBackground(.hidden)
        .onChange(of: connection.monitorMode) { m in
            if m != .single { connection.displayMode = .fullscreen }
        }
    }

    static let presets = ["1280x720", "1280x800", "1366x768", "1440x900", "1600x900", "1680x1050", "1920x1080",
                          "1920x1200", "2048x1152", "2560x1080", "2560x1440", "2560x1600", "2880x1800",
                          "3024x1964", "3440x1440", "3456x2234", "3840x1600", "3840x2160", "5120x1440", "5120x2160", "5120x2880"]

    var resources: some View {
        Form {
            Section("Clipboard (kopiraj / nalepi)") {
                Picker("Smer", selection: $connection.clipboard) {
                    ForEach(ClipboardDirection.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Kopiranje fajlova preko clipboard-a", isOn: $connection.clipboardFiles)
                    .disabled(connection.clipboard == .off)
            }
            Section("Zvuk") {
                Picker("Zvuk sa udaljenog računara", selection: $connection.audio) {
                    ForEach(AudioMode.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Mikrofon (snimanje sa Mac-a)", isOn: $connection.microphone)
            }
            Section("Lokalni folderi kao diskovi") {
                Toggle("Prosledi Home folder", isOn: $connection.redirectHome)
                Toggle("Prosledi sve montirane diskove (/Volumes)", isOn: $connection.redirectAllDrives)
                ForEach($connection.localDrives) { $d in
                    HStack {
                        TextField("Ime", text: $d.name).frame(width: 110)
                        Text(d.path).lineLimit(1).truncationMode(.middle).foregroundColor(.secondary)
                        Spacer()
                        Button { connection.localDrives.removeAll { $0.id == d.id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                Button("Dodaj folder…") {
                    let p = NSOpenPanel()
                    p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = true
                    if p.runModal() == .OK {
                        for u in p.urls { connection.localDrives.append(LocalDrive(name: u.lastPathComponent, path: u.path)) }
                    }
                }
            }
            Section("Mrežni diskovi (SMB / FTP / SFTP / WebDAV)") {
                if store.shares.isEmpty {
                    Text("Nema definisanih share-ova. Dodaj ih u bočnom meniju → Mrežni diskovi.")
                        .font(.caption).foregroundColor(.secondary)
                }
                ForEach(store.shares) { s in
                    Toggle(isOn: Binding(
                        get: { connection.shareIDs.contains(s.id) },
                        set: { on in
                            connection.shareIDs.removeAll { $0 == s.id }
                            if on { connection.shareIDs.append(s.id) }
                        })) {
                        VStack(alignment: .leading) {
                            Text("\(s.name)  [\(s.proto.rawValue)]")
                            Text("\(s.host)\(s.path.hasPrefix("/") ? "" : "/")\(s.path) → \\\\tsclient\\\(s.redirectName)")
                                .font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
                Text("Share se automatski montira na Mac-u pre povezivanja i pojavljuje se u Windows Explorer-u kao disk.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section("Ostali uređaji") {
                Toggle("Štampači", isOn: $connection.printers)
                Toggle("Smart kartice", isOn: $connection.smartcards)
                Toggle("USB uređaji (eksperimentalno)", isOn: $connection.usbRedirection)
            }
            Section("Tastatura") {
                Picker("Raspored", selection: $connection.keyboardLayout) {
                    Text("Automatski").tag("")
                    ForEach(Self.layouts, id: \.1) { Text(L($0.0)).tag($0.1) }
                }
                Toggle("Unicode unos (bolja podrška za č ć š đ ž)", isOn: $connection.unicodeKeyboard)
                Toggle("Hvataj sve prečice (⌘Tab, itd.) u punom ekranu", isOn: $connection.grabKeyboard)
            }
        }.formStyle(.grouped).scrollContentBackground(.hidden)
    }

    static let layouts: [(String, String)] = [
        ("Engleski (US)", "0x00000409"), ("Engleski (UK)", "0x00000809"),
        ("Srpski latinica", "0x0000081A"), ("Srpski ćirilica", "0x00000C1A"),
        ("Hrvatski", "0x0000041A"), ("Bosanski", "0x0000141A"), ("Slovenački", "0x00000424"),
        ("Nemački", "0x00000407"), ("Francuski", "0x0000040C"), ("Italijanski", "0x00000410"), ("Španski", "0x0000040A"),
    ]

    var experience: some View {
        Form {
            Section("Putovanje / mobilni hotspot") {
                Picker("Putni režim", selection: $connection.travelMode) {
                    ForEach(TravelMode.allCases) { Text($0.title).tag($0) }
                }
                Text("Kad je uključen, sesija koristi štedljivu grafiku (H.264/AVC420, bez efekata), duži timeout i neograničeno ponovno povezivanje; kad nestane signala (tunel, voz), čeka da se mreža vrati pa se sama poveže. Automatski se uključuje na iPhone/Android hotspotu, USB tethering-u i u Low Data Mode-u. Sačuvana podešavanja ostaju ista.")
                    .font(.caption).foregroundColor(.secondary)
                HStack {
                    Image(systemName: NetworkWatch.shared.isMobile ? "antenna.radiowaves.left.and.right" : "wifi")
                    Text(L("Trenutna mreža:") + " " + NetworkWatch.shared.summary)
                    Spacer()
                    if NetworkWatch.shared.travelActive(for: connection) {
                        Text("Putni režim aktivan").foregroundColor(.orange)
                    }
                }.font(.caption)
            }
            Section("Veza") {
                Picker("Tip veze", selection: $connection.network) {
                    ForEach(NetworkType.allCases) { Text($0.label).tag($0) }
                }
                Picker("Grafički kodek", selection: $connection.codec) {
                    ForEach(GraphicsCodec.allCases) { Text($0.title).tag($0) }
                }
                Text("Za editovanje slika/videa izaberi AVC444 (pun kolor bez zamućenja teksta). Ako server nema GPU ili vidiš artefakte, izaberi GFX Progressive.")
                    .font(.caption).foregroundColor(.secondary)
                Toggle("Kompresija", isOn: $connection.compression)
                Toggle("Potvrda frejmova (glatkije na sporoj mreži)", isOn: $connection.framesAck)
            }
            Section("Vizuelni efekti") {
                Toggle("Pozadina desktopa", isOn: $connection.showWallpaper)
                Toggle("Font smoothing (ClearType)", isOn: $connection.fontSmoothing)
                Toggle("Desktop kompozicija (Aero)", isOn: $connection.desktopComposition)
                Toggle("Prikaži sadržaj prozora pri pomeranju", isOn: $connection.showWindowContents)
                Toggle("Animacije menija i prozora", isOn: $connection.menuAnimations)
                Toggle("Vizuelni stilovi (teme)", isOn: $connection.visualStyles)
            }
            Section("Keširanje") {
                Toggle("Bitmap keš", isOn: $connection.bitmapCache)
            }
            Section("Stabilnost") {
                Toggle("Automatsko ponovno povezivanje (protokol)", isOn: $connection.autoReconnect)
                Stepper(LF("Maks. pokušaja: %d", connection.reconnectRetries), value: $connection.reconnectRetries, in: 1...1000, step: 5)
                    .disabled(!connection.autoReconnect)
                Toggle("Ponovo pokreni sesiju ako veza potpuno pukne", isOn: $connection.appRelaunchOnDrop)
                Stepper(LF("Timeout povezivanja: %d s", connection.timeoutMs / 1000), value: $connection.timeoutMs, in: 5000...300000, step: 5000)
            }
        }.formStyle(.grouped).scrollContentBackground(.hidden)
    }

    var gateway: some View {
        Form {
            Section("Remote Desktop Gateway") {
                Picker("Korišćenje", selection: $connection.gatewayUsage) {
                    ForEach(GatewayUsage.allCases) { Text($0.title).tag($0) }
                }
                if connection.gatewayUsage != .none {
                    TextField("Gateway server", text: $connection.gatewayHost, prompt: Text("rdgw.firma.com"))
                    TextField("Port", value: $connection.gatewayPort, format: .number.grouping(.never))
                    Picker("Transport", selection: $connection.gatewayTransport) {
                        ForEach(GatewayTransport.allCases) { Text($0.rawValue.uppercased()).tag($0) }
                    }
                    Toggle("Koristi iste kredencijale kao za PC", isOn: $connection.gatewaySameCredentials)
                    if !connection.gatewaySameCredentials {
                        TextField("Korisnik", text: $connection.gatewayUser)
                        TextField("Domen", text: $connection.gatewayDomain)
                        SecureField("Lozinka", text: $gwPassword)
                    }
                }
            }
        }.formStyle(.grouped).scrollContentBackground(.hidden)
    }

    var security: some View {
        Form {
            Section("Autentifikacija") {
                Picker("Bezbednosni sloj", selection: $connection.security) {
                    ForEach(SecurityMode.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Restricted Admin režim", isOn: $connection.restrictedAdmin)
            }
            Section("Sertifikat servera") {
                Picker("Provera sertifikata", selection: $connection.certMode) {
                    ForEach(CertMode.allCases) { Text($0.title).tag($0) }
                }
                if connection.certMode == .pinned {
                    TextField("SHA-256 otisak", text: $connection.pinnedFingerprint, prompt: Text("AA:BB:CC:…"))
                        .font(.system(.body, design: .monospaced))
                }
                HStack {
                    Button(fetchingCert ? L("Preuzimam…") : L("Sinhronizuj sertifikat sa servera")) {
                        fetchingCert = true
                        certMessage = ""
                        Certificates.fetchServerCertificate(for: connection, password: password.isEmpty ? nil : password) { msg in
                            certMessage = msg
                            fetchingCert = false
                            if let fp = Certificates.knownHosts().first(where: { $0.host == connection.host && $0.port == connection.port })?.fingerprint,
                               connection.certMode == .pinned || connection.pinnedFingerprint.isEmpty {
                                connection.pinnedFingerprint = fp
                            }
                        }
                    }.disabled(fetchingCert || connection.host.isEmpty || FreeRDP.binaryPath() == nil)
                    Button("Zaboravi zapamćeni sertifikat") {
                        Certificates.removeAll(host: connection.host, port: connection.port)
                        certMessage = LF("Zapamćeni sertifikat za %@ je obrisan. Biće ponovo preuzet pri sledećem povezivanju.", connection.displayHost)
                    }.disabled(connection.host.isEmpty)
                }
                if !certMessage.isEmpty {
                    Text(certMessage).font(.caption.monospaced()).textSelection(.enabled)
                }
                Text("Ako se server sertifikat promeni (obnova, novi server), konekcija može da padne. „Sinhronizuj“ preuzima novi sertifikat i pamti ga.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section("TLS") {
                Picker("TLS nivo bezbednosti", selection: $connection.tlsSecLevel) {
                    Text("Podrazumevano").tag(-1)
                    Text("0 — stari serveri (Windows 7 / 2008)").tag(0)
                    Text("1").tag(1)
                    Text("2").tag(2)
                }
            }
        }.formStyle(.grouped).scrollContentBackground(.hidden)
    }

    var advanced: some View {
        Form {
            Section("Pokretanje") {
                TextField("Pokreni program pri povezivanju", text: $connection.shell, prompt: Text("npr. C:\\Program Files\\App\\app.exe"))
                TextField("Radni folder", text: $connection.workingDir)
                TextField("Load balance info", text: $connection.loadBalanceInfo)
            }
            Section("Dodatni FreeRDP argumenti") {
                TextField("Argumenti", text: $connection.extraArgs, prompt: Text("npr. /gdi:hw +multitouch"), axis: .vertical)
                    .font(.system(.body, design: .monospaced))
            }
            Section("Pregled komande") {
                Text((["sdl-freerdp"] + FreeRDP.redacted(FreeRDP.arguments(for: connection, password: password.isEmpty ? nil : "x",
                                                                       gatewayPassword: nil,
                                                                       mountedShares: connection.shareIDs.compactMap { id in
                    store.share(id).map { (name: $0.redirectName, path: ShareMounter.shared.mountPoint(for: $0).path) }
                }))).joined(separator: " "))
                .font(.caption.monospaced()).textSelection(.enabled)
            }
        }.formStyle(.grouped).scrollContentBackground(.hidden)
    }
}
