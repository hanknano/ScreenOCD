import AppKit
import ScreenOCDCore
import SwiftUI

// Draws the panel and the hints with invented displays, off screen: for the README, and to look at after a change.
// Glass cannot be drawn off screen, so a plain ground stands in for it.

@MainActor private func picture(_ v: some View, dark: Bool, to file: String) {
    let h = NSHostingView(rootView: v.environment(\.colorScheme, dark ? .dark : .light))
    h.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let w = NSWindow(contentRect: NSRect(origin: .zero, size: h.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
    w.appearance = h.appearance
    w.isReleasedWhenClosed = false
    w.contentView = h
    h.frame.size = h.fittingSize
    h.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    let z = h.bounds.size
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(z.width * 2), pixelsHigh: Int(z.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    r.size = z
    h.cacheDisplay(in: h.bounds, to: r)
    try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
    print(file, Int(z.width), Int(z.height))
}

private struct Ground<V: View>: View {
    let radius: CGFloat
    let dark: Bool
    @ViewBuilder let content: V
    var body: some View {
        content
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.primary.opacity(0.18), lineWidth: 1) }
            .padding(28)
            .background(LinearGradient(colors: dark ? [Color(red: 0.16, green: 0.18, blue: 0.38), Color(red: 0.36, green: 0.20, blue: 0.42)] : [Color(red: 0.72, green: 0.82, blue: 0.98), Color(red: 0.90, green: 0.80, blue: 0.95)], startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

@main
struct Pictures {
    @MainActor static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let to = CommandLine.arguments[1], all = CommandLine.arguments.contains("--all")
        let model = PanelModel(), controls = Controls()
        controls.rows = [.init(id: 1, name: "Desk 27", brightness: 0.62, top: 1, volume: 0.4), .init(id: 2, name: "Tower 32", brightness: 0.48, top: 1)]
        var s = PanelState()
        s.picture = [CGRect(x: 0, y: 0, width: 1.78, height: 1), CGRect(x: 1.78, y: -0.55, width: 1.18, height: 2.1)]
        s.sizes = [1: "2560 × 1440 · 27″", 2: "1692 × 3008 · 32″"]
        s.isMatched = true; s.canMatch = true; s.crosses = true; s.canFollow = true; s.follows = true; s.canHear = true; s.keeps = true
        s.difference = tr("sizes.left", "3%")
        s.choices = [.init(id: 0, parts: [("Desk 27", "2304 × 1296"), ("Tower 32", "1890 × 3360")], detail: tr("sizes.left", "0.4%"), modes: [:])]
        model.state = s
        for dark in [true, false] {
            let n = dark ? "dark" : "light"
            model.showsSizes = false
            picture(Ground(radius: 18, dark: dark) { PanelView(model: model, controls: controls) { _ in } }, dark: dark, to: "\(to)/panel-\(n).png")
        }
        guard all else { return }
        // Everything that can be there at once.
        s.canUndoSizes = true; s.canUndoLevels = true; s.keys = true; s.keysNote = .permission; s.needsPermission = true; s.canUndoWallpaper = true; s.opensAtLogin = true
        model.state = s; model.showsSizes = true
        controls.rows[0] = .init(id: 1, name: "Desk 27", brightness: 1.5, top: 2, volume: 0.4)
        for dark in [true, false] {
            picture(Ground(radius: 18, dark: dark) { PanelView(model: model, controls: controls) { _ in } }, dark: dark, to: "\(to)/full-\(dark ? "dark" : "light").png")
            let m = LevelSign.Model()
            m.name = "Desk 27"; m.value = 0.62
            picture(Ground(radius: 31, dark: dark) { LevelSign.Sign(m: m) }, dark: dark, to: "\(to)/sign-\(dark ? "dark" : "light").png")
        }
        let hint = Hint(tr("sound.until", "Tower 32"), ["● Desk 27      ○ Tower 32 · 48%"], keys: [("↑ ↓", tr("key.loud")), ("⇧", tr("key.fast")), ("↩", tr("key.keep")), ("esc", tr("key.back"))])
        picture(Ground(radius: 20, dark: true) { HintView(hint: hint) }, dark: true, to: "\(to)/hint-sound.png")
    }
}
