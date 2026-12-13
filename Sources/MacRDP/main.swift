import AppKit

// Ulaz u aplikaciju.
// macOS 13+: puni SwiftUI interfejs. macOS 10.15–12: klasičan AppKit interfejs (ClassicUI.swift)
// nad istim podacima, istim FreeRDP motorom i istim sistemom ažuriranja.
// Klasičan interfejs može da se uključi i na novijem sistemu (za testiranje):
//   defaults write com.macrdp.app MacRDPClassicUI -bool YES
AppLanguage.applyAtLaunch()
let forceClassic = UserDefaults.standard.bool(forKey: "MacRDPClassicUI")
    || ProcessInfo.processInfo.environment["MACRDP_CLASSIC_UI"] == "1"
if #available(macOS 13.0, *), !forceClassic {
    MacRDPApp.main()
} else {
    ClassicApp.run()
}
