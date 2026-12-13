import AppKit
import SwiftUI
import UserNotifications

class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        AppearanceMode.current.apply()
        // Kad se zatvori poslednji prozor: ostani samo u traci menija
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { Tray.becomeAccessoryIfIdle() }
        }
        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        // Prva sinhronizacija CA sertifikata (u pozadini) da bi Gateway/firmeni sertifikati radili odmah
        if !FileManager.default.fileExists(atPath: Certificates.bundleURL.path) {
            DispatchQueue.global(qos: .utility).async { Certificates.syncKeychainCAs() }
        }
        Updater.shared.startAutomaticChecks()
        checkIntegrityAtLaunch()
    }

    /// Brza provera podataka pri pokretanju; ako je nešto oštećeno, ponudi popravku.
    private func checkIntegrityAtLaunch() {
        DispatchQueue.global(qos: .utility).async {
            let bad = Integrity.run(quick: true).filter { $0.status == .error }
            guard !bad.isEmpty else { return }
            DispatchQueue.main.async {
                let a = NSAlert()
                a.alertStyle = .warning
                a.messageText = L("MacRDP je pronašao problem sa svojim podacima")
                a.informativeText = bad.map { "• \($0.name): \($0.detail)" }.joined(separator: "\n")
                let fixable = bad.compactMap(\.fix)
                if !fixable.isEmpty { a.addButton(withTitle: L("Popravi automatski")) }
                a.addButton(withTitle: L("Otvori Održavanje"))
                a.addButton(withTitle: L("Kasnije"))
                let r = a.runModal()
                if !fixable.isEmpty && r == .alertFirstButtonReturn {
                    let msgs = fixable.map(Integrity.apply)
                    let done = NSAlert()
                    done.messageText = L("Popravka završena")
                    done.informativeText = msgs.joined(separator: "\n")
                    done.runModal()
                } else if r == (fixable.isEmpty ? .alertFirstButtonReturn : .alertSecondButtonReturn) {
                    Tray.openSettings()
                }
            }
        }
    }

    /// Dupli klik na .rdp fajl: uvezi (ako već ne postoji) i poveži se.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.pathExtension.lowercased() == "rdp" {
            guard let data = try? Data(contentsOf: url) else { continue }
            let text = String(data: data, encoding: .utf16).flatMap { $0.contains("full address") ? $0 : nil }
                ?? String(decoding: data, as: UTF8.self)
            var c = RDPFile.parse(text, name: url.deletingPathExtension().lastPathComponent)
            if let existing = Store.shared.connections.first(where: {
                $0.host.caseInsensitiveCompare(c.host) == .orderedSame && $0.port == c.port && $0.username == c.username
            }) {
                c = existing
            } else {
                Store.shared.upsert(c)
            }
            SessionManager.shared.connect(c)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let active = SessionManager.shared.active
        if !active.isEmpty {
            let a = NSAlert()
            a.messageText = LF("Aktivno je %d sesija", active.count)
            a.informativeText = L("Ako zatvoriš MacRDP, sve sesije će biti prekinute.")
            a.addButton(withTitle: L("Prekini i zatvori"))
            a.addButton(withTitle: L("Otkaži"))
            if a.runModal() != .alertFirstButtonReturn { return .terminateCancel }
            SessionManager.shared.disconnectAll()
        }
        ShareMounter.shared.unmountAll()
        return .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        if Tray.keepRunning {
            Tray.becomeAccessoryIfIdle()
            return false
        }
        return SessionManager.shared.active.isEmpty
    }
}

@available(macOS 13.0, *)
struct MacRDPApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject var store = Store.shared
    @StateObject var sessions = SessionManager.shared
    @AppStorage(Tray.showKey) private var showInMenuBar = true

    init() {
        AppLanguage.applyAtLaunch()
    }

    var body: some Scene {
        Window("MacRDP", id: "main") {
            ContentView()
                .environmentObject(store)
                .environmentObject(sessions)
                .frame(minWidth: 900, minHeight: 560)
                .onAppear { Tray.becomeRegular() }
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Proveri ažuriranja…") { Updater.shared.check(interactive: true) }
            }
            CommandGroup(replacing: .newItem) {
                Button("Nova konekcija") { NotificationCenter.default.post(name: .newConnection, object: nil) }
                    .keyboardShortcut("n")
                Button("Uvezi .rdp fajl…") {
                    RDPFile.importFiles().forEach { store.upsert($0) }
                }.keyboardShortcut("o")
            }
            CommandMenu("Sesije") {
                Button("Prekini sve sesije") { sessions.disconnectAll() }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
                Button("Očisti završene sesije") { sessions.clearFinished() }
            }
        }
        Settings {
            SettingsView().environmentObject(store)
                .onAppear { Tray.becomeRegular() }
        }
        MenuBarExtra(isInserted: $showInMenuBar) {
            TrayMenu().environmentObject(store).environmentObject(sessions)
        } label: {
            TrayIcon().environmentObject(sessions)
        }
        .menuBarExtraStyle(.menu)
    }
}

extension Notification.Name {
    static let newConnection = Notification.Name("MacRDP.newConnection")
}
