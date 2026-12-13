import SwiftUI

@available(macOS 13.0, *)
enum SidebarItem: Hashable {
    case all, recent, group(String), sessions, shares, certificates
}

@available(macOS 13.0, *)
struct ContentView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var sessions: SessionManager
    @State private var selection: SidebarItem? = .all
    @State private var editing: Connection?
    @State private var isNew = false
    @AppStorage(ThemeStyle.key) private var theme: ThemeStyle = .glossy

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("Konekcije") {
                    Label("Sve konekcije", systemImage: "desktopcomputer").tag(SidebarItem.all)
                    Label("Nedavno korišćene", systemImage: "clock").tag(SidebarItem.recent)
                    ForEach(store.groups, id: \.self) { g in
                        Label(g, systemImage: "folder").tag(SidebarItem.group(g))
                    }
                }
                Section("Alati") {
                    Label {
                        HStack {
                            Text("Aktivne sesije")
                            Spacer()
                            if !sessions.active.isEmpty {
                                Text("\(sessions.active.count)").font(.caption.bold())
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(Capsule().fill(Color.green.opacity(0.3)))
                            }
                        }
                    } icon: { Image(systemName: "play.display") }.tag(SidebarItem.sessions)
                    Label("Mrežni diskovi (SMB/FTP)", systemImage: "externaldrive.connected.to.line.below").tag(SidebarItem.shares)
                    Label("Sertifikati", systemImage: "checkmark.seal").tag(SidebarItem.certificates)
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
            .modifier(SidebarGlass())
        } detail: {
            Group {
                switch selection ?? .all {
                case .sessions: SessionsView()
                case .shares: SharesView()
                case .certificates: CertificatesView()
                case .all: ConnectionListView(filter: .all, edit: edit, add: add)
                case .recent: ConnectionListView(filter: .recent, edit: edit, add: add)
                case .group(let g): ConnectionListView(filter: .group(g), edit: edit, add: add)
                }
            }
            .themedBackground()
        }
        .background(WindowStyler(glossy: theme == .glossy))
        .sheet(item: $editing) { c in
            ConnectionEditor(connection: c, isNew: isNew) { saved in
                if let s = saved { store.upsert(s) }
                editing = nil
            }
            .environmentObject(store)
        }
        .onReceive(NotificationCenter.default.publisher(for: .newConnection)) { _ in add() }
        .overlay(alignment: .bottom) { FreeRDPMissingBanner() }
    }

    func add() {
        var c = Connection()
        c.engine = store.settings.defaultEngine
        if case .group(let g) = selection { c.group = g }
        isNew = true
        editing = c
    }

    func edit(_ c: Connection) {
        isNew = false
        editing = c
    }
}

@available(macOS 13.0, *)
struct FreeRDPMissingBanner: View {
    @ObservedObject private var installer = Installer.shared
    @State private var installed = FreeRDP.binaryPath() != nil
    @State private var showProgress = false
    var body: some View {
        Group {
            if !installed {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                    if installer.isBusy && installer.formula == "freerdp" {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(LF("Instaliram FreeRDP — paketi %d / %d", installer.installedCount, installer.required.count))
                            ProgressView(value: installer.fraction).frame(maxWidth: 320)
                        }
                    } else {
                        Text("FreeRDP motor nije pronađen. Instaliraj ga (Homebrew) ili koristi Microsoft Windows App kao motor.")
                    }
                    Spacer()
                    Button(installer.isBusy ? L("Prikaži napredak") : L("Instaliraj FreeRDP")) {
                        if !installer.isBusy { installer.start("freerdp") }
                        showProgress = true
                    }.disabled(FreeRDP.brewPath() == nil && Installer.script(for: "freerdp") == nil)
                }
                .padding(10)
                .glass(cornerRadius: 12)
                .padding()
            }
        }
        .sheet(isPresented: $showProgress) { InstallProgressView() }
        .onReceive(NotificationCenter.default.publisher(for: .toolsChanged)) { _ in
            installed = FreeRDP.binaryPath() != nil
            FreeRDP.resetVersionCache()
        }
    }
}

