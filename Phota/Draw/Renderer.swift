import CoreGraphics
import Foundation
import Metal
import QuartzCore
import simd

/// One square on the screen, exactly as the shaders read it.
nonisolated struct Quad {
    static let none = UInt32.max, video: UInt32 = 1 << 31
    var x: Float, y: Float, width: Float, height: Float
    var color: UInt32, average: UInt32 = 0
    var aspect: Float = 1, detail: Float = 0
    var cell: UInt32 = 0, sharp: UInt32 = 0
    var sharpness: Float = 0, corner: Float = 0
    /// Less than 1 makes it darker.
    var light: Float = 1
}

/// One big picture: an open photo, a frame of a video, the frog, the label.
struct Photo {
    var center: SIMD2<Float>, size: SIMD2<Float>
    var turn = SIMD4<Float>(1, 0, 0, 1)
    /// The part of the picture that shows: where it starts, and how much of it there is.
    var crop = SIMD4<Float>(0, 0, 1, 1)
    var blocks: Float = 0, corner: Float = 0, isBlocky: Float = 0
    /// Less than 1 makes it darker.
    var light: Float = 1

    /// The biggest part from the middle of a picture that has another shape.
    static func middle(_ aspect: Float, shape: Float = 1) -> SIMD4<Float> { let w = min(1, shape / aspect), h = min(1, aspect / shape); return SIMD4((1 - w) / 2, (1 - h) / 2, w, h) }
}

/// A colour spreading over the screen from one point.
struct Wipe { var color: SIMD4<Float>; var origin: SIMD2<Float>; var radius: Float; var block: Float = 14 }

/// Draws the stage with the graphics card. It knows nothing about frogs: only squares, pictures and colours.
final class Renderer {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let quads, photos, wipes: MTLRenderPipelineState
    private var buffers: [MTLBuffer?] = [nil, nil, nil], turn = 0
    private let free = DispatchSemaphore(value: 3)
    private var sprites: [Int: MTLTexture] = [:]
    /// Nothing behind it: whatever is below the window shines through.
    var isClear = false

