import CoreGraphics
import CoreVideo
import Metal
import Vision

/// Who or what a photo is of, apart from everything behind it. macOS finds it, without the internet.
public struct Subject: Sendable {
    /// From 0, behind it, to 255, part of it.
    let width: Int, height: Int, shares: [UInt8]

    /// A hundred thousand pixels more don't make the outline any better.
    public static let longest = 1280

    init(width: Int, height: Int, shares: [UInt8]) { (self.width, self.height, self.shares) = (width, height, shares) }

    /// Nothing, if the photo has no clear subject, such as a landscape.
    public init?(in photo: Photo) async throws {
        let handler = ImageRequestHandler(photo.image)
        guard let found = try await handler.perform(GenerateForegroundInstanceMaskRequest()), !found.allInstances.isEmpty else { return nil }
        let mask = try found.generateScaledMask(for: found.allInstances, scaledToImageFrom: handler)
        guard CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent32Float, CVPixelBufferLockBaseAddress(mask, .readOnly) == kCVReturnSuccess else { throw Press.Problem.failed }
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { throw Press.Problem.failed }
        let (width, height, rowBytes) = (CVPixelBufferGetWidth(mask), CVPixelBufferGetHeight(mask), CVPixelBufferGetBytesPerRow(mask))
        // The mask fades at the edge of the photo, even where the subject goes on. So the last few pixels repeat the ones next to them.
        let rim = min(4, width / 2, height / 2)
        var shares = [UInt8](repeating: 0, count: width * height), sum = 0
        for y in 0..<height {
            let row = (base + min(max(y, rim), height - 1 - rim) * rowBytes).assumingMemoryBound(to: Float.self)
            for x in 0..<width {
                // Pixels that are half background would leave a pale rim around the subject.
                let share = UInt8(min(max(row[min(max(x, rim), width - 1 - rim)] * 1.7 - 0.7, 0), 1) * 255)
                shares[y * width + x] = share
                sum += Int(share)
            }
        }
        // A speck isn't a subject, and if it's everything, there's nothing to cut away.
        guard (0.01...0.97).contains(Double(sum) / Double(255 * width * height)) else { return nil }
        self.init(width: width, height: height, shares: shares)
    }

    private var mask: CGImage? {
        CGDataProvider(data: Data(shares) as CFData).flatMap {
            CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(), provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    /// The photo without what's behind the subject, for picking inks.
    public func cut(_ photo: Photo) throws -> Photo {
        let (width, height) = (photo.image.width, photo.image.height), all = CGRect(x: 0, y: 0, width: width, height: height)
        guard let mask, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Press.Problem.outOfMemory }
        context.clip(to: all, mask: mask)
        context.draw(photo.image, in: all)
        guard let image = context.makeImage() else { throw Press.Problem.outOfMemory }
        return try Photo(image, longest: max(width, height), shot: photo.shot)
    }

    /// How much of the photo's width the subject takes up at every height, from top to bottom, between two places from 0 to 1.
    func widths(from left: Double, to right: Double) -> [Double] {
        let columns = stride(from: min(max(Int(left * Double(width)), 0), width - 1), to: max(Int(right * Double(width)), 1), by: 4)
        return stride(from: 0, to: height, by: 4).map { y in columns.reduce(0.0) { $0 + Double(shares[y * width + $1]) } / 255 / Double(max(columns.underestimatedCount, 1)) }
    }

    /// How much of one place in the photo belongs to the subject.
    func share(x: Double, y: Double) -> Double {
        Double(shares[min(max(Int(y * Double(height)), 0), height - 1) * width + min(max(Int(x * Double(width)), 0), width - 1)]) / 255
    }
}

extension Press {
    /// A subject in the GPU's memory.
    public struct Mask: Sendable {
        nonisolated(unsafe) let texture: any MTLTexture
        let subject: Subject
    }

    public func load(_ subject: Subject) throws -> Mask {
        let texture = try stencil(width: subject.width, height: subject.height, format: .r8Unorm)
        texture.replace(region: MTLRegionMake2D(0, 0, subject.width, subject.height), mipmapLevel: 0, withBytes: subject.shares, bytesPerRow: subject.width)
        guard let commands = queue.makeCommandBuffer() else { throw Problem.noGraphics }
        try finish(texture, commands)
        return Mask(texture: texture, subject: subject)
    }
}