// MARK: - Lista konekcija

@available(macOS 13.0, *)
enum ConnFilter { case all, recent, group(String) }

@available(macOS 13.0, *)
struct ConnectionListView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var sessions: SessionManager
    let filter: ConnFilter
    let edit: (Connection) -> Void
    let add: () -> Void
    @State private var search = ""
    @State private var selected: Connection.ID?
    @State private var toDelete: Connection?
    @State private var asGrid = true

    var items: [Connection] {
        var list = store.connections
        switch filter {
        case .all: list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .recent:
            list = list.filter { $0.lastConnected != nil }
                .sorted { ($0.lastConnected ?? .distantPast) > ($1.lastConnected ?? .distantPast) }
        case .group(let g):
            list = list.filter { $0.group == g }
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        if !search.isEmpty {
            list = list.filter {
                $0.name.localizedCaseInsensitiveContains(search) || $0.host.localizedCaseInsensitiveContains(search)
                    || $0.username.localizedCaseInsensitiveContains(search) || $0.group.localizedCaseInsensitiveContains(search)
            }
        }
        return list
    }

    var body: some View {
        Group {
            if store.connections.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "desktopcomputer").font(.system(size: 54)).foregroundColor(.secondary)
                    Text("Nema sačuvanih konekcija").font(.title2)
                    Text("Dodaj PC ili uvezi postojeći .rdp fajl.").foregroundColor(.secondary)
                    HStack {
                        Button("Dodaj PC", action: add).primaryButton()
                        Button("Uvezi .rdp…") { RDPFile.importFiles().forEach { store.upsert($0) } }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if asGrid {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 280), spacing: 16)], spacing: 16) {
                        ForEach(items) { c in
                            ConnectionCard(connection: c, connected: sessions.isConnected(c), selected: selected == c.id)
                                .onTapGesture(count: 2) { sessions.connect(c) }
                                .simultaneousGesture(TapGesture().onEnded { selected = c.id })
                                .contextMenu { menu(c) }
                        }
                    }.padding()
                }
            } else {
                Table(items, selection: $selected) {
                    TableColumn("Ime") { c in
                        HStack {
                            Circle().fill(sessions.isConnected(c) ? .green : .clear).frame(width: 8, height: 8)
                            Text(c.name)
                        }
                    }
                    TableColumn("Adresa") { Text($0.displayHost) }
                    TableColumn("Korisnik") { c in Text(c.domain.isEmpty ? c.username : "\(c.domain)\\\(c.username)") }
                    TableColumn("Grupa") { Text($0.group) }
                    TableColumn("Poslednji put") { c in
                        Text(c.lastConnected.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "—")
                    }
                }
                .contextMenu(forSelectionType: Connection.ID.self) { ids in
                    if let id = ids.first, let c = store.connections.first(where: { $0.id == id }) { menu(c) }
                } primaryAction: { ids in
                    if let id = ids.first, let c = store.connections.first(where: { $0.id == id }) { sessions.connect(c) }
                }
            }
        }
        .searchable(text: $search, prompt: "Pretraga konekcija")
        .toolbar {
            ToolbarItemGroup {
                Picker("Prikaz", selection: $asGrid) {
                    Image(systemName: "square.grid.2x2").tag(true)
                    Image(systemName: "list.bullet").tag(false)
                }.pickerStyle(.segmented)
                Button { RDPFile.importFiles().forEach { store.upsert($0) } } label: {
                    Label("Uvezi .rdp", systemImage: "square.and.arrow.down")
                }.help("Uvezi .rdp fajl(ove)")
                Button(action: add) { Label("Dodaj PC", systemImage: "plus") }.help("Dodaj novu konekciju (⌘N)")
            }
        }
        .confirmationDialog(LF("Obrisati konekciju „%@“?", toDelete?.name ?? ""), isPresented: Binding(
            get: { toDelete != nil }, set: { if !$0 { toDelete = nil } })) {
            Button("Obriši", role: .destructive) { if let c = toDelete { store.delete(c) }; toDelete = nil }
        } message: { Text("Konekcija i njena sačuvana lozinka biće uklonjeni.") }
    }

    @ViewBuilder func menu(_ c: Connection) -> some View {
        Button("Poveži") { sessions.connect(c) }
        Button("Poveži sa drugim korisnikom/lozinkom…") {
            if let p = sessions.promptPassword(for: c) { sessions.connect(c, passwordOverride: p.password) }
        }
        Divider()
        Button("Izmeni…") { edit(c) }
        Button("Dupliraj") { _ = store.duplicate(c) }
        Button("Izvezi kao .rdp…") { RDPFile.exportFile(c) }
        Divider()
        Button("Obriši…", role: .destructive) {
            if store.settings.confirmDelete { toDelete = c } else { store.delete(c) }
        }
    }
}

