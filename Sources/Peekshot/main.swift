import AppKit

// Developer check: `Peekshot --stitchtest tall-image.png output-folder`
if let index = CommandLine.arguments.firstIndex(of: "--stitchtest"), index + 2 < CommandLine.arguments.count {
    SelfTest.runStitchTest(imagePath: CommandLine.arguments[index + 1], outputFolder: CommandLine.arguments[index + 2])
    exit(0)
}

// Developer check: `Peekshot --ocrtest image.png` prints the text it finds.
if let index = CommandLine.arguments.firstIndex(of: "--ocrtest"), index + 1 < CommandLine.arguments.count {
    let path = CommandLine.arguments[index + 1]
    if let image = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
        print(TextRecognizer.recognize(in: image))
    } else {
        print("could not load \(path)")
    }
    exit(0)
}

// Developer check: `Peekshot --windowtest output-folder` lists windows and captures the front one.
if let index = CommandLine.arguments.firstIndex(of: "--windowtest"), index + 1 < CommandLine.arguments.count {
    let folder = CommandLine.arguments[index + 1]
    let found = WindowFinder.visibleWindows()
    print("permission: \(ScreenCapturer.hasPermission()), windows: \(found.count)")
    for window in found.prefix(6) {
        print("  id \(window.id) frame \(window.frame)")
    }
    if let front = found.first {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                let capture = try await ScreenCapturer.captureWindow(id: front.id)
                let rep = NSBitmapImageRep(cgImage: capture.image)
                let data = rep.representation(using: .png, properties: [:])
                try data?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("window-capture.png"))
                print("captured \(capture.image.width)x\(capture.image.height) at scale \(capture.scale)")
            } catch {
                print("capture failed: \(error)")
            }
            done.signal()
        }
        done.wait()
    }
    exit(0)
}

// Developer check: `Peekshot --inspecttest image.png x y output-folder`
if let index = CommandLine.arguments.firstIndex(of: "--inspecttest"), index + 4 < CommandLine.arguments.count {
    let arguments = CommandLine.arguments
    SelfTest.runInspectTest(
        imagePath: arguments[index + 1],
        x: CGFloat(Double(arguments[index + 2]) ?? 0),
        y: CGFloat(Double(arguments[index + 3]) ?? 0),
        outputFolder: arguments[index + 4]
    )
    exit(0)
}

// Developer check: `Peekshot --cliptest a.png b.png` runs the multi-screen
// clipboard path on two images, using a private clipboard so yours is untouched.
if let index = CommandLine.arguments.firstIndex(of: "--cliptest"), index + 2 < CommandLine.arguments.count {
    var captures: [Capture] = []
    for path in [CommandLine.arguments[index + 1], CommandLine.arguments[index + 2]] {
        if let image = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            captures.append(Capture(image: image, scale: 2))
        }
    }
    let files = Output.writeScreenFiles(captures)
    let testBoard = NSPasteboard(name: NSPasteboard.Name("peekshot-test"))
    Output.copyFiles(files, to: testBoard)

    print("files written: \(files.count)")
    for item in testBoard.pasteboardItems ?? [] {
        let name = URL(string: item.string(forType: .fileURL) ?? "")?.lastPathComponent ?? "?"
        let bytes = item.data(forType: .png)?.count ?? 0
        print("  item: \(name), png \(bytes) bytes, exists \(FileManager.default.fileExists(atPath: URL(string: item.string(forType: .fileURL) ?? "")?.path ?? ""))")
    }
    testBoard.releaseGlobally()
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
