import CoreGraphics
import Foundation

/// Joins frames of a scrolling area into one tall image.
///
/// Each new frame is compared with the last accepted one to find how many
/// pixel rows the content moved up. Only the newly revealed rows at the bottom
/// are kept. Scrolling up, or not moving, adds nothing.
final class Stitcher {
    enum AddResult {
        case started
        case unchanged
        case grew(rows: Int)
        case lostTrack
        case full
    }

    /// Frames are squeezed to this many gray columns for comparing.
    private static let grayWidth = 64
    /// The rightmost columns are skipped because a scroll bar lives there.
    private static let usableGrayWidth = 58
    /// Average difference per pixel (0 to 255) below which two frames match.
    private static let matchThreshold: Double = 6
    private static let maxTotalHeight = 40000

    private var strips: [CGImage] = []
    private var previousGray: [UInt8] = []
    private var frameWidth = 0
    private var frameHeight = 0
    private(set) var totalHeight = 0

    func add(_ frame: CGImage) -> AddResult {
        guard let gray = Stitcher.grayRows(of: frame) else {
            return .unchanged
        }

        if strips.isEmpty {
            guard let copy = Stitcher.copyRows(of: frame, from: 0, count: frame.height) else {
                return .unchanged
            }
            strips.append(copy)
            previousGray = gray
            frameWidth = frame.width
            frameHeight = frame.height
            totalHeight = frame.height
            return .started
        }

        if frame.width != frameWidth || frame.height != frameHeight {
            return .unchanged
        }
        if totalHeight >= Stitcher.maxTotalHeight {
            return .full
        }

        guard let offset = Stitcher.findOffset(previous: previousGray, current: gray, height: frameHeight) else {
            return .lostTrack
        }
        if offset == 0 {
            return .unchanged
        }

        guard let strip = Stitcher.copyRows(of: frame, from: frameHeight - offset, count: offset) else {
            return .unchanged
        }
        strips.append(strip)
        previousGray = gray
        totalHeight += offset
        return .grew(rows: offset)
    }

    /// The finished tall image, or nil when nothing was captured.
    func makeImage() -> CGImage? {
        guard let first = strips.first, totalHeight > 0 else {
            return nil
        }
        guard let context = Stitcher.makeContext(width: frameWidth, height: totalHeight, like: first) else {
            return nil
        }

        // Core Graphics counts from the bottom, so the first strip goes highest.
        var drawnRows = 0
        for strip in strips {
            let y = totalHeight - drawnRows - strip.height
            context.draw(strip, in: CGRect(x: 0, y: y, width: strip.width, height: strip.height))
            drawnRows += strip.height
        }
        return context.makeImage()
    }

    // MARK: Matching

    /// How many rows the content moved up between two frames.
    /// Returns nil when no shift makes the frames line up.
    static func findOffset(previous: [UInt8], current: [UInt8], height: Int) -> Int? {
        let width = grayWidth
        let usable = usableGrayWidth

        // Skip the top and bottom edges, where sticky headers and footers sit.
        let margin = height / 8
        let minimumRows = max(8, height / 20)
        let rowStep = 2

        var bestOffset = -1
        var bestError = Double.greatestFiniteMagnitude

        previous.withUnsafeBufferPointer { previousRows in
            current.withUnsafeBufferPointer { currentRows in
                var offset = 0
                while true {
                    let firstRow = margin
                    let lastRow = height - offset - margin
                    let rowCount = (lastRow - firstRow) / rowStep
                    if rowCount < minimumRows {
                        break
                    }

                    let pixelCount = rowCount * usable
                    // Once a match exists, stop adding up a shift as soon as it is worse.
                    var giveUpAt = Int.max
                    if bestOffset >= 0 {
                        giveUpAt = Int(bestError * Double(pixelCount)) + 1
                    }
                    var sum = 0
                    var row = firstRow
                    var gaveUp = false

                    while row < lastRow {
                        let previousStart = (row + offset) * width
                        let currentStart = row * width
                        var column = 0
                        while column < usable {
                            let a = Int(previousRows[previousStart + column])
                            let b = Int(currentRows[currentStart + column])
                            sum += abs(a - b)
                            column += 1
                        }
                        if bestOffset >= 0 && sum > giveUpAt {
                            gaveUp = true
                            break
                        }
                        row += rowStep
                    }

                    if !gaveUp {
                        let error = Double(sum) / Double(pixelCount)
                        if error < bestError {
                            bestError = error
                            bestOffset = offset
                        }
                        // Nothing moved: no need to try other shifts.
                        if offset == 0 && error < 0.5 {
                            break
                        }
                    }
                    offset += 1
                }
            }
        }

        if bestOffset < 0 || bestError > matchThreshold {
            return nil
        }
        return bestOffset
    }

    // MARK: Pixels

    /// The frame as gray bytes, full height but only `grayWidth` wide, top row first.
    static func grayRows(of image: CGImage) -> [UInt8]? {
        let width = grayWidth
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height)

        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else {
                return false
            }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }

        if !drawn {
            return nil
        }
        return pixels
    }

    /// A standalone copy of some rows, so the full frame can be freed.
    static func copyRows(of image: CGImage, from firstRow: Int, count: Int) -> CGImage? {
        let rect = CGRect(x: 0, y: firstRow, width: image.width, height: count)
        guard let cropped = image.cropping(to: rect) else {
            return nil
        }
        guard let context = makeContext(width: cropped.width, height: cropped.height, like: image) else {
            return nil
        }
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: cropped.width, height: cropped.height))
        return context.makeImage()
    }

    private static func makeContext(width: Int, height: Int, like image: CGImage) -> CGContext? {
        let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

        if let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: bitmapInfo
        ) {
            return context
        }
        // Some screen color spaces cannot back a bitmap; fall back to sRGB.
        return CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo
        )
    }
}
