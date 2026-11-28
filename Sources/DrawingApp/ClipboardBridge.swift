import AppKit
import CoreGraphics
import ImageIO
import CanvasKit
import DocumentKit

/// Copy and paste between the canvas and the system clipboard. The clipboard holds a PNG (so other apps can
/// paste it); a paste of something this app copied itself goes back to the same place on the canvas.
enum ClipboardBridge {
    private static var lastWrite: (changeCount: Int, clip: ClipImage)?

    // MARK: PNG conversion (no clipboard involved, so it can be tested)

    static func pngData(for clip: ClipImage) throws -> Data {
        try PNGExporter.pngData(rgba: clip.rgba, width: clip.width, height: clip.height)
    }

    /// Decode any image the system can read into premultiplied Display P3 pixels. Nil if it is not an image,
    /// is empty, or is larger than 16384 px on a side.
    static func clip(fromImageData data: Data) -> ClipImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return clip(from: image)
    }

    static func clip(from image: CGImage) -> ClipImage? {
        let w = image.width, h = image.height
        guard w > 0, h > 0, w <= 16_384, h <= 16_384,
              let space = CGColorSpace(name: CGColorSpace.displayP3) else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        if !drawn || !bytes.contains(where: { $0 != 0 }) { return nil }
        return ClipImage(x: 0, y: 0, width: w, height: h, rgba: bytes)
    }

    // MARK: the system clipboard

    static func write(_ clip: ClipImage) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let data = try? pngData(for: clip) { pb.setData(data, forType: .png) }
        lastWrite = (pb.changeCount, clip)
    }

    /// True when there is something that could be pasted.
    static var hasImage: Bool {
        let pb = NSPasteboard.general
        if let last = lastWrite, last.changeCount == pb.changeCount { return true }
        return pb.data(forType: .png) != nil || pb.data(forType: .tiff) != nil
    }

    /// The clipboard's image, and whether this app put it there (then it should go back where it came from).
    static func read() -> (clip: ClipImage, fromThisApp: Bool)? {
        let pb = NSPasteboard.general
        if let last = lastWrite, last.changeCount == pb.changeCount { return (last.clip, true) }
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = pb.data(forType: type), let clip = clip(fromImageData: data) { return (clip, false) }
        }
        return nil
    }
}
