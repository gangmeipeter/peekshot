import AppKit

enum Tool: String, CaseIterable, Identifiable {
    case select, crop, arrow, rectangle, ellipse, line, pen, highlight, text, blur, counter

    var id: String { return rawValue }

    var symbolName: String {
        switch self {
        case .select: return "cursorarrow"
        case .crop: return "crop"
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .pen: return "scribble"
        case .highlight: return "highlighter"
        case .text: return "textformat"
        case .blur: return "square.grid.3x3.fill"
        case .counter: return "1.circle"
        }
    }

    var title: String {
        switch self {
        case .select: return "Select, move, delete (V)"
        case .crop: return "Crop (C)"
        case .arrow: return "Arrow (A)"
        case .rectangle: return "Rectangle (R)"
        case .ellipse: return "Ellipse (O)"
        case .line: return "Line (L)"
        case .pen: return "Pen (P)"
        case .highlight: return "Highlight (H)"
        case .text: return "Text (T)"
        case .blur: return "Blur (B)"
        case .counter: return "Step number (N)"
        }
    }

    var shortcut: String {
        switch self {
        case .select: return "v"
        case .crop: return "c"
        case .arrow: return "a"
        case .rectangle: return "r"
        case .ellipse: return "o"
        case .line: return "l"
        case .pen: return "p"
        case .highlight: return "h"
        case .text: return "t"
        case .blur: return "b"
        case .counter: return "n"
        }
    }
}

/// One mark on the screenshot. Points are in image points, origin top-left.
final class Annotation {
    let tool: Tool
    let color: NSColor
    let lineWidth: CGFloat
    var points: [CGPoint]
    var text: String = ""
    var number: Int = 0

    init(tool: Tool, color: NSColor, lineWidth: CGFloat, start: CGPoint) {
        self.tool = tool
        self.color = color
        self.lineWidth = lineWidth
        self.points = [start]
    }

    var fontSize: CGFloat {
        return 10 + lineWidth * 3
    }

    var font: NSFont {
        return NSFont.systemFont(ofSize: fontSize, weight: .semibold)
    }

    var counterRadius: CGFloat {
        return 9 + lineWidth * 1.5
    }

    private var firstPoint: CGPoint {
        return points.first ?? .zero
    }

    private var lastPoint: CGPoint {
        return points.last ?? .zero
    }

    /// The box between the first and last point.
    var rect: CGRect {
        let a = firstPoint
        let b = lastPoint
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// A separate copy, so undo can keep the old version.
    func copy() -> Annotation {
        let duplicate = Annotation(tool: tool, color: color, lineWidth: lineWidth, start: firstPoint)
        duplicate.points = points
        duplicate.text = text
        duplicate.number = number
        return duplicate
    }

    func move(by delta: CGSize) {
        for index in 0..<points.count {
            points[index].x += delta.width
            points[index].y += delta.height
        }
    }

    private var textAttributes: [NSAttributedString.Key: Any] {
        return [.font: font, .foregroundColor: color]
    }

    /// The box around everything this mark draws.
    var bounds: CGRect {
        switch tool {
        case .text:
            let size = (text as NSString).size(withAttributes: textAttributes)
            return CGRect(origin: firstPoint, size: size)
        case .counter:
            let radius = counterRadius
            return CGRect(x: firstPoint.x - radius, y: firstPoint.y - radius, width: radius * 2, height: radius * 2)
        case .highlight, .blur:
            return rect
        default:
            var minX = firstPoint.x
            var maxX = firstPoint.x
            var minY = firstPoint.y
            var maxY = firstPoint.y
            for point in points {
                minX = min(minX, point.x)
                maxX = max(maxX, point.x)
                minY = min(minY, point.y)
                maxY = max(maxY, point.y)
            }
            let box = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            return box.insetBy(dx: -lineWidth / 2, dy: -lineWidth / 2)
        }
    }

    /// True for marks defined by two points, which can be resized by dragging a handle.
    var isResizable: Bool {
        switch tool {
        case .arrow, .line, .rectangle, .ellipse, .highlight, .blur:
            return points.count == 2
        default:
            return false
        }
    }

    /// Where the resize handles sit: the two ends of a line, or the four corners of a box.
    var handles: [CGPoint] {
        if !isResizable {
            return []
        }
        if tool == .arrow || tool == .line {
            return [points[0], points[1]]
        }
        let box = rect
        return [
            CGPoint(x: box.minX, y: box.minY),
            CGPoint(x: box.maxX, y: box.minY),
            CGPoint(x: box.maxX, y: box.maxY),
            CGPoint(x: box.minX, y: box.maxY)
        ]
    }

    /// The point that stays put while the given handle is dragged.
    func anchor(forHandle index: Int) -> CGPoint {
        if tool == .arrow || tool == .line {
            return index == 0 ? points[1] : points[0]
        }
        let corners = handles
        return corners[(index + 2) % 4]
    }

    /// True when a click at `point` should grab this mark.
    func hitTest(_ point: CGPoint) -> Bool {
        let reach = max(8, lineWidth / 2 + 5)

        switch tool {
        case .arrow, .line, .pen:
            if points.count < 2 {
                return false
            }
            for index in 1..<points.count {
                if Annotation.distance(from: point, toSegment: points[index - 1], points[index]) <= reach {
                    return true
                }
            }
            return false
        case .rectangle, .ellipse:
            // Grab by the outline or anywhere inside.
            return bounds.insetBy(dx: -reach, dy: -reach).contains(point)
        default:
            return bounds.insetBy(dx: -4, dy: -4).contains(point)
        }
    }

    static func distance(from point: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        if lengthSquared == 0 {
            return hypot(point.x - a.x, point.y - a.y)
        }
        var t = ((point.x - a.x) * dx + (point.y - a.y) * dy) / lengthSquared
        t = max(0, min(1, t))
        let closest = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
        return hypot(point.x - closest.x, point.y - closest.y)
    }

    /// True when the mark is too small to be worth keeping.
    var isTooSmall: Bool {
        switch tool {
        case .text, .counter:
            return false
        case .pen:
            return points.count < 2
        default:
            let dx = lastPoint.x - firstPoint.x
            let dy = lastPoint.y - firstPoint.y
            return (dx * dx + dy * dy) < 9
        }
    }

    /// Draws into the current (flipped) graphics context.
    func draw(pixelated: NSImage?, canvasSize: CGSize) {
        switch tool {
        case .select, .crop:
            break
        case .arrow:
            drawArrow()
        case .rectangle:
            let path = NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2)
            stroke(path)
        case .ellipse:
            stroke(NSBezierPath(ovalIn: rect))
        case .line:
            let path = NSBezierPath()
            path.move(to: firstPoint)
            path.line(to: lastPoint)
            stroke(path)
        case .pen:
            drawPen()
        case .highlight:
            drawHighlight()
        case .text:
            drawText()
        case .blur:
            drawBlur(pixelated: pixelated, canvasSize: canvasSize)
        case .counter:
            drawCounter()
        }
    }

