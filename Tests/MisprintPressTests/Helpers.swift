import CoreGraphics
import Foundation
import ImageIO
import simd
import UniformTypeIdentifiers
@testable import MisprintPress

let press = try! Press()

func rgb(_ image: CGImage) -> (width: Int, height: Int, pixels: [SIMD3<Float>]) {
    let context = Photo.draw(image, width: image.width, height: image.height)!, bytes = context.data!.assumingMemoryBound(to: UInt8.self)
    return (image.width, image.height, (0..<image.width * image.height).map { SIMD3(Float(bytes[$0 * 4]), Float(bytes[$0 * 4 + 1]), Float(bytes[$0 * 4 + 2])) / 255 })
}

/// The average light of each square of a grid laid over a picture.
func averages(_ image: CGImage, grid: Int) -> [Light] {
    let (width, height, pixels) = rgb(image)
    var sums = Array(repeating: Light.zero, count: grid * grid), counts = Array(repeating: Float(0), count: grid * grid)
    for y in 0..<height {
        for x in 0..<width {
            let square = y * grid / height * grid + x * grid / width, pixel = pixels[y * width + x]
            sums[square] += Light(Light.decoded(pixel.x), Light.decoded(pixel.y), Light.decoded(pixel.z))
            counts[square] += 1
        }
    }
    return zip(sums, counts).map { $0 / $1 }
}

/// A picture made pixel by pixel. Alpha isn't premultiplied.
func picture(_ width: Int, _ height: Int, _ color: (Int, Int) -> SIMD4<Float>) -> CGImage {
    var bytes = [UInt8]()
    for y in 0..<height { for x in 0..<width { let c = color(x, y); bytes += [c.x * c.w, c.y * c.w, c.z * c.w, c.w].map { UInt8(($0 * 255).rounded()) } } }
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
}

func solid(_ color: SIMD3<Float>, _ size: Int = 64) -> CGImage { picture(size, size) { _, _ in SIMD4(color, 1) } }

/// Stencils with the same amount everywhere.
func flat(_ amounts: [Double], side: Int = 64) throws -> Press.Stencils {
    try press.stencils(amounts.map { amount in
        let layer = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side, space: CGColorSpace(name: CGColorSpace.linearGray)!, bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        layer.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.linearGray)!, components: [amount, 1])!)
        layer.fill(CGRect(x: 0, y: 0, width: side, height: side))
        return layer
    })
}

func encode(_ image: CGImage, _ type: UTType, _ properties: [CFString: Any] = [:]) -> Data {
    let data = NSMutableData(), file = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(file, image, properties as CFDictionary)
    precondition(CGImageDestinationFinalize(file))
    return data as Data
}
