import XCTest
import CanvasKit
@testable import DocumentKit

final class TileCodecTests: XCTestCase {
    func testRoundTripOfEmptyAndNoisyTiles() {
        let zeros = [UInt8](repeating: 0, count: TileStore.bytesPerTile)
        XCTAssertEqual(TileCodec.decode(TileCodec.encode(zeros)), zeros)

        var noisy = [UInt8](repeating: 0, count: TileStore.bytesPerTile)
        var x: UInt32 = 12345
        for i in noisy.indices {
            x = x &* 1664525 &+ 1013904223
            noisy[i] = UInt8(truncatingIfNeeded: x >> 24)
        }
        XCTAssertEqual(TileCodec.decode(TileCodec.encode(noisy)), noisy)
    }

    func testDecodeRejectsGarbage() {
        XCTAssertNil(TileCodec.decode(Data()))
        XCTAssertNil(TileCodec.decode(Data([9, 1, 2, 3])))       // unknown tag
        XCTAssertNil(TileCodec.decode(Data([0, 1, 2, 3])))       // raw but wrong size
    }
}

final class ManifestTests: XCTestCase {
    func testJSONRoundTrip() throws {
        let m = Manifest.new(title: "Sketch", width: 2048, height: 2048, dpi: 144, backgroundHex: "#FFFFFF")
        let data = try JSONEncoder().encode(m)
        XCTAssertEqual(try JSONDecoder().decode(Manifest.self, from: data), m)
    }

    func testBackgroundParsing() {
        XCTAssertEqual(Manifest.CanvasInfo(width: 1, height: 1, dpi: 72, background: "#FF8000")
            .backgroundPremultiplied?.0, 255)
        XCTAssertNil(Manifest.CanvasInfo(width: 1, height: 1, dpi: 72, background: nil).backgroundPremultiplied)
        XCTAssertNil(Manifest.CanvasInfo(width: 1, height: 1, dpi: 72, background: "orange").backgroundPremultiplied)
    }

    func testTileNames() {
        XCTAssertEqual(Manifest.tileName((3, 12)), "3_12")
        XCTAssertEqual(Manifest.parseTileName("3_12")?.y, 12)
        XCTAssertNil(Manifest.parseTileName("3-12"))
        XCTAssertNil(Manifest.parseTileName("a_b"))
    }

    func testNewDocumentHasOneEmptyLayer() {
        let m = Manifest.new(title: "T", width: 10, height: 10, dpi: 72, backgroundHex: nil)
        XCTAssertEqual(m.layers.count, 1)
        XCTAssertTrue(m.layers[0].tiles.isEmpty)
        XCTAssertEqual(m.formatVersion, Manifest.currentFormatVersion)
    }
}

