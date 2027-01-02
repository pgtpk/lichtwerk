import CoreGraphics
import CoreVideo
import Foundation
import Metal
import QuartzCore

/// Führt die Filmsimulation auf der GPU aus: Lichterauszug, dann der eigentliche Filmdurchgang.
/// Sucher und Export benutzen dieselben Shader und dieselben Parameter.
///
/// Pipelines und Sampler sind unveränderlich. Das jeweils neueste Kamerabild wird unter `lock` getauscht;
/// die Hilfstexturen des Suchers fasst nur der Aufrufer von `renderPreview` an (MainActor).
final class FilmRenderer: @unchecked Sendable {
    let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let highlightPipeline: MTLRenderPipelineState
    private let previewPipeline: MTLRenderPipelineState
    private let stillPipeline: MTLRenderPipelineState
    private let bokehPipeline: MTLRenderPipelineState
    private let lightPipeline: MTLRenderPipelineState
    private let reframePipeline: MTLRenderPipelineState
    private let sampler: MTLSamplerState
    private var textureCache: CVMetalTextureCache?

    private final class Frame: @unchecked Sendable {
        let texture: MTLTexture
        let backing: CVMetalTexture
        init(texture: MTLTexture, backing: CVMetalTexture) {
            self.texture = texture
            self.backing = backing
        }
    }

    private let lock = NSLock()
    private var latestFrame: Frame?
    private var previewSource: MTLTexture?
    private var previewHighlights: MTLTexture?

    init?(bundle: Bundle = .main) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let commandQueue = device.makeCommandQueue(),
              let library = try? device.makeDefaultLibrary(bundle: bundle),
              let vertex = library.makeFunction(name: "f35Vertex"),
              let highlights = library.makeFunction(name: "f35Highlights"),
              let film = library.makeFunction(name: "f35Film"),
              let bokeh = library.makeFunction(name: "f35Bokeh"),
              let light = library.makeFunction(name: "f35Light"),
              let reframe = library.makeFunction(name: "f35Reframe")
        else { return nil }

        func pipeline(_ fragment: MTLFunction, _ format: MTLPixelFormat) -> MTLRenderPipelineState? {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertex
            descriptor.fragmentFunction = fragment
            descriptor.colorAttachments[0].pixelFormat = format
            return try? device.makeRenderPipelineState(descriptor: descriptor)
        }
        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.mipFilter = .linear
        samplerDescriptor.sAddressMode = .clampToEdge
        samplerDescriptor.tAddressMode = .clampToEdge

        guard let highlightPipeline = pipeline(highlights, .rgba8Unorm),
              let previewPipeline = pipeline(film, .bgra8Unorm),
              let stillPipeline = pipeline(film, .rgba8Unorm),
              let bokehPipeline = pipeline(bokeh, .rgba8Unorm),
              let lightPipeline = pipeline(light, .rgba8Unorm),
              let reframePipeline = pipeline(reframe, .rgba8Unorm),
              let sampler = device.makeSamplerState(descriptor: samplerDescriptor)
        else { return nil }

