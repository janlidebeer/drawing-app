import Foundation
import CanvasKit
#if canImport(ImageIO) && canImport(CoreGraphics) && canImport(UniformTypeIdentifiers)
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
#endif

public enum ExportError: Error, LocalizedError, Equatable {
    case unavailable
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .unavailable: return "Exporting PNG needs macOS. This build can't write images."
        case .encodingFailed: return "The image couldn't be encoded. Try a smaller canvas or free up memory."
        }
    }
}

/// PNG is the only export format in milestone 1 (decided with the user on 2026-10-24). JPEG, TIFF, PDF and
/// PSD come later. The export uses the same `Compositing.flatten` as the screen, in Display P3.
public enum PNGExporter {
    public static func pngData(layer: TileStore, background: (UInt8, UInt8, UInt8, UInt8)?) throws -> Data {
        #if canImport(ImageIO) && canImport(CoreGraphics) && canImport(UniformTypeIdentifiers)
        let bytes = Compositing.flattenAll(layer: layer, background: background)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let space = CGColorSpace(name: CGColorSpace.displayP3) else { throw ExportError.encodingFailed }
        let bitmap = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let image = CGImage(width: layer.width, height: layer.height,
                                  bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: layer.width * 4,
                                  space: space, bitmapInfo: bitmap, provider: provider, decode: nil,
                                  shouldInterpolate: false, intent: .defaultIntent) else { throw ExportError.encodingFailed }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            throw ExportError.encodingFailed
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw ExportError.encodingFailed }
        return out as Data
        #else
        throw ExportError.unavailable
        #endif
    }

    /// Writes atomically: the destination is either the old file or the complete new one.
    public static func write(layer: TileStore, background: (UInt8, UInt8, UInt8, UInt8)?, to url: URL) throws {
        try pngData(layer: layer, background: background).write(to: url, options: .atomic)
    }
}
