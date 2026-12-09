import AppKit
import Vision

/// Reads text out of an image with Apple's on-device recognizer.
enum TextRecognizer {
    /// One piece of recognized text and where it sits. The box uses Vision's
    /// coordinates: 0 to 1, origin bottom-left.
    private struct Piece {
        let text: String
        let box: CGRect
    }

    /// Returns the text top to bottom, one line per row of text in the image.
    /// QR codes and barcodes in the image are decoded and added at the end.
    static func recognize(in image: CGImage) -> String {
        let text = recognizeText(in: image)
        var lines: [String] = []
        if !text.isEmpty {
            lines.append(text)
        }
        for payload in readCodes(in: image) where !text.contains(payload) {
            lines.append(payload)
        }
        return lines.joined(separator: "\n")
    }

    /// The contents of any QR codes or barcodes in the image.
    static func readCodes(in image: CGImage) -> [String] {
        let request = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            NSLog("Peekshot: code reading failed: \(error)")
            return []
        }

        var payloads: [String] = []
        for observation in request.results ?? [] {
            if let payload = observation.payloadStringValue, !payloads.contains(payload) {
                payloads.append(payload)
            }
        }
        return payloads
    }

    private static func recognizeText(in image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            NSLog("Peekshot: text recognition failed: \(error)")
            return ""
        }

        var pieces: [Piece] = []
        for observation in request.results ?? [] {
            guard let best = observation.topCandidates(1).first else { continue }
            pieces.append(Piece(text: best.string, box: observation.boundingBox))
        }
        return joinIntoLines(pieces)
    }

    /// Runs off the main thread and calls back on it.
    static func recognize(in image: CGImage, completion: @escaping (String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let text = recognize(in: image)
            DispatchQueue.main.async {
                completion(text)
            }
        }
    }

    /// Pieces that sit on the same row become one line, read left to right.
    private static func joinIntoLines(_ pieces: [Piece]) -> String {
        // Highest on the page first.
        let sorted = pieces.sorted { $0.box.midY > $1.box.midY }

        var rows: [[Piece]] = []
        for piece in sorted {
            if let lastRow = rows.last, let anchor = lastRow.first {
                let tolerance = min(anchor.box.height, piece.box.height) * 0.5
                if abs(anchor.box.midY - piece.box.midY) < tolerance {
                    rows[rows.count - 1].append(piece)
                    continue
                }
            }
            rows.append([piece])
        }

        var lines: [String] = []
        for row in rows {
            let leftToRight = row.sorted { $0.box.minX < $1.box.minX }
            let texts = leftToRight.map { $0.text }
            lines.append(texts.joined(separator: "  "))
        }
        return lines.joined(separator: "\n")
    }

    /// Recognizes, copies to the clipboard, and shows a short notice.
    static func copyText(from image: CGImage) {
        recognize(in: image) { text in
            if text.isEmpty {
                Toast.show("No text found")
                return
            }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)

            let lineCount = text.components(separatedBy: "\n").count
            if lineCount == 1 {
                Toast.show("Copied 1 line of text")
            } else {
                Toast.show("Copied \(lineCount) lines of text")
            }
        }
    }
}

/// A small notice that fades out by itself.
enum Toast {
    private static var panel: NSPanel?
    private static var hideWork: DispatchWorkItem?

    /// Removes the notice right away, for example just before a capture.
    static func hide() {
        hideWork?.cancel()
        hideWork = nil
        panel?.orderOut(nil)
        panel = nil
    }

    static func show(_ message: String) {
        hideWork?.cancel()
        panel?.orderOut(nil)

        let label = NSTextField(labelWithString: message)
        label.font = NSFont.systemFont(ofSize: 14, weight: .medium)
        label.textColor = .white
        label.sizeToFit()

        let padding: CGFloat = 16
        let size = NSSize(width: label.frame.width + padding * 2, height: label.frame.height + padding)

        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouseLocation) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
        let origin = NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 80)

        let newPanel = NSPanel(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isReleasedWhenClosed = false
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.level = .statusBar
        newPanel.ignoresMouseEvents = true
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let background = NSView(frame: NSRect(origin: .zero, size: size))
        background.wantsLayer = true
        background.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.8).cgColor
        background.layer?.cornerRadius = size.height / 2
        label.setFrameOrigin(NSPoint(x: padding, y: (size.height - label.frame.height) / 2))
        background.addSubview(label)

        newPanel.contentView = background
        newPanel.alphaValue = 1
        newPanel.orderFrontRegardless()
        panel = newPanel

        let work = DispatchWorkItem {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.3
                newPanel.animator().alphaValue = 0
            }, completionHandler: {
                newPanel.orderOut(nil)
                if panel === newPanel {
                    panel = nil
                }
            })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }
}
