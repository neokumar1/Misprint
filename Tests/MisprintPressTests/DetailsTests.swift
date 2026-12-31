import AppKit
import Foundation
import ImageIO
import simd
import Testing
@testable import MisprintPress

private func shot(_ make: String?, _ model: String?, _ exif: [CFString: Any] = [:], _ more: [CFString: Any] = [:]) -> Shot {
    var tiff = [CFString: Any]()
    tiff[kCGImagePropertyTIFFMake] = make
    tiff[kCGImagePropertyTIFFModel] = model
    return Shot([kCGImagePropertyTIFFDictionary: tiff, kCGImagePropertyExifDictionary: exif].merging(more) { $1 })
}

private let phone = shot("Apple", "iPhone 17 Pro", [
    kCGImagePropertyExifLensModel: "iPhone 17 Pro back triple camera 6.765mm f/1.78", kCGImagePropertyExifFocalLength: 6.764999866, kCGImagePropertyExifFocalLenIn35mmFilm: 24,
    kCGImagePropertyExifFNumber: 1.7799999713, kCGImagePropertyExifExposureTime: 0.0082644628, kCGImagePropertyExifISOSpeedRatings: [250], kCGImagePropertyExifExposureBiasValue: 0.0,
    kCGImagePropertyExifDateTimeOriginal: "2025:08:17 14:13:05",
], [kCGImagePropertyPixelWidth: 5712, kCGImagePropertyPixelHeight: 4284, kCGImagePropertyOrientation: 6])

private func details(_ style: Details.Style, _ photographer: String = "", _ place: String = "") -> Details {
    var details = Details(style: style)
    (details.photographer, details.place) = (photographer, place)
    return details
}

@Suite struct Shots {
    @Test func phone() {
        let shot = MisprintPressTests.phone
        #expect(shot.camera == "iPhone 17 Pro" && shot.lens == nil && shot.focalLength == "24 mm" && shot.aperture == "f/1.78")
        #expect(shot.time == "1/121 s" && shot.iso == "ISO 250" && shot.correction == "0 ev" && shot.size == "4284 × 5712")
        // 14:13 stays 14:13, wherever this Mac is.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        #expect(shot.date.map { calendar.dateComponents([.year, .month, .day, .hour, .minute], from: $0) } == DateComponents(year: 2025, month: 8, day: 17, hour: 14, minute: 13))
    }

    @Test("Names people know", arguments: [
        ("samsung", "Galaxy S25 Ultra", "Galaxy S25 Ultra"), ("samsung", "SM-S938B", "Samsung SM-S938B"), ("SONY", "ILCE-7M4", "Sony ILCE-7M4"), ("Canon", "Canon EOS R5", "Canon EOS R5"),
        ("NIKON CORPORATION", "NIKON Z 8", "NIKON Z 8"), ("FUJIFILM", "X-T5", "Fujifilm X-T5"), ("DJI", "FC3582", "DJI FC3582"), ("OnePlus", "CPH2581", "OnePlus CPH2581"),
        ("  Apple\0", " iPhone 15 \0", "iPhone 15"), (nil, "Pixel 9", "Pixel 9"), ("Leica", nil, "Leica"), (nil, nil, nil), ("", "  ", nil),
    ] as [(String?, String?, String?)])
    func cameras(_ make: String?, _ model: String?, _ name: String?) { #expect(shot(make, model).camera == name) }

    @Test func realCamera() {
        let shot = shot("Canon", "Canon EOS R7", [kCGImagePropertyExifLensModel: "RF50mm F1.2 L USM", kCGImagePropertyExifFocalLength: 50, kCGImagePropertyExifFocalLenIn35mmFilm: 80,
                                                   kCGImagePropertyExifFNumber: 4, kCGImagePropertyExifExposureTime: 2.5, kCGImagePropertyExifExposureBiasValue: -0.6666])
        #expect(shot.lens == "RF50mm F1.2 L USM" && shot.focalLength == "50 mm" && shot.aperture == "f/4" && shot.time == "2.5 s" && shot.correction == "−0.7 ev")
    }

    @Test func nonsenseIsLeftOut() {
        let shot = shot("Nikon", "D850", [kCGImagePropertyExifLensModel: "0.0 mm f/0.0", kCGImagePropertyExifFocalLength: 0, kCGImagePropertyExifFNumber: 0, kCGImagePropertyExifExposureTime: Double.infinity,
                                           kCGImagePropertyExifISOSpeedRatings: [65535], kCGImagePropertyExifExposureBiasValue: Double.nan, kCGImagePropertyExifDateTimeOriginal: "0000:00:00 00:00:00"])
        #expect(shot.lens == nil && shot.focalLength == nil && shot.aperture == nil && shot.time == nil && shot.iso == nil && shot.correction == nil && shot.date == nil)
        #expect(!Shot([:]).isKnown && Shot([kCGImagePropertyExifDictionary: "?"]) == Shot())
        #expect(MisprintPressTests.shot(nil, String(repeating: "x", count: 5000)).camera?.count == 60)
    }

    @Test func comesFromTheFileWithoutThePlace() throws {
        let place = [kCGImagePropertyGPSLatitude: 49.4938, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 0.1077, kCGImagePropertyGPSLongitudeRef: "E"] as [CFString: Any]
        let data = encode(solid(SIMD3(0.2, 0.4, 0.8)), .jpeg, [kCGImagePropertyGPSDictionary: place, kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Apple", kCGImagePropertyTIFFModel: "iPhone 17 Pro"],
                                                              kCGImagePropertyExifDictionary: [kCGImagePropertyExifFNumber: 1.78, kCGImagePropertyExifISOSpeedRatings: [64]]])
        let shot = try Photo(data).shot
        #expect(shot.camera == "iPhone 17 Pro" && shot.aperture == "f/1.78" && shot.iso == "ISO 64" && shot.size == "64 × 64")
        for style in [Details.Style.line, .card] {
            let text = try #require(Caption(details(style), for: shot)).text
            #expect(!text.contains("49") && !text.contains("0.1"))
        }
    }
}

@Suite struct Captions {
    @Test func saysOnlyWhatIsWanted() throws {
        var details = details(.line, "Neo", " Le Havre ")
        let line = try #require(Caption(details, for: phone))
        #expect(line.first == ["iPhone 17 Pro", "Shot by Neo, Le Havre"] && line.second.first == "ISO 250   24 mm   0 ev   f/1.78   1/121 s" && line.second.count == 2)
        details.style = .card
        let card = try #require(Caption(details, for: phone))
        #expect(card.first == ["IPHONE 17 PRO", "SHOT BY: NEO", "PLACE: LE HAVRE"])
        #expect(card.second.prefix(5) == ["IMAGE SIZE: 4284 × 5712", "FOCAL LENGTH: 24 MM", "EXPOSURE TIME: 1/121 S", "APERTURE: F/1.78", "ISO: 250"])
        details.camera = "Mine"
        (details.showsSettings, details.showsDate) = (false, false)
        #expect(Caption(details, for: phone)?.first.first == "MINE" && Caption(details, for: phone)?.second == [])
        #expect(details.forNextPhoto.camera == "" && details.forNextPhoto.place == "" && details.forNextPhoto.photographer == "Neo")
        details.style = .none
        #expect(Caption(details, for: phone) == nil && Caption(MisprintPressTests.details(.line), for: Shot()) == nil && Caption(MisprintPressTests.details(.card), for: Shot([kCGImagePropertyPixelWidth: 9, kCGImagePropertyPixelHeight: 9])) == nil)
    }

