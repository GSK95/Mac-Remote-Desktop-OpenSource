import AppKit
import ServiceManagement
import SwiftUI

/// Rad iz trake menija (tray): kada je glavni prozor zatvoren aplikacija prelazi u
/// "accessory" režim (bez Dock ikonice), nema tajmera ni prozora, i samo čeka.
enum Tray {
    static let showKey = "MacRDPShowInMenuBar"
    static let keepRunningKey = "MacRDPKeepRunningInTray"

    static var showInMenuBar: Bool { UserDefaults.standard.object(forKey: showKey) as? Bool ?? true }
    static var keepRunning: Bool {
        showInMenuBar && (UserDefaults.standard.object(forKey: keepRunningKey) as? Bool ?? true)
    }

    /// Pokretanje pri prijavi (SMAppService postoji tek od macOS 13).
    static var supportsLaunchAtLogin: Bool { if #available(macOS 13.0, *) { return true } else { return false } }
    static var launchAtLogin: Bool {
        if #available(macOS 13.0, *) { return SMAppService.mainApp.status == .enabled }
        return false
    }

    static func setLaunchAtLogin(_ on: Bool) {
        guard #available(macOS 13.0, *) else { return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            let a = NSAlert()
            a.messageText = L("Ne mogu da promenim pokretanje pri prijavi")
            a.informativeText = error.localizedDescription + "\n\n" + L("Premesti MacRDP u folder Applications i pokušaj ponovo.")
            a.runModal()
        }
    }

    /// Prikazuje Dock ikonicu i aktivira aplikaciju (kad se otvara prozor).
    static func becomeRegular() {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Sklanja Dock ikonicu ako više nema vidljivih prozora.
    static func becomeAccessoryIfIdle() {
        guard keepRunning else { return }
        DispatchQueue.main.async {
            let visible = NSApp.windows.contains { $0.isVisible && $0.canBecomeMain && !($0 is NSPanel) }
            if !visible { NSApp.setActivationPolicy(.accessory) }
        }
    }

    static func openSettings() {
        becomeRegular()
        guard #available(macOS 13.0, *) else { ClassicUI.shared.showSettings(); return }
        if #available(macOS 14, *) {
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        } else {
            NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
        }
    }
}

@available(macOS 13.0, *)
struct TrayMenu: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var sessions: SessionManager
    @Environment(\.openWindow) private var openWindow

    var sortedConnections: [Connection] {
        store.connections.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        if !sessions.active.isEmpty {
            Section("Aktivne sesije") {
                ForEach(sessions.active) { s in
                    Menu("● " + s.connection.name) {
                        Button("Prikaži") { sessions.bringToFront(s) }
                        Button("Prekini") { sessions.disconnect(s) }
                    }
                }
            }
        }
        Section("Poveži") {
            if store.connections.isEmpty {
                Text("Nema sačuvanih konekcija")
            }
            let ungrouped = sortedConnections.filter { $0.group.isEmpty }
            ForEach(ungrouped) { c in
                Button(c.name) { sessions.connect(c) }
            }
            ForEach(store.groups, id: \.self) { g in
                Menu(g) {
                    ForEach(sortedConnections.filter { $0.group == g }) { c in
                        Button(c.name) { sessions.connect(c) }
                    }
                }
            }
        }
        Divider()
        Button("Otvori MacRDP") { open() }
        Button("Nova konekcija…") {
            open()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                NotificationCenter.default.post(name: .newConnection, object: nil)
            }
        }
        Button("Podešavanja…") { Tray.openSettings() }
        Button("Proveri ažuriranja…") { Updater.shared.check(interactive: true) }
        if !sessions.active.isEmpty {
            Button("Prekini sve sesije") { sessions.disconnectAll() }
        }
        Divider()
        Button("Zatvori MacRDP") { NSApp.terminate(nil) }
    }

    func open() {
        Tray.becomeRegular()
        openWindow(id: "main")
    }
}

@available(macOS 13.0, *)
struct TrayIcon: View {
    @EnvironmentObject var sessions: SessionManager
    var body: some View {
        Image(systemName: sessions.active.isEmpty ? "display" : "play.display")
    }
}
