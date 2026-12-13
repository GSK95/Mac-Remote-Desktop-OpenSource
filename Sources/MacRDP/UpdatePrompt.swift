import AppKit
import SwiftUI

/// Poseban prozor koji obaveštava o novoj verziji i prikazuje tok preuzimanja/instalacije.
/// Radi i kad je glavni prozor zatvoren (aplikacija u traci menija).
enum UpdatePrompt {
    private static var window: NSWindow?

    static func show() {
        DispatchQueue.main.async {
            Tray.becomeRegular()
            guard #available(macOS 13.0, *) else { ClassicUpdatePrompt.show(); return }
            if let w = window {
                w.makeKeyAndOrderFront(nil)
                return
            }
            let host = NSHostingController(rootView: UpdatePromptView())
            let w = NSWindow(contentViewController: host)
            w.title = L("Ažuriranje MacRDP-a")
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.level = .floating
            w.setContentSize(NSSize(width: 520, height: 400))
            w.center()
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                Updater.shared.later()
                window = nil
            }
            window = w
            w.makeKeyAndOrderFront(nil)
        }
    }

    static func close() { window?.close(); ClassicUpdatePrompt.close() }
}

@available(macOS 13.0, *)
struct UpdatePromptView: View {
    @ObservedObject var updater = Updater.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title2.bold())
                    Text(subtitle).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            content
            Spacer(minLength: 0)
            buttons
        }
        .padding(22)
        .padding(.top, 8)
        .frame(width: 520, height: 400)
        .themedBackground()
    }

    var title: String {
        switch updater.state {
        case .checking: return L("Proveravam ažuriranja…")
        case .upToDate: return L("MacRDP je ažuran")
        case .available(let m): return m.critical == true ? LF("Važno ažuriranje: MacRDP %@", m.version) : LF("Dostupan je MacRDP %@", m.version)
        case .downloading(let m, _): return LF("Preuzimam MacRDP %@…", m.version)
        case .verifying: return L("Proveravam paket…")
        case .ready(let m, _): return LF("MacRDP %@ je spreman", m.version)
        case .installing: return L("Instaliram…")
        case .failed: return L("Ažuriranje nije uspelo")
        case .idle: return L("Ažuriranja")
        }
    }

    var subtitle: String {
        let cur = LF("Instalirana verzija: %@ (%d)", Updater.currentVersion, Updater.currentBuild)
        switch updater.state {
        case .available(let m):
            var s = cur + " → " + m.version
            if m.size > 0 { s += " · " + ByteCountFormatter.string(fromByteCount: m.size, countStyle: .file) }
            if let d = m.date, !d.isEmpty { s += " · " + d }
            return s
        case .ready: return L("Paket je preuzet, potpis i SHA-256 su provereni. Aplikacija će se zatvoriti i ponovo pokrenuti.")
        case .failed(let msg): return msg
        default: return cur
        }
    }

    @ViewBuilder var content: some View {
        switch updater.state {
        case .checking, .verifying, .installing:
            ProgressView().progressViewStyle(.linear)
        case .downloading(_, let f):
            ProgressView(value: f) {
                HStack { Text("Preuzimanje"); Spacer(); Text("\(Int(f * 100))%").monospacedDigit() }.font(.callout)
            }
        case .available(let m), .ready(let m, _):
            if !m.notes.isEmpty {
                Text("Šta je novo").font(.headline)
                ScrollView {
                    Text(m.notes).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(10)
                }
                .glass(cornerRadius: 10)
            }
        case .upToDate:
            Label("Koristiš najnoviju verziju.", systemImage: "checkmark.seal.fill").foregroundColor(.green)
        case .failed:
            Label("Možeš da pokušaš ponovo kasnije. Postojeća verzija nije dirana.", systemImage: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)
        case .idle:
            EmptyView()
        }
    }

    @ViewBuilder var buttons: some View {
        HStack {
            switch updater.state {
            case .available(let m):
                if m.critical != true {
                    Button("Preskoči ovu verziju") { updater.skip(m); UpdatePrompt.close() }
                }
                Spacer()
                Button("Kasnije") { updater.later(); UpdatePrompt.close() }.keyboardShortcut(.cancelAction)
                Button("Preuzmi i instaliraj") { updater.download(m) }.keyboardShortcut(.defaultAction).primaryButton()
            case .downloading:
                Spacer()
                Button("Otkaži") { updater.cancelDownload(); UpdatePrompt.close() }.keyboardShortcut(.cancelAction)
            case .ready:
                Spacer()
                Button("Kasnije") { UpdatePrompt.close() }.keyboardShortcut(.cancelAction)
                Button("Instaliraj i ponovo pokreni") { updater.installAndRelaunch() }
                    .keyboardShortcut(.defaultAction).primaryButton()
            case .failed:
                Spacer()
                Button("Zatvori") { updater.later(); UpdatePrompt.close() }.keyboardShortcut(.cancelAction)
                Button("Pokušaj ponovo") { updater.check(interactive: true) }.primaryButton()
            case .checking, .verifying, .installing:
                Spacer()
            case .upToDate, .idle:
                Spacer()
                Button("U redu") { updater.later(); UpdatePrompt.close() }.keyboardShortcut(.defaultAction).primaryButton()
            }
        }
    }
}