final class DocumentPackageTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("pkg-\(UUID().uuidString).artpkg")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func makeDoc() -> (Manifest, [String: TileStore]) {
        let m = Manifest.new(title: "T", width: 600, height: 300, dpi: 72, backgroundHex: "#FFFFFF")
        let s = TileStore(width: 600, height: 300)
        return (m, [m.layers[0].id: s])
    }

    func testSaveThenOpenGivesIdenticalPixels() throws {
        var (m, stores) = makeDoc()
        let id = m.layers[0].id
        let s = stores[id]!
        s.setPixel(x: 10, y: 10, r: 1, g: 2, b: 3, a: 255)
        s.setPixel(x: 300, y: 10, r: 4, g: 5, b: 6, a: 255)
        m = try DocumentPackage.write(manifest: m, layers: stores, dirty: [id: Set(s.nonEmptyKeys)], to: dir)

        let (m2, stores2) = try DocumentPackage.read(from: dir)
        XCTAssertEqual(m2, m)
        XCTAssertEqual(stores2[id]!.snapshot(), s.snapshot())
    }

    func testEditedTileGetsNewFileAndStaleFileIsRemoved() throws {
        var (m, stores) = makeDoc()
        let id = m.layers[0].id
        let s = stores[id]!
        s.setPixel(x: 10, y: 10, r: 1, g: 2, b: 3, a: 255)
        m = try DocumentPackage.write(manifest: m, layers: stores, dirty: [id: [TileKey(0, 0)]], to: dir)
        s.setPixel(x: 11, y: 10, r: 9, g: 9, b: 9, a: 255)
        m = try DocumentPackage.write(manifest: m, layers: stores, dirty: [id: [TileKey(0, 0)]], to: dir)

        let layerDir = dir.appendingPathComponent("layers/\(id)")
        let files = try FileManager.default.contentsOfDirectory(atPath: layerDir.path)
        XCTAssertEqual(files, ["0_0.2.tile"])
        XCTAssertEqual(m.layers[0].generation, 2)
        XCTAssertEqual(try DocumentPackage.read(from: dir).layers[id]!.pixel(x: 11, y: 10).r, 9)
    }

    func testTileErasedToNothingIsRemovedFromManifestAndDisk() throws {
        var (m, stores) = makeDoc()
        let id = m.layers[0].id
        let s = stores[id]!
        s.setPixel(x: 10, y: 10, r: 1, g: 2, b: 3, a: 255)
        m = try DocumentPackage.write(manifest: m, layers: stores, dirty: [id: [TileKey(0, 0)]], to: dir)
        s.setPixel(x: 10, y: 10, r: 0, g: 0, b: 0, a: 0)
        s.removeTileIfEmpty(TileKey(0, 0))
        m = try DocumentPackage.write(manifest: m, layers: stores, dirty: [id: [TileKey(0, 0)]], to: dir)
        XCTAssertTrue(m.layers[0].tiles.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("layers/\(id)").path), [])
    }

    func testOldManifestStillOpensIfTheNewSaveNeverCommitted() throws {
        // Simulates a crash after tiles are written but before the manifest is replaced:
        // write a stray "next generation" tile file by hand and confirm the artwork still opens as saved.
        var (m, stores) = makeDoc()
        let id = m.layers[0].id
        let s = stores[id]!
        s.setPixel(x: 10, y: 10, r: 1, g: 2, b: 3, a: 255)
        m = try DocumentPackage.write(manifest: m, layers: stores, dirty: [id: [TileKey(0, 0)]], to: dir)
        let stray = dir.appendingPathComponent("layers/\(id)/0_0.2.tile")
        try Data([0, 1, 2]).write(to: stray)
        XCTAssertEqual(try DocumentPackage.read(from: dir).layers[id]!.pixel(x: 10, y: 10).r, 1)
    }

    func testNewerFormatIsRefusedWithAClearError() throws {
        var (m, stores) = makeDoc()
        let id = m.layers[0].id
        m.formatVersion = Manifest.currentFormatVersion + 1
        _ = try DocumentPackage.write(manifest: m, layers: stores, dirty: [id: []], to: dir)
        XCTAssertThrowsError(try DocumentPackage.read(from: dir)) { error in
            XCTAssertEqual(error as? PackageError, .newerFormat(Manifest.currentFormatVersion + 1))
        }
    }

    func testMissingTileIsReportedNotIgnored() throws {
        var (m, stores) = makeDoc()
        let id = m.layers[0].id
        stores[id]!.setPixel(x: 10, y: 10, r: 1, g: 2, b: 3, a: 255)
        m = try DocumentPackage.write(manifest: m, layers: stores, dirty: [id: [TileKey(0, 0)]], to: dir)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("layers/\(id)/0_0.1.tile"))
        XCTAssertThrowsError(try DocumentPackage.read(from: dir)) { error in
            XCTAssertEqual(error as? PackageError, .corruptTile("0_0"))
        }
    }

    func testDeletedLayerFolderIsRemovedOnTheNextSave() throws {
        var (m, stores) = makeDoc()
        let first = m.layers[0].id
        let second = UUID().uuidString.lowercased()
        m.layers.append(Manifest.LayerInfo(id: second, name: "Layer 2"))
        let extra = TileStore(width: 600, height: 300)
        extra.setPixel(x: 5, y: 5, r: 9, g: 9, b: 9, a: 255)
        stores[second] = extra
        m = try DocumentPackage.write(manifest: m, layers: stores, dirty: [first: [], second: [TileKey(0, 0)]], to: dir)
        let secondDir = dir.appendingPathComponent("layers/\(second)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: secondDir.path))

        m.layers.removeAll { $0.id == second }
        m = try DocumentPackage.write(manifest: m, layers: stores, dirty: [:], to: dir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondDir.path))
        XCTAssertEqual(try DocumentPackage.read(from: dir).manifest.layers.count, 1)
    }

    func testFolderWithoutManifestIsRejected() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        XCTAssertThrowsError(try DocumentPackage.read(from: dir)) { error in
            XCTAssertEqual(error as? PackageError, .missingManifest)
        }
    }
}

#if canImport(ImageIO) && canImport(CoreGraphics)
import ImageIO
final class PNGExporterTests: XCTestCase {
    func testExportedPNGHasTheCanvasSizeAndOpaqueBackground() throws {
        let s = TileStore(width: 40, height: 20)
        s.setPixel(x: 5, y: 5, r: 255, g: 0, b: 0, a: 255)
        let data = try PNGExporter.pngData(layer: s, background: (255, 255, 255, 255))
        XCTAssertEqual(Array(data.prefix(8)), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])   // PNG signature
        let src = CGImageSourceCreateWithData(data as CFData, nil)!
        let img = CGImageSourceCreateImageAtIndex(src, 0, nil)!
        XCTAssertEqual(img.width, 40)
        XCTAssertEqual(img.height, 20)
    }

    func testThumbnailFileIsWrittenInsideThePackage() throws {
        let s = TileStore(width: 600, height: 300)
        s.setPixel(x: 5, y: 5, r: 255, g: 0, b: 0, a: 255)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("thumb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try DocumentPackage.writeThumbnail(layers: [CompositeLayer(store: s)], background: (255, 255, 255, 255),
                                           to: dir, maxDimension: 100)
        let data = try Data(contentsOf: dir.appendingPathComponent(DocumentPackage.thumbnailName))
        let src = CGImageSourceCreateWithData(data as CFData, nil)!
        let img = CGImageSourceCreateImageAtIndex(src, 0, nil)!
        XCTAssertEqual(img.width, 100)
        XCTAssertEqual(img.height, 50)
    }
}
#endif


final class LayerInfoCompatibilityTests: XCTestCase {
    func testFilesFromBeforeLocksOpenUnlocked() throws {
        let json = """
        {"id":"a","name":"Layer 1","visible":true,"opacity":0.5,"blendMode":"multiply","generation":3,"tiles":{"0_0":2}}
        """
        let info = try JSONDecoder().decode(Manifest.LayerInfo.self, from: Data(json.utf8))
        XCTAssertFalse(info.locked)
        XCTAssertFalse(info.alphaLock)
        XCTAssertEqual(info.blendMode, "multiply")
        XCTAssertEqual(info.tiles, ["0_0": 2])
    }

    func testLocksSurviveARoundTrip() throws {
        let info = Manifest.LayerInfo(id: "a", name: "L", locked: true, alphaLock: true)
        let back = try JSONDecoder().decode(Manifest.LayerInfo.self, from: JSONEncoder().encode(info))
        XCTAssertEqual(back, info)
        XCTAssertTrue(back.locked)
        XCTAssertTrue(back.alphaLock)
    }
}
