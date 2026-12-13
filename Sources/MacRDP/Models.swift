import Foundation

// MARK: - Enums

enum Engine: String, Codable, CaseIterable, Identifiable {
    case freerdp = "FreeRDP (ugrađeni)"
    case windowsApp = "Microsoft Windows App"
    var id: String { rawValue }
}

enum DisplayMode: String, Codable, CaseIterable, Identifiable {
    case fullscreen = "Pun ekran"
    case window = "Prozor"
    var id: String { rawValue }
}

enum ResolutionMode: String, Codable, CaseIterable, Identifiable {
    case matchScreen = "Kao lokalni ekran"
    case fixed = "Fiksna rezolucija"
    case percent = "Procenat ekrana"
    var id: String { rawValue }
}

enum MonitorMode: String, Codable, CaseIterable, Identifiable {
    case single = "Jedan monitor"
    case all = "Svi monitori"
    case selected = "Izabrani monitori"
    case span = "Raširi preko svih (span)"
    var id: String { rawValue }
}

enum ColorDepth: Int, Codable, CaseIterable, Identifiable {
    case c32 = 32, c24 = 24, c16 = 16, c15 = 15
    var id: Int { rawValue }
    var label: String {
        switch self {
        case .c32: return L("Najviši kvalitet (32-bit)")
        case .c24: return L("True Color (24-bit)")
        case .c16: return L("High Color (16-bit)")
        case .c15: return L("High Color (15-bit)")
        }
    }
}

enum NetworkType: String, Codable, CaseIterable, Identifiable {
    case auto, lan, broadband, broadbandHigh = "broadband-high", broadbandLow = "broadband-low", wan, satellite, modem
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return L("Automatski detektuj")
        case .lan: return L("LAN (10 Mbps+)")
        case .broadbandHigh: return L("Broadband brzi (2–10 Mbps)")
        case .broadband: return L("Broadband")
        case .broadbandLow: return L("Broadband spori (256k–2 Mbps)")
        case .wan: return L("WAN")
        case .satellite: return L("Satelit")
        case .modem: return L("Modem")
        }
    }
}

enum GraphicsCodec: String, Codable, CaseIterable, Identifiable {
    case auto = "Automatski (GFX)"
    case avc444 = "AVC444 / H.264 4:4:4 (najoštrije)"
    case avc420 = "AVC420 / H.264 4:2:0 (najmanje propusnosti)"
    case progressive = "GFX Progressive (bez H.264)"
    case rfx = "RemoteFX"
    case legacy = "Klasični bitmap (najkompatibilnije)"
    var id: String { rawValue }
}

enum SecurityMode: String, Codable, CaseIterable, Identifiable {
    case auto = "Automatski (pregovaranje)"
    case nla = "NLA (CredSSP)"
    case tls = "TLS"
    case rdp = "Standardna RDP"
    case ext = "NLA Extended"
    case aad = "Azure AD / Entra"
    var id: String { rawValue }
}

enum CertMode: String, Codable, CaseIterable, Identifiable {
    case ask = "Pitaj kad je nepoznat/promenjen"
    case tofu = "Veruj pri prvom povezivanju (TOFU)"
    case pinned = "Samo zakačeni otisak (fingerprint)"
    case ignore = "Ignoriši (nesigurno)"
    case deny = "Odbij nepoznate"
    var id: String { rawValue }
}

enum ClipboardDirection: String, Codable, CaseIterable, Identifiable {
    case both = "Dvosmerno (Mac ⇄ Windows)"
    case toRemote = "Samo Mac → Windows"
    case toLocal = "Samo Windows → Mac"
    case off = "Isključeno"
    var id: String { rawValue }
    var freerdpValue: String {
        switch self {
        case .both: return "all"
        case .toRemote: return "remote"
        case .toLocal: return "local"
        case .off: return "off"
        }
    }
}

enum AudioMode: String, Codable, CaseIterable, Identifiable {
    case local = "Reprodukuj na ovom Mac-u"
    case remote = "Reprodukuj na udaljenom računaru"
    case off = "Ne reprodukuj"
    var id: String { rawValue }
}

enum TravelMode: String, Codable, CaseIterable, Identifiable {
    case auto = "Automatski (mobilna mreža / hotspot)"
    case always = "Uvek uključen"
    case off = "Isključen"
    var id: String { rawValue }
}

enum GatewayUsage: String, Codable, CaseIterable, Identifiable {
    case none = "Bez gateway-a"
    case always = "Uvek koristi"
    case detect = "Automatski detektuj"
    var id: String { rawValue }
}

enum GatewayTransport: String, Codable, CaseIterable, Identifiable {
    case auto, http, rpc, arm
    var id: String { rawValue }
}

