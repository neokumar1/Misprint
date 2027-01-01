import CoreGraphics
import Foundation
import ImageIO
import Metal
import simd
import Testing
import UniformTypeIdentifiers
@testable import MisprintPress

@Suite struct Inks {
    @Test("A colour of one ink needs only that ink", arguments: ["Hot Pink", "Blue", "Black"])
    func oneInk(_ name: String) {
        let inks = ["Black", "Blue", "Hot Pink"].map(Ink.named), separation = Separation(inks, on: .named("Natural"))
        let index = inks.firstIndex { $0.name == name }!
        let amounts = separation.amounts(for: inks[index].printed(on: separation.paper))
        #expect(amounts[index] > 0.95)
        for other in 0..<3 where other != index { #expect(amounts[other] < 0.05) }
    }

    @Test func paperNeedsNoInk() {
        for paper in Paper.all {
            let amounts = Separation(["Navy", "Coral", "Yellow", "Teal"].map(Ink.named), on: paper).amounts(for: paper.light)
            #expect(amounts.max() < 0.01)
        }
    }

    @Test func amountsLeadBackToTheColour() {
        let separation = Separation(["Blue", "Hot Pink", "Yellow"].map(Ink.named), on: .named("White"))
        for amounts in [Amounts(0.2, 0.7, 0.1, 0), Amounts(0.5, 0.5, 0.5, 0), Amounts(0, 0.9, 0.4, 0), Amounts(0.8, 0, 0.3, 0)] {
            #expect(simd_distance(separation.amounts(for: separation.color(amounts)), amounts) < 0.03)
        }
    }

    @Test func choosesInksThatFit() {
        let blueAndOrange = (0..<200).map { Light(hex: $0 % 2 == 0 ? 0x1D5FA8 : 0xF07030) }
        let inks = Separation.inks(for: blueAndOrange, on: .named("Natural"), count: 2)
        #expect(inks[0].light.z > inks[0].light.x && inks[1].light.x > inks[1].light.z)
        for count in Look.inkCount {
            let inks = Separation.inks(for: blueAndOrange, on: .named("Kraft"), count: count)
            #expect(Set(inks).count == count)
        }
    }
}

@Suite struct Printing {
    @Test func theGPUAgreesWithTheFormulas() throws {
        var random = SystemRandomNumberGenerator()
        let colors = (0..<256).map { _ in SIMD3<Float>.random(in: 0...1, using: &random) }
        let photo = try Photo(picture(16, 16) { SIMD4(colors[$1 * 16 + $0], 1) }), stored = rgb(photo.image).pixels
        for names in [["Black"], ["Navy", "Coral"], ["Blue", "Hot Pink", "Yellow"], ["Black", "Blue", "Hot Pink", "Yellow"]] {
            let look = Look(names.map { Plate($0) }), stencils = try press.split(press.load(photo), for: look), separation = Separation(look.inks, on: .named(look.paper))
            var bytes = [UInt8](repeating: 0, count: 16 * 16 * 4)
            stencils.texture.getBytes(&bytes, bytesPerRow: 64, from: MTLRegionMake2D(0, 0, 16, 16), mipmapLevel: 0)
            for index in 0..<256 {
                let expected = separation.amounts(for: Light(Light.decoded(stored[index].x), Light.decoded(stored[index].y), Light.decoded(stored[index].z)))
                for ink in names.indices { #expect(abs(Float(bytes[index * 4 + ink]) / 255 - expected[ink]) < 0.02) }
            }
        }
    }

    @Test func overlapsHaveTheRightColour() throws {
        let look = Look([Plate("Blue"), Plate("Hot Pink")], hasBorder: false)
        let image = try press.picture(flat([1, 1]), look, on: Sheet(photo: 1, hasBorder: false), long: 200)
        let expected = Separation(look.inks, on: .named(look.paper)).color(Amounts(1, 1, 0, 0))
        #expect(simd_distance(averages(image, grid: 1)[0], expected) < 0.02) // The paper's clouds make up to 1.3%.
    }

    @Test("Every texture covers as much paper as it should", arguments: [Texture.grain, .dots, .dither, .lines, .hatch, .smooth], [0.1, 0.3, 0.5, 0.75, 0.9])
    func coverage(_ texture: Texture, _ amount: Double) throws {
        let look = Look([Plate("Black")], paper: "White", texture: texture, hasBorder: false)
        let light = try averages(press.picture(flat([amount]), look, on: Sheet(photo: 1, hasBorder: false), long: 1600), grid: 1)[0]
        let paper = Paper.named("White").light, ink = Ink.named("Black").printed(on: paper)
        #expect(abs(Double((paper.y - light.y) / (paper.y - ink.y)) - amount) < 0.03)
    }

    @Test("Dragging an ink leaves the others alone", arguments: Texture.allCases.filter { $0 != .photo })
    func dragging(_ texture: Texture) throws {
        let photo = try press.load(Photo(picture(200, 200) { x, y in SIMD4(Float(x) / 200, Float(y) / 200, 0.5, 1) }))
        var look = Look([Plate("Navy"), Plate("Coral")], texture: texture)
        let stencils = try press.split(photo, for: look), sheet = Sheet(photo: 1)
        func only(_ plate: Int) throws -> CGImage {
            // Hides the other ink completely.
            let (width, height) = sheet.pixels(long: 800), layout = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Press.format, width: width, height: height, mipmapped: false)
            layout.usage = .renderTarget
            let target = MTLRenderPassDescriptor(), texture = press.device.makeTexture(descriptor: layout)!, commands = press.queue.makeCommandBuffer()!
            target.colorAttachments[0].texture = texture
            target.colorAttachments[0].storeAction = .store
            press.print(stencils, look, on: sheet, highlight: Highlight(plate: plate, fade: 1), into: target, commands)
            commands.commit()
            commands.waitUntilCompleted()
            var data = Data(count: width * height * 4)
            data.withUnsafeMutableBytes { texture.getBytes($0.baseAddress!, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0) }
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: CGDataProvider(data: data as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        }
        let (navy, coral) = try (rgb(only(0)).pixels, rgb(only(1)).pixels)
        look.plates[1].move(x: 0.05, y: 0.025) // 40 by 20 pixels
        #expect(try rgb(only(0)).pixels == navy)
        let moved = try rgb(only(1)).pixels
        #expect(moved != coral)
        // The coral ink is the same picture in its new place. Green shows it best, and the paper differs a little.
        var different = 0
        for y in 100..<700 { for x in 100..<700 where abs(moved[(y + 20) * 800 + x + 40].y - coral[y * 800 + x].y) > 0.12 { different += 1 } }
        #expect(different < 3600)
    }

    @Test("A print looks the same at every size", arguments: Texture.allCases.filter { $0 != .photo })
    func sizes(_ texture: Texture) throws {
        let photo = try press.load(Photo(picture(300, 200) { x, y in SIMD4(Float(x) / 300, 0.4, Float(y) / 200, 1) }))
        let look = Look([Plate("Blue", x: 0.01), Plate("Hot Pink"), Plate("Yellow")], texture: texture), stencils = try press.split(photo, for: look), sheet = Sheet(photo: 1.5)
        let grids = try [700, 1400, 2800].map { try averages(press.picture(stencils, look, on: sheet, long: $0), grid: 6) }
        for grid in grids.dropFirst() { for (a, b) in zip(grids[0], grid) { #expect(simd_distance(a, b) < 0.03) } }
        // At twice the size, every dot is in the same place.
        let small = try rgb(press.picture(stencils, look, on: sheet, long: 1400)), large = try rgb(press.picture(stencils, look, on: sheet, long: 2800))
        var off = 0
        for y in 0..<min(small.height, large.height / 2) {
            for x in 0..<small.width {
                let four = large.pixels[2 * y * large.width + 2 * x] + large.pixels[2 * y * large.width + 2 * x + 1] + large.pixels[(2 * y + 1) * large.width + 2 * x] + large.pixels[(2 * y + 1) * large.width + 2 * x + 1]
                if simd_distance(four / 4, small.pixels[y * small.width + x]) > 0.35 { off += 1 }
            }
        }
        #expect(off < small.pixels.count / 100)
    }

    @Test func seeThroughPartsStayPaper() throws {
        let photo = try Photo(picture(100, 100) { x, _ in x < 50 ? SIMD4(0, 0, 0, 1) : SIMD4(0, 0, 0, 0) }), look = Look([Plate("Black")], paper: "Kraft", hasBorder: false)
        let halves = try averages(press.picture(press.split(press.load(photo), for: look), look, on: Sheet(photo: 1, hasBorder: false), long: 400), grid: 4)
        #expect(simd_distance(halves[3], Paper.named("Kraft").light) < 0.02)
        #expect(halves[0].y < 0.05)
    }
}

@Suite struct Styles {
    /// A dark disc that gets lighter towards its edge, on white.
    private func disc(_ texture: Texture, coarseness: Double = 0.4) throws -> (width: Int, height: Int, pixels: [SIMD3<Float>]) {
        let photo = try press.load(Photo(picture(400, 400) { x, y in
            let far = Float(hypot(Double(x) - 199.5, Double(y) - 199.5)) / 150
            return SIMD4(SIMD3(repeating: far > 1 ? 1 : 0.2 + 0.5 * far * far), 1)
        }))
        let look = Look([Plate("Black")], paper: "White", texture: texture, coarseness: coarseness, hasBorder: false)
        return try rgb(press.picture(press.split(photo, for: look), look, on: Sheet(photo: 1, hasBorder: false), long: 800))
    }

    @Test func carvingFollowsTheShapes() throws {
        let print = try disc(.linocut)
        // Walking along a circle crosses fewer strokes than walking outwards.
        func changes(_ points: [(Double, Double)]) -> Int {
            let isInked = points.map { print.pixels[Int(400 + $0.1) * 800 + Int(400 + $0.0)].y < 0.5 }
            return zip(isInked, isInked.dropFirst()).count { $0 != $1 }
        }
        var along = 0, across = 0
        for turn in 0..<24 {
            let angle = Double(turn) / 24 * 2 * .pi
            // Both walks are 120 pixels long.
            along += changes((0..<120).map { let a = angle + Double($0) / 230; return (cos(a) * 230, sin(a) * 230) })
            across += changes((0..<120).map { let r = 160 + Double($0); return (cos(angle) * r, sin(angle) * r) })
        }
        #expect(Double(across) > Double(along) * 1.4)
    }

    @Test("A light photo has no frame around it", arguments: [Texture.screenprint, .photocopy, .linocut])
    func noFrame(_ texture: Texture) throws {
        let look = Look([Plate("Black")], paper: "White", texture: texture), sheet = Sheet(photo: 1, hasBorder: true)
        // It depends on whether the edge falls between two pixels that are worked out together.
        for long in stride(from: 780, through: 860, by: 10) {
            let print = try rgb(press.picture(flat([0.07]), look, on: sheet, long: long)), edge = Int((sheet.art.minX / sheet.paper.width * Double(long)).rounded())
            func darkest(_ columns: some Sequence<Int>) -> Int { columns.map { x in (200..<600).count { print.pixels[$0 * print.width + x].y < 0.95 } }.max()! }
            #expect(darkest(edge - 2...edge + 2) <= darkest(edge + 10..<400) + 20, "\(long)")
        }
    }

    @Test func aDarkPhotoKeepsItsDetailsOnAPhotocopy() throws {
        // A bright sky over dark bricks.
        let photo = try press.load(Photo(picture(400, 400) { _, y in SIMD4(SIMD3(repeating: y < 100 ? 0.95 : y / 50 % 2 == 0 ? 0.16 : 0.3), 1) }))
        let look = Look([Plate("Black")], paper: "White", texture: .photocopy, coarseness: 0.3, hasBorder: false)
        let rows = try averages(press.picture(press.split(photo, for: look), look, on: Sheet(photo: 1, hasBorder: false), long: 800), grid: 8).map(\.y)
        let even = rows[4 * 8..<5 * 8].reduce(0, +) / 8, odd = rows[5 * 8..<6 * 8].reduce(0, +) / 8
        #expect(odd - even > 0.3, "\(even) and \(odd)")
    }

    @Test func flatLayersAreFlat() throws {
        // Full ink or bare paper, and next to nothing between them but the edges.
        let between = try disc(.screenprint).pixels.count { $0.y > 0.3 && $0.y < 0.85 }
        #expect(between < 800 * 800 / 100)
    }

    @Test("A flat layer covers as much as the ink would", arguments: [0.25, 0.5, 0.75])
    func cuts(_ share: Double) throws {
        let steps = try press.load(Photo(picture(256, 256) { x, _ in SIMD4(SIMD3(repeating: Double(x) / 256 < share ? 0.1 : 0.95), 1) }))
        let look = Look([Plate("Black")], paper: "White", texture: .screenprint, hasBorder: false), stencils = try press.split(steps, for: look)
        #expect(stencils.cuts[0] >= 0.1 && stencils.cuts[0] <= 0.9)
        let print = try rgb(press.picture(stencils, look, on: Sheet(photo: 1, hasBorder: false), long: 400))
        #expect(abs(Double(print.pixels.count { $0.y < 0.5 }) / 160_000 - share) < 0.03)
    }

    @Test("Shapes can be recognized", arguments: Texture.allCases.filter { $0 != .photo }, [0.0, 1])
    func recognizable(_ texture: Texture, _ coarseness: Double) throws {
        let print = try disc(texture, coarseness: coarseness)
        func light(_ x: Range<Int>, _ y: Range<Int>) -> Float { y.reduce(0) { sum, row in x.reduce(sum) { $0 + print.pixels[row * 800 + $1].y } } / Float(x.count * y.count) }
        #expect(light(340..<460, 340..<460) + 0.25 < light(0..<80, 0..<80))
    }

    @Test("Strokes cover as much as they should", arguments: [0.1, 0.3, 0.5, 0.7, 0.9])
    func strokes(_ amount: Double) throws {
        // Without an exposure of their own, which an even picture would get.
        let even = try flat([amount]), stencils = Press.Stencils(texture: even.texture, cuts: SIMD4(repeating: 0.5), aspect: 1)
        let look = Look([Plate("Black")], paper: "White", texture: .linocut, coarseness: 0.3, hasBorder: false)
        let light = try averages(press.picture(stencils, look, on: Sheet(photo: 1, hasBorder: false), long: 1600), grid: 1)[0]
        let paper = Paper.named("White").light, ink = Ink.named("Black").printed(on: paper), share = Double((paper.y - light.y) / (paper.y - ink.y))
        #expect(abs(share - amount) < 0.04, "\(share)")
    }

    @Test func strokesAreCutAgainOnlyWhenTheyChange() throws {
        var look = Look([Plate("Black")], texture: .linocut, coarseness: 0.4)
        let stencils = try flat([0.5]), sheet = Sheet(photo: 1)
        var all: [Press.Block.Map] = [] // Kept, or a new one could get the address of an old one.
        func strokes(_ sheet: Sheet) throws -> ObjectIdentifier {
            _ = try press.picture(stencils, look, on: sheet, long: 100)
            all.append(try #require(stencils.block.maps.withLock { $0.strokes }))
            return ObjectIdentifier(all.last!.texture)
        }
        let first = try strokes(sheet)
        look.plates[0].x = 0.1
        #expect(try strokes(sheet) == first)
        #expect(try strokes(Sheet(photo: 1, crop: Crop(zoom: 2))) != first)
        look.coarseness = 0.9
        #expect(try strokes(sheet) != first)
    }

    @Test func everyStyleHasItsOwnProgram() { #expect(Set(Texture.allCases.map(\.program)).count == Texture.allCases.count) }

    /// Looks are saved by name, so these must never change.
    @Test func savedNamesStay() {
        for name in ["grain", "dots", "dither", "photo", "lines", "hatch", "linocut", "screenprint", "photocopy", "smooth"] { #expect(Texture(rawValue: name) != nil) }
    }
}

@Suite struct Loops {
    @Test func closesWithoutAJump() {
        #expect(Loop.frame(Loop.frameCount) == Loop.frame(0) && Loop.frame(-1) == Loop.frame(Loop.frameCount - 1))
        for ink in 0..<4 {
            let steps = (0..<Loop.frameCount).map { simd_distance(Loop.frame($0).wobbles[ink], Loop.frame($0 + 1).wobbles[ink]) }
            #expect(steps.max()! - steps.min()! < 1e-5 && steps.min()! > 0.0005)
        }
    }

    @Test("Every frame is different", arguments: Texture.allCases.filter { $0 != .photo })
    func everyFrameIsDifferent(_ texture: Texture) throws {
        let look = Look([Plate("Blue"), Plate("Hot Pink")], texture: texture), stencils = try press.split(press.load(Photo(picture(100, 100) { x, y in SIMD4(Float(x) / 100, Float((x / 10 + y / 10) % 2), 0.5, 1) })), for: look)
        let frames = try (0..<Loop.frameCount).map { try rgb(press.picture(stencils, look, on: Sheet(photo: 1), long: 200, frame: Loop.frame($0))).pixels }
        for a in frames.indices { for b in frames.indices.dropFirst(a + 1) { #expect(frames[a] != frames[b]) } }
    }
}

@Suite struct Sheets {
    @Test func alwaysFits() {
        for aspect in [0.01, 0.4, 0.75, 1, 1.5, 3, 80] {
            for format in Format.allCases {
                for crop in [Crop(), Crop(x: 0, y: 1, zoom: 3), Crop(x: -9, y: 9, zoom: 99), Crop(zoom: 0)] {
                    for hasBorder in [true, false] {
                        let sheet = Sheet(photo: aspect, format: format, crop: crop, hasBorder: hasBorder)
                        #expect(abs(max(sheet.paper.width, sheet.paper.height) - 1) < 1e-9)
                        #expect(CGRect(origin: .zero, size: sheet.paper).insetBy(dx: -1e-9, dy: -1e-9).contains(sheet.art))
                        #expect(CGRect(x: 0, y: 0, width: 1, height: 1).insetBy(dx: -1e-9, dy: -1e-9).contains(sheet.photo))
                        // Nothing is stretched.
                        #expect(abs(sheet.photo.width * aspect / sheet.photo.height / (sheet.art.width / sheet.art.height) - 1) < 1e-6)
                        let (width, height) = sheet.pixels(long: 1081)
                        #expect(width % 2 == 0 && height % 2 == 0 && width > 0 && height > 0)
                    }
                }
            }
        }
        #expect(Sheet(photo: 1.5, format: .story).pixels(long: 1920) == (1080, 1920))
        #expect(Sheet(photo: 1.5, format: .portrait).pixels(long: 1350) == (1080, 1350))
    }

    @Test func looksSurviveSaving() throws {
        let look = Look([Plate("Hot Pink", x: 0.1, y: -0.2), Plate("Teal")], paper: "Kraft", texture: .dots, coarseness: 0.7, hasBorder: false, picksInks: true)
        #expect(try JSONDecoder().decode(Look.self, from: JSONEncoder().encode(look)) == look)
    }

    @Test func inksStayInReach() {
        var plate = Plate("Blue")
        plate.move(x: 5, y: -5)
        #expect(plate.x == Plate.reach && plate.y == -Plate.reach)
    }
}

@Suite struct Photos {
    let half = picture(60, 40) { x, _ in x < 30 ? SIMD4(1, 0, 0, 1) : SIMD4(0, 0, 1, 1) }

    @Test func turnsSidewaysPhotosUpright() throws {
        let photo = try Photo(encode(half, .jpeg, [kCGImagePropertyOrientation: 6]))
        #expect(photo.image.width == 40 && photo.image.height == 60)
        let corners = averages(photo.image, grid: 4)
        #expect(corners[0].x > 0.8 && corners[12].z > 0.8) // The left side is now the top.
    }

    @Test("Opens what people have", arguments: [UTType.heic, .png, .jpeg, .tiff, .gif, .bmp])
    func formats(_ type: UTType) throws {
        let photo = try Photo(encode(half, type))
        #expect(photo.image.width == 60 && averages(photo.image, grid: 4)[0].x > 0.8)
    }

    @Test func opensGrayAndPrintColours() throws {
        for space in [CGColorSpace.linearGray, CGColorSpace.genericCMYK] {
            let context = CGContext(data: nil, width: 50, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: space)!, bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            context.setFillColor(CGColor(gray: 0.5, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 50, height: 30))
            let photo = try Photo(encode(context.makeImage()!, .tiff)), look = Look([Plate("Black")])
            #expect(photo.image.bitsPerPixel == 32)
            _ = try press.picture(press.split(press.load(photo), for: look), look, on: Sheet(photo: photo.aspect), long: 100)
        }
    }

    @Test func handlesTheSmallestAndTheLongest() throws {
        for (width, height) in [(1, 1), (2, 900), (5000, 3)] {
            let photo = try Photo(encode(solid(SIMD3(0.8, 0.2, 0.3), 1), .png)), long = try Photo(picture(width, height) { _, _ in SIMD4(0.2, 0.5, 0.3, 1) })
            #expect(max(long.image.width, long.image.height) <= Photo.longest && photo.image.width == 1)
            let look = Look(long.inks(count: 3, on: .named("Natural")).map { Plate($0.name) })
            _ = try press.picture(press.split(press.load(long), for: look), look, on: Sheet(photo: long.aspect, format: .square), long: 100)
        }
    }

    @Test func followsLinks() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString), file = folder.appending(path: "a.png"), link = folder.appending(path: "b.png")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try encode(half, .png).write(to: file)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(try Photo(link).image.width == 60)
    }

    @Test func aPictureWithNothingInItStillGetsInks() throws {
        #expect(try Photo(picture(20, 20) { _, _ in .zero }).inks(count: 3, on: .named("White")).count == 3)
    }

    @Test func saysWhenAFileIsBroken() throws {
        let whole = encode(picture(400, 400) { x, y in SIMD4(Float(x % 7) / 7, Float(y % 5) / 5, 0.3, 1) }, .png)
        #expect(try Photo(whole.prefix(whole.count / 3)).image.width == 400) // The top of it is still a picture.
        #expect(throws: Photo.Problem.self) { try Photo(whole.prefix(20)) }
        #expect(throws: Photo.Problem.self) { try Photo(Data("Not a picture".utf8)) }
        #expect(throws: Photo.Problem.self) { try Photo(Data()) }
        #expect(throws: Photo.Problem.self) { try Photo(URL(filePath: "/nowhere.png")) }
    }
}

@Suite struct Names {
    /// Looks and settings are saved by name, so a name that's gone or there twice would change someone's print.
    @Test func areThereOnce() {
        let inks = Ink.all.map(\.name), papers = (Paper.all + Paper.dark).map(\.name), looks = NamedLook.included.map(\.name)
        #expect(Set(inks).count == inks.count && Set(papers).count == papers.count && Set(looks).count == looks.count)
        for look in NamedLook.included.map(\.look) {
            #expect(look.plates.allSatisfy { inks.contains($0.ink) } && papers.contains(look.paper) && Look.inkCount.contains(look.plates.count) && !look.picksInks)
            #expect(!Paper.named(look.paper).isDark || look.texture == .photo)
        }
    }
}
