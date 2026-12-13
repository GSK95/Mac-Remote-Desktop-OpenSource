import Foundation
import NetFS

/// Montira SMB / FTP / SFTP / WebDAV / AFP / NFS share-ove u lokalni folder
/// koji se zatim prosleđuje u RDP sesiju kao disk (/drive:Ime,putanja).
final class ShareMounter {
    static let shared = ShareMounter()

    /// rclone procesi (FTP/SFTP read-write) po ID-u share-a
    private var rcloneProcs: [UUID: Process] = [:]
    private let lock = NSLock()

    enum MountError: LocalizedError {
        case failed(String)
        var errorDescription: String? { if case .failed(let s) = self { return s }; return nil }
    }

    func mountPoint(for s: NetworkShare) -> URL {
        let safe = s.name.replacingOccurrences(of: "/", with: "_")
        return Store.mountsDir.appendingPathComponent("\(safe)-\(s.id.uuidString.prefix(6))", isDirectory: true)
    }

    static func isMounted(_ url: URL) -> Bool {
        var st1 = stat(), st2 = stat()
        guard stat(url.path, &st1) == 0, stat(url.deletingLastPathComponent().path, &st2) == 0 else { return false }
        return st1.st_dev != st2.st_dev
    }

    static func rclonePath() -> String? {
        let custom = Store.shared.settings.rclonePath
        if !custom.isEmpty, FileManager.default.isExecutableFile(atPath: custom) { return custom }
        return [FreeRDP.localPrefix + "/bin/rclone", "/opt/homebrew/bin/rclone", "/usr/local/bin/rclone"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Blokirajuće — zvati sa pozadinske niti. Vraća lokalnu putanju montiranog share-a.
    func mount(_ s: NetworkShare) throws -> String {
        let mp = mountPoint(for: s)
        if Self.isMounted(mp) { return mp.path }
        try? FileManager.default.createDirectory(at: mp, withIntermediateDirectories: true)
        let password = s.savePassword ? (Keychain.get(account: s.keychainAccount) ?? "") : ""

        if (s.proto == .ftp || s.proto == .sftp) && (s.preferRclone || s.proto == .sftp) {
            if let rc = Self.rclonePath() {
                return try mountRclone(s, at: mp, password: password, rclone: rc)
            } else if s.proto == .sftp {
                throw MountError.failed(L("SFTP zahteva rclone. Instaliraj ga u Podešavanjima → Alati."))
            }
        }
        return try mountNetFS(s, at: mp, password: password)
    }

    private func mountNetFS(_ s: NetworkShare, at mp: URL, password: String) throws -> String {
        var comps = URLComponents()
        switch s.proto {
        case .webdav: comps.scheme = s.useTLS ? "https" : "http"
        default: comps.scheme = s.proto.scheme
        }
        comps.host = s.host
        if s.port > 0 && s.port != s.proto.defaultPort { comps.port = s.port }
        var p = s.path.trimmingCharacters(in: .whitespaces)
        if !p.hasPrefix("/") { p = "/" + p }
        comps.path = p
        guard let url = comps.url else { throw MountError.failed(L("Neispravna adresa share-a")) }

        let user: String? = s.username.isEmpty ? nil :
            (s.proto == .smb && !s.domain.isEmpty ? "\(s.domain);\(s.username)" : s.username)
        let openOpts = NSMutableDictionary()
        openOpts[kNAUIOptionKey] = kNAUIOptionNoUI
        if s.username.isEmpty { openOpts[kNetFSUseGuestKey] = true }
        let mountOpts = NSMutableDictionary()
        mountOpts[kNetFSMountAtMountDirKey] = true
        mountOpts[kNetFSSoftMountKey] = true

        var mounts: Unmanaged<CFArray>?
        let rc = NetFSMountURLSync(url as CFURL, mp as CFURL,
                                   user as CFString?, (password.isEmpty ? nil : password) as CFString?,
                                   openOpts, mountOpts, &mounts)
        if rc != 0 {
            let msg = String(cString: strerror(rc))
            throw MountError.failed(LF("Montiranje %@ share-a '%@' nije uspelo (%d: %@).", s.proto.rawValue, s.name, Int(rc), msg))
        }
        if let arr = mounts?.takeRetainedValue() as? [String], let first = arr.first { return first }
        return mp.path
    }

    private func mountRclone(_ s: NetworkShare, at mp: URL, password: String, rclone: String) throws -> String {
        let backend = s.proto == .sftp ? "sftp" : "ftp"
        let up = backend.uppercased()
        var env = ProcessInfo.processInfo.environment
        env["RCLONE_\(up)_HOST"] = s.host
        env["RCLONE_\(up)_PORT"] = String(s.port > 0 ? s.port : s.proto.defaultPort)
        if !s.username.isEmpty { env["RCLONE_\(up)_USER"] = s.username }
        if !password.isEmpty {
            let obscured = FreeRDP.runSync(rclone, ["obscure", "-"], stdin: password)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            env["RCLONE_\(up)_PASS"] = obscured
        }
        if s.proto == .ftp && s.useTLS { env["RCLONE_FTP_EXPLICIT_TLS"] = "true" }
        env["RCLONE_CONFIG"] = "/dev/null"

        var path = s.path.trimmingCharacters(in: .whitespaces)
        if path.isEmpty { path = "/" }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: rclone)
        p.arguments = ["nfsmount", ":\(backend):\(path)", mp.path,
                       "--vfs-cache-mode", "full",
                       "--vfs-cache-max-age", "24h",
                       "--dir-cache-time", "30s",
                       "--volname", s.name,
                       "--log-file", Store.logsDir.appendingPathComponent("rclone-\(s.id.uuidString.prefix(6)).log").path]
        p.environment = env
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        lock.lock(); rcloneProcs[s.id] = p; lock.unlock()

        // Čekaj do 20 s da se mount pojavi
        for _ in 0..<80 {
            if Self.isMounted(mp) { return mp.path }
            if !p.isRunning { break }
            Thread.sleep(forTimeInterval: 0.25)
        }
        p.terminate()
        throw MountError.failed(LF("rclone nije uspeo da montira '%@'. Pogledaj log u Podešavanjima → Logovi.", s.name))
    }

    func unmount(_ s: NetworkShare) {
        let mp = mountPoint(for: s)
        if Self.isMounted(mp) {
            _ = FreeRDP.runSync("/sbin/umount", [mp.path], timeout: 10)
            if Self.isMounted(mp) { _ = FreeRDP.runSync("/usr/sbin/diskutil", ["unmount", "force", mp.path], timeout: 10) }
        }
        lock.lock()
        if let p = rcloneProcs.removeValue(forKey: s.id), p.isRunning { p.terminate() }
        lock.unlock()
    }

    func unmountAll() {
        for s in Store.shared.shares { unmount(s) }
    }
}
