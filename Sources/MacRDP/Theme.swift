import AppKit
import SwiftUI

/// Vizuelne teme. "Glossy" daje moderan stakleni izgled (prozirni materijali, sjajne ivice,
/// gradijenti) i na macOS 13–15, bez potrebe za najnovijim sistemom.
enum ThemeStyle: String, CaseIterable, Identifiable {
    case glossy, classic
    var id: String { rawValue }
    var name: String { self == .glossy ? L("Glossy (staklo)") : L("Klasična") }
    static let key = "MacRDPTheme"
}

/// Svetli / tamni izgled, nezavisno od sistema.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var name: String {
        switch self {
        case .system: return L("Kao sistem")
        case .light: return L("Svetla")
        case .dark: return L("Tamna")
        }
    }
    static let key = "MacRDPAppearance"
    static var current: AppearanceMode { AppearanceMode(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system }

    func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// Ključevi ostalih podešavanja izgleda.
enum ThemeKeys {
    static let customAccent = "MacRDPCustomAccent"   // hex, npr. "#3A7BFF"
    static let solidGlass = "MacRDPSolidGlass"       // manje providnosti (bolja čitljivost / slabiji GPU)

    /// Vraća sva podešavanja izgleda na podrazumevana.
    static func resetAppearance() {
        for k in [ThemeStyle.key, "MacRDPAccent", AppearanceMode.key, customAccent, solidGlass] {
            UserDefaults.standard.removeObject(forKey: k)
        }
        AppearanceMode.system.apply()
    }
}

@available(macOS 13.0, *)
extension Color {
    init?(hex: String) {
        var h = hex.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
    var hex: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#3A7BFF" }
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }
    /// Svetlija varijanta (za drugi kraj gradijenta).
    func lighter(_ amount: CGFloat = 0.35) -> Color {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return self }
        return Color(c.blended(withFraction: amount, of: .white) ?? c)
    }
}

@available(macOS 13.0, *)
enum Accent: String, CaseIterable, Identifiable {
    case ocean, violet, aurora, sunset, graphite, emerald, rose, gold, custom
    var id: String { rawValue }
    var name: String {
        switch self {
        case .ocean: return L("Okean")
        case .violet: return L("Ljubičasta")
        case .aurora: return L("Aurora")
        case .sunset: return L("Zalazak")
        case .graphite: return L("Grafit")
        case .emerald: return L("Smaragd")
        case .rose: return L("Ruža")
        case .gold: return L("Zlatna")
        case .custom: return L("Moja boja")
        }
    }
    var colors: [Color] {
        switch self {
        case .ocean: return [Color(red: 0.02, green: 0.36, blue: 0.95), Color(red: 0.0, green: 0.75, blue: 0.95)]
        case .violet: return [Color(red: 0.45, green: 0.2, blue: 0.95), Color(red: 0.9, green: 0.3, blue: 0.85)]
        case .aurora: return [Color(red: 0.0, green: 0.7, blue: 0.55), Color(red: 0.25, green: 0.4, blue: 0.95)]
        case .sunset: return [Color(red: 0.98, green: 0.45, blue: 0.2), Color(red: 0.9, green: 0.2, blue: 0.5)]
        case .graphite: return [Color(white: 0.35), Color(white: 0.6)]
        case .emerald: return [Color(red: 0.0, green: 0.55, blue: 0.35), Color(red: 0.3, green: 0.85, blue: 0.55)]
        case .rose: return [Color(red: 0.85, green: 0.2, blue: 0.4), Color(red: 1.0, green: 0.55, blue: 0.65)]
        case .gold: return [Color(red: 0.8, green: 0.55, blue: 0.05), Color(red: 1.0, green: 0.8, blue: 0.3)]
        case .custom:
            let c = Color(hex: UserDefaults.standard.string(forKey: ThemeKeys.customAccent) ?? "") ?? Color(red: 0.23, green: 0.48, blue: 1)
            return [c, c.lighter()]
        }
    }
    static let key = "MacRDPAccent"
}

// MARK: - Pozadina

