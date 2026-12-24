import AppKit
// The square picture as an app icon: swift scripts/icon.swift docs/icon-source.png Sources/ScreenOCD/Resources/AppIcon.icns
let from = NSImage(contentsOfFile: CommandLine.arguments[1])!, to = CommandLine.arguments[2]
let set = NSTemporaryDirectory() + "ScreenOCD.iconset"
try? FileManager.default.removeItem(atPath: set)
try! FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for (n, z) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: z, pixelsHigh: z, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    NSGraphicsContext.current!.imageInterpolation = .high
    // Apple's grid: 824 of 1024, corners 185. The picture is cut closer, so that the shapes stay readable when small.
    let k = Double(z) / 1024, box = NSRect(x: 100 * k, y: 100 * k, width: 824 * k, height: 824 * k)
    NSBezierPath(roundedRect: box, xRadius: 185 * k, yRadius: 185 * k).addClip()
    from.draw(in: box.insetBy(dx: -40 * k, dy: -40 * k))
    try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(set)/icon_\(n).png"))
}
let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil"); p.arguments = ["-c", "icns", set, "-o", to]
try! p.run(); p.waitUntilExit(); exit(p.terminationStatus)
