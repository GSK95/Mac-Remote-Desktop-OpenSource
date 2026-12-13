// Pravi Ed25519 par ključeva za potpisivanje update-a (jednom).
// Privatni ključ: ~/.macrdp/update_signing.key (chmod 600, NIKAD ga ne objavljuj i ne stavljaj u .app).
// Javni ključ se upisuje u Sources/MacRDP/UpdateKey.swift i ugrađuje u aplikaciju.
import CryptoKit
import Foundation

let home = FileManager.default.homeDirectoryForCurrentUser
let dir = home.appendingPathComponent(".macrdp", isDirectory: true)
let keyURL = dir.appendingPathComponent("update_signing.key")
let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath)
let out = root.appendingPathComponent("Sources/MacRDP/UpdateKey.swift")

let key: Curve25519.Signing.PrivateKey
if let d = try? Data(contentsOf: keyURL), let k = try? Curve25519.Signing.PrivateKey(rawRepresentation: d) {
    key = k
    print("Postojeći ključ: \(keyURL.path)")
} else {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    key = Curve25519.Signing.PrivateKey()
    try key.rawRepresentation.write(to: keyURL, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
    print("Napravljen novi ključ: \(keyURL.path)  (napravi rezervnu kopiju na sigurnom mestu!)")
}
let pub = key.publicKey.rawRepresentation.base64EncodedString()
let swift = """
// Generisano iz scripts/update_keygen.swift — javni Ed25519 ključ za proveru potpisa update-a.
enum UpdateKey {
    static let publicKeyBase64 = "\(pub)"
}

"""
try swift.write(to: out, atomically: true, encoding: .utf8)
print("Javni ključ: \(pub)")
