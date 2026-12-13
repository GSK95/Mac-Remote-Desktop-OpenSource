// Potpisuje paket ažuriranja privatnim Ed25519 ključem (~/.macrdp/update_signing.key).
// Upotreba: swift scripts/sign_update.swift <verzija> <build> <sha256>
// Ispisuje base64 potpis poruke "MacRDP-update\n<verzija>\n<build>\n<sha256>" (isto proverava Updater.swift).
import CryptoKit
import Foundation

let args = CommandLine.arguments
guard args.count == 4 else { FileHandle.standardError.write(Data("upotreba: sign_update.swift <verzija> <build> <sha256>\n".utf8)); exit(2) }
let keyURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".macrdp/update_signing.key")
guard let raw = try? Data(contentsOf: keyURL), let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else {
    FileHandle.standardError.write(Data("Nema ključa \(keyURL.path) — pokreni: swift scripts/update_keygen.swift\n".utf8)); exit(1)
}
let msg = Data("MacRDP-update\n\(args[1])\n\(args[2])\n\(args[3].lowercased())".utf8)
let sig = try key.signature(for: msg)
guard key.publicKey.isValidSignature(sig, for: msg) else { exit(1) }
print(sig.base64EncodedString())