        self.device = device
        self.commandQueue = commandQueue
        self.highlightPipeline = highlightPipeline
        self.previewPipeline = previewPipeline
        self.stillPipeline = stillPipeline
        self.bokehPipeline = bokehPipeline
        self.lightPipeline = lightPipeline
        self.reframePipeline = reframePipeline
        self.sampler = sampler
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCache)
    }

    // MARK: - Sucher

    /// Nimmt ein Kamerabild entgegen. Läuft auf der Videoqueue; ältere Bilder werden verworfen.
    func enqueue(_ pixelBuffer: CVPixelBuffer) {
        guard let textureCache else { return }
        var backing: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, textureCache, pixelBuffer, nil, .bgra8Unorm,
            CVPixelBufferGetWidth(pixelBuffer), CVPixelBufferGetHeight(pixelBuffer), 0, &backing
        )
        guard let backing, let texture = CVMetalTextureGetTexture(backing) else { return }
        let frame = Frame(texture: texture, backing: backing)
        lock.lock()
        latestFrame = frame
        lock.unlock()
    }

    /// Verwirft das letzte Kamerabild, etwa wenn die Session stoppt.
    func clearPreview() {
        lock.lock()
        latestFrame = nil
        lock.unlock()
    }

    /// Zeichnet den Sucher. `uniforms` bekommt die Größe des Kamerabilds und der Ausgabe in Pixeln.
    func renderPreview(drawable: CAMetalDrawable, descriptor: MTLRenderPassDescriptor, uniforms: (CGSize, CGSize) -> RenderUniforms) {
        lock.lock()
        let frame = latestFrame
        lock.unlock()
        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return }

        guard let frame else {
            descriptor.colorAttachments[0].loadAction = .clear
            descriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
            commandBuffer.makeRenderCommandEncoder(descriptor: descriptor)?.endEncoding()
            commandBuffer.present(drawable)
            commandBuffer.commit()
            return
        }

        let width = frame.texture.width
        let height = frame.texture.height
        if previewSource?.width != width || previewSource?.height != height {
            previewSource = makeTexture(width: width, height: height, format: .bgra8Unorm, mipmapped: true)
        }
        let output = drawable.texture
        let highlightWidth = max(32, output.width / 4)
        let highlightHeight = max(32, output.height / 4)
        if previewHighlights?.width != highlightWidth || previewHighlights?.height != highlightHeight {
            previewHighlights = makeTexture(width: highlightWidth, height: highlightHeight, format: .rgba8Unorm, mipmapped: true)
        }
        guard let source = previewSource, let highlights = previewHighlights,
              let blit = commandBuffer.makeBlitCommandEncoder()
        else { return }

        // Das Kamerabild liegt auf einer IOSurface ohne Mip-Stufen; die Kopie bekommt welche.
        blit.copy(
            from: frame.texture, sourceSlice: 0, sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: width, height: height, depth: 1),
            to: source, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
        )
        blit.generateMipmaps(for: source)
        blit.endEncoding()

        let parameters = uniforms(
            CGSize(width: width, height: height),
            CGSize(width: output.width, height: output.height)
        )
        encode(commandBuffer, source: source, highlights: highlights, target: descriptor, pipeline: previewPipeline, uniforms: parameters)
        commandBuffer.addCompletedHandler { _ in _ = frame }
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    // MARK: - Entwickelte Bilder

    /// Lädt ein Bild als Textur mit Mip-Stufen. Die Farben werden nach sRGB umgerechnet.
    func makeSource(from image: CGImage) -> MTLTexture? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data,
              let texture = makeTexture(width: width, height: height, format: .rgba8Unorm, mipmapped: true),
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let blit = commandBuffer.makeBlitCommandEncoder()
        else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: width * 4)
        blit.generateMipmaps(for: texture)
        blit.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        return texture
    }

    /// Entwickelt eine Quelle in der Größe `uniforms.outputSize` und liefert ein sRGB-Bild.
    func render(source: MTLTexture, uniforms: RenderUniforms, width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0,
              let target = makeTexture(width: width, height: height, format: .rgba8Unorm, mipmapped: false),
              let highlights = makeTexture(width: max(32, width / 4), height: max(32, height / 4), format: .rgba8Unorm, mipmapped: true),
              let commandBuffer = commandQueue.makeCommandBuffer()
        else { return nil }

        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = target
        descriptor.colorAttachments[0].loadAction = .dontCare
        descriptor.colorAttachments[0].storeAction = .store
        encode(commandBuffer, source: source, highlights: highlights, target: descriptor, pipeline: stillPipeline, uniforms: uniforms)
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        guard commandBuffer.status == .completed else { return nil }

        let bytesPerRow = width * 4
        var bytes = [UInt8](repeating: 0, count: bytesPerRow * height)
        target.getBytes(&bytes, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
            space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    // MARK: - Schärfentiefe

    /// Die Tiefenkarte als Textur. Sie ist grob; beim Abtasten wird zwischen ihren Punkten gemittelt.
    func makeDepthTexture(_ map: DepthMap) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: map.width, height: map.height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        map.normalizedBytes().withUnsafeBytes { bytes in
            if let base = bytes.baseAddress {
                texture.replace(region: MTLRegionMake2D(0, 0, map.width, map.height), mipmapLevel: 0, withBytes: base, bytesPerRow: map.width)
            }
        }
        return texture
    }

    /// Rechnet die Schärfentiefe in eine neue Quelle gleicher Größe. Die Filmsimulation läuft danach darüber,
    /// so wie das Licht erst durch das Objektiv und dann auf den Film fällt.
    func bokeh(source: MTLTexture, depth: MTLTexture, uniforms: BokehUniforms) -> MTLTexture? {
        guard let target = makeTexture(width: source.width, height: source.height, format: .rgba8Unorm, mipmapped: true),
              let commandBuffer = commandQueue.makeCommandBuffer()
        else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        var parameters = uniforms
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(bokehPipeline)
        encoder.setFragmentBytes(&parameters, length: MemoryLayout<BokehUniforms>.stride, index: 0)
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentTexture(depth, index: 1)
        encoder.setFragmentSamplerState(sampler, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        if let blit = commandBuffer.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: target)
            blit.endEncoding()
        }
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        return commandBuffer.status == .completed ? target : nil
    }

    // MARK: - Ausschnitt

    /// Schneidet und dreht die Quelle und gibt eine neue Quelle gleicher Größe zurück.
    /// `swapsSides`: Nach einer Vierteldrehung tauschen Breite und Höhe.
    func reframe(source: MTLTexture, uniforms: ReframeUniforms, swapsSides: Bool = false) -> MTLTexture? {
        guard let target = makeTexture(
            width: swapsSides ? source.height : source.width, height: swapsSides ? source.width : source.height,
            format: .rgba8Unorm, mipmapped: true
        ),
              let commandBuffer = commandQueue.makeCommandBuffer()
        else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        var parameters = uniforms
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(reframePipeline)
        encoder.setFragmentBytes(&parameters, length: MemoryLayout<ReframeUniforms>.stride, index: 0)
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentSamplerState(sampler, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        if let blit = commandBuffer.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: target)
            blit.endEncoding()
        }
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        return commandBuffer.status == .completed ? target : nil
    }

    // MARK: - Gemaltes Licht

    /// Hellt die Quelle nach der Maske auf oder dunkelt sie ab und gibt eine neue Quelle gleicher Größe zurück.
    func light(source: MTLTexture, mask: LightMask) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm, width: LightMask.width, height: LightMask.height, mipmapped: false
        )
        descriptor.usage = .shaderRead
        guard let maskTexture = device.makeTexture(descriptor: descriptor),
              let target = makeTexture(width: source.width, height: source.height, format: .rgba8Unorm, mipmapped: true),
              let commandBuffer = commandQueue.makeCommandBuffer()
        else { return nil }
        mask.data.withUnsafeBytes { bytes in
            if let base = bytes.baseAddress {
                maskTexture.replace(
                    region: MTLRegionMake2D(0, 0, LightMask.width, LightMask.height), mipmapLevel: 0,
                    withBytes: base, bytesPerRow: LightMask.width
                )
            }
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        var parameters = SIMD4<Float>(Float(LightMask.stops), 0, 0, 0)
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(lightPipeline)
        encoder.setFragmentBytes(&parameters, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentTexture(maskTexture, index: 1)
        encoder.setFragmentSamplerState(sampler, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        if let blit = commandBuffer.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: target)
            blit.endEncoding()
        }
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        return commandBuffer.status == .completed ? target : nil
    }

    /// Liest eine Textur als Bytes (RGBA), für Prüfungen.
    func bytes(of texture: MTLTexture) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return bytes
    }

    // MARK: - Gemeinsamer Ablauf

    private func encode(_ commandBuffer: MTLCommandBuffer, source: MTLTexture, highlights: MTLTexture,
                        target: MTLRenderPassDescriptor, pipeline: MTLRenderPipelineState, uniforms: RenderUniforms) {
        var parameters = uniforms
        parameters.size.z = Float(highlights.width)
        let length = MemoryLayout<RenderUniforms>.stride

        let highlightPass = MTLRenderPassDescriptor()
        highlightPass.colorAttachments[0].texture = highlights
        highlightPass.colorAttachments[0].loadAction = .dontCare
        highlightPass.colorAttachments[0].storeAction = .store
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: highlightPass) {
            encoder.setRenderPipelineState(highlightPipeline)
            encoder.setFragmentBytes(&parameters, length: length, index: 0)
            encoder.setFragmentTexture(source, index: 0)
            encoder.setFragmentSamplerState(sampler, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        if let blit = commandBuffer.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: highlights)
            blit.endEncoding()
        }
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: target) {
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&parameters, length: length, index: 0)
            encoder.setFragmentTexture(source, index: 0)
            encoder.setFragmentTexture(highlights, index: 1)
            encoder.setFragmentSamplerState(sampler, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
    }

    private func makeTexture(width: Int, height: Int, format: MTLPixelFormat, mipmapped: Bool) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: mipmapped)
        descriptor.usage = [.shaderRead, .renderTarget]
        return device.makeTexture(descriptor: descriptor)
    }
}
