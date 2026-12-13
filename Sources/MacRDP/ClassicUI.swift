import AppKit
import Combine

// Klasičan (AppKit) interfejs za macOS 10.15, 11 i 12.
// Koristi iste podatke (Store), isti RDP motor (SessionManager/FreeRDP), Keychain i Updater kao
// SwiftUI interfejs na macOS 13+. Bez API-ja novijih od macOS 10.15.

// MARK: - Pokretanje

enum ClassicApp {
    private static var delegate: ClassicAppDelegate?

    static func run() {
        let app = NSApplication.shared
        let d = ClassicAppDelegate()
        delegate = d
        app.delegate = d
        app.run()
    }
}

final class ClassicAppDelegate: AppDelegate {
    override func applicationDidFinishLaunching(_ notification: Notification) {
        ClassicUI.shared.buildMainMenu()
        super.applicationDidFinishLaunching(notification)
        ClassicUI.shared.start()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { ClassicUI.shared.showMain() }
        return true
    }
}

// MARK: - Koordinator

final class ClassicUI: NSObject, NSMenuDelegate {
    static let shared = ClassicUI()

    private var mainWindow: ClassicMainWindow?
    private var settingsWindow: ClassicSettingsWindow?
    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()

    func start() {
        updateStatusItem()
        showMain()
    }

    func showMain() {
        Tray.becomeRegular()
        if mainWindow == nil { mainWindow = ClassicMainWindow() }
        mainWindow?.showWindow(nil)
        mainWindow?.window?.makeKeyAndOrderFront(nil)
    }

    func showSettings() {
        Tray.becomeRegular()
        if settingsWindow == nil { settingsWindow = ClassicSettingsWindow() }
        settingsWindow?.showWindow(nil)
        settingsWindow?.window?.makeKeyAndOrderFront(nil)
    }

    func newConnection() {
        showMain()
        mainWindow?.addConnection(nil)
    }

    func importRDP() {
        RDPFile.importFiles().forEach { Store.shared.upsert($0) }
    }

    // MARK: Glavni meni

