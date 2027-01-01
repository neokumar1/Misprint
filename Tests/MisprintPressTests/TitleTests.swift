import CoreGraphics
import Foundation
import Metal
import simd
import Testing
@testable import MisprintPress

/// A subject that fills the middle third of a photo, from a place below the top to its bottom.
private func pillar(top: Double = 0.4, from left: Double = 0.35, to right: Double = 0.65) -> Subject {
    let side = 120
    return Subject(width: side, height: side, shares: (0..<side * side).map { index in
        let x = Double(index % side) / Double(side), y = Double(index / side) / Double(side)
        return x >= left && x < right && y >= top ? 255 : 0
    })
}

private let gray = solid(SIMD3(repeating: 0.6), 300)

@Suite struct Subjects {
    @Test("Only the subject is printed, in every style", arguments: Texture.allCases)
    func cutOut(_ texture: Texture) throws {
        let look = Look([Plate("Black")], paper: "White", texture: texture, hasBorder: false), mask = try press.load(pillar())
        let photo = try press.load(Photo(solid(SIMD3(repeating: 0.1), 300)))
        func part(isCutOut: Bool) throws -> (background: Float, subject: Float) {
            let print = averages(try press.picture(press.split(photo, for: look, mask: mask, isCutOut: isCutOut), look, on: Sheet(photo: 1, hasBorder: false), long: 600), grid: 10)
            return ((print[0].y + print[9].y + print[22].y) / 3, (print[64].y + print[75].y) / 2)
        }
        let whole = try part(isCutOut: false), cut = try part(isCutOut: true), paper = look.stock.light.y
        #expect(abs(cut.background - paper) < 0.05, "Bare paper, not \(cut.background)")
        #expect(whole.background < 0.5 && cut.subject < 0.5)
    }

    @Test func inksArePickedForTheSubjectOnly() throws {
        // A red subject on blue.
        let photo = try Photo(picture(120, 120) { x, y in x >= 42 && x < 78 && y >= 48 ? SIMD4(0.9, 0.15, 0.1, 1) : SIMD4(0.1, 0.2, 0.8, 1) })
        let all = photo.inks(count: 1, on: .named("Natural"))[0].light, cut = try pillar().cut(photo).inks(count: 1, on: .named("Natural"))[0].light
        #expect(all.z > all.x && cut.x > cut.z)
    }

    @Test func findsTheFruitOfTheDrawing() async throws {
        // Some of the Macs that test this have no hardware for it, and then there's nothing to check.
        guard let subject = try? await Subject(in: Photo.stillLife().small(Subject.longest)) else { return }
        #expect(subject.share(x: 0.4, y: 0.6) > 0.9 && subject.share(x: 0.05, y: 0.05) == 0)
        let nothing = try await Subject(in: Photo(gray))
        #expect(nothing == nil)
    }
}

@Suite struct Titles {
    private static let texts = ["I", "Scarlet", "Old Town Dome", "gypsy jög", "A title with quite a few more words than usual in it", "日本の夏", "🍊🍋", "مرحبا"]

    @Test("The title stays on the paper, in every size", arguments: Title.Place.allCases, texts)
    func fits(_ place: Title.Place, _ text: String) {
        let subject = pillar()
        for font in Typeface.allCases {
            let title = Title(text, place: place, font: font)
            for aspect in [0.3, 0.75, 1, 1.5, 3] {
                for format in Format.allCases {
                    for hasBorder in [false, true] {
                        for caption in [nil, Caption(Details(style: .centered), for: Self.shot), Caption(Details(style: .line), for: Self.shot)] {
                            let sheet = Sheet(photo: aspect, format: format, hasBorder: hasBorder, caption: caption, title: title), layout = title.layout(on: sheet, subject: subject), paper = CGRect(origin: .zero, size: sheet.paper)
                            #expect(paper.insetBy(dx: -1e-6, dy: -1e-6).contains(layout.place) && layout.place.width > 0 && layout.place.height > 0, "\(font) \(aspect) \(format)")
                            #expect(abs(max(sheet.paper.width, sheet.paper.height) - 1) < 1e-6 && paper.insetBy(dx: -1e-6, dy: -1e-6).contains(sheet.art) && sheet.art.height > 0.1)
                            let isApart = !layout.place.intersects(sheet.art.insetBy(dx: 1e-6, dy: 1e-6))
                            #expect(isApart == (place == .above))
                        }
                    }
                }
            }
        }
    }