    init(device: MTLDevice, shaders: String) throws {
        self.device = device
        queue = device.makeCommandQueue()!
        let library = try device.makeLibrary(source: shaders, options: nil)
        func pipeline(_ v: String, _ f: String) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: v)
            d.fragmentFunction = library.makeFunction(name: f)
            let c = d.colorAttachments[0]!
            c.pixelFormat = .bgra8Unorm
            c.isBlendingEnabled = true
            c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor: d)
        }
        quads = try pipeline("quad_v", "quad_f")
        photos = try pipeline("photo_v", "photo_f")
        wipes = try pipeline("wipe_v", "wipe_f")
    }

    /// Another screen, on the same graphics card. It shares everything that never changes.
    init(like other: Renderer) {
        device = other.device; queue = other.queue
        quads = other.quads; photos = other.photos; wipes = other.wipes
    }

    /// Turns pixels into a texture with smaller copies, for an open photo.
    nonisolated func texture(_ pixels: [SIMD4<UInt8>], width: Int, height: Int) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: true)
        d.usage = [.shaderRead, .renderTarget]; d.storageMode = .shared
        guard let t = device.makeTexture(descriptor: d), let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() else { return nil }
        pixels.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: width * 4) }
        if t.mipmapLevelCount > 1 { blit.generateMipmaps(for: t) }
        blit.endEncoding()
        commands.commit()
        return t
    }

    /// Everything `body` draws ends up in one picture. `isOver` leaves what was there.
    func draw(into target: MTLTexture, size: CGSize, scale: Double, room: Int, isOver: Bool = false, then finish: (MTLCommandBuffer) -> Void, _ body: (Pen) -> Void) {
        free.wait()
        turn = (turn + 1) % 3
        let bytes = max(4096, room) * MemoryLayout<Quad>.stride
        if (buffers[turn]?.length ?? 0) < bytes { buffers[turn] = device.makeBuffer(length: bytes * 5 / 4, options: .storageModeShared) }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = isOver ? .load : .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: isClear ? 0 : 1)
        guard let commands = queue.makeCommandBuffer(), let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { free.signal(); return }
        var view = SIMD4<Float>(Float(size.width), Float(size.height), Float(scale), 0)
        encoder.setVertexBytes(&view, length: 16, index: 0)
        encoder.setFragmentBytes(&view, length: 16, index: 0)
        body(Pen(renderer: self, encoder: encoder, buffer: buffers[turn]!))
        encoder.endEncoding()
        commands.addCompletedHandler { [free] _ in free.signal() }
        finish(commands)
        commands.commit()
    }

    /// What you draw with while a frame is being made.
    final class Pen {
        fileprivate let renderer: Renderer, encoder: MTLRenderCommandEncoder, buffer: MTLBuffer
        private var used = 0

        fileprivate init(renderer: Renderer, encoder: MTLRenderCommandEncoder, buffer: MTLBuffer) { self.renderer = renderer; self.encoder = encoder; self.buffer = buffer }

        /// Squares, with their pictures from the sheets. `fill` writes them and says how many there are.
        func quads(_ pictures: Pictures, _ fill: (UnsafeMutablePointer<Quad>) -> Int) {
            let at = buffer.contents().assumingMemoryBound(to: Quad.self) + used, n = fill(at)
            guard n > 0 else { return }
            encoder.setRenderPipelineState(renderer.quads)
            encoder.setVertexBuffer(buffer, offset: used * MemoryLayout<Quad>.stride, index: 1)
            for (i, sheet) in pictures.sheets.enumerated() { encoder.setFragmentTexture(sheet, index: i) }
            encoder.setFragmentTexture(pictures.medium, index: 32)
            encoder.setFragmentTexture(pictures.large, index: 33)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: n)
            used += n
        }

        func photo(_ photo: Photo, _ texture: MTLTexture) {
            var photo = photo
            encoder.setRenderPipelineState(renderer.photos)
            encoder.setVertexBytes(&photo, length: MemoryLayout<Photo>.stride, index: 1)
            encoder.setFragmentBytes(&photo, length: MemoryLayout<Photo>.stride, index: 1)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }

        func wipe(_ wipe: Wipe) {
            var wipe = wipe
            encoder.setRenderPipelineState(renderer.wipes)
            encoder.setFragmentBytes(&wipe, length: MemoryLayout<Wipe>.stride, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }

        /// A canvas, with (0, 0) at a point on the screen and pixels of a certain size. `rows` is the part of it that shows.
        func canvas(_ canvas: Canvas, id: Int, at p: CGPoint, pixel: Double, rows: Range<Int>? = nil) {
            // Three copies, because the graphics card may still be busy with the previous frames.
            let slot = id * 3 + renderer.turn
            if renderer.sprites[slot]?.width != canvas.width || renderer.sprites[slot]?.height != canvas.height {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: canvas.width, height: canvas.height, mipmapped: false)
                d.storageMode = .shared; d.usage = .shaderRead
                renderer.sprites[slot] = renderer.device.makeTexture(descriptor: d)
            }
            guard let texture = renderer.sprites[slot] else { return }
            canvas.pixels.withUnsafeBytes { texture.replace(region: MTLRegionMake2D(0, 0, canvas.width, canvas.height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: canvas.width * 4) }
            let r = rows ?? 0..<canvas.height, w = Double(canvas.width) * pixel, h = Double(r.count) * pixel
            var q = Photo(center: SIMD2(Float(p.x - Double(canvas.originX) * pixel + w / 2), Float(p.y + Double(r.lowerBound - canvas.originY) * pixel + h / 2)), size: SIMD2(Float(w), Float(h)), isBlocky: 1)
            if rows != nil { q.crop = SIMD4(0, Float(r.lowerBound) / Float(canvas.height), 1, Float(r.count) / Float(canvas.height)) }
            photo(q, texture)
        }
    }
}
