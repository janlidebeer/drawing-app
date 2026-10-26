import AppKit
import MetalKit
import simd
import CanvasKit

/// Shows the canvas: one texture holding the layer over its background, drawn as a transformed quad.
/// After each stroke the CPU brush engine reports the pixels that changed, and only that rectangle is
/// re-flattened and uploaded. Texture bytes are premultiplied RGBA in Display P3 (the view's colour space).
final class MetalCanvasRenderer: NSObject, MTKViewDelegate {
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let texture: MTLTexture
    private let document: DrawingDocument
    var viewport: Viewport

    init?(view: MTKView, document: DrawingDocument, viewport: Viewport) {
        guard let device = view.device,
              let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: MetalCanvasRenderer.shaderSource, options: nil),
              let vertex = library.makeFunction(name: "canvasVertex"),
              let fragment = library.makeFunction(name: "canvasFragment") else { return nil }

        let pipelineDescriptor = MTLRenderPipelineDescriptor()
        pipelineDescriptor.vertexFunction = vertex
        pipelineDescriptor.fragmentFunction = fragment
        pipelineDescriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: pipelineDescriptor) else { return nil }

        let textureDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: document.canvasWidth, height: document.canvasHeight, mipmapped: false)
        textureDescriptor.usage = .shaderRead
        textureDescriptor.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let texture = device.makeTexture(descriptor: textureDescriptor) else { return nil }

        self.queue = queue
        self.pipeline = pipeline
        self.texture = texture
        self.document = document
        self.viewport = viewport
        super.init()
        upload(IntRect(x0: 0, y0: 0, x1: document.canvasWidth, y1: document.canvasHeight))
    }

    /// Re-flatten `rect` of the layer over the background and copy it into the texture.
    func upload(_ rect: IntRect) {
        let r = rect.intersection(IntRect(x0: 0, y0: 0, x1: document.canvasWidth, y1: document.canvasHeight))
        if r.isEmpty { return }
        let bytes = Compositing.flatten(layers: document.compositeLayers, background: document.background, rect: r)
        texture.replace(region: MTLRegionMake2D(r.x0, r.y0, r.width, r.height), mipmapLevel: 0,
                        withBytes: bytes, bytesPerRow: r.width * 4)
    }

    // MARK: MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }

        var matrix = canvasToNDC()
        var size = SIMD2<Float>(Float(document.canvasWidth), Float(document.canvasHeight))
        var zoom = Float(viewport.zoom)

        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&matrix, length: MemoryLayout<simd_float3x3>.stride, index: 0)
        encoder.setVertexBytes(&size, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.setFragmentBytes(&size, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
        encoder.setFragmentBytes(&zoom, length: MemoryLayout<Float>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    /// Canvas pixels -> normalised device coordinates, from the viewport's canvas-to-view affine.
    private func canvasToNDC() -> simd_float3x3 {
        let m = viewport.affine
        let w = viewport.viewSize.x
        let h = viewport.viewSize.y
        let col0 = SIMD3<Float>(Float(2 * m.a / w), Float(-2 * m.b / h), 0)
        let col1 = SIMD3<Float>(Float(2 * m.c / w), Float(-2 * m.d / h), 0)
        let col2 = SIMD3<Float>(Float(2 * m.tx / w - 1), Float(1 - 2 * m.ty / h), 1)
        return simd_float3x3(columns: (col0, col1, col2))
    }

    // MARK: shader (compiled at launch, so the package needs no .metal build step)

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexOut {
        float4 position [[position]];
        float2 canvasPos;
    };

    vertex VertexOut canvasVertex(uint vid [[vertex_id]],
                                  constant float3x3 &toNDC [[buffer(0)]],
                                  constant float2 &canvasSize [[buffer(1)]]) {
        float2 corner = float2((vid == 1 || vid == 3 || vid == 4) ? 1.0 : 0.0,
                               (vid == 2 || vid == 4 || vid == 5) ? 1.0 : 0.0);
        float2 canvasPos = corner * canvasSize;
        float3 ndc = toNDC * float3(canvasPos, 1.0);
        VertexOut out;
        out.position = float4(ndc.xy, 0.0, 1.0);
        out.canvasPos = canvasPos;
        return out;
    }

    fragment float4 canvasFragment(VertexOut in [[stage_in]],
                                   texture2d<float> tex [[texture(0)]],
                                   constant float2 &canvasSize [[buffer(0)]],
                                   constant float &zoom [[buffer(1)]]) {
        constexpr sampler nearestSampler(coord::normalized, filter::nearest, address::clamp_to_edge);
        constexpr sampler linearSampler(coord::normalized, filter::linear, address::clamp_to_edge);
        float2 uv = in.canvasPos / canvasSize;
        float4 c = zoom < 1.0 ? tex.sample(linearSampler, uv) : tex.sample(nearestSampler, uv);
        float2 cell = floor(in.canvasPos / 8.0);
        float checker = fmod(cell.x + cell.y, 2.0) < 1.0 ? 1.0 : 0.9;
        float3 rgb = c.rgb + float3(checker) * (1.0 - c.a);
        return float4(rgb, 1.0);
    }
    """
}