    private static let shot: Shot = { var shot = Shot(); (shot.maker, shot.camera, shot.iso) = ("Apple", "iPhone 17 Pro", "ISO 250"); return shot }()

    @Test func aTitleWithoutWordsChangesNothing() throws {
        for place in Title.Place.allCases {
            #expect(Sheet(photo: 1.5, title: Title(" \n ", place: place)) == Sheet(photo: 1.5))
            #expect(try press.headline(Title("  ", place: place), Look([Plate("Black")]), flat([0.5]), on: Sheet(photo: 1), width: 400) == nil)
        }
        #expect(Title(String(repeating: "a", count: 500)).text.count == Title.longest)
    }

    @Test func aTitleIsAsWideAsThePhoto() {
        let title = Title("Scarlet"), sheet = Sheet(photo: 1, title: title), place = title.layout(on: sheet).place
        #expect(abs(place.minX - sheet.art.minX) < 1e-6 && abs(place.maxX - sheet.art.maxX) < 1e-6)
    }

    /// What's different in a print because of its title.
    private func letters(_ look: Look, _ title: Title, _ stencils: Press.Stencils, long: Int = 500) throws -> (box: CGRect, with: [SIMD3<Float>], without: [SIMD3<Float>], sheet: Sheet) {
        let sheet = Sheet(photo: stencils.aspect, title: title)
        let with = rgb(try press.picture(stencils, look, on: sheet, title: title, long: long)), without = rgb(try press.picture(stencils, look, on: sheet, long: long)).pixels
        var (left, top, right, bottom) = (Int.max, Int.max, 0, 0)
        for y in 0..<with.height { for x in 0..<with.width where simd_distance(with.pixels[y * with.width + x], without[y * with.width + x]) > 0.2 {
            (left, top, right, bottom) = (min(left, x), min(top, y), max(right, x), max(bottom, y))
        } }
        return (CGRect(x: Double(left), y: Double(top), width: Double(right - left + 1), height: Double(bottom - top + 1)), with.pixels, without, sheet)
    }

    @Test("It moves with its ink, and the others stay", arguments: [Texture.grain, .dots, .screenprint, .smooth])
    func moves(_ texture: Texture) throws {
        let stencils = try flat([0, 0]), title = Title("Scarlet", ink: "Scarlet")
        var look = Look([Plate("Blue"), Plate("Scarlet")], texture: texture)
        let still = try letters(look, title, stencils).box
        look.plates[0].move(x: 0.05, y: 0.05)
        let other = try letters(look, title, stencils).box
        #expect(other == still)
        look.plates[1].move(x: 0.04, y: 0.02)
        let moved = try letters(look, title, stencils).box
        #expect(abs(moved.minX - still.minX - 20) <= 1 && abs(moved.minY - still.minY - 10) <= 1)
    }

    @Test func theOtherInksLeaveRoomForIt() throws {
        // Solid black would swallow yellow letters, if it didn't stop at them.
        let look = Look([Plate("Yellow"), Plate("Black")], paper: "White", texture: .smooth), title = Title("IIIIII", place: .across, font: .helvetica, ink: "Yellow")
        let result = try letters(look, title, flat([0, 1])), yellow = result.with.count { $0.x > 0.8 && $0.y > 0.7 && $0.z < 0.5 }
        #expect(Double(yellow) > 0.25 * result.box.width * result.box.height)
    }

