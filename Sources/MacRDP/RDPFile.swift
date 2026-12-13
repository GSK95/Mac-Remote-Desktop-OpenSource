import AppKit
import Foundation
import UniformTypeIdentifiers

/// Uvoz i izvoz Microsoft .rdp fajlova (kompatibilno sa mstsc / Windows App).
enum RDPFile {
    static func export(_ c: Connection) -> String {
        var l: [String] = []
        func s(_ k: String, _ v: String) { l.append("\(k):s:\(v)") }
        func i(_ k: String, _ v: Int) { l.append("\(k):i:\(v)") }
        func b(_ k: String, _ v: Bool) { i(k, v ? 1 : 0) }

        s("full address", c.displayHost)
        if !c.username.isEmpty { s("username", c.domain.isEmpty ? c.username : "\(c.domain)\\\(c.username)") }
        i("screen mode id", c.displayMode == .fullscreen ? 2 : 1)
        switch c.resolutionMode {
        case .fixed: i("desktopwidth", c.width); i("desktopheight", c.height)
        default:
            let (w, h) = FreeRDP.localSize(retina: c.retina)
            i("desktopwidth", w); i("desktopheight", h)
        }
        b("use multimon", c.monitorMode == .all || c.monitorMode == .selected)
        if c.monitorMode == .selected && !c.selectedMonitors.isEmpty {
            s("selectedmonitors", c.selectedMonitors.sorted().map(String.init).joined(separator: ","))
        }
        b("span monitors", c.monitorMode == .span)
        b("dynamic resolution", c.dynamicResolution)
        b("smart sizing", c.smartSizing)
        if c.desktopScale != 100 { i("desktopscalefactor", c.desktopScale) }
        i("session bpp", c.colorDepth.rawValue)
        i("connection type", ["modem": 1, "broadband-low": 2, "satellite": 3, "broadband-high": 4, "wan": 5, "lan": 6, "broadband": 4][c.network.rawValue] ?? 7)
        b("networkautodetect", c.network == .auto)
        b("bandwidthautodetect", true)
        b("compression", c.compression)
        b("disable wallpaper", !c.showWallpaper)
        b("allow font smoothing", c.fontSmoothing)
        b("allow desktop composition", c.desktopComposition)
        b("disable full window drag", !c.showWindowContents)
        b("disable menu anims", !c.menuAnimations)
        b("disable themes", !c.visualStyles)
        b("bitmapcachepersistenable", c.persistentCache)
        b("autoreconnection enabled", c.autoReconnect)
        i("autoreconnect max retries", c.reconnectRetries)
        b("redirectclipboard", c.clipboard != .off)
        i("audiomode", c.audio == .local ? 0 : (c.audio == .remote ? 1 : 2))
        i("audiocapturemode", c.microphone ? 1 : 0)
        b("redirectprinters", c.printers)
        b("redirectsmartcards", c.smartcards)
        if c.redirectAllDrives { s("drivestoredirect", "*") }
        else if !c.localDrives.isEmpty || !c.shareIDs.isEmpty { s("drivestoredirect", "DynamicDrives") }
        b("administrative session", c.adminSession)
        i("authentication level", c.certMode == .ignore ? 0 : 2)
        b("enablecredsspsupport", c.security != .rdp && c.security != .tls)
        b("prompt for credentials", !c.savePassword)
        if c.gatewayUsage != .none {
            s("gatewayhostname", c.gatewayPort == 443 ? c.gatewayHost : "\(c.gatewayHost):\(c.gatewayPort)")
            i("gatewayusagemethod", c.gatewayUsage == .always ? 1 : 2)
            i("gatewayprofileusagemethod", 1)
            i("gatewaycredentialssource", 0)
            b("promptcredentialonce", c.gatewaySameCredentials)
        }
        if !c.loadBalanceInfo.isEmpty { s("loadbalanceinfo", c.loadBalanceInfo) }
        if !c.shell.isEmpty { s("alternate shell", c.shell) }
        if !c.workingDir.isEmpty { s("shell working directory", c.workingDir) }
        return l.joined(separator: "\r\n") + "\r\n"
    }

