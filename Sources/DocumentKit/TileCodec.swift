import Foundation
import CanvasKit
#if canImport(Compression)
import Compression
#endif

/// One tile on disk: a one-byte tag, then the data. Tag 0 = raw pixels, tag 1 = LZ4 (Apple's Compression
/// framework). A tile is stored raw when compression does not make it smaller, and always raw where the
/// Compression framework does not exist, so a file written anywhere can be read by the raw path.
public enum TileCodec {
    public static let rawTag: UInt8 = 0
    public static let lz4Tag: UInt8 = 1

    public static func encode(_ pixels: [UInt8]) -> Data {
        precondition(pixels.count == TileStore.bytesPerTile, "a tile is exactly 256 x 256 x 4 bytes")
        #if canImport(Compression)
        var packed = [UInt8](repeating: 0, count: pixels.count)
        let n = pixels.withUnsafeBufferPointer { src -> Int in
            packed.withUnsafeMutableBufferPointer { dst -> Int in
                compression_encode_buffer(dst.baseAddress!, dst.count, src.baseAddress!, src.count, nil, COMPRESSION_LZ4)
            }
        }
        if n > 0 && n < pixels.count {
            var data = Data([lz4Tag])
            data.append(contentsOf: packed[0..<n])
            return data
        }
        #endif
        var data = Data([rawTag])
        data.append(contentsOf: pixels)
        return data
    }

    /// Returns nil when the data is the wrong size, has an unknown tag, or cannot be decompressed.
    public static func decode(_ data: Data) -> [UInt8]? {
        guard let tag = data.first else { return nil }
        let payload = [UInt8](data.dropFirst())
        switch tag {
        case rawTag:
            return payload.count == TileStore.bytesPerTile ? payload : nil
        case lz4Tag:
            #if canImport(Compression)
            var out = [UInt8](repeating: 0, count: TileStore.bytesPerTile)
            let n = payload.withUnsafeBufferPointer { src -> Int in
                out.withUnsafeMutableBufferPointer { dst -> Int in
                    compression_decode_buffer(dst.baseAddress!, dst.count, src.baseAddress!, src.count, nil, COMPRESSION_LZ4)
                }
            }
            return n == TileStore.bytesPerTile ? out : nil
            #else
            return nil
            #endif
        default:
            return nil
        }
    }
}
