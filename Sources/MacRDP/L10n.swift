import AppKit
import Foundation

/// Lokalizacija: ključevi su srpski tekstovi, prevodi su u Resources/<jezik>.lproj/Localizable.strings.
/// SwiftUI literali (Text("..."), Button("...")…) se prevode automatski; za String vrednosti koristi L()/LF().
func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }
func LF(_ key: String, _ args: CVarArg...) -> String { String(format: L(key), arguments: args) }

extension RawRepresentable where RawValue == String {
    /// Prevedeni naziv enum vrednosti (rawValue ostaje srpski zbog kompatibilnosti sačuvanih podataka).
    var title: String { L(rawValue) }
}

enum AppLanguage: String, CaseIterable, Identifiable {
    case serbian = "sr", english = "en", system = "system"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .serbian: return "Srpski"
        case .english: return "English"
        case .system: return L("Jezik sistema")
        }
    }

    static let key = "MacRDPLanguage"

    static var current: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: key) ?? "sr") ?? .serbian
    }

    /// Mora da se pozove pre prvog prikaza teksta (u App.init).
    static func applyAtLaunch() {
        switch current {
        case .system: UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        case let l: UserDefaults.standard.set([l.rawValue], forKey: "AppleLanguages")
        }
    }

    /// Čuva izbor i ponovo pokreće aplikaciju da bi se jezik primenio.
    static func switchTo(_ lang: AppLanguage) {
        UserDefaults.standard.set(lang.rawValue, forKey: key)
        applyAtLaunch()
        UserDefaults.standard.synchronize()
        guard Bundle.main.bundlePath.hasSuffix(".app") else { return }
        Relauncher.relaunch()
    }
}
