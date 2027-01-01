import simd
import Testing
@testable import MisprintPress

@Suite struct PhotoPrints {
    /// Averaging encoded black and white gives about sRGB 128. Linear mid-grey is about sRGB 188.
    @Test func downscaledStripesStayLinearMidGrey() throws {
        let stripes = picture(256, 256) { x, _ in x % 2 == 0 ? SIMD4<Float>(0, 0, 0, 1) : SIMD4<Float>(1, 1, 1, 1) }
        let look = Look([Plate("Black")], paper: "White", texture: .photo, hasBorder: false)
        let sheet = Sheet(photo: 1, hasBorder: false)
        let image = try press.picture(press.split(press.load(Photo(stripes)), for: look), look, on: sheet, long: 32)
        let pixels = rgb(image).pixels
        var sum: Float = 0
        for pixel in pixels { sum += (pixel.x + pixel.y + pixel.z) / 3 }
        let average: Float = sum / Float(pixels.count)
        #expect(abs(average - Float(188) / 255) < Float(20) / 255)
        #expect(average > Float(160) / 255)
    }

    /// Soft edges of a cut-out picture mix with the paper, and white ones can't be seen on white.
    @Test(arguments: [32, 128]) func seeThroughWhiteStaysWhite(long: Int) throws {
        let soft = picture(128, 128) { x, _ in SIMD4<Float>(1, 1, 1, Float(x % 64 + 1) / 64) }
        let look = Look([Plate("Black")], paper: "White", texture: .photo, hasBorder: false)
        let image = try press.picture(press.split(press.load(Photo(soft)), for: look), look, on: Sheet(photo: 1, hasBorder: false), long: long)
        let darkest = rgb(image).pixels.map { min($0.x, $0.y, $0.z) }.min()!
        #expect(darkest > 0.98)
    }

    @Test func aRequestedCaptionThatCannotBeDrawnThrows() throws {
        var details = Details(style: .centered)
        details.type("Neo", for: .photographer)
        let caption = try #require(Caption(details, for: Shot()))
        let look = Look([Plate("Black")], paper: "White", texture: .photo)
        let sheet = Sheet(photo: 1, caption: caption)
        #expect(throws: Press.Problem.self) { try press.label(caption, look, on: sheet, width: 0) }
        #expect(try press.label(nil, look, on: sheet, width: 0) == nil)
    }
}
