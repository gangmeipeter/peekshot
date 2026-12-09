// Draws the Peekshot app icon.
// Usage: swift scripts/make-icon.swift <variant: a|b|c> <output.png>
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

default:
    // Blue plate, viewfinder, and a yellow annotation arrow.
    fillPlate(top: 0x4C9DFF, bottom: 0x6A45F5)
    drawBrackets(in: frame, arm: 120, width: 46, stroke: color(0xFFFFFF))
    drawArrow(from: CGPoint(x: 408, y: 408), to: CGPoint(x: 628, y: 628), width: 46, fill: color(0xFFD60A))
}

let image = context.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: outputPath))
