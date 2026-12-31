import CoreGraphics
import Foundation
import ImageIO
import simd

/// A picture that's ready to print: upright, in sRGB and not larger than a print can show.
public struct Photo: Sendable {
    public enum Problem: LocalizedError {
        case unreadable

        public var errorDescription: String? { "Misprint can't open this. It may not be a picture, or the file is damaged." }
    }

    /// The finest grain is about 1300 specks wide, so more than this wouldn't be visible.
    static let longest = 3072

    public let image: CGImage

    public init(_ url: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw Problem.unreadable }
        try self.init(source)
    }

    public init(_ data: Data) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw Problem.unreadable }
        try self.init(source)
    }

    private init(_ source: CGImageSource) throws {
        guard CGImageSourceGetCount(source) > 0 else { throw Problem.unreadable }
        // Asking for the pixels right away (ShouldCacheImmediately) takes six times as long for a large HEIC.
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: Self.longest] as [CFString: Any]
        // A file that was cut off gives the part that's there, as in Preview. macOS 27.2 calls such files complete, so there's no telling.
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), options as CFDictionary) else { throw Problem.unreadable }
        try self.init(image)
    }

    public func small(_ longest: Int) throws -> Photo { try Photo(image, longest: longest) }

    public init(_ image: CGImage) throws { try self.init(image, longest: Self.longest) }

    private init(_ image: CGImage, longest: Int) throws {
        let scale = min(Double(longest) / Double(max(image.width, image.height)), 1)
        guard let upright = Self.draw(image, width: max(Int(Double(image.width) * scale), 1), height: max(Int(Double(image.height) * scale), 1))?.makeImage()
        else { throw Problem.unreadable }
        self.image = upright
    }

    public var aspect: Double { Double(image.width) / Double(image.height) }

    static func draw(_ image: CGImage, width: Int, height: Int) -> CGContext? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context
    }

    /// About a thousand colours from all over the picture. See-through parts don't count.
    var colors: [Light] {
        let side = 32
        guard let context = Self.draw(image, width: side, height: side), let data = context.data else { return [] }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        return (0..<side * side).compactMap { index in
            let pixel = (0..<4).map { Float(bytes[index * 4 + $0]) }
            guard pixel[3] > 127 else { return nil }
            return Light((0..<3).map { Light.decoded(min(pixel[$0] / pixel[3], 1)) })
        }
    }

    /// Inks that suit this picture on this paper.
    public func inks(count: Int, on paper: Paper) -> [Ink] {
        let colors = colors
        return colors.isEmpty ? Array(Ink.all.prefix(count)) : Separation.inks(for: colors, on: paper, count: count)
    }
}
