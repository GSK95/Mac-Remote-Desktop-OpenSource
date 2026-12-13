// Pomoćni alati za DMG:
//   swift scripts/dmg_assets.swift background <izlaz.png> <scale>     pozadina prozora (660×420 pt)
//   swift scripts/dmg_assets.swift pdf <ulaz.html> <izlaz.pdf>         HTML → PDF (A4, sa prelomom strana)
//   swift scripts/dmg_assets.swift seticon <fajl> <ikona.icns>         prilagođena ikonica fajla (npr. samog .dmg-a)
import AppKit
import WebKit

let args = CommandLine.arguments
func die(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }
guard args.count >= 4 else { die("upotreba: background|pdf|seticon ...") }

// MARK: Pozadina

func background(out: String, scale: CGFloat) {
    let W: CGFloat = 660, H: CGFloat = 420
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    // Koordinate kao u Finder-u: (0,0) gore levo
    ctx.translateBy(x: 0, y: H); ctx.scaleBy(x: 1, y: -1)

    // Svetla pozadina sa mekim "glossy" mrljama
    NSGradient(colors: [NSColor(red: 0.95, green: 0.97, blue: 1, alpha: 1), NSColor(red: 0.88, green: 0.92, blue: 0.99, alpha: 1)])!
        .draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: 90)
    func blob(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ c: NSColor) {
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [c.cgColor, c.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: x, y: y), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: r, options: [])
    }
    blob(90, 60, 260, NSColor(red: 0.02, green: 0.36, blue: 0.95, alpha: 0.22))
    blob(600, 380, 280, NSColor(red: 0.0, green: 0.75, blue: 0.95, alpha: 0.22))

    func text(_ s: String, _ y: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
        let p = NSMutableParagraphStyle(); p.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: p]
        NSGraphicsContext.saveGraphicsState()
        ctx.saveGState(); ctx.translateBy(x: 0, y: y + size); ctx.scaleBy(x: 1, y: -1)
        (s as NSString).draw(in: NSRect(x: 0, y: 0, width: W, height: size * 1.4), withAttributes: attrs)
        ctx.restoreGState()
        NSGraphicsContext.restoreGraphicsState()
    }
    text("MacRDP", 26, size: 26, weight: .bold, color: NSColor(red: 0.08, green: 0.14, blue: 0.3, alpha: 1))
    text("Prevuci MacRDP u Applications  ·  Drag MacRDP to Applications", 64, size: 12.5, weight: .medium,
         color: NSColor(red: 0.25, green: 0.32, blue: 0.48, alpha: 1))

    // Strelica između ikonica (ikonice su na x=170 i x=490, y=185)
    let y: CGFloat = 185
    let shaft = NSBezierPath()
    shaft.move(to: NSPoint(x: 252, y: y)); shaft.line(to: NSPoint(x: 392, y: y))
    shaft.lineWidth = 7; shaft.lineCapStyle = .round
    let head = NSBezierPath()
    head.move(to: NSPoint(x: 410, y: y)); head.line(to: NSPoint(x: 384, y: y - 18)); head.line(to: NSPoint(x: 384, y: y + 18)); head.close()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 6, color: NSColor(red: 0.02, green: 0.3, blue: 0.9, alpha: 0.35).cgColor)
    let accent = NSColor(red: 0.04, green: 0.42, blue: 0.96, alpha: 1)
    accent.setStroke(); shaft.stroke()
    accent.setFill(); head.fill()
    ctx.restoreGState()

    // Donja traka za dokumenta
    let band = NSBezierPath(roundedRect: NSRect(x: 150, y: 286, width: 360, height: 118), xRadius: 16, yRadius: 16)
    NSColor.white.withAlphaComponent(0.55).setFill(); band.fill()
    NSColor.white.withAlphaComponent(0.9).setStroke(); band.lineWidth = 1; band.stroke()
    text("Uputstvo i licence  ·  Instructions & licenses", 294, size: 10.5, weight: .semibold,
         color: NSColor(red: 0.35, green: 0.42, blue: 0.58, alpha: 1))

    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
}

// MARK: HTML → PDF

final class PDFMaker: NSObject, WKNavigationDelegate {
    let web: WKWebView = {
        let cfg = WKWebViewConfiguration()
        if #available(macOS 13.3, *) { cfg.preferences.shouldPrintBackgrounds = true }
        return WKWebView(frame: NSRect(x: 0, y: 0, width: 794, height: 1123), configuration: cfg)
    }()
    let out: URL
    var window: NSWindow!
    init(html: URL, out: URL) {
        self.out = out
        super.init()
        window = NSWindow(contentRect: web.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = web
        web.navigationDelegate = self
        web.loadFileURL(html, allowingReadAccessTo: html.deletingLastPathComponent())
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.printPDF() }
    }
    func printPDF() {
        let info = NSPrintInfo(dictionary: [.jobDisposition: NSPrintInfo.JobDisposition.save, .jobSavingURL: out])
        info.paperSize = NSSize(width: 595.28, height: 841.89)          // A4
        info.topMargin = 40; info.bottomMargin = 40; info.leftMargin = 40; info.rightMargin = 40
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false; info.isVerticallyCentered = false
        let op = web.printOperation(with: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        op.view?.frame = web.bounds
        op.runModal(for: window, delegate: self, didRun: #selector(done(_:success:context:)), contextInfo: nil)
    }
    @objc func done(_ op: NSPrintOperation, success: Bool, context: UnsafeMutableRawPointer?) {
        exit(success ? 0 : 1)
    }
}

switch args[1] {
case "background":
    background(out: args[2], scale: CGFloat(Double(args[3]) ?? 1))
case "pdf":
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let maker = PDFMaker(html: URL(fileURLWithPath: args[2]), out: URL(fileURLWithPath: args[3]))
    _ = maker
    DispatchQueue.main.asyncAfter(deadline: .now() + 60) { die("PDF: isteklo vreme") }
    app.run()
case "seticon":
    guard let img = NSImage(contentsOfFile: args[3]) else { die("nema ikone") }
    exit(NSWorkspace.shared.setIcon(img, forFile: args[2], options: []) ? 0 : 1)
default:
    die("nepoznata komanda")
}
