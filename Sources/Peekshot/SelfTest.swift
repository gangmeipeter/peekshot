import AppKit

/// Developer check: draws one of every annotation, then saves the export and
/// a snapshot of the editor window. Run with `--open image --selftest folder`.
enum SelfTest {
    static func run(editor: EditorWindowController, outputFolder: String) {
        if CommandLine.arguments.contains("--demo") {
            runDemo(editor: editor, outputFolder: outputFolder)
            return
        }
        let canvas = editor.canvas
        let size = canvas.imageSize
        let red = canvas.state.color
        let blue = NSColor(srgbRed: 0.0, green: 0.48, blue: 1.0, alpha: 1)
        let yellow = NSColor(srgbRed: 1.0, green: 0.8, blue: 0.0, alpha: 1)

        func make(_ tool: Tool, _ color: NSColor, _ points: [CGPoint]) -> Annotation {
            let annotation = Annotation(tool: tool, color: color, lineWidth: 4, start: points[0])
            annotation.points = points
            return annotation
        }
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            return CGPoint(x: size.width * x, y: size.height * y)
        }

        canvas.add(make(.arrow, red, [at(0.1, 0.1), at(0.35, 0.3)]))
        canvas.add(make(.rectangle, blue, [at(0.45, 0.1), at(0.7, 0.3)]))
        canvas.add(make(.ellipse, red, [at(0.75, 0.1), at(0.95, 0.3)]))
        canvas.add(make(.line, blue, [at(0.1, 0.4), at(0.35, 0.45)]))
        canvas.add(make(.pen, red, [at(0.45, 0.4), at(0.5, 0.5), at(0.55, 0.4), at(0.6, 0.5), at(0.65, 0.4)]))
        canvas.add(make(.highlight, yellow, [at(0.7, 0.38), at(0.95, 0.5)]))
        canvas.add(make(.blur, red, [at(0.1, 0.6), at(0.45, 0.9)]))

        let text = make(.text, red, [at(0.5, 0.6)])
        text.text = "Top-left of this text is at 50%, 60%"
        canvas.add(text)

        let first = make(.counter, red, [at(0.55, 0.8)])
        first.number = 1
        canvas.add(first)
        let second = make(.counter, yellow, [at(0.7, 0.8)])
        second.number = 2
        canvas.add(second)

        // With `--edit`, also exercise select, move, delete, undo and the backdrop.
        if CommandLine.arguments.contains("--edit") {
            canvas.state.tool = .select

            // Move the blue rectangle down by dragging it with the keyboard nudge path.
            canvas.selectForTesting(at: at(0.46, 0.2))
            if let rectangle = canvas.annotation(at: at(0.46, 0.2)) {
                NSLog("Peekshot selftest: picked \(rectangle.tool) at the rectangle's edge")
            }
            // Delete step number 2, then undo and redo it to prove both work.
            canvas.selectForTesting(at: at(0.7, 0.8))
            let deleted = canvas.deleteSelected()
            canvas.undo()
            let afterUndo = canvas.annotation(at: at(0.7, 0.8)) != nil
            canvas.redo()
            let afterRedo = canvas.annotation(at: at(0.7, 0.8)) != nil
            NSLog("Peekshot selftest: deleted \(deleted), back after undo \(afterUndo), still there after redo \(afterRedo)")

            canvas.state.backdropIndex = 1
        }

