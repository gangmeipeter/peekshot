// Draws the Peekshot app icon.
// Usage: swift scripts/make-icon.swift <variant: a|b|c|1|2|3|4|5> <output.png>
import AppKit

let size: CGFloat = 1024
let arguments = CommandLine.arguments
let variant = arguments.count > 1 ? arguments[1] : "a"
let outputPath = arguments.count > 2 ? arguments[2] : "icon.png"

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    let red = CGFloat((hex >> 16) & 0xFF) / 255
    let green = CGFloat((hex >> 8) & 0xFF) / 255
    let blue = CGFloat(hex & 0xFF) / 255
    return CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
}

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CGContext(
    data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
    space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
)!

// The standard macOS icon shape: a rounded square with room around it for the shadow.
let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
let platePath = CGPath(roundedRect: plate, cornerWidth: 186, cornerHeight: 186, transform: nil)

func fillPlate(top: UInt32, bottom: UInt32) {
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, alpha: 0.35))
    context.addPath(platePath)
    context.setFillColor(color(bottom))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(platePath)
    context.clip()
    let gradient = CGGradient(colorsSpace: colorSpace, colors: [color(top), color(bottom)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: plate.minX, y: plate.maxY), end: CGPoint(x: plate.maxX, y: plate.minY), options: [])
    context.restoreGState()
}

/// Four corner brackets, like a camera viewfinder.
func drawBrackets(in rect: CGRect, arm: CGFloat, width: CGFloat, stroke: CGColor) {
    context.saveGState()
    context.setStrokeColor(stroke)
    context.setLineWidth(width)
    context.setLineCap(.round)
    context.setLineJoin(.round)

    let corners: [(CGPoint, CGFloat, CGFloat)] = [
        (CGPoint(x: rect.minX, y: rect.maxY), 1, -1),
        (CGPoint(x: rect.maxX, y: rect.maxY), -1, -1),
        (CGPoint(x: rect.maxX, y: rect.minY), -1, 1),
        (CGPoint(x: rect.minX, y: rect.minY), 1, 1)
    ]
    for (corner, directionX, directionY) in corners {
        context.move(to: CGPoint(x: corner.x + arm * directionX, y: corner.y))
        context.addArc(tangent1End: corner, tangent2End: CGPoint(x: corner.x, y: corner.y + arm * directionY), radius: 46)
        context.addLine(to: CGPoint(x: corner.x, y: corner.y + arm * directionY))
    }
    context.strokePath()
    context.restoreGState()
}

func drawArrow(from start: CGPoint, to end: CGPoint, width: CGFloat, fill: CGColor) {
    let dx = end.x - start.x
    let dy = end.y - start.y
    let length = sqrt(dx * dx + dy * dy)
    let ux = dx / length
    let uy = dy / length
    let headLength = width * 3.0
    let headWidth = width * 3.2

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: color(0x000000, alpha: 0.25))
    context.setStrokeColor(fill)
    context.setFillColor(fill)
    context.setLineWidth(width)
    context.setLineCap(.round)
    context.move(to: start)
    context.addLine(to: CGPoint(x: end.x - ux * headLength * 0.8, y: end.y - uy * headLength * 0.8))
    context.strokePath()

    let base = CGPoint(x: end.x - ux * headLength, y: end.y - uy * headLength)
    context.move(to: end)
    context.addLine(to: CGPoint(x: base.x - uy * headWidth / 2, y: base.y + ux * headWidth / 2))
    context.addLine(to: CGPoint(x: base.x + uy * headWidth / 2, y: base.y - ux * headWidth / 2))
    context.closePath()
    context.fillPath()
    context.restoreGState()
}

let frame = CGRect(x: 292, y: 292, width: 440, height: 440)