    private func stroke(_ path: NSBezierPath) {
        color.setStroke()
        path.lineWidth = lineWidth
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()
    }

    private func drawArrow() {
        let a = firstPoint
        let b = lastPoint
        let dx = b.x - a.x
        let dy = b.y - a.y
        let length = sqrt(dx * dx + dy * dy)
        if length < 1 { return }

        let ux = dx / length
        let uy = dy / length
        let headLength = min(max(14, lineWidth * 4.5), length)
        let headWidth = headLength * 0.85

        // Shaft stops inside the head so the tip stays sharp.
        let shaftEnd = CGPoint(x: b.x - ux * headLength * 0.8, y: b.y - uy * headLength * 0.8)
        let shaft = NSBezierPath()
        shaft.move(to: a)
        shaft.line(to: shaftEnd)
        stroke(shaft)

        let baseCenter = CGPoint(x: b.x - ux * headLength, y: b.y - uy * headLength)
        let left = CGPoint(x: baseCenter.x - uy * headWidth / 2, y: baseCenter.y + ux * headWidth / 2)
        let right = CGPoint(x: baseCenter.x + uy * headWidth / 2, y: baseCenter.y - ux * headWidth / 2)

        let head = NSBezierPath()
        head.move(to: b)
        head.line(to: left)
        head.line(to: right)
        head.close()
        color.setFill()
        head.fill()
    }

    private func drawPen() {
        if points.count < 2 { return }
        let path = NSBezierPath()
        path.move(to: points[0])
        for index in 1..<points.count {
            path.line(to: points[index])
        }
        stroke(path)
    }

    private func drawHighlight() {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setBlendMode(.multiply)
        color.withAlphaComponent(0.45).setFill()
        NSBezierPath(rect: rect).fill()
        context.restoreGState()
    }

    private func drawText() {
        if text.isEmpty { return }
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = NSSize(width: 0, height: -1)

        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .shadow: shadow
        ]
        (text as NSString).draw(at: firstPoint, withAttributes: attributes)
    }

    private func drawBlur(pixelated: NSImage?, canvasSize: CGSize) {
        guard let pixelated = pixelated, let context = NSGraphicsContext.current?.cgContext else {
            return
        }
        context.saveGState()
        NSBezierPath(rect: rect).addClip()
        pixelated.draw(
            in: NSRect(origin: .zero, size: canvasSize),
            from: .zero,
            operation: .sourceOver,
            fraction: 1,
            respectFlipped: true,
            hints: nil
        )
        context.restoreGState()
    }

    private func drawCounter() {
        let radius = counterRadius
        let center = firstPoint
        let circleRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)

        color.setFill()
        NSBezierPath(ovalIn: circleRect).fill()
        NSColor.white.setStroke()
        let ring = NSBezierPath(ovalIn: circleRect.insetBy(dx: 1, dy: 1))
        ring.lineWidth = 1.5
        ring.stroke()

        let label = "\(number)" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: radius * 1.1, weight: .bold),
            .foregroundColor: Annotation.readableTextColor(on: color)
        ]
        let size = label.size(withAttributes: attributes)
        label.draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2), withAttributes: attributes)
    }

    /// Black on light fills, white on dark ones.
    static func readableTextColor(on background: NSColor) -> NSColor {
        guard let rgb = background.usingColorSpace(.sRGB) else {
            return .white
        }
        let brightness = rgb.redComponent * 0.299 + rgb.greenComponent * 0.587 + rgb.blueComponent * 0.114
        if brightness > 0.7 {
            return .black
        }
        return .white
    }
}