@available(macOS 13.0, *)
struct ConnectionCard: View {
    let connection: Connection
    let connected: Bool
    let selected: Bool
    @EnvironmentObject var sessions: SessionManager
    @State private var hover = false
    @AppStorage(ThemeStyle.key) private var theme: ThemeStyle = .glossy
    @AppStorage(Accent.key) private var accent: Accent = .ocean

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LinearGradient(colors: theme == .glossy ? accent.colors
                                            : [Color.accentColor.opacity(0.75), Color.accentColor.opacity(0.35)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(LinearGradient(colors: [.white.opacity(theme == .glossy ? 0.4 : 0), .clear],
                                                 startPoint: .top, endPoint: .center))
                    )
                    .frame(height: 110)
                    .overlay(Image(systemName: connection.engine == .windowsApp ? "macwindow.on.rectangle" : "display")
                        .font(.system(size: 40)).foregroundColor(.white.opacity(0.9)))
                if connected {
                    Label("Povezano", systemImage: "circle.fill").font(.caption2.bold())
                        .padding(4).background(.green.opacity(0.85), in: Capsule()).foregroundColor(.white).padding(6)
                }
                if hover {
                    Button { sessions.connect(connection) } label: {
                        Image(systemName: "play.circle.fill").font(.system(size: 30)).foregroundColor(.white)
                    }.buttonStyle(.plain).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Text(connection.name).font(.headline).lineLimit(1)
            Text(connection.displayHost).font(.caption).foregroundColor(.secondary).lineLimit(1)
            HStack(spacing: 6) {
                if !connection.username.isEmpty {
                    Label(connection.username, systemImage: "person").lineLimit(1)
                }
                if connection.monitorMode != .single { Image(systemName: "rectangle.split.2x1").help("Više monitora") }
                if connection.dynamicResolution { Image(systemName: "arrow.up.left.and.arrow.down.right").help("Dinamička rezolucija") }
                if !connection.shareIDs.isEmpty { Image(systemName: "externaldrive.connected.to.line.below").help("Mrežni diskovi") }
                if connection.gatewayUsage != .none { Image(systemName: "network.badge.shield.half.filled").help("Gateway") }
            }.font(.caption2).foregroundColor(.secondary)
        }
        .padding(10)
        .modifier(CardBackground(glossy: theme == .glossy, selected: selected))
        .scaleEffect(hover && theme == .glossy ? 1.03 : 1)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hover)
        .onHover { hover = $0 }
        .help("Dupli klik za povezivanje")
    }
}

@available(macOS 13.0, *)
struct CardBackground: ViewModifier {
    let glossy: Bool
    let selected: Bool
    func body(content: Content) -> some View {
        if glossy {
            content.glass(cornerRadius: 16, highlighted: selected)
        } else {
            content
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: selected ? 2 : 1))
        }
    }
}

@available(macOS 13.0, *)
struct SidebarGlass: ViewModifier {
    @AppStorage(ThemeStyle.key) private var theme: ThemeStyle = .glossy
    func body(content: Content) -> some View {
        if theme == .glossy {
            content.scrollContentBackground(.hidden).background(.ultraThinMaterial)
        } else {
            content
        }
    }
}
