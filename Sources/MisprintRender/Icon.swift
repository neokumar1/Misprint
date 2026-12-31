import AppKit
import MisprintPress

/// The app's icon: an M in two inks that don't quite line up, printed by Misprint itself.
/// Drawn on Apple's 1024 grid, where the plate takes 824.
func icon(_ press: Press, pixels: Int) throws -> CGImage {
    let isSmall = pixels <= 64, side = 824
    func layer(fades: Bool) -> CGContext {
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.linearGray)!, bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "M", attributes: [.font: NSFont.systemFont(ofSize: 1000, weight: .black, width: .expanded)]))
        let run = (CTLineGetGlyphRuns(line) as! [CTRun])[0], font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
        var glyph = CGGlyph()
        CTRunGetGlyphs(run, CFRange(location: 0, length: 1), &glyph)
        let letter = CTFontCreatePathForGlyph(font, glyph, nil)!, box = letter.boundingBoxOfPath, scale = 590 / box.width
        // Taller than the font has it, so the letter fills the square plate.
        context.translateBy(x: 412, y: 412)
        context.scaleBy(x: scale, y: 520 / box.height)
        context.translateBy(x: -box.midX, y: -box.midY)
        context.addPath(letter)
        context.clip()
        let shades = CGGradient(colorSpace: context.colorSpace!, colorComponents: [1, 1, fades ? 0.3 : 1, 1], locations: [0, 1], count: 2)!
        context.drawLinearGradient(shades, start: CGPoint(x: box.minX, y: box.maxY), end: CGPoint(x: box.maxX, y: box.minY), options: [.drawsAfterEndLocation])
        return context
    }
    // In a small icon the grain would only be noise, and the two inks need more room to be seen.
    let shift = isSmall ? 0.034 : 0.026
    let look = Look([Plate("Blue", x: -shift, y: -shift * 0.8), Plate("Hot Pink", x: shift, y: shift * 0.8)], coarseness: 0.75, hasBorder: false)
    let print = try press.picture(press.stencils([layer(fades: false), layer(fades: !isSmall)]), look, on: Sheet(photo: 1, hasBorder: false), long: side)

    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    context.scaleBy(x: Double(pixels) / 1024, y: Double(pixels) / 1024)
    let frame = CGRect(x: 100, y: 100, width: 824, height: 824), plate = CGPath(roundedRect: frame, cornerWidth: 186, cornerHeight: 186, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10.0 * Double(pixels) / 1024), blur: 20 * Double(pixels) / 1024, color: CGColor(gray: 0, alpha: 0.3))
    context.addPath(plate)
    context.fillPath()
    context.restoreGState()
    context.addPath(plate)
    context.clip()
    context.draw(print, in: frame)
    return context.makeImage()!
}
