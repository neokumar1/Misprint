import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Turns a print into files. They're made from new pixels only, so the photo's hidden data stays behind, such as where it was taken.
public enum Export {
    public enum Kind: String, CaseIterable, Sendable {
        case picture, video, gif

        public var type: UTType {
            switch self {
            case .picture: .png
            case .video: .mpeg4Movie
            case .gif: .gif
            }
        }
    }

    public enum Problem: LocalizedError {
        case failed

        public var errorDescription: String? { "The file couldn't be made. Check that there's enough space on your disk, and try again." }
    }

    public static let largest = 8192

    /// Enough for every place people post to, in the sizes those places ask for.
    public static func long(_ kind: Kind, _ format: Format) -> Int {
        switch kind {
        case .picture:
            switch format {
            case .original, .wide, .story: 3840
            case .square: 2160
            case .portrait: 2700
            }
        case .video:
            switch format {
            case .original, .wide, .story: 1920
            case .square: 1080
            case .portrait: 1350
            }
        case .gif: 720
        }
    }

    /// A pattern is saved twice as fast without the filter that makes soft pictures smaller, and it takes up less space, too.
    public static func png(_ image: CGImage, isSoft: Bool = false) throws -> Data {
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw Problem.failed }
        let filter = isSoft ? IMAGEIO_PNG_FILTER_SUB : IMAGEIO_PNG_FILTER_NONE
        CGImageDestinationAddImage(file, image, [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGCompressionFilter: filter]] as CFDictionary)
        guard CGImageDestinationFinalize(file) else { throw Problem.failed }
        return data as Data
    }

    /// One round of the loop, which starts again by itself.
    public static func gif(_ frames: [CGImage]) throws -> Data {
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, frames.count, nil) else { throw Problem.failed }
        CGImageDestinationSetProperties(file, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for frame in frames { CGImageDestinationAddImage(file, frame, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.08]] as CFDictionary) }
        guard CGImageDestinationFinalize(file) else { throw Problem.failed }
        return data as Data
    }

    /// Six rounds of the loop. Every print stays for two frames, because some apps refuse videos with fewer than 24 a second.
    static let rounds = 6, holds = 2
    public static let framesPerSecond = Loop.framesPerSecond * holds

    public static func video(_ press: Press, _ stencils: Press.Stencils, _ look: Look, on sheet: Sheet, caption: Caption? = nil, title: Title? = nil, long: Int, to url: URL) async throws {
        let (width, height) = sheet.pixels(long: long)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        // Grain is hard to compress, so it gets more than a film of this size would.
        // The usual curve for videos (709) would make Apple's players show the print lighter than it is.
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(Double(width * height * framesPerSecond) * 0.6), AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](), kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        guard writer.canAdd(input) else { throw Problem.failed }
        writer.add(input)
        writer.shouldOptimizeForNetworkUse = true
        guard writer.startWriting(), let pool = adaptor.pixelBufferPool else { throw writer.error ?? Problem.failed }
        writer.startSession(atSourceTime: .zero)

        let label = try press.label(caption, look, on: sheet, width: width), headline = try press.headline(title, look, stencils, on: sheet, width: width, label: label)
        let buffers = try (0..<Loop.frameCount).map { number in
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
            guard let buffer = made else { throw Press.Problem.outOfMemory }
            try press.print(stencils, look, on: sheet, frame: Loop.frame(number), label: label, headline: headline, into: buffer)
            return buffer
        }
        for number in 0..<Loop.frameCount * rounds * holds {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? Problem.failed }
                try await Task.sleep(for: .milliseconds(5))
            }
            guard adaptor.append(buffers[number / holds % Loop.frameCount], withPresentationTime: CMTime(value: CMTimeValue(number), timescale: CMTimeScale(framesPerSecond))) else { throw writer.error ?? Problem.failed }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(Loop.frameCount * rounds * holds), timescale: CMTimeScale(framesPerSecond)))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Problem.failed }
    }

    /// Where files are made, each in a folder of its own.
    static let folder = URL.temporaryDirectory.appending(path: "Misprint prints")

    /// Deletes prints older than a day. A file dragged into another app may still be read until then.
    public static func removeLeftovers() {
        let files = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let items: [URL] = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) else { return }
        let cutoff: Date = Date(timeIntervalSinceNow: -86400)
        for item in items {
            let modified: Date = (try? item.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? Date.distantPast
            if modified < cutoff { try? files.removeItem(at: item) }
        }
    }

    /// Makes a file and returns where it is. It stays there until someone moves it.
    public static func file(_ kind: Kind, _ press: Press, _ stencils: Press.Stencils, _ look: Look, on sheet: Sheet, caption: Caption? = nil, title: Title? = nil, long: Int, named name: String) async throws -> URL {
        let folder = folder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name).appendingPathExtension(for: kind.type)
        do {
            switch kind {
            case .picture: try png(press.picture(stencils, look, on: sheet, caption: caption, title: title, long: long), isSoft: look.texture == .photo || look.texture == .smooth).write(to: url)
            case .gif: try gif((0..<Loop.frameCount).map { try press.picture(stencils, look, on: sheet, caption: caption, title: title, long: long, frame: Loop.frame($0)) }).write(to: url)
            case .video: try await video(press, stencils, look, on: sheet, caption: caption, title: title, long: long, to: url)
            }
            return url
        } catch {
            // Half a video would only fill up the disk.
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
}

private extension Press {
    /// Prints straight into a frame of a video.
    func print(_ stencils: Stencils, _ look: Look, on sheet: Sheet, frame: Loop.Frame, label: Lettering?, headline: Headline?, into buffer: CVPixelBuffer) throws {
        guard let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue() else { throw Problem.outOfMemory }
        let layout = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer), mipmapped: false)
        layout.usage = .renderTarget
        guard let texture = device.makeTexture(descriptor: layout, iosurface: surface, plane: 0) else { throw Problem.outOfMemory }
        try print(stencils, look, on: sheet, frame: frame, label: label, headline: headline, into: texture)
    }
}
