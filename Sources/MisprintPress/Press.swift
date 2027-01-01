import CoreGraphics
import Foundation
import Metal
import Synchronization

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
    private let keeping: any MTLComputePipelineState
    private let leaning: any MTLComputePipelineState, settling: any MTLComputePipelineState, softening: any MTLComputePipelineState, carving: any MTLComputePipelineState
    private let library: any MTLLibrary
    /// A program for each texture, so none of them is slowed down by the others. They're made when they're needed.
    private let programs = Mutex<[Texture: any MTLRenderPipelineState]>([:])
    /// The same for each number of inks.
    private let splitters = Mutex<[Int: any MTLComputePipelineState]>([:])
    // Safe to share: nothing writes to these, or to a photo's textures, once they're filled.
    nonisolated(unsafe) private let specks: any MTLTexture
    nonisolated(unsafe) private let levels: any MTLBuffer

    public init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw Problem.noGraphics }
        let library = try device.makeLibrary(source: shaders, options: nil)
        let layout = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: Specks.size, height: Specks.size, mipmapped: false)
        guard let keep = library.makeFunction(name: "keep"),
              let lean = library.makeFunction(name: "lean"), let settle = library.makeFunction(name: "settle"), let soften = library.makeFunction(name: "soften"), let carve = library.makeFunction(name: "carve"), let specks = device.makeTexture(descriptor: layout),
              let levels = device.makeBuffer(bytes: Specks.shared.levels, length: Specks.shared.levels.count * MemoryLayout<Float>.stride) else { throw Problem.noGraphics }
        specks.replace(region: MTLRegionMake2D(0, 0, Specks.size, Specks.size), mipmapLevel: 0, withBytes: Specks.shared.heights, bytesPerRow: Specks.size * MemoryLayout<Float>.stride)
        (self.device, self.queue, self.library, self.specks, self.levels) = (device, queue, library, specks, levels)
        keeping = try device.makeComputePipelineState(function: keep)
        leaning = try device.makeComputePipelineState(function: lean)
        settling = try device.makeComputePipelineState(function: settle)
        softening = try device.makeComputePipelineState(function: soften)
        carving = try device.makeComputePipelineState(function: carve)
    }

    private func program(for texture: Texture) throws -> any MTLRenderPipelineState {
        if let program = programs.withLock({ $0[texture] }) { return program }
        let constants = MTLFunctionConstantValues(), printer = MTLRenderPipelineDescriptor()
        var number = texture.program
        constants.setConstantValue(&number, type: .uint, index: 0)
        printer.vertexFunction = library.makeFunction(name: "sheet")
        printer.fragmentFunction = try library.makeFunction(name: "press", constantValues: constants)
        printer.colorAttachments[0].pixelFormat = Self.format
        let program = try device.makeRenderPipelineState(descriptor: printer)
        programs.withLock { $0[texture] = program }
        return program
    }

    private func splitter(for inks: Int) throws -> any MTLComputePipelineState {
        if let program = splitters.withLock({ $0[inks] }) { return program }
        let constants = MTLFunctionConstantValues()
        var number = Int32(inks)
        constants.setConstantValue(&number, type: .int, index: 1)
        let program = try device.makeComputePipelineState(function: library.makeFunction(name: "split", constantValues: constants))
        splitters.withLock { $0[inks] = program }
        return program
    }

    /// Makes every program ahead of time, so nobody waits when they try another texture.
    public func warmUp() {
        for texture in Texture.allCases { _ = try? program(for: texture) }
        for inks in Look.inkCount { _ = try? splitter(for: inks) }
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
        /// For each ink, the amount above which a flat layer has to print to cover as much paper as the ink would.
        let cuts: SIMD4<Float>
        /// What a title can be behind of.
        public var mask: Mask?
        let block = Block()
        public let aspect: Double
    }

    /// What's carved into the lino for a picture. It's only carved again when the strokes or the crop change.
    final class Block: Sendable {
        struct Map: Sendable { nonisolated(unsafe) let texture: any MTLTexture }
        struct Cut: Equatable { var size: Float, art: SIMD4<Float>, photo: SIMD4<Float> }

        /// Which way the shapes in the picture run, what the strokes are made of, and the strokes.
        let maps = Mutex<(flow: Map?, soft: Map?, strokes: Map?, cut: Cut?)>((nil, nil, nil, nil))
    }

    public func load(_ photo: Photo) throws -> Loaded {
        guard let data = photo.image.dataProvider?.data as Data? else { throw Photo.Problem.unreadable }
        let layout = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: photo.image.width, height: photo.image.height, mipmapped: false)
        guard let texture = device.makeTexture(descriptor: layout) else { throw Problem.outOfMemory }
        data.withUnsafeBytes { texture.replace(region: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: photo.image.bytesPerRow) }
        return Loaded(texture: texture, aspect: photo.aspect)
    }

    /// Splits a photo into the inks of a look. Only the inks and the paper matter for this, and whether there are inks at all.
    /// If it's cut out, only what's in the mask is printed.
    public func split(_ photo: Loaded, for look: Look, mask: Mask? = nil, isCutOut: Bool = false) throws -> Stencils {
        let isPlain = look.texture == .photo
        // The colours of a photo are averaged as light, and the amounts of ink as they are.
        let texture = try stencil(width: photo.texture.width, height: photo.texture.height, format: isPlain ? .rgba8Unorm_srgb : .rgba8Unorm)
        var job = Job(look, on: Sheet(photo: photo.aspect), pixel: 1)
        let program = isPlain ? keeping : try splitter(for: Int(job.count))
        guard let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else { throw Problem.noGraphics }
        encoder.setComputePipelineState(program)
        encoder.setTextures([photo.texture, texture, isCutOut ? mask?.texture : nil], range: 0..<3)
        encoder.setBytes(&job, length: MemoryLayout<Job>.stride, index: 0)
        encoder.dispatchThreads(MTLSize(width: texture.width, height: texture.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        encoder.endEncoding()
        try finish(texture, commands)
        return Stencils(texture: texture, cuts: isPlain ? .zero : Self.cuts(of: texture), mask: mask, aspect: photo.aspect)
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
        return Stencils(texture: texture, cuts: Self.cuts(of: texture), aspect: Double(width) / Double(height))
    }

    func stencil(width: Int, height: Int, format: MTLPixelFormat = .rgba8Unorm) throws -> any MTLTexture {
        let layout = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: true)
        layout.usage = [.shaderRead, .shaderWrite]
        guard let texture = device.makeTexture(descriptor: layout) else { throw Problem.outOfMemory }
        return texture
    }

    /// Adds the smaller versions that keep a small print from flickering.
    private func shrink(_ texture: any MTLTexture, _ commands: any MTLCommandBuffer) {
        guard texture.mipmapLevelCount > 1, let encoder = commands.makeBlitCommandEncoder() else { return }
        encoder.generateMipmaps(for: texture)
        encoder.endEncoding()
    }

    func finish(_ texture: any MTLTexture, _ commands: any MTLCommandBuffer) throws {
        shrink(texture, commands)
        commands.commit()
        commands.waitUntilCompleted()
        if commands.error != nil { throw Problem.failed }
    }

    private static func cuts(of texture: any MTLTexture) -> SIMD4<Float> {
        // A hundred and twenty-eight pixels say enough about how much of a picture is dark.
        var level = 0
        while level + 1 < texture.mipmapLevelCount, max(texture.width, texture.height) >> level > 128 { level += 1 }
        let width = max(texture.width >> level, 1), height = max(texture.height >> level, 1)
        var bytes = [UInt8](repeating: 0, count: width * height * 4), cuts = SIMD4<Float>.zero
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: level)
        for ink in 0..<4 {
            var counts = [Int](repeating: 0, count: 256), sum = 0
            for pixel in 0..<width * height { let amount = Int(bytes[pixel * 4 + ink]); counts[amount] += 1; sum += amount }
            var left = sum / 255, cut = 255
            // Stops where one more step would print more too much than is missing now.
            while cut > 0, counts[cut] <= 2 * left { left -= counts[cut]; cut -= 1 }
            // Otherwise a pale sky could turn solid, or a dark room blank.
            cuts[ink] = min(max((Float(cut) + 0.5) / 255, 0.1), 0.9)
        }
        return cuts
    }

    /// The strokes for a linocut. They're committed before anyone gets them, so every later print waits for them.
    private func strokes(_ stencils: Stencils, _ job: Job) throws -> any MTLTexture {
        let cut = Block.Cut(size: job.dotSize, art: SIMD4(lowHalf: job.artOrigin, highHalf: job.artSize), photo: SIMD4(lowHalf: job.photoOrigin, highHalf: job.photoSize))
        return try stencils.block.maps.withLock { maps in
            if let strokes = maps.strokes, maps.cut == cut { return strokes }
            func map(_ format: MTLPixelFormat, _ width: Int, _ height: Int, mipmapped: Bool = false) throws -> any MTLTexture {
                let layout = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: max(width, 1), height: max(height, 1), mipmapped: mipmapped)
                (layout.usage, layout.storageMode) = ([.shaderRead, .shaderWrite], .private)
                guard let map = device.makeTexture(descriptor: layout) else { throw Problem.outOfMemory }
                return map
            }
            guard let commands = queue.makeCommandBuffer() else { throw Problem.noGraphics }
            func run(_ program: any MTLComputePipelineState, _ textures: [any MTLTexture], into map: any MTLTexture) throws {
                guard let encoder = commands.makeComputeCommandEncoder() else { throw Problem.noGraphics }
                var job = job
                encoder.setComputePipelineState(program)
                encoder.setTextures([map] + textures, range: 0..<textures.count + 1)
                encoder.setBytes(&job, length: MemoryLayout<Job>.stride, index: 0)
                encoder.dispatchThreads(MTLSize(width: map.width, height: map.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
                encoder.endEncoding()
            }
            if maps.flow == nil {
                let picture = stencils.texture, scale = min(256 / Double(max(picture.width, picture.height)), 1)
                let (width, height) = (Int(Double(picture.width) * scale), Int(Double(picture.height) * scale))
                let slopes = try map(.rgba16Float, width, height, mipmapped: true), flow = try map(.rg16Float, width, height, mipmapped: true)
                try run(leaning, [picture], into: slopes)
                shrink(slopes, commands)
                try run(settling, [slopes], into: flow)
                shrink(flow, commands)
                let soft = try map(.rg16Float, 4 * Specks.size, 4 * Specks.size)
                try run(softening, [specks], into: soft)
                (maps.flow, maps.soft) = (Block.Map(texture: flow), Block.Map(texture: soft))
            }
            let strokes = try map(.rg16Unorm, 1536, 1536)
            try run(carving, [maps.flow!.texture, maps.soft!.texture], into: strokes)
            commands.commit()
            (maps.strokes, maps.cut) = (Block.Map(texture: strokes), cut)
            return maps.strokes!
        }.texture
    }

    // MARK: Printing

    public func commands() -> (any MTLCommandBuffer)? { queue.makeCommandBuffer() }

    /// Adds a print to work the GPU is about to do. The target has the shape of the sheet.
    public func print(_ stencils: Stencils, _ look: Look, on sheet: Sheet, frame: Loop.Frame = .still, highlight: Highlight? = nil, label: Lettering? = nil, headline: Headline? = nil,
                      into target: MTLRenderPassDescriptor, _ commands: any MTLCommandBuffer) {
        guard let texture = target.colorAttachments[0].texture, let program = try? program(for: look.texture) else { return }
        var job = Job(look, on: sheet, pixel: sheet.paper.width / Double(texture.width), frame: frame, highlight: highlight, label: label, headline: headline, cuts: stencils.cuts)
        // Textures that don't need something still get one in its place.
        let strokes = look.texture == .linocut ? (try? self.strokes(stencils, job)) ?? specks : specks
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: target) else { return }
        encoder.setRenderPipelineState(program)
        encoder.setFragmentBytes(&job, length: MemoryLayout<Job>.stride, index: 0)
        encoder.setFragmentBuffer(levels, offset: 0, index: 1)
        encoder.setFragmentTextures([stencils.texture, specks, label?.texture ?? specks, strokes, headline?.texture ?? specks, stencils.mask?.texture ?? specks], range: 0..<6)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    /// Prints into a texture and waits for it. Returns how long the GPU took.
    @discardableResult
    func print(_ stencils: Stencils, _ look: Look, on sheet: Sheet, frame: Loop.Frame = .still, label: Lettering? = nil, headline: Headline? = nil, into texture: any MTLTexture) throws -> TimeInterval {
        let target = MTLRenderPassDescriptor()
        target.colorAttachments[0].texture = texture
        target.colorAttachments[0].loadAction = .dontCare
        target.colorAttachments[0].storeAction = .store
        // A file must not end up empty because one of these couldn't be made.
        _ = try program(for: look.texture)
        if look.texture == .linocut { _ = try strokes(stencils, Job(look, on: sheet, pixel: 1)) }
        guard let commands = queue.makeCommandBuffer() else { throw Problem.noGraphics }
        print(stencils, look, on: sheet, frame: frame, label: label, headline: headline, into: target, commands)
        commands.commit()
        commands.waitUntilCompleted()
        if commands.error != nil { throw Problem.failed }
        return commands.gpuEndTime - commands.gpuStartTime
    }

    /// For measuring: how long the GPU works on one print.
    public func printingTime(_ stencils: Stencils, _ look: Look, on sheet: Sheet, caption: Caption? = nil, title: Title? = nil, long: Int) throws -> TimeInterval {
        let (width, height) = sheet.pixels(long: long), layout = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: width, height: height, mipmapped: false)
        layout.usage = .renderTarget
        guard let texture = device.makeTexture(descriptor: layout) else { throw Problem.outOfMemory }
        let label = try label(caption, look, on: sheet, width: width)
        return try print(stencils, look, on: sheet, label: label, headline: try headline(title, look, stencils, on: sheet, width: width, label: label), into: texture)
    }

    /// The finished print as a picture.
    public func picture(_ stencils: Stencils, _ look: Look, on sheet: Sheet, caption: Caption? = nil, title: Title? = nil, long: Int, frame: Loop.Frame = .still) throws -> CGImage {
        let (width, height) = sheet.pixels(long: long), rowBytes = width * 4
        let layout = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: width, height: height, mipmapped: false)
        layout.usage = .renderTarget
        guard let texture = device.makeTexture(descriptor: layout) else { throw Problem.outOfMemory }
        let label = try label(caption, look, on: sheet, width: width)
        try print(stencils, look, on: sheet, frame: frame, label: label, headline: try headline(title, look, stencils, on: sheet, width: width, label: label), into: texture)
        var data = Data(count: rowBytes * height)
        data.withUnsafeMutableBytes { texture.getBytes($0.baseAddress!, bytesPerRow: rowBytes, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0) }
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { throw Problem.outOfMemory }
        return image
    }
}
