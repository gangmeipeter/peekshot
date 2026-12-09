import AppKit
import Combine
import CoreImage

/// A colored background that frames the screenshot.
struct Backdrop {
    let name: String
    let start: NSColor
    let end: NSColor

    static let presets: [Backdrop] = [
        Backdrop(
            name: "Sunset",
            start: NSColor(srgbRed: 1.0, green: 0.37, blue: 0.43, alpha: 1),
            end: NSColor(srgbRed: 1.0, green: 0.76, blue: 0.44, alpha: 1)
        ),
        Backdrop(
            name: "Ocean",
            start: NSColor(srgbRed: 0.13, green: 0.58, blue: 0.95, alpha: 1),
            end: NSColor(srgbRed: 0.43, green: 0.36, blue: 0.91, alpha: 1)
        ),
        Backdrop(
            name: "Mint",
            start: NSColor(srgbRed: 0.26, green: 0.91, blue: 0.48, alpha: 1),
            end: NSColor(srgbRed: 0.22, green: 0.82, blue: 0.85, alpha: 1)
        ),
        Backdrop(
            name: "Graphite",
            start: NSColor(srgbRed: 0.17, green: 0.19, blue: 0.24, alpha: 1),
            end: NSColor(srgbRed: 0.36, green: 0.39, blue: 0.47, alpha: 1)
        ),
        Backdrop(
            name: "Paper",
            start: NSColor(srgbRed: 0.96, green: 0.96, blue: 0.97, alpha: 1),
            end: NSColor(srgbRed: 0.88, green: 0.89, blue: 0.91, alpha: 1)
        )
    ]
}

/// Shared tool settings between the toolbar and the canvas.
final class EditorState: ObservableObject {
    @Published var tool: Tool = .arrow
    @Published var color: NSColor = NSColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 1)
    @Published var lineWidth: CGFloat = 4
    /// Index into `Backdrop.presets`, or -1 for none.
    @Published var backdropIndex: Int = -1
}

/// Shows the screenshot and lets the user draw annotations on it.
///
/// Annotation points are always measured from the screenshot's top-left
/// corner, so they stay put when a backdrop adds space around it.
/// The picture and its marks at one moment, kept for undo.
struct EditorSnapshot {
    let capture: Capture
    let annotations: [Annotation]
}

final class CanvasView: NSView, NSTextFieldDelegate {
    private(set) var capture: Capture
    let state: EditorState
    private var baseImage: NSImage

    /// Called when a crop (or undoing one) changes the picture's size.
    var onSizeChanged: (() -> Void)?
    /// The area being dragged out with the crop tool, in image points.
    private var cropStart: CGPoint?
    private var cropRect: CGRect?
    private var pixelatedImage: NSImage?

    private var annotations: [Annotation] = []
    private var undoStack: [EditorSnapshot] = []
    private var redoStack: [EditorSnapshot] = []
    private var current: Annotation?

    private var selected: Annotation?
    private var lastDragPoint: CGPoint?
    private var didRecordMove = false

    /// Set while a resize handle is being dragged.
    private var resizeAnchor: CGPoint?
    /// For lines and arrows: true when the dragged end is the start point.
    private var resizeMovesStart = false
    /// True while an existing text is being edited, so saving it adds no extra undo step.
    private var isReEditingText = false

    private var textField: NSTextField?
    private var textAnnotation: Annotation?
    private var observers: [AnyCancellable] = []

    var zoom: CGFloat = 1 {
        didSet { updateFrameSize() }
    }

    var backdrop: Backdrop? {
        didSet {
            commitText()
            updateFrameSize()
        }
    }

    /// The screenshot's size in points.
    var imageSize: CGSize {
        return capture.pointSize
    }

    /// Space the backdrop adds on each side.
    var padding: CGFloat {
        if backdrop == nil {
            return 0
        }
        let shortSide = min(imageSize.width, imageSize.height)
        return (max(32, min(96, shortSide * 0.1))).rounded()
    }

    /// The whole picture's size in points: screenshot plus backdrop.
    var canvasSize: CGSize {
        return CGSize(width: imageSize.width + padding * 2, height: imageSize.height + padding * 2)
    }