@available(macOS 13.0, *)
struct GlossyBackground: View {
    @AppStorage(Accent.key) private var accent: Accent = .ocean
    @AppStorage(ThemeKeys.customAccent) private var customHex = ""
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let c = accent.colors
        ZStack {
            (scheme == .dark ? Color(red: 0.05, green: 0.06, blue: 0.1) : Color(red: 0.93, green: 0.95, blue: 0.99))
            // mekani "blob" svetlosni izvori
            Circle().fill(c[0].opacity(scheme == .dark ? 0.55 : 0.35)).frame(width: 520).blur(radius: 140)
                .offset(x: -260, y: -220)
            Circle().fill(c[1].opacity(scheme == .dark ? 0.45 : 0.3)).frame(width: 460).blur(radius: 150)
                .offset(x: 300, y: 240)
            Circle().fill(Color.white.opacity(scheme == .dark ? 0.06 : 0.4)).frame(width: 380).blur(radius: 120)
                .offset(x: 120, y: -300)
        }
        .drawingGroup()          // jednom renderovano u sliku: bez troška pri radu
        .ignoresSafeArea()
    }
}

// MARK: - Stakleni modifikatori

@available(macOS 13.0, *)
struct GlassPanel: ViewModifier {
    var cornerRadius: CGFloat = 16
    var highlighted = false
    @AppStorage(Accent.key) private var accent: Accent = .ocean
    @AppStorage(ThemeKeys.solidGlass) private var solid = false
    @AppStorage(ThemeKeys.customAccent) private var customHex = ""   // osvežava prikaz kad se promeni moja boja
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(solid ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(.ultraThinMaterial), in: shape)
            .background(shape.fill(Color.white.opacity(scheme == .dark ? 0.03 : 0.25)))
            // sjaj u gornjoj polovini
            .overlay(
                shape.fill(LinearGradient(colors: [Color.white.opacity(scheme == .dark ? 0.12 : 0.45), .clear],
                                          startPoint: .top, endPoint: .center))
                    .allowsHitTesting(false)
            )
            // sjajna ivica
            .overlay(
                shape.strokeBorder(
                    highlighted
                        ? AnyShapeStyle(LinearGradient(colors: accent.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                        : AnyShapeStyle(LinearGradient(colors: [Color.white.opacity(scheme == .dark ? 0.35 : 0.9),
                                                                Color.white.opacity(0.05)],
                                                       startPoint: .top, endPoint: .bottom)),
                    lineWidth: highlighted ? 2 : 1)
            )
            .shadow(color: .black.opacity(scheme == .dark ? 0.4 : 0.12), radius: 14, y: 6)
    }
}

@available(macOS 13.0, *)
extension View {
    func glass(cornerRadius: CGFloat = 16, highlighted: Bool = false) -> some View {
        modifier(GlassPanel(cornerRadius: cornerRadius, highlighted: highlighted))
    }

    /// Pozadina celog ekrana prema izabranoj temi.
    @ViewBuilder func themedBackground() -> some View {
        modifier(ThemedBackground())
    }
}

@available(macOS 13.0, *)
struct ThemedBackground: ViewModifier {
    @AppStorage(ThemeStyle.key) private var theme: ThemeStyle = .glossy
    func body(content: Content) -> some View {
        if theme == .glossy {
            content.scrollContentBackground(.hidden).background(GlossyBackground())
        } else {
            content
        }
    }
}

/// Sjajno "gel" dugme sa gradijentom.
@available(macOS 13.0, *)
struct GlossyButtonStyle: ButtonStyle {
    @AppStorage(Accent.key) private var accent: Accent = .ocean
    @AppStorage(ThemeKeys.customAccent) private var customHex = ""
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 16).padding(.vertical, 7)
            .background(
                Capsule().fill(LinearGradient(colors: accent.colors, startPoint: .leading, endPoint: .trailing))
            )
            .overlay(
                Capsule().fill(LinearGradient(colors: [.white.opacity(0.45), .clear], startPoint: .top, endPoint: .center))
                    .padding(1).allowsHitTesting(false)
            )
            .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 1))
            .shadow(color: accent.colors[0].opacity(0.45), radius: configuration.isPressed ? 2 : 8, y: 3)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Glavni (primarni) stil dugmeta prema temi.
@available(macOS 13.0, *)
struct PrimaryButton: ViewModifier {
    @AppStorage(ThemeStyle.key) private var theme: ThemeStyle = .glossy
    func body(content: Content) -> some View {
        if theme == .glossy { content.buttonStyle(GlossyButtonStyle()) } else { content.buttonStyle(.borderedProminent) }
    }
}

@available(macOS 13.0, *)
extension View {
    func primaryButton() -> some View { modifier(PrimaryButton()) }
}

/// Prozirna naslovna traka za glossy temu.
@available(macOS 13.0, *)
struct WindowStyler: NSViewRepresentable {
    let glossy: Bool
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { apply(v.window) }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { apply(nsView.window) }
    }
    private func apply(_ w: NSWindow?) {
        guard let w else { return }
        w.titlebarAppearsTransparent = glossy
        w.isMovableByWindowBackground = glossy
    }
}
