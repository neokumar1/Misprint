import CoreGraphics

extension Photo {
    /// A photo that isn't one: three pieces of fruit, drawn here. The tour prints it, and so does the README, because it belongs to nobody else.
    public static func stillLife() throws -> Photo {
        // Nobody took it, so the details are made up.
        var shot = Shot()
        (shot.camera, shot.iso, shot.focalLength, shot.aperture, shot.time) = ("Any Camera", "ISO 100", "50 mm", "f/2.8", "1/125 s")
        return try Photo(drawing(width: 1500, height: 1200), longest: longest, shot: shot)
    }
}

private func drawing(width: Int, height: Int) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: Double(width) / 1500, y: Double(height) / 1200)
    func color(_ hex: UInt32, _ alpha: Double = 1) -> CGColor { CGColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: alpha) }
    func shades(_ stops: [(Double, CGColor)]) -> CGGradient { CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map { CGFloat($0.0) })! }

    // The wall, a window's light on it, and the table.
    context.drawLinearGradient(shades([(0, color(0x2F6F86)), (1, color(0x9CC7CF))]), start: CGPoint(x: 0, y: 1200), end: CGPoint(x: 1500, y: 420), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.saveGState()
    context.move(to: CGPoint(x: 760, y: 1200)); context.addLine(to: CGPoint(x: 1130, y: 1200)); context.addLine(to: CGPoint(x: 1430, y: 430)); context.addLine(to: CGPoint(x: 1010, y: 430)); context.closePath()
    context.setFillColor(color(0xF7E9C4, 0.55)); context.fillPath()
    context.restoreGState()
    context.saveGState()
    context.clip(to: CGRect(x: 0, y: 0, width: 1500, height: 430))
    context.drawLinearGradient(shades([(0, color(0xF3B7A6)), (1, color(0xC9605A))]), start: CGPoint(x: 900, y: 430), end: CGPoint(x: 300, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()

    func shadow(_ x: Double, _ y: Double, _ width: Double) {
        context.saveGState()
        context.translateBy(x: x, y: y)
        context.scaleBy(x: 1, y: 0.22)
        context.drawRadialGradient(shades([(0, color(0x4A1426, 0.85)), (0.55, color(0x5A1A2C, 0.55)), (1, color(0x5A1A2C, 0))]), startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: width, options: [])
        context.restoreGState()
    }
    func fruit(_ box: CGRect, turned angle: Double = 0, _ light: UInt32, _ middle: UInt32, _ dark: UInt32) {
        context.saveGState()
        context.translateBy(x: box.midX, y: box.midY)
        context.rotate(by: angle)
        context.scaleBy(x: box.width / 2, y: box.height / 2)
        context.addEllipse(in: CGRect(x: -1, y: -1, width: 2, height: 2))
        context.clip()
        context.drawRadialGradient(shades([(0, color(light)), (0.45, color(middle)), (1, color(dark))]), startCenter: CGPoint(x: 0.35, y: 0.42), startRadius: 0, endCenter: CGPoint(x: 0.05, y: 0.05), endRadius: 1.25, options: [.drawsAfterEndLocation])
        context.drawRadialGradient(shades([(0, color(0xFFFFFF, 0.8)), (1, color(0xFFFFFF, 0))]), startCenter: CGPoint(x: 0.42, y: 0.5), startRadius: 0, endCenter: CGPoint(x: 0.42, y: 0.5), endRadius: 0.24, options: [])
        context.restoreGState()
    }
    func leaf(_ from: CGPoint, _ to: CGPoint, _ bend: Double) {
        let middle = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), side = CGPoint(x: -(to.y - from.y) * bend, y: (to.x - from.x) * bend)
        context.saveGState()
        context.move(to: from)
        context.addQuadCurve(to: to, control: CGPoint(x: middle.x + side.x, y: middle.y + side.y))
        context.addQuadCurve(to: from, control: CGPoint(x: middle.x - side.x * 0.7, y: middle.y - side.y * 0.7))
        context.clip()
        context.drawLinearGradient(shades([(0, color(0x1F5A38)), (1, color(0x8CC152))]), start: from, end: to, options: [.drawsAfterEndLocation])
        context.restoreGState()
    }
    shadow(560, 235, 470); shadow(1020, 205, 330); shadow(330, 160, 230)
    fruit(CGRect(x: 330, y: 220, width: 560, height: 540), 0xFFD28A, 0xF28A2E, 0x9E2F12)
    leaf(CGPoint(x: 620, y: 735), CGPoint(x: 900, y: 900), 0.32); leaf(CGPoint(x: 610, y: 735), CGPoint(x: 400, y: 880), 0.3)
    fruit(CGRect(x: 810, y: 170, width: 460, height: 340), turned: 0.35, 0xFFF6B0, 0xF7D63A, 0xB07A12)
    fruit(CGRect(x: 170, y: 120, width: 280, height: 270), 0xC58BD0, 0x7A2E78, 0x2B0E3A)
    return context.makeImage()!
}
