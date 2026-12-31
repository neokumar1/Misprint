import AVFoundation
import ImageIO
import Testing
@testable import MisprintPress

@Suite struct Exports {
    let look = Look([Plate("Blue"), Plate("Hot Pink", x: 0.01)]), sheet = Sheet(photo: 1, format: .portrait)

    private func make(_ kind: Export.Kind, long: Int) async throws -> URL { try await Export.file(kind, press, flat([0.5, 0.6]), look, on: sheet, long: long, named: "Test") }

    @Test func picturesSayNothingAboutThePhoto() async throws {
        let place = [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 30.6, kCGImagePropertyGPSLatitudeRef: "N"], kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "secret"]] as [CFString: Any]
        let photo = encode(solid(SIMD3(0.2, 0.4, 0.8)), .jpeg, place)
        let before = CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithData(photo as CFData, nil)!, 0, nil) as! [CFString: Any]
        #expect(before[kCGImagePropertyGPSDictionary] != nil)
        let url = try await Export.file(.picture, press, press.split(press.load(Photo(photo)), for: look), look, on: sheet, long: 500, named: "Test")
        let after = CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil) as! [CFString: Any]
        #expect(after[kCGImagePropertyGPSDictionary] == nil && (after[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifUserComment] == nil)
        #expect(after[kCGImagePropertyPixelWidth] as? Int == 400 && after[kCGImagePropertyPixelHeight] as? Int == 500)
        #expect((after[kCGImagePropertyProfileName] as? String)?.contains("sRGB") == true)
    }

    @Test func gifsRepeatForever() async throws {
        let source = try await CGImageSourceCreateWithURL(make(.gif, long: 300) as CFURL, nil)!
        #expect(CGImageSourceGetCount(source) == Loop.frameCount)
        let gif = (CGImageSourceCopyProperties(source, nil) as! [CFString: Any])[kCGImagePropertyGIFDictionary] as! [CFString: Any]
        #expect(gif[kCGImagePropertyGIFLoopCount] as? Int == 0)
    }

    @Test func videosAreWholeRoundsOfTheLoop() async throws {
        let asset = AVURLAsset(url: try await make(.video, long: 640)), track = try #require(await asset.loadTracks(withMediaType: .video).first)
        #expect(try await asset.load(.duration).seconds == 6)
        #expect(try await track.load(.naturalSize) == CGSize(width: 512, height: 640))
        let reader = try AVAssetReader(asset: asset), output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        reader.startReading()
        var count = 0, average = 0.0
        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            count += 1
            guard count == 1 else { continue } // Waiting for the pixels of all of them takes half a minute.
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            let bytes = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(buffer)
            var sum = 0
            for y in 200..<400 { for x in 100..<400 { sum += Int(bytes[y * row + x * 4 + 1]) } }
            average = Double(sum) / 60000 / 255
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
        }
        #expect(count == 144)
        // The colours are those of the picture.
        let (width, _, pixels) = try rgb(press.picture(flat([0.5, 0.6]), look, on: sheet, long: 640, frame: Loop.frame(0)))
        var expected = 0.0
        for y in 200..<400 { for x in 100..<400 { expected += Double(pixels[y * width + x].y) } }
        #expect(abs(average - expected / 60000) < 0.02)
    }
}