enum ShareProtocol: String, Codable, CaseIterable, Identifiable {
    case smb = "SMB"
    case ftp = "FTP"
    case sftp = "SFTP"
    case webdav = "WebDAV"
    case afp = "AFP"
    case nfs = "NFS"
    var id: String { rawValue }
    var scheme: String {
        switch self {
        case .smb: return "smb"
        case .ftp: return "ftp"
        case .sftp: return "sftp"
        case .webdav: return "https"
        case .afp: return "afp"
        case .nfs: return "nfs"
        }
    }
    var defaultPort: Int {
        switch self {
        case .smb: return 445
        case .ftp: return 21
        case .sftp: return 22
        case .webdav: return 443
        case .afp: return 548
        case .nfs: return 2049
        }
    }
}

// MARK: - Shares

struct NetworkShare: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String = "Novi share"
    var proto: ShareProtocol = .smb
    var host: String = ""
    var port: Int = 0                // 0 = podrazumevani
    var path: String = ""            // SMB: ime share-a (npr. "Projekti"), FTP: /putanja
    var username: String = ""
    var domain: String = ""
    var savePassword: Bool = true
    var useTLS: Bool = false         // FTP: FTPS, WebDAV: https
    var preferRclone: Bool = true    // FTP/SFTP: rclone (read-write) umesto mount_ftp (read-only)
    var unmountAfterSession: Bool = false

    var keychainAccount: String { "share-\(id.uuidString)" }
    var redirectName: String {
        let s = name.replacingOccurrences(of: ",", with: "_").replacingOccurrences(of: " ", with: "_")
        return s.isEmpty ? "Share" : s
    }
}

// MARK: - Local folder redirection

struct LocalDrive: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String = "Mac"
    var path: String = NSHomeDirectory()
}

// MARK: - Connection

struct Connection: Codable, Identifiable, Hashable {
    var id = UUID()

    // General
    var name: String = "Nova konekcija"
    var group: String = ""
    var host: String = ""
    var port: Int = 3389
    var username: String = ""
    var domain: String = ""
    var savePassword: Bool = true
    var engine: Engine = .freerdp
    var adminSession: Bool = false
    var notes: String = ""
    var lastConnected: Date? = nil

    // Display
    var displayMode: DisplayMode = .fullscreen
    var resolutionMode: ResolutionMode = .matchScreen
    var width: Int = 1920
    var height: Int = 1080
    var percent: Int = 90
    var monitorMode: MonitorMode = .single
    var selectedMonitors: [Int] = []
    var dynamicResolution: Bool = true
    var smartSizing: Bool = false
    var retina: Bool = true            // Retina / HiDPI: šalji punu rezoluciju piksela
    var desktopScale: Int = 100        // skaliranje udaljenog desktopa (100/125/150/175/200…)
    var colorDepth: ColorDepth = .c32
    var useWorkArea: Bool = false
    var windowDecorations: Bool = true

    // Experience
    var network: NetworkType = .auto
    var codec: GraphicsCodec = .auto
    var compression: Bool = true
    var showWallpaper: Bool = false
    var fontSmoothing: Bool = true
    var desktopComposition: Bool = true
    var showWindowContents: Bool = true
    var menuAnimations: Bool = false
    var visualStyles: Bool = true
    var bitmapCache: Bool = true
    var persistentCache: Bool = true
    var autoReconnect: Bool = true
    var reconnectRetries: Int = 50
    var appRelaunchOnDrop: Bool = true   // aplikacija ponovo pokreće sesiju ako proces pukne
    var timeoutMs: Int = 30000
    var framesAck: Bool = true
    var travelMode: TravelMode = .auto   // optimizacija za mobilni hotspot / putovanje

    // Local resources
    var clipboard: ClipboardDirection = .both
    var clipboardFiles: Bool = true
    var audio: AudioMode = .local
    var microphone: Bool = false
    var printers: Bool = false
    var smartcards: Bool = false
    var usbRedirection: Bool = false
    var redirectHome: Bool = false
    var redirectAllDrives: Bool = false
    var localDrives: [LocalDrive] = []
    var shareIDs: [UUID] = []          // mrežni share-ovi koji se montiraju i prosleđuju
    var keyboardLayout: String = ""     // npr. 0x00000409 (US), prazno = automatski
    var unicodeKeyboard: Bool = false
    var grabKeyboard: Bool = true

    // Gateway
    var gatewayUsage: GatewayUsage = .none
    var gatewayHost: String = ""
    var gatewayPort: Int = 443
    var gatewayUser: String = ""
    var gatewayDomain: String = ""
    var gatewaySameCredentials: Bool = true
    var gatewayTransport: GatewayTransport = .auto

    // Security
    var security: SecurityMode = .auto
    var certMode: CertMode = .ask
    var pinnedFingerprint: String = ""   // sha256:AA:BB:...
    var tlsSecLevel: Int = -1            // -1 = podrazumevano; 0 = stari serveri
    var restrictedAdmin: Bool = false

    // Advanced
    var loadBalanceInfo: String = ""
    var shell: String = ""
    var workingDir: String = ""
    var extraArgs: String = ""

    var keychainAccount: String { "conn-\(id.uuidString)" }
    var gatewayKeychainAccount: String { "gw-\(id.uuidString)" }