    @Test("Words stay on the paper and off the photo", arguments: Format.allCases, [0.4, 0.75, 1.0, 1.5, 3.0])
    func fits(_ format: Format, _ aspect: Double) throws {
        var long = phone
        long.camera = "Hasselblad X2D 100C Lunar Anniversary Edition With A Name"
        long.lens = "XCD 135mm f/2.8 With Teleconverter 1.7x And Another Long Name"
        for shot in [phone, long] {
            for (style, border) in [(Details.Style.line, true), (.line, false), (.card, true), (.card, false)] {
                for details in [details(style), details(style, "Someone With A Rather Long Name", "Llanfairpwllgwyngyllgogerychwyrndrobwll")] {
                    let caption = try #require(Caption(details, for: shot)), sheet = Sheet(photo: aspect, format: format, hasBorder: border, caption: caption), layout = caption.layout(on: sheet)
                    let paper = CGRect(origin: .zero, size: sheet.paper).insetBy(dx: -1e-9, dy: -1e-9)
                    #expect(abs(max(sheet.paper.width, sheet.paper.height) - 1) < 1e-9 && sheet.art.height > 0.1 && paper.contains(sheet.art) && paper.contains(layout.place))
                    if format == .original { #expect(abs(sheet.art.width / sheet.art.height - aspect) < 1e-9, "The whole photo is there") }
                    #expect(style == .card ? sheet.art.contains(layout.place) : layout.place.minY >= sheet.art.maxY - 1e-9)
                    var boxes: [CGRect] = []
                    for row in layout.rows {
                        let bounds = CTLineGetBoundsWithOptions(row.line, .useGlyphPathBounds)
                        let box = CGRect(x: row.x + bounds.minX, y: row.baseline - bounds.maxY, width: bounds.width, height: bounds.height)
                        #expect(CGRect(x: 0, y: 0, width: layout.place.width * 1000, height: layout.place.height * 1000).insetBy(dx: 5, dy: 5).contains(box))
                        #expect(!boxes.contains { $0.intersects(box) }, "Words don't touch each other")
                        boxes.append(box)
                    }
                }
            }
        }
    }

    @Test("Everything can be read", arguments: Paper.all + Paper.dark)
    func contrast(_ paper: Paper) throws {
        func ratio(_ a: Float, _ b: Float) -> Float { (max(a, b) + 0.05) / (min(a, b) + 0.05) }
        let texture = paper.isDark ? Texture.photo : .grain
        for ink in Ink.all {
            let look = Look([Plate(ink.name)], paper: paper.name, texture: texture)
            let line = Lettering.colors(try #require(Caption(details(.line), for: phone)), look), card = Lettering.colors(try #require(Caption(details(.card), for: phone)), look)
            #expect(ratio(line.first.luminance, paper.light.luminance) > 7 && ratio(line.second.luminance, paper.light.luminance) >= 4.5)
            #expect(ratio(card.first.luminance, Lettering.cardLuminance) >= 4.5 && ratio(card.second.luminance, Lettering.cardLuminance) >= 4.5)
        }
    }

    @Test("A card is dark enough on any photo", arguments: [SIMD3<Float>(1, 1, 1), SIMD3(0, 0, 0), SIMD3(1, 1, 0), SIMD3(0.5, 0.5, 0.5)])
    func card(_ color: SIMD3<Float>) throws {
        let caption = try #require(Caption(details(.card), for: phone))
        for texture in Texture.allCases {
            let look = Look([Plate("Yellow")], paper: "White", texture: texture), sheet = Sheet(photo: 1, caption: caption)
            let image = try press.picture(press.split(press.load(Photo(solid(color))), for: look), look, on: sheet, caption: caption, long: 800), (width, _, pixels) = rgb(image)
            // Just inside the left edge of the card, where there are no words.
            let place = caption.layout(on: sheet).place, x = Int(place.minX * 800) + 5
            for y in stride(from: Int(place.midY * 800) - 40, to: Int(place.midY * 800) + 40, by: 3) {
                let pixel = pixels[y * width + x], light = Light(Light.decoded(pixel.x), Light.decoded(pixel.y), Light.decoded(pixel.z))
                #expect(light.luminance <= Lettering.cardLuminance + 0.004 && light.luminance > 0.005)
            }
        }
    }

    @Test("The same words at every size", arguments: [Details.Style.line, .card])
    func sizes(_ style: Details.Style) throws {
        let caption = try #require(Caption(details(style, "Neo"), for: phone)), sheet = Sheet(photo: 1.5, caption: caption), look = Look([Plate("Blue")], paper: "White", texture: .photo)
        let stencils = try press.split(press.load(Photo(solid(SIMD3(0.4, 0.5, 0.6)))), for: look)
        let small = averages(try press.picture(stencils, look, on: sheet, caption: caption, long: 600), grid: 12), large = averages(try press.picture(stencils, look, on: sheet, caption: caption, long: 1800), grid: 12)
        #expect(zip(small, large).allSatisfy { abs($0 - $1).max() < 0.025 })
        #expect(small != averages(try press.picture(stencils, look, on: sheet, long: 600), grid: 12))
    }

    @Test func areKeptWhileAnInkMoves() throws {
        let caption = try #require(Caption(details(.card), for: phone)), sheet = Sheet(photo: 1)
        var look = Look([Plate("Blue")])
        let label = try #require(press.label(caption, look, on: sheet, width: 500))
        look.plates[0].x = 0.1
        #expect(press.label(caption, look, on: sheet, width: 500, reusing: label)?.texture === label.texture)
        #expect(press.label(caption, look, on: sheet, width: 501, reusing: label)?.texture !== label.texture)
        look.plates[0].ink = "Yellow"
        #expect(press.label(caption, look, on: sheet, width: 500, reusing: label)?.texture !== label.texture)
    }
}

@Suite struct PlainPhotos {
    @Test func looksLikeTheOriginal() throws {
        // Every pixel different, as large in the print as in the file.
        let original = picture(200, 120) { x, y in SIMD4(Float(x) / 199, Float(y) / 119, Float((x * 7 + y * 13) % 50) / 49 * 0.2 + 0.4, 1) }
        let look = Look([Plate("Black", x: 0.1)], paper: "Kraft", texture: .photo, hasBorder: false), sheet = Sheet(photo: 200.0 / 120, hasBorder: false)
        let result = rgb(try press.picture(press.split(press.load(Photo(original)), for: look), look, on: sheet, long: 200)), before = rgb(original)
        #expect(result.width == 200 && result.height == 120)
        #expect(zip(result.pixels, before.pixels).allSatisfy { abs($0 - $1).max() < 1.6 / 255 })
    }

    @Test func seeThroughPartsShowThePaper() throws {
        let look = Look([Plate("Blue")], paper: "Black", texture: .photo, hasBorder: false)
        let image = try press.picture(press.split(press.load(Photo(picture(32, 32) { _, _ in SIMD4(1, 0, 0, 0) })), for: look), look, on: Sheet(photo: 1, hasBorder: false), long: 64)
        #expect(rgb(image).pixels.allSatisfy { $0.max() < 0.12 })
    }

    @Test func theBorderIsBarePaper() throws {
        let look = Look([Plate("Blue")], paper: "White", texture: .photo), sheet = Sheet(photo: 1)
        let (width, height, pixels) = rgb(try press.picture(press.split(press.load(Photo(solid(SIMD3(0, 0, 0)))), for: look), look, on: sheet, long: 400))
        let edges = pixels[5 * width..<6 * width] + pixels[(height - 6) * width..<(height - 5) * width]
        #expect(edges.allSatisfy { $0.min() > 0.9 })
        #expect(pixels[200 * width + 200].max() < 0.02)
    }
}
