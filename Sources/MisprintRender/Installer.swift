import AppKit
import MisprintPress

/// What Misprint and the Applications folder lie on in the installer's window: a sheet full of blue ink. The arrow
/// is left out of the blue and printed in pink, a little out of place, so paper shows on one side of it.
///
/// Finder writes the names below the two icons in black or in white, depending on the Mac. This blue is right
/// between them, so both can be read (about 4.5:1). scripts/dmg-layout.swift has the places of the icons.
func installer(_ press: Press, scale: Int = 2) throws -> CGImage {
    let size = CGSize(width: 640, height: 400), long = Int(size.width) * scale
    func layer(paper: Double, _ draw: (CGContext) -> Void) -> CGContext {
        let context = CGContext(data: nil, width: long, height: Int(size.height) * scale, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.linearGray)!, bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(gray: paper, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.scaleBy(x: Double(scale), y: Double(scale))
        draw(context)
        return context
    }
    func arrow(_ context: CGContext, gray: Double) {
        let middle = CGPoint(x: size.width / 2, y: size.height - 160)
        context.setLineWidth(17)
        context.setLineJoin(.miter)
        context.setStrokeColor(gray: gray, alpha: 1)
        context.move(to: CGPoint(x: middle.x - 52, y: middle.y)); context.addLine(to: CGPoint(x: middle.x + 38, y: middle.y))
        context.move(to: CGPoint(x: middle.x + 8, y: middle.y + 38)); context.addLine(to: CGPoint(x: middle.x + 46, y: middle.y)); context.addLine(to: CGPoint(x: middle.x + 8, y: middle.y - 38))
        context.strokePath()
    }
    let look = Look([Plate("Blue"), Plate("Hot Pink", x: 0.0095, y: 0.0085)], paper: "White", coarseness: 0.35, hasBorder: false)
    let print = try press.picture(press.stencils([layer(paper: 1) { arrow($0, gray: 0) }, layer(paper: 0) { arrow($0, gray: 1) }]), look, on: Sheet(photo: size.width / size.height, hasBorder: false), long: long)

    // The words are too small to be printed in grain. Below them is room for the bars some people have in every Finder window.
    let context = CGContext(data: nil, width: print.width, height: print.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.draw(print, in: CGRect(x: 0, y: 0, width: print.width, height: print.height))
    context.scaleBy(x: Double(scale), y: Double(scale))
    let text = NSAttributedString(string: "Blocked the first time?  System Settings  ›  Privacy & Security  ›  Open Anyway", attributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold), .foregroundColor: NSColor.white])
    let line = CTLineCreateWithAttributedString(text)
    context.textPosition = CGPoint(x: (size.width - CTLineGetTypographicBounds(line, nil, nil, nil)) / 2, y: 90)
    CTLineDraw(line, context)
    return context.makeImage()!
}