    @Test("It can be read on anything", arguments: Texture.allCases, [Title.Place.across, .behind])
    func readable(_ texture: Texture, _ place: Title.Place) throws {
        // Black, white, gray and colourful in turns, so no ink stands out from all of it.
        let busy = picture(240, 240) { x, y in [SIMD4(0, 0, 0, 1), SIMD4(1, 1, 1, 1), SIMD4(0.5, 0.5, 0.5, 1), SIMD4(0.9, 0.1, 0.2, 1), SIMD4(0.95, 0.85, 0.1, 1)][(x / 24 + y / 24 * 2) % 5] }
        for photo in try [Photo(busy), Photo(solid(.zero)), Photo(solid(.one)), Photo(solid(SIMD3(repeating: 0.5)))] {
            let look = Look([Plate("Navy"), Plate("Scarlet"), Plate("Yellow")], texture: texture), title = Title("HHHH", place: place)
            let stencils = try press.split(press.load(photo), for: look, mask: press.load(pillar(top: 0.9))), sheet = Sheet(photo: 1, title: title), width = 600
            let headline = try #require(try press.headline(title, look, stencils, on: sheet, width: width)), spot = headline.place
            let print = rgb(try press.picture(stencils, look, on: sheet, title: title, long: width))
            let (columns, rows) = (headline.texture.width, headline.texture.height), left = Int((spot.minX * Double(width)).rounded()), top = Int((spot.minY * Double(width)).rounded())
            var letters = [SIMD4<UInt8>](repeating: .zero, count: columns * rows)
            headline.texture.getBytes(&letters, bytesPerRow: columns * 4, from: MTLRegionMake2D(0, 0, columns, rows), mipmapLevel: 0)
            /// The average of a few pixels, as the eye sees it, because inks have a pattern.
            func seen(_ x: Int, _ y: Int) -> SIMD3<Float> {
                let pixels = (-2...2).map { print.pixels[(top + y + $0) * print.width + left + x] }
                return (pixels.reduce(Light.zero) { $0 + Light(Light.decoded($1.x), Light.decoded($1.y), Light.decoded($1.z)) } / 5).lab
            }
            // Every stem has a left edge. Just outside of it, it must look different than just inside.
            var edges = 0, clear = 0
            for y in stride(from: rows / 5, to: rows * 2 / 5, by: 2) {
                for x in 4..<columns - 4 where letters[y * columns + x - 1].x < 128 && letters[y * columns + x].x >= 128 {
                    edges += 1
                    if simd_distance(seen(x - 3, y), seen(x + 3, y)) > 0.15 { clear += 1 }
                }
            }
            #expect(edges > 50 && Double(clear) > 0.85 * Double(edges), "\(clear) of \(edges), \(headline.ink)")
        }
    }

    @Test func onlyTheSubjectHidesIt() throws {
        let look = Look([Plate("Black")], paper: "White", texture: .photo), mask = try press.load(pillar(top: 0.3))
        let stencils = try press.split(press.load(Photo(gray)), for: look, mask: mask), title = Title("HHHHHHHH", place: .behind, ink: "Black")
        let result = try letters(look, title, stencils, long: 800), layout = title.layout(on: result.sheet, subject: mask.subject), art = result.sheet.art
        #expect(layout.isBehind)
        var hidden = 0, seen = 0
        for y in Int(layout.place.minY * 800)..<Int(layout.place.maxY * 800) {
            for x in Int(layout.place.minX * 800)..<Int(layout.place.maxX * 800) {
                let isBlack = result.with[y * 800 + x].x < 0.3
                if mask.subject.share(x: (Double(x) / 800 - art.minX) / art.width, y: (Double(y) / 800 - art.minY) / art.height) == 1 { hidden += isBlack ? 1 : 0 } else { seen += isBlack ? 1 : 0 }
            }
        }
        // A few at the edge of the mask, which is less sharp than the print.
        #expect(hidden < 200 && seen > 5000, "\(hidden) and \(seen)")
    }

    @Test func aSubjectThatFillsThePictureSendsItAcross() throws {
        let title = Title("Scarlet", place: .behind), sheet = Sheet(photo: 1, title: title)
        #expect(!title.layout(on: sheet, subject: pillar(top: 0, from: 0, to: 1)).isBehind)
        #expect(!title.layout(on: sheet).isBehind)
        #expect(title.layout(on: sheet, subject: pillar()).isBehind)
    }

    @Test func theLettersAreOnlyDrawnAgainWhenTheyChange() throws {
        var look = Look([Plate("Blue"), Plate("Scarlet")]), title = Title("Scarlet", place: .across)
        let stencils = try flat([0.3, 0.3]), sheet = Sheet(photo: 1, title: title)
        let first = try #require(try press.headline(title, look, stencils, on: sheet, width: 400))
        look.plates[0].move(x: 0.1, y: 0)
        let second = try #require(try press.headline(title, look, stencils, on: sheet, width: 400, reusing: first))
        #expect(second.texture === first.texture && second.ink == first.ink)
        title.text = "Crimson"
        #expect(try press.headline(title, look, stencils, on: sheet, width: 400, reusing: second)?.texture !== first.texture)
    }

    @Test func staysClearOfACard() throws {
        let title = Title("Scarlet", place: .across), look = Look([Plate("Black")]), sheet = Sheet(photo: 1, title: title)
        let card = try #require(try press.label(Caption(Details(style: .card), for: Self.shot), look, on: sheet, width: 800))
        let headline = try #require(try press.headline(title, look, flat([0.5]), on: sheet, width: 800, label: card))
        #expect(!headline.place.intersects(card.place))
    }
}