    init(capture: Capture, state: EditorState) {
        self.capture = capture
        self.state = state
        self.baseImage = NSImage(cgImage: capture.image, size: capture.pointSize)
        super.init(frame: NSRect(origin: .zero, size: capture.pointSize))

        // Follow the toolbar: new tool means new cursor, and no selection.
        state.$tool
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tool in
                guard let self = self else { return }
                if tool != .select {
                    self.selected = nil
                }
                self.cropRect = nil
                self.cropStart = nil
                self.window?.invalidateCursorRects(for: self)
                self.needsDisplay = true
            }
            .store(in: &observers)
    }

    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override var isFlipped: Bool { return true }
    override var acceptsFirstResponder: Bool { return true }

    override func resetCursorRects() {
        if state.tool == .select {
            addCursorRect(bounds, cursor: .arrow)
        } else {
            addCursorRect(bounds, cursor: .crosshair)
        }
    }

    private func updateFrameSize() {
        setFrameSize(NSSize(width: canvasSize.width * zoom, height: canvasSize.height * zoom))
        needsDisplay = true
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.scaleBy(x: zoom, y: zoom)
        drawContent(forExport: false)
        context.restoreGState()
    }

    /// Draws backdrop, screenshot and annotations in points.
    /// The editing extras (unfinished mark, selection box) are left out of exports.
    private func drawContent(forExport: Bool) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let imageRect = NSRect(origin: .zero, size: imageSize)

        if let backdrop = backdrop {
            let gradient = NSGradient(starting: backdrop.start, ending: backdrop.end)
            gradient?.draw(in: NSRect(origin: .zero, size: canvasSize), angle: 45)
        }

        // From here on, (0, 0) is the screenshot's top-left corner.
        context.saveGState()
        context.translateBy(x: padding, y: padding)

        if backdrop != nil {
            // The layer makes the shadow follow the rounded screenshot as one shape.
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: 0, height: -8),
                blur: 28,
                color: NSColor.black.withAlphaComponent(0.4).cgColor
            )
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            NSBezierPath(roundedRect: imageRect, xRadius: 10, yRadius: 10).addClip()
            drawBaseImage(in: imageRect)
            context.endTransparencyLayer()
            context.restoreGState()
        } else {
            drawBaseImage(in: imageRect)
        }

        var all = annotations
        if !forExport, let current = current {
            all.append(current)
        }

        let needsPixelated = all.contains { $0.tool == .blur }
        if needsPixelated && pixelatedImage == nil {
            pixelatedImage = makePixelatedImage()
        }
        // Marks stop at the picture's edge, which matters after a crop.
        context.saveGState()
        context.clip(to: imageRect)
        for annotation in all {
            annotation.draw(pixelated: pixelatedImage, canvasSize: imageSize)
        }
        context.restoreGState()

        if !forExport, let selected = selected {
            drawSelectionBox(around: selected)
        }
        if !forExport, let cropRect = cropRect {
            drawCropPreview(cropRect, imageRect: imageRect)
        }
        context.restoreGState()
    }

    private func drawBaseImage(in rect: NSRect) {
        baseImage.draw(
            in: rect,
            from: .zero,
            operation: .sourceOver,
            fraction: 1,
            respectFlipped: true,
            hints: [.interpolation: NSImageInterpolation.high.rawValue]
        )
    }

    /// Dims everything outside the area that will be kept.
    private func drawCropPreview(_ rect: CGRect, imageRect: NSRect) {
        let outside = NSBezierPath(rect: imageRect)
        outside.append(NSBezierPath(rect: rect))
        outside.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.55).setFill()
        outside.fill()

        let border = NSBezierPath(rect: rect)
        border.lineWidth = 1.5 / zoom
        NSColor.white.setStroke()
        border.stroke()
    }

    /// Cuts the picture down to `rect` (in image points) and shifts the marks to match.
    func applyCrop(_ rect: CGRect) {
        let scale = capture.scale
        let imageBounds = CGRect(x: 0, y: 0, width: capture.image.width, height: capture.image.height)
        let pixelRect = CGRect(
            x: rect.minX * scale,
            y: rect.minY * scale,
            width: rect.width * scale,
            height: rect.height * scale
        ).integral.intersection(imageBounds)

        if pixelRect.width < 4 || pixelRect.height < 4 {
            return
        }
        guard let cropped = capture.image.cropping(to: pixelRect) else { return }

        commitText()
        recordUndo()

        // Shift by the whole pixels actually cut, so marks stay exactly in place.
        let shift = CGSize(width: -pixelRect.minX / scale, height: -pixelRect.minY / scale)
        for annotation in annotations {
            annotation.move(by: shift)
        }
        selected = nil
        setCapture(Capture(image: cropped, scale: scale))
    }

    /// Swaps in a different picture and resizes the canvas for it.
    private func setCapture(_ newCapture: Capture) {
        capture = newCapture
        baseImage = NSImage(cgImage: newCapture.image, size: newCapture.pointSize)
        pixelatedImage = nil
        updateFrameSize()
        onSizeChanged?()
    }

    /// Puts back a saved picture and its marks.
    private func restore(_ snapshot: EditorSnapshot) {
        annotations = snapshot.annotations
        selected = nil
        if snapshot.capture.image !== capture.image {
            setCapture(snapshot.capture)
        }
        needsDisplay = true
    }

    private func currentSnapshot(copyingAnnotations: Bool) -> EditorSnapshot {
        if copyingAnnotations {
            return EditorSnapshot(capture: capture, annotations: annotations.map { $0.copy() })
        }
        return EditorSnapshot(capture: capture, annotations: annotations)
    }

    private func drawSelectionBox(around annotation: Annotation) {
        let box = annotation.bounds.insetBy(dx: -5, dy: -5)
        let path = NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3)
        path.lineWidth = 1.5 / zoom
        let dash: [CGFloat] = [5 / zoom, 4 / zoom]
        path.setLineDash(dash, count: 2, phase: 0)
        NSColor.white.setStroke()
        path.stroke()
        path.setLineDash(dash, count: 2, phase: 4.5 / zoom)
        NSColor.controlAccentColor.setStroke()
        path.stroke()

        // Square handles on the points that can be dragged to resize.
        let side = 8 / zoom
        for handle in annotation.handles {
            let square = NSRect(x: handle.x - side / 2, y: handle.y - side / 2, width: side, height: side)
            let handlePath = NSBezierPath(rect: square)
            handlePath.lineWidth = 1.5 / zoom
            NSColor.white.setFill()
            handlePath.fill()
            NSColor.controlAccentColor.setStroke()
            handlePath.stroke()
        }
    }

    /// The handle of the selected mark under a point, if any.
    private func handleIndex(at point: CGPoint) -> Int? {
        guard let target = selected else { return nil }
        let reach = 9 / zoom
        let handles = target.handles
        for index in 0..<handles.count {
            if abs(handles[index].x - point.x) <= reach && abs(handles[index].y - point.y) <= reach {
                return index
            }
        }
        return nil
    }

    private func makePixelatedImage() -> NSImage? {
        let input = CIImage(cgImage: capture.image)
        guard let filter = CIFilter(name: "CIPixellate") else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(max(10, 10 * capture.scale), forKey: kCIInputScaleKey)
        filter.setValue(CIVector(x: 0, y: 0), forKey: kCIInputCenterKey)

        guard let output = filter.outputImage?.cropped(to: input.extent) else { return nil }
        let ciContext = CIContext()
        guard let cgImage = ciContext.createCGImage(output, from: input.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: imageSize)
    }

    /// The final picture at full pixel resolution, annotations included.
    func renderedBitmap() -> NSBitmapImageRep? {
        commitText()

        let size = canvasSize
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int((size.width * capture.scale).rounded()),
            pixelsHigh: Int((size.height * capture.scale).rounded()),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = size

        guard let bitmapContext = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        let cgContext = bitmapContext.cgContext
        cgContext.translateBy(x: 0, y: size.height)
        cgContext.scaleBy(x: 1, y: -1)
        let flippedContext = NSGraphicsContext(cgContext: cgContext, flipped: true)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = flippedContext
        drawContent(forExport: true)
        NSGraphicsContext.restoreGraphicsState()

        return rep
    }

    func renderedImage() -> NSImage? {
        guard let rep = renderedBitmap() else { return nil }
        let image = NSImage(size: canvasSize)
        image.addRepresentation(rep)
        return image
    }

    // MARK: Undo

    /// Saves the annotations as they are now, so the next change can be undone.
    private func recordUndo() {
        undoStack.append(currentSnapshot(copyingAnnotations: true))
        redoStack.removeAll()
    }

    func undo() {
        commitText()
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(currentSnapshot(copyingAnnotations: false))
        restore(previous)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(currentSnapshot(copyingAnnotations: false))
        restore(next)
    }

    func add(_ annotation: Annotation) {
        recordUndo()
        annotations.append(annotation)
        needsDisplay = true
    }

    /// Removes the selected annotation. Returns false when nothing is selected.
    @discardableResult
    func deleteSelected() -> Bool {
        guard let target = selected else { return false }
        recordUndo()
        annotations.removeAll { $0 === target }
        selected = nil
        needsDisplay = true
        return true
    }

    /// The top-most annotation under a point.
    func annotation(at point: CGPoint) -> Annotation? {
        return annotations.last { $0.hitTest(point) }
    }

    /// Selects an annotation, for the developer self-test.
    func selectForTesting(at point: CGPoint) {
        selected = annotation(at: point)
    }

    // MARK: Mouse

    /// The mouse position measured from the screenshot's top-left corner.
    private func imagePoint(for event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: point.x / zoom - padding, y: point.y / zoom - padding)
    }

    override func mouseDown(with event: NSEvent) {
        // A click while typing finishes the text first.
        if textField != nil {
            commitText()
            window?.makeFirstResponder(self)
            return
        }
        window?.makeFirstResponder(self)

        let point = imagePoint(for: event)

        if state.tool == .select {
            didRecordMove = false
            resizeAnchor = nil

            // A handle of the current selection wins over picking something else.
            if let index = handleIndex(at: point), let target = selected {
                resizeAnchor = target.anchor(forHandle: index)
                resizeMovesStart = (target.tool == .arrow || target.tool == .line) && index == 0
                lastDragPoint = point
                return
            }

            selected = annotation(at: point)
            lastDragPoint = point
            needsDisplay = true

            // Double-click a text to change its words.
            if event.clickCount == 2, let target = selected, target.tool == .text {
                reEditText(target)
            }
            return
        }

        if state.tool == .crop {
            cropStart = point
            cropRect = nil
            return
        }

        let annotation = Annotation(tool: state.tool, color: state.color, lineWidth: state.lineWidth, start: point)

        switch state.tool {
        case .text:
            beginText(annotation)
        case .counter:
            var highest = 0
            for existing in annotations where existing.tool == .counter {
                highest = max(highest, existing.number)
            }
            annotation.number = highest + 1
            add(annotation)
        default:
            annotation.points.append(point)
            current = annotation
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        var point = imagePoint(for: event)

        if state.tool == .select {
            guard let target = selected, let last = lastDragPoint else { return }
            // One undo step for the whole drag, saved when it starts.
            if !didRecordMove {
                recordUndo()
                didRecordMove = true
            }
            if let anchor = resizeAnchor {
                if event.modifierFlags.contains(.shift) {
                    point = constrained(point, from: anchor, tool: target.tool)
                }
                // Lines keep their direction: the arrow head stays on the same end.
                if resizeMovesStart {
                    target.points = [point, anchor]
                } else {
                    target.points = [anchor, point]
                }
                lastDragPoint = point
                needsDisplay = true
                return
            }
            target.move(by: CGSize(width: point.x - last.x, height: point.y - last.y))
            lastDragPoint = point
            needsDisplay = true
            return
        }

        if state.tool == .crop {
            guard let start = cropStart else { return }
            let dragged = CGRect(
                x: min(start.x, point.x),
                y: min(start.y, point.y),
                width: abs(start.x - point.x),
                height: abs(start.y - point.y)
            )
            cropRect = dragged.intersection(CGRect(origin: .zero, size: imageSize))
            needsDisplay = true
            return
        }

        guard let current = current else { return }
        if current.tool == .pen {
            current.points.append(point)
        } else {
            if event.modifierFlags.contains(.shift) {
                point = constrained(point, from: current.points[0], tool: current.tool)
            }
            current.points[current.points.count - 1] = point
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        lastDragPoint = nil
        resizeAnchor = nil

        if state.tool == .crop {
            let chosen = cropRect
            cropStart = nil
            cropRect = nil
            needsDisplay = true
            if let chosen = chosen, chosen.width >= 4, chosen.height >= 4 {
                applyCrop(chosen)
                // Back to the arrow so the next drag does not crop again by accident.
                state.tool = .arrow
            }
            return
        }

        guard let finished = current else { return }
        current = nil
        if finished.isTooSmall {
            needsDisplay = true
            return
        }
        add(finished)
    }

    /// Shift keeps lines at 45 degree steps and shapes square.
    private func constrained(_ point: CGPoint, from start: CGPoint, tool: Tool) -> CGPoint {
        let dx = point.x - start.x
        let dy = point.y - start.y

        switch tool {
        case .arrow, .line:
            let length = sqrt(dx * dx + dy * dy)
            let step = CGFloat.pi / 4
            let angle = (atan2(dy, dx) / step).rounded() * step
            return CGPoint(x: start.x + cos(angle) * length, y: start.y + sin(angle) * length)
        case .rectangle, .ellipse:
            let side = max(abs(dx), abs(dy))
            let signX: CGFloat = dx < 0 ? -1 : 1
            let signY: CGFloat = dy < 0 ? -1 : 1
            return CGPoint(x: start.x + side * signX, y: start.y + side * signY)
        default:
            return point
        }
    }

    // MARK: Text

    private func beginText(_ annotation: Annotation) {
        let field = NSTextField(string: "")
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: annotation.fontSize * zoom, weight: .semibold)
        field.textColor = annotation.color
        field.delegate = self
        field.cell?.wraps = false
        field.cell?.isScrollable = true

        let origin = annotation.points[0]
        let height = ceil(annotation.fontSize * zoom * 1.3)
        // The field pads its text by 2 points; shift so the text lands on the click.
        field.frame = NSRect(
            x: (origin.x + padding) * zoom - 2,
            y: (origin.y + padding) * zoom,
            width: 40,
            height: height
        )

        addSubview(field)
        textField = field
        textAnnotation = annotation
        window?.makeFirstResponder(field)
    }

    /// Puts an existing text back into an editable field.
    private func reEditText(_ annotation: Annotation) {
        recordUndo()
        annotations.removeAll { $0 === annotation }
        selected = nil
        isReEditingText = true

        beginText(annotation)
        textField?.stringValue = annotation.text
        if let field = textField {
            let wanted = field.attributedStringValue.size().width + 12
            field.frame.size.width = max(40, wanted)
            field.currentEditor()?.selectAll(nil)
        }
        needsDisplay = true
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = textField else { return }
        let wanted = field.attributedStringValue.size().width + 12
        let available = bounds.width - field.frame.minX
        field.frame.size.width = max(40, min(wanted, available))
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        commitText()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            textField?.stringValue = ""
            commitText()
            window?.makeFirstResponder(self)
            return true
        }
        return false
    }

    var isEditingText: Bool {
        return textField != nil
    }

    func commitText() {
        guard let field = textField, let annotation = textAnnotation else { return }
        textField = nil
        textAnnotation = nil

        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        field.removeFromSuperview()

        let wasReEditing = isReEditingText
        isReEditingText = false

        if !value.isEmpty {
            annotation.text = value
            if wasReEditing {
                // The undo step was already saved when editing began.
                annotations.append(annotation)
                needsDisplay = true
            } else {
                add(annotation)
            }
        }
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        let hasCommand = event.modifierFlags.contains(.command)
        guard !hasCommand, let key = event.charactersIgnoringModifiers?.lowercased() else {
            super.keyDown(with: event)
            return
        }

        for tool in Tool.allCases where tool.shortcut == key {
            state.tool = tool
            return
        }

        let deleteKeyCode: UInt16 = 51
        let forwardDeleteKeyCode: UInt16 = 117
        if event.keyCode == deleteKeyCode || event.keyCode == forwardDeleteKeyCode {
            // Delete removes the selected mark, or steps back when none is selected.
            if !deleteSelected() {
                undo()
            }
            return
        }

        if selected != nil, nudgeSelected(keyCode: event.keyCode, bigStep: event.modifierFlags.contains(.shift)) {
            return
        }
        super.keyDown(with: event)
    }

    /// Arrow keys move the selected mark by 1 point, or 10 with Shift.
    private func nudgeSelected(keyCode: UInt16, bigStep: Bool) -> Bool {
        let step: CGFloat = bigStep ? 10 : 1
        var delta = CGSize.zero

        switch keyCode {
        case 123: delta.width = -step
        case 124: delta.width = step
        case 125: delta.height = step
        case 126: delta.height = -step
        default: return false
        }

        recordUndo()
        selected?.move(by: delta)
        needsDisplay = true
        return true
    }
}