switch variant {
case "b":
    // Graphite plate, viewfinder, and an eye peeking through.
    fillPlate(top: 0x3A3F4D, bottom: 0x15171D)
    drawBrackets(in: frame, arm: 120, width: 46, stroke: color(0xFFFFFF))

    let eye = CGMutablePath()
    eye.move(to: CGPoint(x: 372, y: 512))
    eye.addQuadCurve(to: CGPoint(x: 652, y: 512), control: CGPoint(x: 512, y: 660))
    eye.addQuadCurve(to: CGPoint(x: 372, y: 512), control: CGPoint(x: 512, y: 364))
    context.addPath(eye)
    context.setFillColor(color(0xFFFFFF))
    context.fillPath()
    context.setFillColor(color(0xFF7A1A))
    context.fillEllipse(in: CGRect(x: 456, y: 456, width: 112, height: 112))
    context.setFillColor(color(0x15171D))
    context.fillEllipse(in: CGRect(x: 488, y: 488, width: 48, height: 48))

case "c":
    // Warm plate, viewfinder, and a shutter dot.
    fillPlate(top: 0xFF9A3D, bottom: 0xFF3D77)
    drawBrackets(in: frame, arm: 120, width: 46, stroke: color(0xFFFFFF))
    context.setFillColor(color(0xFFFFFF))
    context.fillEllipse(in: CGRect(x: 432, y: 432, width: 160, height: 160))
    context.setFillColor(color(0xFF3D77))
    context.fillEllipse(in: CGRect(x: 472, y: 472, width: 80, height: 80))

case "1":
    // Teal plate with a camera aperture.
    fillPlate(top: 0x21D4B4, bottom: 0x0B6E8E)
    let center = CGPoint(x: 512, y: 512)
    let outerRadius: CGFloat = 238
    let innerRadius: CGFloat = 96
    context.setFillColor(color(0xFFFFFF))
    context.fillEllipse(in: CGRect(x: center.x - outerRadius, y: center.y - outerRadius, width: outerRadius * 2, height: outerRadius * 2))

    // Six blade edges, each running from a corner of the opening out to the rim.
    var corners: [CGPoint] = []
    for index in 0..<6 {
        let angle = CGFloat(index) * .pi / 3 + .pi / 6
        corners.append(CGPoint(x: center.x + cos(angle) * innerRadius, y: center.y + sin(angle) * innerRadius))
    }
    // Keep the blade edges inside the white disc.
    context.saveGState()
    context.addEllipse(in: CGRect(x: center.x - outerRadius, y: center.y - outerRadius, width: outerRadius * 2, height: outerRadius * 2))
    context.clip()
    context.setStrokeColor(color(0x0B6E8E))
    context.setLineWidth(18)
    context.setLineCap(.round)
    for index in 0..<6 {
        let from = corners[(index + 1) % 6]
        let through = corners[index]
        let dx = through.x - from.x
        let dy = through.y - from.y
        let length = sqrt(dx * dx + dy * dy)
        context.move(to: through)
        context.addLine(to: CGPoint(x: through.x + dx / length * 190, y: through.y + dy / length * 190))
    }
    context.strokePath()
    context.restoreGState()
    context.move(to: corners[0])
    for index in 1..<6 {
        context.addLine(to: corners[index])
    }
    context.closePath()
    context.setFillColor(color(0x0A4F68))
    context.fillPath()

case "2":
    // Indigo plate with a dashed selection box and a drag handle.
    fillPlate(top: 0x7C5CFF, bottom: 0x2A1E8F)
    let box = CGRect(x: 280, y: 330, width: 420, height: 380)
    context.setFillColor(color(0xFFFFFF, alpha: 0.16))
    context.fill(box)
    context.setStrokeColor(color(0xFFFFFF))
    context.setLineWidth(30)
    context.setLineCap(.round)
    context.setLineDash(phase: 0, lengths: [58, 62])
    context.stroke(box)
    context.setLineDash(phase: 0, lengths: [])

    // Crosshair at the corner being dragged.
    let corner = CGPoint(x: box.maxX, y: box.minY)
    context.setStrokeColor(color(0xFFD60A))
    context.setLineWidth(30)
    context.move(to: CGPoint(x: corner.x - 80, y: corner.y))
    context.addLine(to: CGPoint(x: corner.x + 80, y: corner.y))
    context.move(to: CGPoint(x: corner.x, y: corner.y - 80))
    context.addLine(to: CGPoint(x: corner.x, y: corner.y + 80))
    context.strokePath()

case "3":
    // Orange plate with a bold P inside two viewfinder corners.
    fillPlate(top: 0xFFB23E, bottom: 0xF2542D)
    let graphics = NSGraphicsContext(cgContext: context, flipped: false)
    NSGraphicsContext.current = graphics
    var font = NSFont.systemFont(ofSize: 470, weight: .black)
    if let rounded = font.fontDescriptor.withDesign(.rounded) {
        font = NSFont(descriptor: rounded, size: 470) ?? font
    }
    let letter = NSAttributedString(string: "P", attributes: [.font: font, .foregroundColor: NSColor.white])
    let letterSize = letter.size()
    letter.draw(at: NSPoint(x: 512 - letterSize.width / 2 + 14, y: 512 - letterSize.height / 2))

    context.setStrokeColor(color(0xFFFFFF, alpha: 0.9))
    context.setLineWidth(34)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.move(to: CGPoint(x: 250, y: 660))
    context.addLine(to: CGPoint(x: 250, y: 774))
    context.addLine(to: CGPoint(x: 364, y: 774))
    context.move(to: CGPoint(x: 774, y: 364))
    context.addLine(to: CGPoint(x: 774, y: 250))
    context.addLine(to: CGPoint(x: 660, y: 250))
    context.strokePath()

case "4":
    // Pink plate with two stacked screenshots, the front one marked up.
    fillPlate(top: 0xFF6FB5, bottom: 0x8A3FFC)
    let back = CGPath(roundedRect: CGRect(x: 330, y: 400, width: 420, height: 320), cornerWidth: 40, cornerHeight: 40, transform: nil)
    context.addPath(back)
    context.setFillColor(color(0xFFFFFF, alpha: 0.45))
    context.fillPath()

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x000000, alpha: 0.28))
    let front = CGPath(roundedRect: CGRect(x: 260, y: 300, width: 440, height: 330), cornerWidth: 40, cornerHeight: 40, transform: nil)
    context.addPath(front)
    context.setFillColor(color(0xFFFFFF))
    context.fillPath()
    context.restoreGState()

    // Two lines of "text", one highlighted, and an arrow pointing at it.
    context.setLineCap(.round)
    context.setStrokeColor(color(0xFFD60A))
    context.setLineWidth(46)
    context.move(to: CGPoint(x: 320, y: 540))
    context.addLine(to: CGPoint(x: 520, y: 540))
    context.strokePath()
    context.setStrokeColor(color(0xD6D9E0))
    context.setLineWidth(30)
    context.move(to: CGPoint(x: 320, y: 440))
    context.addLine(to: CGPoint(x: 460, y: 440))
    context.move(to: CGPoint(x: 320, y: 370))
    context.addLine(to: CGPoint(x: 410, y: 370))
    context.strokePath()
    drawArrow(from: CGPoint(x: 650, y: 350), to: CGPoint(x: 560, y: 480), width: 30, fill: color(0xFF3B30))

