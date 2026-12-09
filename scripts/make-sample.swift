// Draws the made-up report page used for the README screenshots.
// Usage: swift scripts/make-sample.swift <output.png>
import AppKit

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "sample.png"
let size = NSSize(width: 900, height: 500)

func text(_ string: String, at point: NSPoint, size fontSize: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .black, mono: Bool = false) {
    var font = NSFont.systemFont(ofSize: fontSize, weight: weight)
    if mono {
        font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: weight)
    }
    (string as NSString).draw(at: point, withAttributes: [.font: font, .foregroundColor: color])
}

// Drawn with the origin at the top-left, like the editor's canvas.
let image = NSImage(size: size, flipped: true) { rect in
    NSColor.white.setFill()
    rect.fill()

    let ink = NSColor(srgbRed: 0.12, green: 0.13, blue: 0.17, alpha: 1)
    let gray = NSColor(srgbRed: 0.45, green: 0.47, blue: 0.52, alpha: 1)

    text("Quarterly report", at: NSPoint(x: 60, y: 40), size: 30, weight: .bold, color: ink)
    text("Sales by month, in thousands", at: NSPoint(x: 60, y: 84), size: 15, color: gray)

    text("Revenue grew 18% over the last quarter.", at: NSPoint(x: 60, y: 150), size: 16, color: ink)
    text("Most of the growth came from the new plan.", at: NSPoint(x: 60, y: 180), size: 16, color: ink)
    text("Support tickets dropped by a third.", at: NSPoint(x: 60, y: 210), size: 16, color: ink)

    text("Account token:", at: NSPoint(x: 60, y: 270), size: 15, color: gray)
    text("4f9a-22bd-91c7-e0aa", at: NSPoint(x: 180, y: 270), size: 15, color: ink, mono: true)

    text("Total: $148,200", at: NSPoint(x: 60, y: 340), size: 22, weight: .semibold, color: ink)

    // Bar chart.
    let baseline: CGFloat = 400
    let heights: [CGFloat] = [80, 120, 100, 170, 240, 200]
    let labels = ["Jan", "Feb", "Mar", "Apr", "May", "Jun"]
    NSColor(srgbRed: 0.85, green: 0.86, blue: 0.89, alpha: 1).setFill()
    NSRect(x: 520, y: baseline, width: 340, height: 2).fill()

    for index in 0..<heights.count {
        let x = 535 + CGFloat(index) * 54
        NSColor(srgbRed: 0.36, green: 0.52, blue: 0.93, alpha: 1).setFill()
        let bar = NSRect(x: x, y: baseline - heights[index], width: 36, height: heights[index])
        NSBezierPath(roundedRect: bar, xRadius: 4, yRadius: 4).fill()
        text(labels[index], at: NSPoint(x: x + 5, y: baseline + 10), size: 12, color: gray)
    }
    return true
}

// Rendered at 2x and tagged as such, so it opens like a Retina capture.
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
)!
rep.size = size
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
image.draw(in: NSRect(origin: .zero, size: size))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: outputPath))
