import AVFoundation
import ImageIO
import simd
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

    @Test func leftoversOlderThanADayAreRemoved() throws {
        let files = FileManager.default
        try files.createDirectory(at: Export.folder, withIntermediateDirectories: true)
        let old: URL = Export.folder.appending(path: UUID().uuidString), recent: URL = Export.folder.appending(path: UUID().uuidString)
        try files.createDirectory(at: old, withIntermediateDirectories: true)
        try files.createDirectory(at: recent, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: old); try? files.removeItem(at: recent) }
        try files.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -90000)], ofItemAtPath: old.path)
        Export.removeLeftovers()
        #expect(!files.fileExists(atPath: old.path) && files.fileExists(atPath: recent.path))
    }

    @Test func aFailedFileLeavesNothingBehind() async throws {
        /// Other tests make files at the same time, and theirs are only empty for a moment.
        func empty() -> Set<String> {
            Set(((try? FileManager.default.contentsOfDirectory(atPath: Export.folder.path)) ?? []).filter { (try? FileManager.default.contentsOfDirectory(atPath: Export.folder.appending(path: $0).path))?.isEmpty == true })
        }
        let before = empty()
        await #expect(throws: (any Error).self) { try await Export.file(.picture, press, flat([0.5, 0.6]), look, on: sheet, long: 100, named: "missing/Test") }
        var left = empty().subtracting(before)
        for _ in 0..<100 where !left.isEmpty {
            try await Task.sleep(for: .milliseconds(50))
            left.formIntersection(empty())
        }
        #expect(left.isEmpty)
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
        // Counted without decoding, because waiting for the decoder can take minutes on a busy Mac.
        let reader = try AVAssetReader(asset: asset), output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        reader.startReading()
        var count = 0
        while let sample = output.copyNextSampleBuffer() { count += CMSampleBufferGetNumSamples(sample) }
        #expect(count == 144)
        // The colours are those of the picture.
        let film = rgb(try await AVAssetImageGenerator(asset: asset).image(at: .zero).image), still = rgb(try press.picture(flat([0.5, 0.6]), look, on: sheet, long: 640, frame: Loop.frame(0)))
        func average(_ picture: (width: Int, height: Int, pixels: [SIMD3<Float>])) -> SIMD3<Float> {
            var sum = SIMD3<Float>.zero
            for y in 200..<400 { for x in 100..<400 { sum += picture.pixels[y * picture.width + x] } }
            return sum / 60000
        }
        #expect(film.width == still.width && abs(average(film) - average(still)).max() < 0.02)
    }
}
