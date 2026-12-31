import AppKit
import MisprintPress
import SwiftUI

/// The empty window: the name in two inks, printed with the real press, so the first thing you can do is misprint it.
struct CoverView: View {
    let studio: Studio, tour: Tour
    @State private var stencils: Press.Stencils?
    @State private var plate = Plate("", x: 0.022, y: 0.014)
    @State private var isMoving = false

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size, shape = size.width / max(size.height, 1)
            if let press = studio.press {
                ZStack {
                    if let stencils {
                        let look = Self.look(after: studio.look, plate), sheet = Sheet(photo: stencils.aspect, hasBorder: false)
                        PrintView(press: press, impression: Impression(stencils: stencils, look: look, sheet: sheet), label: "Misprint, printed in \(look.plates[0].ink) and \(look.plates[1].ink)") { touch($0) }
                            .overlay { if isMoving { RegisterMark(plate: look.plates[1], sheet: sheet) } }
                    }
                }
                .task(id: (shape * 50).rounded()) { stencils = try? press.stencils(Wordmark.layers(shape: shape)) }
            }
        }
        .ignoresSafeArea()
        // Every paper is light, so the glass on it is too, whatever the Mac's appearance.
        .overlay(alignment: .bottom) {
            Group { if tour.isNew { WelcomeBar(tour: tour) } else { OpenBar(studio: studio) } }.padding(.bottom, 28).environment(\.colorScheme, .light)
        }
    }

    /// The app wears the inks that are loaded, its own name included. It's always a print on light paper, even if the last thing was a plain photo on black.
    static func look(after last: Look, _ plate: Plate) -> Look {
        let inks = last.plates.map(\.ink), first = inks.first ?? "Blue", second = inks.dropFirst().first ?? (first == "Hot Pink" ? "Blue" : "Hot Pink")
        var plate = plate
        plate.ink = second
        return Look([Plate(first), plate], paper: Paper.named(last.paper).isDark ? "White" : last.paper, texture: last.texture == .photo ? .grain : last.texture, coarseness: 0.45, hasBorder: false)
    }

    private func touch(_ touch: Touch) -> Bool {
        switch touch {
        case .begin: isMoving = true
        case .drag(let x, let y): plate.move(x: x, y: y)
        case .end: isMoving = false
        case .doubleClick: (plate.x, plate.y) = (0, 0)
        case .zoom, .key: return false
        }
        return true
    }
}

private struct OpenBar: View {
    let studio: Studio

    var body: some View {
        CoverBar(title: "Open a Photo") { studio.isChoosingFile = true } others: {
            Button("From Photos…") { studio.isChoosingPhoto = true }.buttonStyle(.plain)
            Text("or drop one, or paste it").foregroundStyle(Color.primary.opacity(0.7))
        }
    }
}

/// The very first start.
private struct WelcomeBar: View {
    let tour: Tour

    var body: some View {
        CoverBar(title: "Show Me How") { Task { await tour.begin() } } others: {
            Text("Four quick steps on a sample picture").foregroundStyle(Color.primary.opacity(0.7))
            Button("Skip") { tour.finish() }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
        }
    }
}

private struct CoverBar<Others: View>: View {
    let title: String, action: () -> Void
    @ViewBuilder let others: Others

    var body: some View {
        HStack(spacing: 16) {
            Button(action: action) {
                Text(title).font(.poster(13)).fixedSize().foregroundStyle(.white).padding(.horizontal, 18).frame(height: 40).background(.black, in: .capsule)
            }
            .buttonStyle(BlockButtonStyle())
            .keyboardShortcut(.defaultAction)
            others
        }
        .padding(.leading, 8)
        .padding(.trailing, 22)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
    }
}

/// Draws the name as two stencils: one solid, one that runs out of ink towards the bottom.
enum Wordmark {
    static let lines = ["Mis", "print"]

    /// Large enough for the grain, and small enough to draw between two frames while the window is resized.
    static func layers(shape: Double, long: Int = 1100) -> [CGContext] {
        let width = shape >= 1 ? long : Int(Double(long) * shape), height = shape >= 1 ? Int(Double(long) / shape) : long
        return [false, true].map { fades in
            let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.linearGray)!, bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            let outline = outline(in: CGRect(x: 0, y: 0, width: width, height: height).insetBy(dx: Double(width) * 0.045, dy: Double(height) * 0.085))
            context.addPath(outline)
            context.clip()
            let box = outline.boundingBoxOfPath
            let shades = CGGradient(colorSpace: CGColorSpace(name: CGColorSpace.linearGray)!, colorComponents: fades ? [1, 1, 0.12, 1] : [1, 1, 1, 1], locations: [0, 1], count: 2)!
            context.drawLinearGradient(shades, start: CGPoint(x: box.minX, y: box.maxY), end: CGPoint(x: box.maxX, y: box.minY), options: [])
            return context
        }
    }

    /// Each line fills the width, so the letters are as large as they can be.
    private static func outline(in area: CGRect) -> CGPath {
        let font = NSFont.systemFont(ofSize: 200, weight: .black, width: .expanded), result = CGMutablePath(), gap = area.height * 0.035
        let paths = lines.map { path($0, font) }, scales = paths.map { area.width / $0.boundingBoxOfPath.width }
        // The tail of the p may run off the sheet, as on a poster. Paths start at 0, so what's below is the tail.
        let tail = paths.last!.boundingBoxOfPath.minY * scales.last!
        let height = zip(paths, scales).reduce(tail) { $0 + $1.0.boundingBoxOfPath.height * $1.1 } + gap * Double(lines.count - 1), fit = min(area.height / height, 1)
        var top = area.midY + height * fit / 2
        for (path, scale) in zip(paths, scales) {
            let box = path.boundingBoxOfPath, scale = scale * fit
            result.addPath(path, transform: CGAffineTransform(translationX: area.minX - box.minX * scale, y: top - box.maxY * scale).scaledBy(x: scale, y: scale))
            top -= box.height * scale + gap * fit
        }
        return result
    }

    private static func path(_ text: String, _ font: NSFont) -> CGPath {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .kern: -6])), result = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let count = CTRunGetGlyphCount(run), runFont = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            var glyphs = [CGGlyph](repeating: 0, count: count), places = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &places)
            for (glyph, place) in zip(glyphs, places) {
                if let outline = CTFontCreatePathForGlyph(runFont, glyph, nil) { result.addPath(outline, transform: CGAffineTransform(translationX: place.x, y: place.y)) }
            }
        }
        return result
    }
}
