import CoreGraphics
import Foundation
import Metal

/// Prints on the GPU. It works in two steps: a photo is split into inks once, and after that every
/// print only reads those inks. That's why an ink can be dragged without waiting.
public final class Press: Sendable {
    public enum Problem: LocalizedError {
        case noGraphics, outOfMemory, failed

        public var errorDescription: String? {
            switch self {
            case .noGraphics: "This Mac's graphics processor isn't available to Misprint."
            case .outOfMemory: "There isn't enough memory for a print this large. Try a smaller size."
            case .failed: "The print couldn't be made."
            }
        }
    }

    public static let format = MTLPixelFormat.bgra8Unorm_srgb

    public let device: any MTLDevice
    let queue: any MTLCommandQueue
    private let splitting: any MTLComputePipelineState, printing: any MTLRenderPipelineState
    // Safe to share: nothing writes to these, or to a photo's textures, once they're filled.
    nonisolated(unsafe) private let specks: any MTLTexture
    nonisolated(unsafe) private let levels: any MTLBuffer

    public init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw Problem.noGraphics }
        let library = try device.makeLibrary(source: shaders, options: nil)
        let printer = MTLRenderPipelineDescriptor()
        printer.vertexFunction = library.makeFunction(name: "sheet")
        printer.fragmentFunction = library.makeFunction(name: "press")
        printer.colorAttachments[0].pixelFormat = Self.format
        let layout = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: Specks.size, height: Specks.size, mipmapped: false)
        guard let split = library.makeFunction(name: "split"), let specks = device.makeTexture(descriptor: layout),
              let levels = device.makeBuffer(bytes: Specks.shared.levels, length: Specks.shared.levels.count * MemoryLayout<Float>.stride) else { throw Problem.noGraphics }
        specks.replace(region: MTLRegionMake2D(0, 0, Specks.size, Specks.size), mipmapLevel: 0, withBytes: Specks.shared.heights, bytesPerRow: Specks.size * MemoryLayout<Float>.stride)
        (self.device, self.queue, self.specks, self.levels) = (device, queue, specks, levels)
        splitting = try device.makeComputePipelineState(function: split)
        printing = try device.makeRenderPipelineState(descriptor: printer)
    }

    // MARK: Splitting

    /// A photo in the GPU's memory.
    public struct Loaded: Sendable {
        nonisolated(unsafe) let texture: any MTLTexture
        public let aspect: Double
    }

    /// How much of each ink goes where: one channel for each.
    public struct Stencils: Sendable {
        nonisolated(unsafe) let texture: any MTLTexture
        public let aspect: Double
    }

    public func load(_ photo: Photo) throws -> Loaded {
        guard let data = photo.image.dataProvider?.data as Data? else { throw Photo.Problem.unreadable }
        let layout = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: photo.image.width, height: photo.image.height, mipmapped: false)
        guard let texture = device.makeTexture(descriptor: layout) else { throw Problem.outOfMemory }
        data.withUnsafeBytes { texture.replace(region: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: photo.image.bytesPerRow) }
        return Loaded(texture: texture, aspect: photo.aspect)
    }

    /// Splits a photo into the inks of a look. Only the inks and the paper matter for this, and whether there are inks at all.
    public func split(_ photo: Loaded, for look: Look) throws -> Stencils {
        let photoMode = look.texture == .photo
        let texture = try stencil(width: photo.texture.width, height: photo.texture.height, photo: photoMode)
        if photoMode {
            // Nothing to split. It only gets its smaller versions.
            // Copies need the same format; the sRGB flag is only for filtering.
            guard let commands = queue.makeCommandBuffer(), let encoder = commands.makeBlitCommandEncoder(),
                  let copy = texture.makeTextureView(pixelFormat: .rgba8Unorm) else { throw Problem.noGraphics }
            encoder.copy(from: photo.texture, sourceSlice: 0, sourceLevel: 0, to: copy, destinationSlice: 0, destinationLevel: 0, sliceCount: 1, levelCount: 1)
            encoder.endEncoding()
            try finish(texture, commands)
            return Stencils(texture: texture, aspect: photo.aspect)
        }
        guard let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else { throw Problem.noGraphics }
        var job = Job(look, on: Sheet(photo: photo.aspect), pixel: 1)
        encoder.setComputePipelineState(splitting)
        encoder.setTextures([photo.texture, texture], range: 0..<2)
        encoder.setBytes(&job, length: MemoryLayout<Job>.stride, index: 0)
        encoder.dispatchThreads(MTLSize(width: texture.width, height: texture.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        encoder.endEncoding()
        try finish(texture, commands)
        return Stencils(texture: texture, aspect: photo.aspect)
    }

    /// Stencils drawn by hand instead of split from a photo: one gray picture of the same size for each ink, where white means full ink.
    public func stencils(_ layers: [CGContext]) throws -> Stencils {
        let (width, height) = (layers[0].width, layers[0].height), texture = try stencil(width: width, height: height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for (channel, layer) in layers.prefix(4).enumerated() {
            guard let data = layer.data?.assumingMemoryBound(to: UInt8.self) else { continue }
            for row in 0..<height { for column in 0..<width { bytes[(row * width + column) * 4 + channel] = data[row * layer.bytesPerRow + column] } }
        }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: width * 4)
        guard let commands = queue.makeCommandBuffer() else { throw Problem.noGraphics }
        try finish(texture, commands)
        return Stencils(texture: texture, aspect: Double(width) / Double(height))
    }

    private func stencil(width: Int, height: Int, photo: Bool = false) throws -> any MTLTexture {
        let format: MTLPixelFormat = photo ? .rgba8Unorm_srgb : .rgba8Unorm
        let layout = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: true)
        layout.usage = photo ? [.shaderRead, .shaderWrite, .pixelFormatView] : [.shaderRead, .shaderWrite]
        guard let texture = device.makeTexture(descriptor: layout) else { throw Problem.outOfMemory }
        return texture
    }

    /// Adds the smaller versions that keep a small print from flickering.
    private func finish(_ texture: any MTLTexture, _ commands: any MTLCommandBuffer) throws {
        if texture.mipmapLevelCount > 1, let encoder = commands.makeBlitCommandEncoder() {
            encoder.generateMipmaps(for: texture)
            encoder.endEncoding()
        }
        commands.commit()
        commands.waitUntilCompleted()
        if commands.error != nil { throw Problem.failed }
    }

    // MARK: Printing

    public func commands() -> (any MTLCommandBuffer)? { queue.makeCommandBuffer() }

    /// Adds a print to work the GPU is about to do. The target has the shape of the sheet.
    public func print(_ stencils: Stencils, _ look: Look, on sheet: Sheet, frame: Loop.Frame = .still, highlight: Highlight? = nil, label: Lettering? = nil,
                      into target: MTLRenderPassDescriptor, _ commands: any MTLCommandBuffer) {
        guard let texture = target.colorAttachments[0].texture, let encoder = commands.makeRenderCommandEncoder(descriptor: target) else { return }
        var job = Job(look, on: sheet, pixel: sheet.paper.width / Double(texture.width), frame: frame, highlight: highlight, label: label)
        encoder.setRenderPipelineState(printing)
        encoder.setFragmentBytes(&job, length: MemoryLayout<Job>.stride, index: 0)
        encoder.setFragmentBuffer(levels, offset: 0, index: 1)
        // Without words something has to be there anyway.
        encoder.setFragmentTextures([stencils.texture, specks, label?.texture ?? specks], range: 0..<3)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    /// Prints into a texture and waits for it. Returns how long the GPU took.
    @discardableResult
    func print(_ stencils: Stencils, _ look: Look, on sheet: Sheet, frame: Loop.Frame = .still, label: Lettering? = nil, into texture: any MTLTexture) throws -> TimeInterval {
        let target = MTLRenderPassDescriptor()
        target.colorAttachments[0].texture = texture
        target.colorAttachments[0].loadAction = .dontCare
        target.colorAttachments[0].storeAction = .store
        guard let commands = queue.makeCommandBuffer() else { throw Problem.noGraphics }
        print(stencils, look, on: sheet, frame: frame, label: label, into: target, commands)
        commands.commit()
        commands.waitUntilCompleted()
        if commands.error != nil { throw Problem.failed }
        return commands.gpuEndTime - commands.gpuStartTime
    }

    /// For measuring: how long the GPU works on one print.
    public func printingTime(_ stencils: Stencils, _ look: Look, on sheet: Sheet, caption: Caption? = nil, long: Int) throws -> TimeInterval {
        let (width, height) = sheet.pixels(long: long), layout = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: width, height: height, mipmapped: false)
        layout.usage = .renderTarget
        guard let texture = device.makeTexture(descriptor: layout) else { throw Problem.outOfMemory }
        return try print(stencils, look, on: sheet, label: try label(caption, look, on: sheet, width: width), into: texture)
    }

    /// The finished print as a picture.
    public func picture(_ stencils: Stencils, _ look: Look, on sheet: Sheet, caption: Caption? = nil, long: Int, frame: Loop.Frame = .still) throws -> CGImage {
        let (width, height) = sheet.pixels(long: long), rowBytes = width * 4
        let layout = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: width, height: height, mipmapped: false)
        layout.usage = .renderTarget
        guard let texture = device.makeTexture(descriptor: layout) else { throw Problem.outOfMemory }
        try print(stencils, look, on: sheet, frame: frame, label: try label(caption, look, on: sheet, width: width), into: texture)
        var data = Data(count: rowBytes * height)
        data.withUnsafeMutableBytes { texture.getBytes($0.baseAddress!, bytesPerRow: rowBytes, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0) }
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { throw Problem.outOfMemory }
        return image
    }
}