    var displayHost: String { port == 3389 ? host : "\(host):\(port)" }

    init() {}

    // Tolerantno dekodiranje: nova polja ne kvare stare sačuvane konekcije.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: DynamicKey.self)
        func v<T: Decodable>(_ key: String, _ cur: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: DynamicKey(key))) ?? cur
        }
        id = v("id", id); name = v("name", name); group = v("group", group); host = v("host", host)
        port = v("port", port); username = v("username", username); domain = v("domain", domain)
        savePassword = v("savePassword", savePassword); engine = v("engine", engine)
        adminSession = v("adminSession", adminSession); notes = v("notes", notes)
        lastConnected = v("lastConnected", lastConnected)
        displayMode = v("displayMode", displayMode); resolutionMode = v("resolutionMode", resolutionMode)
        width = v("width", width); height = v("height", height); percent = v("percent", percent)
        monitorMode = v("monitorMode", monitorMode); selectedMonitors = v("selectedMonitors", selectedMonitors)
        dynamicResolution = v("dynamicResolution", dynamicResolution); smartSizing = v("smartSizing", smartSizing)
        retina = v("retina", retina); desktopScale = v("desktopScale", desktopScale)
        travelMode = v("travelMode", travelMode)
        colorDepth = v("colorDepth", colorDepth); useWorkArea = v("useWorkArea", useWorkArea)
        windowDecorations = v("windowDecorations", windowDecorations)
        network = v("network", network); codec = v("codec", codec); compression = v("compression", compression)
        showWallpaper = v("showWallpaper", showWallpaper); fontSmoothing = v("fontSmoothing", fontSmoothing)
        desktopComposition = v("desktopComposition", desktopComposition)
        showWindowContents = v("showWindowContents", showWindowContents)
        menuAnimations = v("menuAnimations", menuAnimations); visualStyles = v("visualStyles", visualStyles)
        bitmapCache = v("bitmapCache", bitmapCache); persistentCache = v("persistentCache", persistentCache)
        autoReconnect = v("autoReconnect", autoReconnect); reconnectRetries = v("reconnectRetries", reconnectRetries)
        appRelaunchOnDrop = v("appRelaunchOnDrop", appRelaunchOnDrop); timeoutMs = v("timeoutMs", timeoutMs)
        framesAck = v("framesAck", framesAck)
        clipboard = v("clipboard", clipboard); clipboardFiles = v("clipboardFiles", clipboardFiles)
        audio = v("audio", audio); microphone = v("microphone", microphone); printers = v("printers", printers)
        smartcards = v("smartcards", smartcards); usbRedirection = v("usbRedirection", usbRedirection)
        redirectHome = v("redirectHome", redirectHome); redirectAllDrives = v("redirectAllDrives", redirectAllDrives)
        localDrives = v("localDrives", localDrives); shareIDs = v("shareIDs", shareIDs)
        keyboardLayout = v("keyboardLayout", keyboardLayout); unicodeKeyboard = v("unicodeKeyboard", unicodeKeyboard)
        grabKeyboard = v("grabKeyboard", grabKeyboard)
        gatewayUsage = v("gatewayUsage", gatewayUsage); gatewayHost = v("gatewayHost", gatewayHost)
        gatewayPort = v("gatewayPort", gatewayPort); gatewayUser = v("gatewayUser", gatewayUser)
        gatewayDomain = v("gatewayDomain", gatewayDomain)
        gatewaySameCredentials = v("gatewaySameCredentials", gatewaySameCredentials)
        gatewayTransport = v("gatewayTransport", gatewayTransport)
        security = v("security", security); certMode = v("certMode", certMode)
        pinnedFingerprint = v("pinnedFingerprint", pinnedFingerprint); tlsSecLevel = v("tlsSecLevel", tlsSecLevel)
        restrictedAdmin = v("restrictedAdmin", restrictedAdmin)
        loadBalanceInfo = v("loadBalanceInfo", loadBalanceInfo); shell = v("shell", shell)
        workingDir = v("workingDir", workingDir); extraArgs = v("extraArgs", extraArgs)
    }
}

struct DynamicKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ s: String) { stringValue = s }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

// MARK: - App settings

struct AppSettings: Codable {
    var freerdpPath: String = ""        // prazno = automatska detekcija
    var rclonePath: String = ""
    var defaultEngine: Engine = .freerdp
    var keepSessionLogs: Bool = true
    var confirmDelete: Bool = true
    var showDebugLog: Bool = false

    init() {}
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: DynamicKey.self)
        func v<T: Decodable>(_ key: String, _ cur: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: DynamicKey(key))) ?? cur
        }
        freerdpPath = v("freerdpPath", freerdpPath); rclonePath = v("rclonePath", rclonePath)
        defaultEngine = v("defaultEngine", defaultEngine); keepSessionLogs = v("keepSessionLogs", keepSessionLogs)
        confirmDelete = v("confirmDelete", confirmDelete); showDebugLog = v("showDebugLog", showDebugLog)
    }
}