    func buildMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L("O aplikaciji MacRDP"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(item(L("Proveri ažuriranja…"), #selector(checkUpdates)))
        appMenu.addItem(.separator())
        appMenu.addItem(item(L("Podešavanja…"), #selector(openSettings), ","))
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("Sakrij MacRDP"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: L("Sakrij ostale"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: L("Prikaži sve"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("Zatvori MacRDP"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let fileMenu = NSMenu(title: L("Fajl"))
        fileMenu.addItem(item(L("Nova konekcija"), #selector(newConnectionAction), "n"))
        fileMenu.addItem(item(L("Uvezi .rdp fajl…"), #selector(importAction), "o"))
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: L("Zatvori prozor"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        main.addItem(submenu(fileMenu))

        let editMenu = NSMenu(title: L("Izmeni"))
        editMenu.addItem(withTitle: L("Poništi"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: L("Ponovi"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L("Iseci"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L("Kopiraj"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L("Nalepi"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L("Izaberi sve"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        main.addItem(submenu(editMenu))

        let sessMenu = NSMenu(title: L("Sesije"))
        let all = item(L("Prekini sve sesije"), #selector(disconnectAll), "d")
        all.keyEquivalentModifierMask = [.command, .shift]
        sessMenu.addItem(all)
        sessMenu.addItem(item(L("Očisti završene sesije"), #selector(clearFinished)))
        main.addItem(submenu(sessMenu))

        let winMenu = NSMenu(title: L("Prozor"))
        winMenu.addItem(withTitle: L("Umanji"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winMenu.addItem(item(L("MacRDP"), #selector(showMainAction), "1"))
        main.addItem(submenu(winMenu))
        NSApp.windowsMenu = winMenu

        NSApp.mainMenu = main
    }

    private func item(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    private func submenu(_ m: NSMenu) -> NSMenuItem {
        let i = NSMenuItem(title: m.title, action: nil, keyEquivalent: "")
        i.submenu = m
        return i
    }

    @objc func checkUpdates() { Updater.shared.check(interactive: true) }
    @objc func openSettings() { showSettings() }
    @objc func newConnectionAction() { newConnection() }
    @objc func importAction() { importRDP() }
    @objc func disconnectAll() { SessionManager.shared.disconnectAll() }
    @objc func clearFinished() { SessionManager.shared.clearFinished() }
    @objc func showMainAction() { showMain() }
    @objc func quit() { NSApp.terminate(nil) }

    // MARK: Traka menija

    func updateStatusItem() {
        if Tray.showInMenuBar {
            guard statusItem == nil else { return }
            let s = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            s.button?.image = ClassicUI.trayImage()
            s.button?.toolTip = "MacRDP"
            statusMenu.delegate = self
            s.menu = statusMenu
            statusItem = s
        } else if let s = statusItem {
            NSStatusBar.system.removeStatusItem(s)
            statusItem = nil
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let store = Store.shared, sm = SessionManager.shared
        let conns = store.connections.sorted {
            ($0.lastConnected ?? .distantPast, $1.name) > ($1.lastConnected ?? .distantPast, $0.name)
        }
        if conns.isEmpty {
            let e = NSMenuItem(title: L("Nema sačuvanih konekcija"), action: nil, keyEquivalent: "")
            e.isEnabled = false
            menu.addItem(e)
        } else {
            let h = NSMenuItem(title: L("Konekcije"), action: nil, keyEquivalent: "")
            h.isEnabled = false
            menu.addItem(h)
            for c in conns.prefix(15) {
                let i = NSMenuItem(title: c.name, action: #selector(trayConnect(_:)), keyEquivalent: "")
                i.target = self
                i.representedObject = c.id
                if sm.isConnected(c) { i.state = .on }
                menu.addItem(i)
            }
        }
        let active = sm.active
        if !active.isEmpty {
            menu.addItem(.separator())
            let h = NSMenuItem(title: L("Aktivne sesije"), action: nil, keyEquivalent: "")
            h.isEnabled = false
            menu.addItem(h)
            for s in active {
                let i = NSMenuItem(title: "\(s.connection.name) — \(s.state.label)", action: nil, keyEquivalent: "")
                let sub = NSMenu()
                let show = NSMenuItem(title: L("Prikaži"), action: #selector(trayShowSession(_:)), keyEquivalent: "")
                show.target = self; show.representedObject = s.id
                let stop = NSMenuItem(title: L("Prekini"), action: #selector(trayStopSession(_:)), keyEquivalent: "")
                stop.target = self; stop.representedObject = s.id
                sub.addItem(show); sub.addItem(stop)
                i.submenu = sub
                menu.addItem(i)
            }
        }
        menu.addItem(.separator())
        menu.addItem(item(L("Otvori MacRDP"), #selector(showMainAction)))
        menu.addItem(item(L("Nova konekcija…"), #selector(newConnectionAction)))
        menu.addItem(item(L("Podešavanja…"), #selector(openSettings)))
        menu.addItem(item(L("Proveri ažuriranja…"), #selector(checkUpdates)))
        menu.addItem(.separator())
        menu.addItem(item(L("Zatvori MacRDP"), #selector(quit)))
    }

    @objc private func trayConnect(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let c = Store.shared.connections.first(where: { $0.id == id }) else { return }
        SessionManager.shared.connect(c)
    }

    private func session(_ sender: NSMenuItem) -> Session? {
        guard let id = sender.representedObject as? UUID else { return nil }
        return SessionManager.shared.sessions.first { $0.id == id }
    }
    @objc private func trayShowSession(_ sender: NSMenuItem) { if let s = session(sender) { SessionManager.shared.bringToFront(s) } }
    @objc private func trayStopSession(_ sender: NSMenuItem) { if let s = session(sender) { SessionManager.shared.disconnect(s) } }

    /// Ikonica za traku menija (monitor sa strelicom), crtana kao template — SF Symbols nema pre macOS 11.
    static func trayImage() -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            let screen = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 5.5, width: 15, height: 10), xRadius: 1.5, yRadius: 1.5)
            screen.lineWidth = 1.5
            screen.stroke()
            let stand = NSBezierPath()
            stand.move(to: NSPoint(x: 9, y: 5.5)); stand.line(to: NSPoint(x: 9, y: 3))
            stand.move(to: NSPoint(x: 5.5, y: 2.5)); stand.line(to: NSPoint(x: 12.5, y: 2.5))
            stand.lineWidth = 1.5
            stand.lineCapStyle = .round
            stand.stroke()
            let arrow = NSBezierPath()
            arrow.move(to: NSPoint(x: 5.5, y: 10.5)); arrow.line(to: NSPoint(x: 12, y: 10.5))
            arrow.move(to: NSPoint(x: 9.8, y: 12.7)); arrow.line(to: NSPoint(x: 12, y: 10.5)); arrow.line(to: NSPoint(x: 9.8, y: 8.3))
            arrow.lineWidth = 1.4
            arrow.lineCapStyle = .round
            arrow.lineJoinStyle = .round
            arrow.stroke()
            return true
        }
        img.isTemplate = true
        return img
    }
}

// MARK: - Pomoćne funkcije za forme

enum UIK {
    static func label(_ s: String, bold: Bool = false, small: Bool = false, secondary: Bool = false) -> NSTextField {
        let t = NSTextField(labelWithString: s)
        if bold { t.font = .boldSystemFont(ofSize: NSFont.systemFontSize) }
        if small { t.font = .systemFont(ofSize: NSFont.smallSystemFontSize) }
        if secondary { t.textColor = .secondaryLabelColor }
        return t
    }

    static func wrapping(_ s: String, width: CGFloat = 420) -> NSTextField {
        let t = NSTextField(wrappingLabelWithString: s)
        t.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        t.textColor = .secondaryLabelColor
        t.preferredMaxLayoutWidth = width
        return t
    }

    static func field(_ value: String, placeholder: String = "", width: CGFloat = 260) -> NSTextField {
        let f = NSTextField(string: value)
        f.placeholderString = placeholder
        f.widthAnchor.constraint(equalToConstant: width).isActive = true
        return f
    }

    static func secure(_ value: String, width: CGFloat = 260) -> NSSecureTextField {
        let f = NSSecureTextField(string: value)
        f.widthAnchor.constraint(equalToConstant: width).isActive = true
        return f
    }

    static func number(_ value: Int, width: CGFloat = 80) -> NSTextField {
        let f = NSTextField(string: String(value))
        let nf = NumberFormatter()
        nf.allowsFloats = false
        nf.minimum = 0
        f.formatter = nf
        f.widthAnchor.constraint(equalToConstant: width).isActive = true
        return f
    }

    static func check(_ title: String, _ on: Bool) -> NSButton {
        let b = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        b.state = on ? .on : .off
        return b
    }

    static func popup(_ titles: [String], selected: Int) -> NSPopUpButton {
        let p = NSPopUpButton(frame: .zero, pullsDown: false)
        p.addItems(withTitles: titles)
        if selected >= 0 && selected < titles.count { p.selectItem(at: selected) }
        return p
    }

    /// Forma u dve kolone (oznaka desno poravnata | kontrola). Prazna oznaka = red samo sa kontrolom.
    static func form(_ rows: [(String, NSView)]) -> NSGridView {
        let g = NSGridView(views: rows.map { [label($0.0.isEmpty ? "" : $0.0 + ":"), $0.1] })
        g.rowSpacing = 9
        g.columnSpacing = 10
        g.rowAlignment = .firstBaseline
        g.column(at: 0).xPlacement = .trailing
        g.column(at: 1).xPlacement = .leading
        return g
    }

    /// Sadržaj taba sa marginama, poravnat gore levo.
    static func tab(_ title: String, _ content: NSView) -> NSTabViewItem {
        let item = NSTabViewItem()
        item.label = title
        let v = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: v.topAnchor, constant: 18),
            content.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 20),
            content.trailingAnchor.constraint(lessThanOrEqualTo: v.trailingAnchor, constant: -20),
            content.bottomAnchor.constraint(lessThanOrEqualTo: v.bottomAnchor, constant: -16),
        ])
        item.view = v
        return item
    }

    static func vstack(_ views: [NSView], spacing: CGFloat = 10) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = spacing
        return s
    }

    static func hstack(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.alignment = .centerY
        s.spacing = spacing
        return s
    }

    static func button(_ title: String, _ target: AnyObject, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: target, action: action)
        b.bezelStyle = .rounded
        return b
    }
}

// MARK: - Glavni prozor

final class ClassicMainWindow: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSMenuDelegate {
    private let table = NSTableView()
    private let sessionsTable = NSTableView()
    private let search = NSSearchField()
    private let emptyLabel = UIK.label(L("Dodaj PC ili uvezi postojeći .rdp fajl."), secondary: true)
    private var rows: [Connection] = []
    private var bag = Set<AnyCancellable>()
    private var timer: Timer?
    private var editor: ClassicEditor?

    convenience init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 560),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = "MacRDP"
        w.minSize = NSSize(width: 680, height: 420)
        w.setFrameAutosaveName("MacRDPClassicMain")
        w.isReleasedWhenClosed = false
        self.init(window: w)
        build()
        w.center()
        Store.shared.$connections.receive(on: RunLoop.main).sink { [weak self] _ in self?.reload() }.store(in: &bag)
        SessionManager.shared.$sessions.receive(on: RunLoop.main).sink { [weak self] _ in self?.reloadSessions() }.store(in: &bag)
        // Stanje sesija se menja često; osvežavaj samo dok je prozor vidljiv.
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self = self, self.window?.isVisible == true else { return }
            self.reloadSessions()
            self.table.reloadData(forRowIndexes: IndexSet(integersIn: 0..<self.rows.count), columnIndexes: IndexSet(integer: 0))
        }
    }

    private func build() {
        guard let content = window?.contentView else { return }

        // Traka sa dugmadima
        let add = UIK.button(L("Dodaj PC"), self, #selector(addConnection(_:)))
        let edit = UIK.button(L("Izmeni"), self, #selector(editSelected))
        let connect = UIK.button(L("Poveži"), self, #selector(connectSelected))
        connect.keyEquivalent = "\r"
        let del = UIK.button(L("Obriši"), self, #selector(deleteSelected))
        let imp = UIK.button(L("Uvezi .rdp…"), self, #selector(importRDP))
        search.placeholderString = L("Pretraga")
        search.delegate = self
        search.widthAnchor.constraint(equalToConstant: 200).isActive = true
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let bar = UIK.hstack([add, edit, connect, del, imp, spacer, search])

        // Tabela konekcija
        addColumn(table, "status", "", 22)
        addColumn(table, "name", L("Naziv"), 200)
        addColumn(table, "host", L("Adresa"), 200)
        addColumn(table, "user", L("Korisnik"), 140)
        addColumn(table, "group", L("Grupa"), 110)
        addColumn(table, "last", L("Poslednje povezivanje"), 150)
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(connectSelected)
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu
        let scroll = scrolled(table)

        // Aktivne sesije
        addColumn(sessionsTable, "sname", L("Konekcija"), 220)
        addColumn(sessionsTable, "sstate", L("Stanje"), 360)
        sessionsTable.dataSource = self
        sessionsTable.delegate = self
        sessionsTable.target = self
        sessionsTable.doubleAction = #selector(showSession)
        let sscroll = scrolled(sessionsTable)
        sscroll.heightAnchor.constraint(equalToConstant: 110).isActive = true
        let sTitle = UIK.label(L("Aktivne sesije"), bold: true)
        let sButtons = UIK.hstack([
            UIK.button(L("Prikaži"), self, #selector(showSession)),
            UIK.button(L("Prekini"), self, #selector(stopSession)),
            UIK.button(L("Log"), self, #selector(showLog)),
            UIK.button(L("Očisti završene"), self, #selector(clearFinished)),
        ])

        let stack = UIK.vstack([bar, scroll, sTitle, sscroll, sButtons], spacing: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
            bar.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            sscroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
    }

    private func addColumn(_ t: NSTableView, _ id: String, _ title: String, _ width: CGFloat) {
        let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
        c.title = title
        c.width = width
        if id == "status" { c.minWidth = 22; c.maxWidth = 22 }
        t.addTableColumn(c)
    }

    private func scrolled(_ t: NSTableView) -> NSScrollView {
        let s = NSScrollView()
        s.documentView = t
        s.hasVerticalScroller = true
        s.borderType = .bezelBorder
        return s
    }

    // MARK: Podaci

    func reload() {
        let q = search.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
        rows = Store.shared.connections
            .filter { q.isEmpty || $0.name.lowercased().contains(q) || $0.host.lowercased().contains(q) || $0.group.lowercased().contains(q) }
            .sorted { ($0.group.lowercased(), $0.name.lowercased()) < ($1.group.lowercased(), $1.name.lowercased()) }
        table.reloadData()
        emptyLabel.isHidden = !Store.shared.connections.isEmpty
    }

    private var sessionRows: [Session] { SessionManager.shared.sessions.reversed() }

    func reloadSessions() {
        let sel = sessionsTable.selectedRow
        sessionsTable.reloadData()
        if sel >= 0 && sel < sessionsTable.numberOfRows { sessionsTable.selectRowIndexes(IndexSet(integer: sel), byExtendingSelection: false) }
    }

    func controlTextDidChange(_ obj: Notification) { reload() }

    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === table ? rows.count : sessionRows.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier.rawValue else { return nil }
        let cell = NSTextField(labelWithString: "")
        cell.lineBreakMode = .byTruncatingTail
        if tableView === sessionsTable {
            let s = sessionRows[row]
            cell.stringValue = id == "sname" ? s.connection.name : s.state.label
            if id == "sstate" {
                switch s.state {
                case .connected: cell.textColor = .systemGreen
                case .failed: cell.textColor = .systemRed
                case .ended: cell.textColor = .secondaryLabelColor
                default: cell.textColor = .systemOrange
                }
            }
            return cell
        }
        let c = rows[row]
        switch id {
        case "status":
            cell.stringValue = SessionManager.shared.isConnected(c) ? "●" : ""
            cell.textColor = .systemGreen
            cell.alignment = .center
        case "name": cell.stringValue = c.name
        case "host": cell.stringValue = c.displayHost
        case "user": cell.stringValue = c.domain.isEmpty || c.username.isEmpty ? c.username : "\(c.domain)\\\(c.username)"
        case "group": cell.stringValue = c.group
        case "last":
            if let d = c.lastConnected {
                let f = DateFormatter()
                f.dateStyle = .short
                f.timeStyle = .short
                cell.stringValue = f.string(from: d)
            }
            cell.textColor = .secondaryLabelColor
        default: break
        }
        return cell
    }

    private var selected: Connection? {
        let r = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        return r >= 0 && r < rows.count ? rows[r] : nil
    }

    private var selectedSession: Session? {
        let r = sessionsTable.selectedRow
        let list = sessionRows
        return r >= 0 && r < list.count ? list[r] : nil
    }

    // MARK: Kontekstni meni

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard selected != nil else { return }
        for (t, s) in [(L("Poveži"), #selector(connectSelected)), (L("Izmeni"), #selector(editSelected)),
                       (L("Dupliraj"), #selector(duplicateSelected)), (L("Izvezi .rdp fajl…"), #selector(exportSelected))] {
            menu.addItem(withTitle: t, action: s, keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: L("Obriši"), action: #selector(deleteSelected), keyEquivalent: "").target = self
    }

    // MARK: Akcije

    @objc func addConnection(_ sender: Any?) { openEditor(Connection(), isNew: true) }

    @objc private func editSelected() {
        guard let c = selected else { return }
        openEditor(c, isNew: false)
    }

    private func openEditor(_ c: Connection, isNew: Bool) {
        guard let w = window, editor == nil else { return }
        let e = ClassicEditor(connection: c, isNew: isNew)
        editor = e
        e.present(on: w) { [weak self] in self?.editor = nil }
    }

    @objc private func connectSelected() {
        guard let c = selected else { return }
        SessionManager.shared.connect(c)
    }

    @objc private func duplicateSelected() {
        guard let c = selected else { return }
        _ = Store.shared.duplicate(c)
    }

    @objc private func exportSelected() {
        guard let c = selected else { return }
        RDPFile.exportFile(c)
    }

    @objc private func deleteSelected() {
        guard let c = selected else { return }
        if Store.shared.settings.confirmDelete {
            let a = NSAlert()
            a.messageText = LF("Obrisati „%@“?", c.name)
            a.informativeText = L("Konekcija i njena sačuvana lozinka biće uklonjeni.")
            a.addButton(withTitle: L("Obriši"))
            a.addButton(withTitle: L("Otkaži"))
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        Store.shared.delete(c)
    }

    @objc private func importRDP() { ClassicUI.shared.importRDP() }

    @objc private func showSession() { if let s = selectedSession { SessionManager.shared.bringToFront(s) } }
    @objc private func stopSession() { if let s = selectedSession { SessionManager.shared.disconnect(s) } }
    @objc private func clearFinished() { SessionManager.shared.clearFinished() }

    @objc private func showLog() {
        guard let s = selectedSession else { return }
        let a = NSAlert()
        a.messageText = LF("Log: %@", s.connection.name)
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 560, height: 300))
        tv.isEditable = false
        tv.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        tv.string = s.log.suffix(400).joined(separator: "\n")
        let sv = NSScrollView(frame: tv.frame)
        sv.documentView = tv
        sv.hasVerticalScroller = true
        a.accessoryView = sv
        a.addButton(withTitle: L("Zatvori"))
        a.addButton(withTitle: L("Kopiraj"))
        if a.runModal() == .alertSecondButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(tv.string, forType: .string)
        }
    }
}

// MARK: - Uređivanje konekcije

final class ClassicEditor: NSObject {
    private var c: Connection
    private let isNew: Bool
    private var sheet: NSWindow!
    private var onClose: (() -> Void)?

    // Opšte
    private var name, group, host, port, user, domain: NSTextField!
    private var password: NSSecureTextField!
    private var savePassword, admin: NSButton!
    // Ekran
    private var displayMode, resolution, monitors, scale, depth: NSPopUpButton!
    private var width, height, percent: NSTextField!
    private var retina, dynamic, smartSizing: NSButton!
    // Iskustvo
    private var network, codec, travel: NSPopUpButton!
    private var reconnect, wallpaper, fontSmoothing: NSButton!
    // Resursi
    private var clipboard, audio: NSPopUpButton!
    private var clipFiles, mic, printers, smartcards, home, allDrives: NSButton!
    // Gateway
    private var gwUsage, gwTransport: NSPopUpButton!
    private var gwHost, gwPort, gwUser, gwDomain: NSTextField!
    private var gwPassword: NSSecureTextField!
    private var gwSame: NSButton!
    // Bezbednost / napredno
    private var security, certMode: NSPopUpButton!
    private var restricted: NSButton!
    private var extra, shellField: NSTextField!

    private let scales = [100, 125, 150, 175, 200, 250, 300]

    init(connection: Connection, isNew: Bool) {
        self.c = connection
        self.isNew = isNew
        super.init()
    }

    func present(on parent: NSWindow, onClose: @escaping () -> Void) {
        self.onClose = onClose
        sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 520), styleMask: [.titled], backing: .buffered, defer: false)
        let tabs = NSTabView()
        tabs.addTabViewItem(UIK.tab(L("Opšte"), general()))
        tabs.addTabViewItem(UIK.tab(L("Ekran"), display()))
        tabs.addTabViewItem(UIK.tab(L("Iskustvo"), experience()))
        tabs.addTabViewItem(UIK.tab(L("Lokalni resursi"), resources()))
        tabs.addTabViewItem(UIK.tab(L("Gateway"), gateway()))
        tabs.addTabViewItem(UIK.tab(L("Bezbednost"), securityTab()))

        let cancel = UIK.button(L("Otkaži"), self, #selector(cancelAction))
        cancel.keyEquivalent = "\u{1b}"
        let save = UIK.button(isNew ? L("Dodaj") : L("Sačuvaj"), self, #selector(saveAction))
        save.keyEquivalent = "\r"
        let buttons = UIK.hstack([cancel, save])

        let content = sheet.contentView!
        tabs.translatesAutoresizingMaskIntoConstraints = false
        buttons.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(tabs)
        content.addSubview(buttons)
        NSLayoutConstraint.activate([
            tabs.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            tabs.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            tabs.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            buttons.topAnchor.constraint(equalTo: tabs.bottomAnchor, constant: 12),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
        ])
        parent.beginSheet(sheet) { _ in }
        sheet.makeFirstResponder(host.stringValue.isEmpty ? host : name)
    }

    private func idx<E: CaseIterable & Equatable>(_ v: E) -> Int { Array(E.allCases).firstIndex(of: v) ?? 0 }
    private func pick<E: CaseIterable>(_ p: NSPopUpButton, _ t: E.Type) -> E { let a = Array(E.allCases); return a[max(0, min(p.indexOfSelectedItem, a.count - 1))] }
    private func titles<E: CaseIterable & RawRepresentable>(_ t: E.Type) -> [String] where E.RawValue == String { E.allCases.map { $0.title } }

    private func general() -> NSView {
        name = UIK.field(c.name)
        group = UIK.field(c.group, placeholder: L("Bez grupe"))
        host = UIK.field(c.host, placeholder: L("npr. 192.168.1.50 ili server.firma.local"))
        port = UIK.number(c.port)
        user = UIK.field(c.username, placeholder: L("korisnik ili DOMEN\\korisnik ili user@domen"))
        domain = UIK.field(c.domain)
        // Lozinka se ne čita iz Keychain-a pri otvaranju (bez sistemskog upita); menja se samo ako se upiše nova.
        password = UIK.secure("")
        if !isNew && c.savePassword { password.placeholderString = L("sačuvana — ostavi prazno da ostane ista") }
        savePassword = UIK.check(L("Sačuvaj lozinku u Keychain-u"), c.savePassword)
        admin = UIK.check(L("Admin / konzolna sesija"), c.adminSession)
        return UIK.form([
            (L("Prikazano ime"), name), (L("Grupa"), group),
            (L("Ime PC-a / adresa"), host), (L("Port"), port),
            (L("Korisničko ime"), user), (L("Domen"), domain), (L("Lozinka"), password),
            ("", savePassword), ("", admin),
        ])
    }

    private func display() -> NSView {
        displayMode = UIK.popup(titles(DisplayMode.self), selected: idx(c.displayMode))
        resolution = UIK.popup(titles(ResolutionMode.self), selected: idx(c.resolutionMode))
        width = UIK.number(c.width); height = UIK.number(c.height); percent = UIK.number(c.percent, width: 60)
        monitors = UIK.popup(titles(MonitorMode.self), selected: idx(c.monitorMode))
        scale = UIK.popup(scales.map { "\($0)%" }, selected: scales.firstIndex(of: c.desktopScale) ?? 0)
        depth = UIK.popup(ColorDepth.allCases.map { $0.label }, selected: idx(c.colorDepth))
        retina = UIK.check(L("Retina / HiDPI (puna rezolucija)"), c.retina)
        dynamic = UIK.check(L("Dinamička rezolucija (prati veličinu prozora)"), c.dynamicResolution)
        smartSizing = UIK.check(L("Smart sizing (skaliraj sliku)"), c.smartSizing)
        return UIK.form([
            (L("Prikaz"), displayMode), (L("Rezolucija"), resolution),
            (L("Širina × visina"), UIK.hstack([width, UIK.label("×"), height])),
            (L("Procenat ekrana"), UIK.hstack([percent, UIK.label("%")])),
            (L("Monitori"), monitors), (L("Skaliranje Windows desktopa"), scale), (L("Dubina boja"), depth),
            ("", retina), ("", dynamic), ("", smartSizing),
        ])
    }

    private func experience() -> NSView {
        network = UIK.popup(NetworkType.allCases.map { $0.label }, selected: idx(c.network))
        codec = UIK.popup(titles(GraphicsCodec.self), selected: idx(c.codec))
        travel = UIK.popup(titles(TravelMode.self), selected: idx(c.travelMode))
        reconnect = UIK.check(L("Automatski se ponovo poveži"), c.autoReconnect)
        wallpaper = UIK.check(L("Prikaži pozadinu desktopa"), c.showWallpaper)
        fontSmoothing = UIK.check(L("Glatki fontovi (ClearType)"), c.fontSmoothing)
        return UIK.form([
            (L("Tip veze"), network), (L("Grafički kodek"), codec), (L("Putni režim"), travel),
            ("", reconnect), ("", wallpaper), ("", fontSmoothing),
        ])
    }

    private func resources() -> NSView {
        clipboard = UIK.popup(titles(ClipboardDirection.self), selected: idx(c.clipboard))
        audio = UIK.popup(titles(AudioMode.self), selected: idx(c.audio))
        clipFiles = UIK.check(L("Kopiranje fajlova preko clipboard-a"), c.clipboardFiles)
        mic = UIK.check(L("Mikrofon"), c.microphone)
        printers = UIK.check(L("Štampači"), c.printers)
        smartcards = UIK.check(L("Smart kartice"), c.smartcards)
        home = UIK.check(L("Prosledi Home folder"), c.redirectHome)
        allDrives = UIK.check(L("Prosledi sve diskove"), c.redirectAllDrives)
        return UIK.form([
            (L("Clipboard"), clipboard), ("", clipFiles),
            (L("Zvuk sa udaljenog računara"), audio), ("", mic),
            ("", printers), ("", smartcards), ("", home), ("", allDrives),
        ])
    }

    private func gateway() -> NSView {
        gwUsage = UIK.popup(titles(GatewayUsage.self), selected: idx(c.gatewayUsage))
        gwHost = UIK.field(c.gatewayHost, placeholder: "rdgw.firma.com")
        gwPort = UIK.number(c.gatewayPort)
        gwTransport = UIK.popup(GatewayTransport.allCases.map { $0.rawValue }, selected: idx(c.gatewayTransport))
        gwSame = UIK.check(L("Iste kredencijale kao za PC"), c.gatewaySameCredentials)
        gwUser = UIK.field(c.gatewayUser)
        gwDomain = UIK.field(c.gatewayDomain)
        gwPassword = UIK.secure("")
        if !isNew && !c.gatewaySameCredentials && !c.gatewayHost.isEmpty { gwPassword.placeholderString = L("sačuvana — ostavi prazno da ostane ista") }
        return UIK.form([
            (L("Korišćenje"), gwUsage), (L("Gateway server"), gwHost), (L("Port"), gwPort), (L("Transport"), gwTransport),
            ("", gwSame), (L("Korisnik"), gwUser), (L("Domen"), gwDomain), (L("Lozinka"), gwPassword),
        ])
    }

    private func securityTab() -> NSView {
        security = UIK.popup(titles(SecurityMode.self), selected: idx(c.security))
        certMode = UIK.popup(titles(CertMode.self), selected: idx(c.certMode))
        restricted = UIK.check(L("Restricted Admin režim"), c.restrictedAdmin)
        shellField = UIK.field(c.shell, placeholder: L("npr. C:\\Program Files\\App\\app.exe"))
        extra = UIK.field(c.extraArgs, placeholder: L("npr. /gdi:hw +multitouch"))
        return UIK.form([
            (L("Bezbednosni sloj"), security), (L("Provera sertifikata"), certMode), ("", restricted),
            (L("Pokreni program pri povezivanju"), shellField), (L("Dodatni FreeRDP argumenti"), extra),
        ])
    }

    @objc private func cancelAction() { finish() }

    @objc private func saveAction() {
        let h = host.stringValue.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty else {
            NSSound.beep()
            sheet.makeFirstResponder(host)
            return
        }
        var n = c
        n.name = name.stringValue.trimmingCharacters(in: .whitespaces).isEmpty ? h : name.stringValue
        n.group = group.stringValue.trimmingCharacters(in: .whitespaces)
        // "server:3390" u polju adrese
        if let colon = h.lastIndex(of: ":"), !h.contains("]"), let p = Int(h[h.index(after: colon)...]) {
            n.host = String(h[..<colon]); n.port = p
        } else {
            n.host = h; n.port = Int(port.stringValue) ?? 3389
        }
        n.username = user.stringValue.trimmingCharacters(in: .whitespaces)
        n.domain = domain.stringValue.trimmingCharacters(in: .whitespaces)
        n.savePassword = savePassword.state == .on
        n.adminSession = admin.state == .on

        n.displayMode = pick(displayMode, DisplayMode.self)
        n.resolutionMode = pick(resolution, ResolutionMode.self)
        n.width = Int(width.stringValue) ?? n.width
        n.height = Int(height.stringValue) ?? n.height
        n.percent = min(100, max(20, Int(percent.stringValue) ?? n.percent))
        n.monitorMode = pick(monitors, MonitorMode.self)
        n.desktopScale = scales[max(0, scale.indexOfSelectedItem)]
        n.colorDepth = pick(depth, ColorDepth.self)
        n.retina = retina.state == .on
        n.dynamicResolution = dynamic.state == .on
        n.smartSizing = smartSizing.state == .on

        n.network = pick(network, NetworkType.self)
        n.codec = pick(codec, GraphicsCodec.self)
        n.travelMode = pick(travel, TravelMode.self)
        n.autoReconnect = reconnect.state == .on
        n.showWallpaper = wallpaper.state == .on
        n.fontSmoothing = fontSmoothing.state == .on

        n.clipboard = pick(clipboard, ClipboardDirection.self)
        n.audio = pick(audio, AudioMode.self)
        n.clipboardFiles = clipFiles.state == .on
        n.microphone = mic.state == .on
        n.printers = printers.state == .on
        n.smartcards = smartcards.state == .on
        n.redirectHome = home.state == .on
        n.redirectAllDrives = allDrives.state == .on

        n.gatewayUsage = pick(gwUsage, GatewayUsage.self)
        n.gatewayHost = gwHost.stringValue.trimmingCharacters(in: .whitespaces)
        n.gatewayPort = Int(gwPort.stringValue) ?? 443
        n.gatewayTransport = pick(gwTransport, GatewayTransport.self)
        n.gatewaySameCredentials = gwSame.state == .on
        n.gatewayUser = gwUser.stringValue
        n.gatewayDomain = gwDomain.stringValue

        n.security = pick(security, SecurityMode.self)
        n.certMode = pick(certMode, CertMode.self)
        n.restrictedAdmin = restricted.state == .on
        n.shell = shellField.stringValue
        n.extraArgs = extra.stringValue

        if n.savePassword && !password.stringValue.isEmpty {
            Keychain.set(password.stringValue, account: n.keychainAccount)
        } else if !n.savePassword {
            Keychain.delete(account: n.keychainAccount)
        }
        if !gwPassword.stringValue.isEmpty { Keychain.set(gwPassword.stringValue, account: n.gatewayKeychainAccount) }

        Store.shared.upsert(n)
        finish()
    }

    private func finish() {
        sheet.sheetParent?.endSheet(sheet)
        onClose?()
    }
}

// MARK: - Podešavanja

final class ClassicSettingsWindow: NSWindowController {
    private var language, appearance: NSPopUpButton!
    private var showTray, keepRunning, autoCheck, autoDownload: NSButton!
    private let updateStatus = UIK.label("")
    private let lastCheck = UIK.label("", secondary: true)
    private let checkResults = NSTextView(frame: NSRect(x: 0, y: 0, width: 520, height: 200))
    private var checks: [Integrity.Check] = []
    private var fixButton: NSButton!
    private var bag = Set<AnyCancellable>()

    convenience init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 440), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = L("Podešavanja")
        w.isReleasedWhenClosed = false
        self.init(window: w)
        let tabs = NSTabView()
        tabs.addTabViewItem(UIK.tab(L("Opšte"), generalTab()))
        tabs.addTabViewItem(UIK.tab(L("Ažuriranja"), updatesTab()))
        tabs.addTabViewItem(UIK.tab(L("Održavanje"), maintenanceTab()))
        tabs.translatesAutoresizingMaskIntoConstraints = false
        let content = w.contentView!
        content.addSubview(tabs)
        NSLayoutConstraint.activate([
            tabs.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            tabs.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            tabs.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            tabs.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
        ])
        w.center()
        Updater.shared.$state.receive(on: RunLoop.main).sink { [weak self] s in self?.showUpdateState(s) }.store(in: &bag)
        Updater.shared.$lastCheck.receive(on: RunLoop.main).sink { [weak self] d in
            let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short
            self?.lastCheck.stringValue = LF("Poslednja provera: %@", d.map { f.string(from: $0) } ?? L("nikad"))
        }.store(in: &bag)
    }

    // Opšte
    private func generalTab() -> NSView {
        language = UIK.popup(AppLanguage.allCases.map { $0.name }, selected: AppLanguage.allCases.firstIndex(of: AppLanguage.current) ?? 0)
        language.target = self; language.action = #selector(languageChanged)
        appearance = UIK.popup(AppearanceMode.allCases.map { $0.name }, selected: AppearanceMode.allCases.firstIndex(of: AppearanceMode.current) ?? 0)
        appearance.target = self; appearance.action = #selector(appearanceChanged)
        showTray = UIK.check(L("Prikaži MacRDP u traci menija"), Tray.showInMenuBar)
        showTray.target = self; showTray.action = #selector(trayChanged)
        keepRunning = UIK.check(L("Ostani u traci menija kad se prozor zatvori"),
                                UserDefaults.standard.object(forKey: Tray.keepRunningKey) as? Bool ?? true)
        keepRunning.target = self; keepRunning.action = #selector(trayChanged)
        let confirm = UIK.check(L("Traži potvrdu pre brisanja konekcije"), Store.shared.settings.confirmDelete)
        confirm.target = self; confirm.action = #selector(confirmChanged(_:))
        return UIK.vstack([
            UIK.form([(L("Jezik / Language"), language), (L("Izgled"), appearance)]),
            showTray, keepRunning, confirm,
            UIK.wrapping(L("Ova verzija macOS-a koristi klasičan interfejs. Sve konekcije, lozinke i ažuriranja rade isto kao na novijim sistemima.")),
        ], spacing: 12)
    }

    @objc private func languageChanged() {
        let l = AppLanguage.allCases[language.indexOfSelectedItem]
        guard l != AppLanguage.current else { return }
        let a = NSAlert()
        a.messageText = L("Aplikacija će se ponovo pokrenuti. / The app will restart.")
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: L("Otkaži"))
        if a.runModal() == .alertFirstButtonReturn {
            AppLanguage.switchTo(l)
        } else {
            language.selectItem(at: AppLanguage.allCases.firstIndex(of: AppLanguage.current) ?? 0)
        }
    }

    @objc private func appearanceChanged() {
        let m = AppearanceMode.allCases[appearance.indexOfSelectedItem]
        UserDefaults.standard.set(m.rawValue, forKey: AppearanceMode.key)
        m.apply()
    }

    @objc private func trayChanged() {
        UserDefaults.standard.set(showTray.state == .on, forKey: Tray.showKey)
        UserDefaults.standard.set(keepRunning.state == .on, forKey: Tray.keepRunningKey)
        ClassicUI.shared.updateStatusItem()
    }

    @objc private func confirmChanged(_ b: NSButton) { Store.shared.settings.confirmDelete = b.state == .on }

    // Ažuriranja
    private func updatesTab() -> NSView {
        autoCheck = UIK.check(L("Automatski proveravaj ažuriranja"), Updater.autoCheck)
        autoCheck.target = self; autoCheck.action = #selector(autoChanged)
        autoDownload = UIK.check(L("Automatski preuzmi nove verzije"),
                                 UserDefaults.standard.object(forKey: Updater.Keys.autoDownload) as? Bool ?? false)
        autoDownload.target = self; autoDownload.action = #selector(autoChanged)
        let version = UIK.label(LF("Instalirana verzija: %@ (%d)", Updater.currentVersion, Updater.currentBuild), bold: true)
        return UIK.vstack([
            version, lastCheck, updateStatus,
            UIK.button(L("Proveri ažuriranja sada"), self, #selector(checkNow)),
            autoCheck, autoDownload,
            UIK.wrapping(L("Nove verzije se preuzimaju bezbedno (HTTPS) i instaliraju samo ako imaju ispravan digitalni potpis.")),
        ], spacing: 12)
    }

    @objc private func autoChanged() {
        UserDefaults.standard.set(autoCheck.state == .on, forKey: Updater.Keys.auto)
        UserDefaults.standard.set(autoDownload.state == .on, forKey: Updater.Keys.autoDownload)
    }

    @objc private func checkNow() { Updater.shared.check(interactive: true, force: true) }

    private func showUpdateState(_ s: Updater.State) {
        switch s {
        case .idle: updateStatus.stringValue = ""
        case .checking: updateStatus.stringValue = L("Proveravam ažuriranja…")
        case .upToDate: updateStatus.stringValue = L("MacRDP je ažuran")
        case .available(let m): updateStatus.stringValue = LF("Dostupan je MacRDP %@", m.version)
        case .downloading(let m, let f): updateStatus.stringValue = LF("Preuzimam MacRDP %@…", m.version) + " \(Int(f * 100))%"
        case .verifying: updateStatus.stringValue = L("Proveravam paket…")
        case .ready(let m, _): updateStatus.stringValue = LF("MacRDP %@ je spreman", m.version)
        case .installing: updateStatus.stringValue = L("Instaliram…")
        case .failed(let e): updateStatus.stringValue = e
        }
    }

    // Održavanje
    private func maintenanceTab() -> NSView {
        checkResults.isEditable = false
        checkResults.font = .systemFont(ofSize: 12)
        checkResults.string = L("Provera pronalazi oštećena podešavanja, fajlove i dozvole i nudi popravku.")
        let sv = NSScrollView()
        sv.documentView = checkResults
        sv.hasVerticalScroller = true
        sv.borderType = .bezelBorder
        sv.widthAnchor.constraint(equalToConstant: 530).isActive = true
        sv.heightAnchor.constraint(equalToConstant: 190).isActive = true
        fixButton = UIK.button(L("Popravi automatski"), self, #selector(fixAll))
        fixButton.isEnabled = false
        return UIK.vstack([
            UIK.hstack([UIK.button(L("Pokreni proveru"), self, #selector(runCheck)), fixButton]),
            sv,
            UIK.hstack([UIK.button(L("Vrati na fabrička podešavanja…"), self, #selector(factoryReset))]),
        ], spacing: 12)
    }

    @objc private func runCheck() {
        checkResults.string = L("Proveravam…")
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Integrity.run(quick: false)
            DispatchQueue.main.async {
                self.checks = r
                self.checkResults.string = r.map { c -> String in
                    let mark = c.status == .ok ? "✓" : (c.status == .warning ? "⚠︎" : "✗")
                    return "\(mark)  \(c.name)\n     \(c.detail)"
                }.joined(separator: "\n")
                self.fixButton.isEnabled = r.contains { $0.fix != nil && $0.status != .ok }
            }
        }
    }

    @objc private func fixAll() {
        let msgs = checks.filter { $0.status != .ok }.compactMap(\.fix).map(Integrity.apply)
        let a = NSAlert()
        a.messageText = L("Popravka završena")
        a.informativeText = msgs.joined(separator: "\n")
        a.runModal()
        Store.shared.reloadFromDisk()
        runCheck()
    }

    @objc private func factoryReset() {
        let a = NSAlert()
        a.alertStyle = .critical
        a.messageText = L("Vrati na fabrička podešavanja?")
        a.informativeText = L("Pre resetovanja se automatski pravi rezervna kopija. Aplikacija će se ponovo pokrenuti.")
        var o = FactoryReset.Options()
        let boxes: [(String, Bool)] = [
            (L("Podešavanja i izgled"), o.settings), (L("Konekcije i lozinke"), o.connections),
            (L("Mrežni diskovi"), o.shares), (L("Sertifikati"), o.certificates),
            (L("Logovi i keš"), o.logsAndCache),
        ]
        let checks = boxes.map { UIK.check($0.0, $0.1) }
        let stack = UIK.vstack(checks, spacing: 6)
        stack.frame = NSRect(x: 0, y: 0, width: 300, height: CGFloat(checks.count) * 24)
        a.accessoryView = stack
        a.addButton(withTitle: L("Resetuj"))
        a.addButton(withTitle: L("Otkaži"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        o.settings = checks[0].state == .on
        o.connections = checks[1].state == .on
        o.shares = checks[2].state == .on
        o.certificates = checks[3].state == .on
        o.logsAndCache = checks[4].state == .on
        FactoryReset.perform(o)
    }
}

// MARK: - Prozor za ažuriranje

final class ClassicUpdatePrompt: NSWindowController {
    private static var current: ClassicUpdatePrompt?

    static func show() {
        if current == nil { current = ClassicUpdatePrompt() }
        current?.showWindow(nil)
        current?.window?.makeKeyAndOrderFront(nil)
    }

    static func close() {
        current?.window?.close()
    }

    private let titleLabel = UIK.label("", bold: true)
    private let subtitle = UIK.label("", secondary: true)
    private let notes = NSTextView(frame: NSRect(x: 0, y: 0, width: 440, height: 150))
    private let progress = NSProgressIndicator()
    private let buttons = NSStackView()
    private var bag = Set<AnyCancellable>()

    convenience init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 330), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = L("Ažuriranje MacRDP-a")
        w.isReleasedWhenClosed = false
        w.level = .floating
        self.init(window: w)
        titleLabel.font = .boldSystemFont(ofSize: 15)
        notes.isEditable = false
        notes.font = .systemFont(ofSize: 12)
        let sv = NSScrollView()
        sv.documentView = notes
        sv.hasVerticalScroller = true
        sv.borderType = .bezelBorder
        sv.widthAnchor.constraint(equalToConstant: 440).isActive = true
        sv.heightAnchor.constraint(equalToConstant: 150).isActive = true
        progress.isIndeterminate = false
        progress.minValue = 0; progress.maxValue = 1
        progress.widthAnchor.constraint(equalToConstant: 440).isActive = true
        buttons.orientation = .horizontal
        buttons.spacing = 8
        let stack = UIK.vstack([titleLabel, subtitle, sv, progress, buttons], spacing: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        w.contentView!.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: w.contentView!.topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: w.contentView!.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: w.contentView!.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: w.contentView!.bottomAnchor, constant: -18),
            buttons.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
        ])
        w.center()
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            if case .available = Updater.shared.state { Updater.shared.later() }
            ClassicUpdatePrompt.current = nil
        }
        Updater.shared.$state.receive(on: RunLoop.main).sink { [weak self] s in self?.render(s) }.store(in: &bag)
    }

    private func setButtons(_ items: [(String, Selector, Bool)]) {
        buttons.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (t, s, primary) in items {
            let b = UIK.button(t, self, s)
            if primary { b.keyEquivalent = "\r" }
            buttons.addArrangedSubview(b)
        }
    }

    private func render(_ s: Updater.State) {
        subtitle.stringValue = LF("Instalirana verzija: %@ (%d)", Updater.currentVersion, Updater.currentBuild)
        progress.isHidden = true
        switch s {
        case .idle, .checking:
            titleLabel.stringValue = L("Proveravam ažuriranja…")
            notes.string = ""
            setButtons([(L("Zatvori"), #selector(closeAction), false)])
        case .upToDate:
            titleLabel.stringValue = L("MacRDP je ažuran")
            notes.string = ""
            setButtons([(L("U redu"), #selector(closeAction), true)])
        case .available(let m):
            titleLabel.stringValue = (m.critical ?? false) ? LF("Važno ažuriranje: MacRDP %@", m.version) : LF("Dostupan je MacRDP %@", m.version)
            notes.string = m.notes
            setButtons([(L("Preskoči ovu verziju"), #selector(skipAction), false), (L("Kasnije"), #selector(laterAction), false),
                        (L("Preuzmi i instaliraj"), #selector(downloadAction), true)])
        case .downloading(let m, let f):
            titleLabel.stringValue = LF("Preuzimam MacRDP %@…", m.version)
            notes.string = m.notes
            progress.isHidden = false
            progress.doubleValue = f
            setButtons([(L("Otkaži"), #selector(cancelAction), false)])
        case .verifying(let m):
            titleLabel.stringValue = L("Proveravam paket…")
            notes.string = m.notes
            setButtons([])
        case .ready(let m, _):
            titleLabel.stringValue = LF("MacRDP %@ je spreman", m.version)
            notes.string = L("Paket je preuzet, potpis i SHA-256 su provereni. Aplikacija će se zatvoriti i ponovo pokrenuti.")
            setButtons([(L("Kasnije"), #selector(closeAction), false), (L("Instaliraj i ponovo pokreni"), #selector(installAction), true)])
        case .installing:
            titleLabel.stringValue = L("Instaliram…")
            setButtons([])
        case .failed(let e):
            titleLabel.stringValue = L("Ažuriranje nije uspelo")
            notes.string = e
            setButtons([(L("Zatvori"), #selector(closeAction), false), (L("Pokušaj ponovo"), #selector(retryAction), true)])
        }
    }

    private var manifest: UpdateManifest? {
        switch Updater.shared.state {
        case .available(let m), .downloading(let m, _), .verifying(let m), .ready(let m, _), .installing(let m): return m
        default: return nil
        }
    }

    @objc private func closeAction() { window?.close() }
    @objc private func laterAction() { Updater.shared.later(); window?.close() }
    @objc private func skipAction() { if let m = manifest { Updater.shared.skip(m) }; window?.close() }
    @objc private func downloadAction() { if let m = manifest { Updater.shared.download(m) } }
    @objc private func cancelAction() { Updater.shared.cancelDownload(); window?.close() }
    @objc private func installAction() { Updater.shared.installAndRelaunch() }
    @objc private func retryAction() { Updater.shared.check(interactive: true, force: true) }
}