case "5":
    // Cream plate with an eye peeking over a dark ledge.
    fillPlate(top: 0xFFF6E5, bottom: 0xF3DDB8)
    context.saveGState()
    context.addPath(platePath)
    context.clip()

    // The eye sits half hidden behind the ledge.
    let eyeCenter = CGPoint(x: 512, y: 470)
    context.setFillColor(color(0x1C1E26))
    context.fillEllipse(in: CGRect(x: eyeCenter.x - 210, y: eyeCenter.y - 210, width: 420, height: 420))
    context.setFillColor(color(0xFFFFFF))
    context.fillEllipse(in: CGRect(x: eyeCenter.x - 150, y: eyeCenter.y - 150, width: 300, height: 300))
    context.setFillColor(color(0xFF5A36))
    context.fillEllipse(in: CGRect(x: eyeCenter.x - 86, y: eyeCenter.y - 40, width: 172, height: 172))
    context.setFillColor(color(0x1C1E26))
    context.fillEllipse(in: CGRect(x: eyeCenter.x - 40, y: eyeCenter.y + 6, width: 80, height: 80))

    context.setFillColor(color(0x1C1E26))
    context.fill(CGRect(x: 100, y: 100, width: 824, height: 370))
    context.restoreGState()

default:
    // Blue plate, viewfinder, and a yellow annotation arrow.
    fillPlate(top: 0x4C9DFF, bottom: 0x6A45F5)
    drawBrackets(in: frame, arm: 120, width: 46, stroke: color(0xFFFFFF))
    drawArrow(from: CGPoint(x: 408, y: 408), to: CGPoint(x: 628, y: 628), width: 46, fill: color(0xFFD60A))
}

let image = context.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: outputPath))