        // With `--crop`, cut down to the top-right part and check undo puts it back.
        if CommandLine.arguments.contains("--crop") {
            let before = canvas.imageSize
            canvas.applyCrop(CGRect(x: size.width * 0.4, y: 0, width: size.width * 0.6, height: size.height * 0.55))
            let cropped = canvas.imageSize
            canvas.undo()
            let restored = canvas.imageSize
            canvas.redo()
            NSLog("Peekshot selftest: crop \(before) -> \(cropped), undo -> \(restored), redo -> \(canvas.imageSize)")
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            let folder = URL(fileURLWithPath: outputFolder)

            // Select the arrow right before the snapshot so its selection box shows.
            // Done late because a stray key press in the test window can switch tools.
            if CommandLine.arguments.contains("--edit") {
                canvas.selectForTesting(at: at(0.2, 0.18))
                canvas.display()
            }

            if let bitmap = canvas.renderedBitmap(), let data = bitmap.representation(using: .png, properties: [:]) {
                try? data.write(to: folder.appendingPathComponent("export.png"))
                NSLog("Peekshot selftest: export \(bitmap.pixelsWide)x\(bitmap.pixelsHigh) pixels, \(bitmap.size) points")
            }

            if let content = editor.window.contentView, let snapshot = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
                content.cacheDisplay(in: content.bounds, to: snapshot)
                if let data = snapshot.representation(using: .png, properties: [:]) {
                    try? data.write(to: folder.appendingPathComponent("window.png"))
                }
            }
            NSApp.terminate(nil)
        }
    }

    /// Developer check for scrolling capture: slides a window down a tall image
    /// the way scrolling would, stitches the frames, and compares with the source.
    static func runStitchTest(imagePath: String, outputFolder: String) {
        guard let source = NSImage(contentsOfFile: imagePath)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            NSLog("Peekshot stitchtest: could not load image")
            return
        }
        let frameHeight = 600
        let positions = [0, 40, 41, 200, 200, 520, 900, 880, 900, 1250, 1600, 1950, 2300, source.height - frameHeight]

        let stitcher = Stitcher()
        for position in positions {
            let rect = CGRect(x: 0, y: position, width: source.width, height: frameHeight)
            guard let frame = source.cropping(to: rect) else { continue }
            let started = Date()
            let result = stitcher.add(frame)
            let milliseconds = Int(Date().timeIntervalSince(started) * 1000)
            NSLog("Peekshot stitchtest: scrolled to \(position) -> \(result), total \(stitcher.totalHeight), \(milliseconds) ms")
        }

        // A jump bigger than the overlap must be refused, not guessed.
        let lost = Stitcher()
        if let first = source.cropping(to: CGRect(x: 0, y: 0, width: source.width, height: frameHeight)),
           let far = source.cropping(to: CGRect(x: 0, y: 1500, width: source.width, height: frameHeight)) {
            _ = lost.add(first)
            NSLog("Peekshot stitchtest: big jump -> \(lost.add(far))")
        }

        guard let stitched = stitcher.makeImage() else {
            NSLog("Peekshot stitchtest: no image")
            return
        }
        let rep = NSBitmapImageRep(cgImage: stitched)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: outputFolder).appendingPathComponent("stitched.png"))
        }

        let sourceGray = Stitcher.grayRows(of: source) ?? []
        let stitchedGray = Stitcher.grayRows(of: stitched) ?? []
        var worst = 0
        if sourceGray.count == stitchedGray.count {
            var total = 0
            var badRows: [Int] = []
            for index in 0..<sourceGray.count {
                let difference = abs(Int(sourceGray[index]) - Int(stitchedGray[index]))
                total += difference
                worst = max(worst, difference)
                let row = index / 64
                if difference > 8 && badRows.last != row {
                    badRows.append(row)
                }
            }
            NSLog("Peekshot stitchtest: mean difference \(Double(total) / Double(sourceGray.count)), \(badRows.count) rows differ by more than 8: \(badRows.prefix(30))")
        } else {
            worst = -1
        }
        NSLog("Peekshot stitchtest: source \(source.width)x\(source.height), stitched \(stitched.width)x\(stitched.height), worst pixel difference \(worst)")
    }

    /// Developer check for the color loupe and ruler: draws both at a fixed
    /// point on an image and saves what the overlay would show.
    static func runInspectTest(imagePath: String, x: CGFloat, y: CGFloat, outputFolder: String) {
        guard let image = NSImage(contentsOfFile: imagePath)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            print("could not load image")
            return
        }
        // Treat the image as a 2x screen.
        let capture = Capture(image: image, scale: 2)
        let frame = NSRect(origin: .zero, size: capture.pointSize)
        let point = NSPoint(x: x, y: y)

        if let buffer = PixelBuffer(image: image) {
            let pixelX = Int(x * 2)
            let pixelY = Int((frame.height - y) * 2)
            let measurement = Ruler.measure(in: buffer, x: pixelX, y: pixelY)
            print("pixel \(pixelX),\(pixelY) color \(InspectView.hexString(buffer.rgb(x: pixelX, y: pixelY)))")
            print("edges left \(measurement.left) right \(measurement.right) top \(measurement.top) bottom \(measurement.bottom), \(measurement.width)x\(measurement.height) px")
        }

        for (mode, name) in [(InspectMode.color, "inspect-color.png"), (InspectMode.ruler, "inspect-ruler.png")] {
            let view = InspectView(capture: capture, mode: mode, frame: frame)
            view.setMouseForTesting(point)
            guard let rep = view.bitmapImageRepForCachingDisplay(in: frame) else { continue }
            view.cacheDisplay(in: frame, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) {
                try? data.write(to: URL(fileURLWithPath: outputFolder).appendingPathComponent(name))
            }
        }
    }

    /// Counts rows and columns of pure black at each edge of an image.
    static func blackEdges(of buffer: PixelBuffer) -> String {
        func isBlackRow(_ y: Int) -> Bool {
            var x = 0
            while x < buffer.width {
                let pixel = buffer.rgb(x: x, y: y)
                if pixel.0 + pixel.1 + pixel.2 > 6 { return false }
                x += 7
            }
            return true
        }
        func isBlackColumn(_ x: Int) -> Bool {
            var y = 0
            while y < buffer.height {
                let pixel = buffer.rgb(x: x, y: y)
                if pixel.0 + pixel.1 + pixel.2 > 6 { return false }
                y += 7
            }
            return true
        }
        var top = 0
        while top < buffer.height && isBlackRow(top) { top += 1 }
        var bottom = 0
        while bottom < buffer.height && isBlackRow(buffer.height - 1 - bottom) { bottom += 1 }
        var left = 0
        while left < buffer.width && isBlackColumn(left) { left += 1 }
        var right = 0
        while right < buffer.width && isBlackColumn(buffer.width - 1 - right) { right += 1 }
        return "top \(top) bottom \(bottom) left \(left) right \(right)"
    }

    /// Marks up the sample report from `scripts/make-sample.swift` and saves
    /// the pictures the README shows. Add `--backdrop` for the backdrop version.
    static func runDemo(editor: EditorWindowController, outputFolder: String) {
        let canvas = editor.canvas
        let red = NSColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 1)
        let yellow = NSColor(srgbRed: 1.0, green: 0.8, blue: 0.0, alpha: 1)
        let blue = NSColor(srgbRed: 0.0, green: 0.48, blue: 1.0, alpha: 1)

        func make(_ tool: Tool, _ color: NSColor, _ width: CGFloat, _ points: [CGPoint]) -> Annotation {
            let annotation = Annotation(tool: tool, color: color, lineWidth: width, start: points[0])
            annotation.points = points
            return annotation
        }

        canvas.add(make(.highlight, yellow, 4, [CGPoint(x: 56, y: 148), CGPoint(x: 368, y: 174)]))
        canvas.add(make(.blur, red, 4, [CGPoint(x: 174, y: 264), CGPoint(x: 372, y: 294)]))
        canvas.add(make(.ellipse, red, 4, [CGPoint(x: 44, y: 328), CGPoint(x: 262, y: 380)]))
        canvas.add(make(.rectangle, red, 4, [CGPoint(x: 742, y: 150), CGPoint(x: 796, y: 406)]))
        canvas.add(make(.arrow, red, 4, [CGPoint(x: 640, y: 112), CGPoint(x: 736, y: 160)]))

        let label = make(.text, red, 4, [CGPoint(x: 548, y: 78)])
        label.text = "Best month"
        canvas.add(label)

        let first = make(.counter, blue, 4, [CGPoint(x: 34, y: 160)])
        first.number = 1
        canvas.add(first)
        let second = make(.counter, blue, 4, [CGPoint(x: 34, y: 190)])
        second.number = 2
        canvas.add(second)

        if CommandLine.arguments.contains("--backdrop") {
            canvas.state.backdropIndex = 1
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            let folder = URL(fileURLWithPath: outputFolder)
            canvas.display()

            if let bitmap = canvas.renderedBitmap(), let data = bitmap.representation(using: .png, properties: [:]) {
                try? data.write(to: folder.appendingPathComponent("demo-export.png"))
            }
            if let content = editor.window.contentView, let snapshot = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
                content.cacheDisplay(in: content.bounds, to: snapshot)
                if let data = snapshot.representation(using: .png, properties: [:]) {
                    try? data.write(to: folder.appendingPathComponent("demo-window.png"))
                }
            }
            NSApp.terminate(nil)
        }
    }
}
