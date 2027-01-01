import Foundation
import simd

/// What the GPU needs to know about one print. The layout has to match the structs in Shaders.swift.
struct Job {
    struct Plate {
        var ink = SIMD4<Float>.zero
        var offset = SIMD2<Float>.zero, shift = SIMD2<Float>.zero
        var angle: Float = 0, strength: Float = 1
        /// Above this amount, a flat layer prints.
        var cut: Float = 0.5, unused: Float = 0
    }

    var paper = SIMD4<Float>.zero
    var artOrigin = SIMD2<Float>.zero, artSize = SIMD2<Float>.one, photoOrigin = SIMD2<Float>.zero, photoSize = SIMD2<Float>.one
    var clouds: Float = 0, dotSize: Float = 0.01, pixel: Float = 0.001, seed: Float = 0
    var count: UInt32 = 0
    /// 0 for no title, 1 to 4 for the plate it belongs to, 5 for a colour of its own.
    var title: UInt32 = 0
    /// The same for its outline.
    var outline: UInt32 = 0
    var hasBorder: UInt32 = 0
    /// 0 for no words, 1 for a line, 2 for a card.
    var words: UInt32 = 0
    /// Left, top, width and height of the words, and their two colours. The first one also carries the corners of the card.
    var place = SIMD4<Float>.zero, first = SIMD4<Float>.zero, second = SIMD4<Float>.zero
    /// The same for the title, and its colour. The last number says whether it's behind the subject.
    var titlePlace = SIMD4<Float>.zero, titleColor = SIMD4<Float>.zero, outlineColor = SIMD4<Float>.zero
    var plates = (Plate(), Plate(), Plate(), Plate())

    /// Screens at these angles don't fall into stripes with each other.
    private static let angles: [Float] = [45, 75, 15, 0].map { $0 * .pi / 180 }
    /// Each ink starts its pattern somewhere else, so inks mix instead of always landing on each other.
    private static let starts: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(3, 5), SIMD2(6, 2), SIMD2(1, 7)]

    init(_ look: Look, on sheet: Sheet, pixel: Double, frame: Loop.Frame = .still, highlight: Highlight? = nil, label: Lettering? = nil, headline: Headline? = nil, cuts: SIMD4<Float> = SIMD4(repeating: 0.5)) {
        func pair(_ point: CGPoint) -> SIMD2<Float> { SIMD2(Float(point.x), Float(point.y)) }
        func pair(_ size: CGSize) -> SIMD2<Float> { SIMD2(Float(size.width), Float(size.height)) }
        let stock = look.stock
        paper = SIMD4(stock.light, stock.grain)
        (artOrigin, artSize) = (pair(sheet.art.origin), pair(sheet.art.size))
        (photoOrigin, photoSize) = (pair(sheet.photo.origin), pair(sheet.photo.size))
        clouds = stock.clouds
        dotSize = Float(look.dotSize)
        self.pixel = Float(pixel)
        seed = frame.seed
        count = UInt32(min(look.plates.count, Look.inkCount.upperBound))
        hasBorder = sheet.art == CGRect(origin: .zero, size: sheet.paper) ? 0 : 1
        if let label {
            words = label.request.caption.style == .card ? 2 : 1
            place = SIMD4(lowHalf: pair(label.place.origin), highHalf: pair(label.place.size))
            (first, second) = (SIMD4(label.first, Float(label.corner)), SIMD4(label.second, 0))
        }

        if let headline {
            func put(_ ink: Title.Ink) -> (UInt32, Light) {
                switch ink {
                case .plate(let index): (UInt32(index) + 1, .zero)
                case .color(let own): (5, own)
                }
            }
            let (ink, color) = put(headline.ink), (around, aroundColor) = put(headline.outline ?? headline.ink)
            (title, outline, outlineColor) = (ink, around, SIMD4(aroundColor, 0))
            titlePlace = SIMD4(lowHalf: pair(headline.place.origin), highHalf: pair(headline.place.size))
            titleColor = SIMD4(color, headline.isBehind ? 1 : 0)
        }

        let plates = look.plates.prefix(Look.inkCount.upperBound).enumerated().map { index, plate in
            let ink = Ink.named(plate.ink), wobble = frame.wobbles[index]
            return Plate(ink: SIMD4(ink.light, ink.hiding), offset: SIMD2(Float(plate.x), Float(plate.y)) + wobble,
                         shift: look.texture.isFixed ? .zero : Self.starts[index] * (look.texture == .dither ? 1 : 7.3) + frame.shifts[index],
                         angle: Self.angles[index], strength: highlight.map { $0.plate == index ? 1 : Float(1 - $0.fade) } ?? 1, cut: cuts[index])
        }
        func plate(_ index: Int) -> Plate { index < plates.count ? plates[index] : Plate() }
        self.plates = (plate(0), plate(1), plate(2), plate(3))
    }
}

/// Fades every ink but one, to show which is which.
public struct Highlight: Equatable, Sendable {
    public var plate: Int, fade: Double

    public init(plate: Int, fade: Double) { (self.plate, self.fade) = (plate, fade) }
}
