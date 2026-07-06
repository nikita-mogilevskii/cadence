import AppKit

let sizes = [16, 32, 64, 128, 256, 512, 1024]
let iconsetPath = "build/AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: iconsetPath, withIntermediateDirectories: true)

func draw(size: Int) -> NSImage {
    let s = CGFloat(size)
    let image = NSImage(size: NSSize(width: s, height: s))
    image.lockFocus()

    let rect = NSRect(x: 0, y: 0, width: s, height: s)
    let inset = rect.insetBy(dx: s * 0.08, dy: s * 0.08)
    let background = NSBezierPath(roundedRect: inset, xRadius: s * 0.2, yRadius: s * 0.2)
    let gradient = NSGradient(
        starting: NSColor(calibratedRed: 0.18, green: 0.32, blue: 0.90, alpha: 1),
        ending: NSColor(calibratedRed: 0.50, green: 0.20, blue: 0.85, alpha: 1))!
    gradient.draw(in: background, angle: -60)

    // Cycle ring
    let ringRect = inset.insetBy(dx: inset.width * 0.22, dy: inset.height * 0.22)
    let ring = NSBezierPath(ovalIn: ringRect)
    ring.lineWidth = s * 0.06
    NSColor.white.withAlphaComponent(0.9).setStroke()
    ring.stroke()

    // Progress dot at 12 o'clock
    let dotRadius = s * 0.055
    let dot = NSBezierPath(ovalIn: NSRect(x: rect.midX - dotRadius,
                                          y: ringRect.maxY - dotRadius,
                                          width: dotRadius * 2,
                                          height: dotRadius * 2))
    NSColor.white.setFill()
    dot.fill()

    image.unlockFocus()
    return image
}

for size in sizes {
    let image = draw(size: size)
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else { continue }
    if size < 1024 {
        try png.write(to: URL(fileURLWithPath: "\(iconsetPath)/icon_\(size)x\(size).png"))
    }
    if size >= 32 {
        try png.write(to: URL(fileURLWithPath: "\(iconsetPath)/icon_\(size / 2)x\(size / 2)@2x.png"))
    }
}
print("Wrote \(iconsetPath)")