    static func parse(_ text: String, name: String) -> Connection {
        var c = Connection()
        c.name = name
        var kv: [String: String] = [:]
        for raw in text.components(separatedBy: .newlines) {
            let parts = raw.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { continue }
            kv[parts[0].trimmingCharacters(in: .whitespaces).lowercased()] = String(parts[2]).trimmingCharacters(in: .whitespaces)
        }
        func int(_ k: String) -> Int? { kv[k].flatMap { Int($0) } }
        func bool(_ k: String) -> Bool? { int(k).map { $0 != 0 } }

        if let addr = kv["full address"] {
            if addr.hasPrefix("["), let end = addr.firstIndex(of: "]") {
                c.host = String(addr[addr.index(after: addr.startIndex)..<end])
                let rest = addr[addr.index(after: end)...]
                if rest.hasPrefix(":"), let p = Int(rest.dropFirst()) { c.port = p }
            } else if addr.filter({ $0 == ":" }).count == 1 {
                let p = addr.split(separator: ":")
                c.host = String(p[0]); c.port = Int(p[1]) ?? 3389
            } else { c.host = addr }
        }
        if let p = int("server port"), p > 0 { c.port = p }
        if let u = kv["username"] {
            if let r = u.range(of: "\\") { c.domain = String(u[..<r.lowerBound]); c.username = String(u[r.upperBound...]) }
            else { c.username = u }
        }
        if let d = kv["domain"], c.domain.isEmpty { c.domain = d }
        if let m = int("screen mode id") { c.displayMode = m == 2 ? .fullscreen : .window }
        if let w = int("desktopwidth"), let h = int("desktopheight"), w > 0, h > 0 {
            c.width = w; c.height = h
            c.resolutionMode = c.displayMode == .fullscreen ? .matchScreen : .fixed
        }
        if bool("use multimon") == true {
            c.monitorMode = .all
            if let sel = kv["selectedmonitors"], !sel.isEmpty {
                c.monitorMode = .selected
                c.selectedMonitors = sel.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            }
        }
        if bool("span monitors") == true { c.monitorMode = .span }
        if let v = bool("dynamic resolution") { c.dynamicResolution = v }
        if let v = bool("smart sizing") { c.smartSizing = v }
        if let v = int("desktopscalefactor"), v >= 100 { c.desktopScale = v }
        if let v = int("session bpp"), let d = ColorDepth(rawValue: v) { c.colorDepth = d }
        if let v = int("connection type") {
            c.network = [1: .modem, 2: .broadbandLow, 3: .satellite, 4: .broadbandHigh, 5: .wan, 6: .lan][v] ?? .auto
        }
        if bool("networkautodetect") == true { c.network = .auto }
        if let v = bool("compression") { c.compression = v }
        if let v = bool("disable wallpaper") { c.showWallpaper = !v }
        if let v = bool("allow font smoothing") { c.fontSmoothing = v }
        if let v = bool("allow desktop composition") { c.desktopComposition = v }
        if let v = bool("disable full window drag") { c.showWindowContents = !v }
        if let v = bool("disable menu anims") { c.menuAnimations = !v }
        if let v = bool("disable themes") { c.visualStyles = !v }
        if let v = bool("bitmapcachepersistenable") { c.persistentCache = v }
        if let v = bool("autoreconnection enabled") { c.autoReconnect = v }
        if let v = int("autoreconnect max retries"), v > 0 { c.reconnectRetries = v }
        if bool("redirectclipboard") == false { c.clipboard = .off }
        if let v = int("audiomode") { c.audio = v == 0 ? .local : (v == 1 ? .remote : .off) }
        if let v = bool("audiocapturemode") { c.microphone = v }
        if let v = bool("redirectprinters") { c.printers = v }
        if let v = bool("redirectsmartcards") { c.smartcards = v }
        if kv["drivestoredirect"] == "*" { c.redirectAllDrives = true }
        if let v = bool("administrative session") { c.adminSession = v }
        if int("authentication level") == 0 { c.certMode = .ignore }
        if bool("enablecredsspsupport") == false { c.security = .tls }
        if let g = kv["gatewayhostname"], !g.isEmpty {
            let p = g.split(separator: ":")
            c.gatewayHost = String(p[0])
            if p.count > 1, let port = Int(p[1]) { c.gatewayPort = port }
            let usage = int("gatewayusagemethod") ?? 1
            c.gatewayUsage = usage == 1 ? .always : (usage == 2 ? .detect : (usage == 0 ? .none : .detect))
            if usage == 4 { c.gatewayUsage = .none }
        }
        if let v = kv["loadbalanceinfo"] { c.loadBalanceInfo = v }
        if let v = kv["alternate shell"] { c.shell = v }
        if let v = kv["shell working directory"] { c.workingDir = v }
        if c.name.isEmpty { c.name = c.host }
        return c
    }

    static func importFiles() -> [Connection] {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.setAllowedExtensions(["rdp"])
        panel.message = L("Izaberi jedan ili više .rdp fajlova")
        guard panel.runModal() == .OK else { return [] }
        return panel.urls.compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            // .rdp fajlovi iz Windows-a su često UTF-16
            let text = String(data: data, encoding: .utf16) .flatMap { $0.contains("full address") ? $0 : nil }
                ?? String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            return parse(text, name: url.deletingPathExtension().lastPathComponent)
        }
    }

    static func exportFile(_ c: Connection) {
        let panel = NSSavePanel()
        panel.setAllowedExtensions(["rdp"])
        panel.nameFieldStringValue = c.name + ".rdp"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? export(c).write(to: url, atomically: true, encoding: .utf8)
    }
}

extension NSSavePanel {
    /// Filter po ekstenzijama koji radi od macOS 10.15 (UTType postoji tek od 11).
    func setAllowedExtensions(_ exts: [String]) {
        if #available(macOS 11.0, *) {
            allowedContentTypes = exts.compactMap { UTType(filenameExtension: $0) }
        } else {
            allowedFileTypes = exts
        }
    }
}
