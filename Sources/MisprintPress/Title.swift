import AppKit
import Metal
import simd

/// Big words on a print. They belong to one of the inks, so they move with it, and the other inks leave room for them.
public struct Title: Codable, Hashable, Sendable {
    public enum Place: String, Codable, CaseIterable, Sendable {
        case above, across, behind

        public var title: String { rawValue.capitalized }
    }

    /// Letters that are left out of every ink, so the paper shows.
    public static let paper = "Paper"
    /// More words would be too small for a title.
    public static let longest = 60

    public var text = "" { didSet { if text.count > Self.longest { text = String(text.prefix(Self.longest)) } } }
    public var place = Place.above, font = Typeface.helvetica
    /// The name of an ink, or nothing for the one that's easiest to read.
    public var ink: String?

    public init(_ text: String = "", place: Place = .above, font: Typeface = .helvetica, ink: String? = nil) { (self.text, self.place, self.font, self.ink) = (String(text.prefix(Self.longest)), place, font, ink) }

    /// The words belong to one photo. How they look stays.
    public var forNextPhoto: Title { Title(place: place, font: font) }

    public var words: [String] { text.split(whereSeparator: \.isWhitespace).map(String.init) }

    /// Room around the words where there's no photo or border to line up with, measured against the width of the paper or the photo.
    static let side = 0.035

    // MARK: Setting

    /// One or two lines, as wide as they can be. The width they have is 1.
    struct Block {
        /// The letters are set this large and then drawn smaller.
        static let size = 1000.0

        var rows: [Caption.Layout.Row] = [], size = CGSize.zero
        /// From the points the lines are set in to that width.
        var scale = 0.0
    }

    /// Lines up what can be seen of the letters, not the empty space around them.
    func block(tallest: Double, isCentered: Bool = false, isOneLine: Bool = false) -> Block {
        let words = words, size = Block.size
        guard !words.isEmpty else { return Block() }
        // Large letters stand closer together.
        let style: [NSAttributedString.Key: Any] = [.font: font.font(size, isStrong: true), .kern: -0.018 * size, .init(kCTForegroundColorAttributeName as String): CGColor(colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB)!, components: [1, 1, 0, 1])!]
        func line(_ words: ArraySlice<String>) -> (line: CTLine, seen: CGRect) {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: words.joined(separator: " "), attributes: style))
            let letters = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds), all = CTLineGetBoundsWithOptions(line, [])
            // Emoji have no outlines.
            return (line, letters.isNull || letters.width < all.width * 0.6 ? all : letters)
        }
        var best = Block(), scale = 0.0
        for count in (isOneLine ? words.count : 1)...words.count {
            let lines = [line(words[..<count])] + (count < words.count ? [line(words[count...])] : [])
            let widest = lines.map(\.seen.width).max()!, step = lines.count < 2 ? 0 : -lines[0].seen.minY + lines[1].seen.maxY + 0.13 * size
            let height = lines[0].seen.maxY + step - lines.last!.seen.minY, fit = min(1 / widest, tallest / height)
            // One line is calmer, so two have to be a good deal larger.
            guard fit * (lines.count < 2 ? 1.25 : 1) > scale else { continue }
            scale = fit * (lines.count < 2 ? 1.25 : 1)
            best = Block(rows: lines.enumerated().map { index, line in
                Caption.Layout.Row(line: line.line, x: (isCentered ? (widest - line.seen.width) / 2 : 0) - line.seen.minX, baseline: lines[0].seen.maxY + Double(index) * step)
            }, size: CGSize(width: widest * fit, height: height * fit), scale: fit)
        }
        return best
    }

    /// How tall the words may get above a photo of this shape.
    static func tallest(aboveShape shape: Double) -> Double { min(0.45, 0.35 / shape) }

    /// The words and where they go on a sheet. The long side of the paper is 1.
    struct Layout { var block: Block, place: CGRect, isBehind = false }

    /// Without a subject or without room behind it, the words go across.
    func layout(on sheet: Sheet, subject: Subject? = nil, avoiding card: CGRect? = nil) -> Layout {
        let art = sheet.art
        func size(_ block: Block, _ room: Double) -> CGSize { CGSize(width: block.size.width * room, height: block.size.height * room) }
        if place == .above {
            let titled = sheet.titled, block = block(tallest: titled.height / titled.width + 1e-9, isCentered: sheet.isCentered), size = size(block, titled.width)
            return Layout(block: block, place: CGRect(x: sheet.isCentered ? titled.midX - size.width / 2 : titled.minX, y: titled.maxY - size.height, width: size.width, height: size.height))
        }
        let margin = Self.side * art.width, room = art.width - 2 * margin, tallest = min(0.6, 0.4 * art.height / room)
        if place == .behind, let subject {
            for isOneLine in [false, true] {
                let block = block(tallest: tallest, isCentered: true, isOneLine: isOneLine), size = size(block, room)
                if let y = top(behind: subject, on: sheet, size, line: size.height / Double(max(block.rows.count, 1)), margin) {
                    return Layout(block: block, place: CGRect(x: art.midX - size.width / 2, y: y, width: size.width, height: size.height), isBehind: true)
                }
            }
        }
        let block = block(tallest: tallest), size = size(block, room), bottom = card.map { min($0.minY, art.maxY) } ?? art.maxY
        return Layout(block: block, place: CGRect(x: art.minX + margin, y: max(bottom - margin - size.height, art.minY + margin), width: size.width, height: size.height))
    }

    /// The head of whoever it is reaches into the last line, as on the cover of a magazine, and leaves enough of it to read. Nothing, if there's no room for that.
    private func top(behind subject: Subject, on sheet: Sheet, _ size: CGSize, line: Double, _ margin: Double) -> Double? {
        let art = sheet.art, photo = sheet.photo, steps = 80
        func across(_ x: Double) -> Double { photo.minX + (x - art.minX) / art.width * photo.width }
        let widths = subject.widths(from: across(art.midX - size.width / 2), to: across(art.midX + size.width / 2))
        func row(_ y: Double) -> Int { min(max(Int((photo.minY + (y - art.minY) / art.height * photo.height) * Double(widths.count)), 0), widths.count - 1) }
        func hidden(_ y: Double) -> Double {
            let rows = widths[row(y + size.height - line)...row(y + size.height)]
            return rows.reduce(0, +) / Double(rows.count)
        }
        let highest = art.minY + margin, room = max(art.height - 2 * margin - size.height, 0), places = (0...steps).map { highest + room * Double($0) / Double(steps) }
        return places.prefix { hidden($0) < 0.2 }.last ?? (hidden(highest) < 0.5 ? highest : nil)
    }

    /// Whether the words can stand behind the subject on this sheet.
    public func fits(behind mask: Press.Mask, on sheet: Sheet) -> Bool { words.isEmpty || Title(text, place: .behind, font: font).layout(on: sheet, subject: mask.subject).isBehind }

    // MARK: Colour

    /// What the letters are made of: one of the plates, or a colour of their own.
    enum Ink: Equatable { case plate(Int), color(Light) }

    /// The ink that was chosen, or the one that stands out most from what's behind the letters. Where that isn't enough, they get an outline.
    func ink(_ look: Look, on behind: [Light]) -> (ink: Ink, outline: Ink?) {
        let paper = look.stock.light, isPlain = look.texture == .photo
        func named(_ name: String) -> Ink? {
            if name == Self.paper { return .color(paper) }
            return isPlain ? .color(MisprintPress.Ink.named(name).light) : look.plates.firstIndex { $0.ink == name }.map { .plate($0) }
        }
        let names = (isPlain ? ["Black", "White"] : look.plates.map(\.ink)) + (place == .above ? [] : [Self.paper])
        func color(_ name: String) -> Light {
            switch named(name)! {
            case .plate(let index): look.inks[index].printed(on: paper)
            case .color(let color): color
            }
        }
        /// How easily letters get lost. A few places where they're nearly gone count for more than good ones everywhere else.
        func loss(_ name: String) -> Float {
            // The darkest tones all look black.
            func seen(_ color: Light) -> SIMD3<Float> { simd_max(color.lab, SIMD3(0.3, -1, -1)) }
            let color = seen(color(name))
            return behind.reduce(0) { sum, other in
                let step = (color - seen(other)) * Light(1.3, 0.7, 0.7)
                return sum + exp(-simd_length(step) / 0.12)
            } / Float(max(behind.count, 1))
        }
        let chosen = ink.flatMap { named($0) == nil || $0 == Self.paper && place == .above ? nil : $0 }, best = chosen ?? names.min { loss($0) < loss($1) }!
        if place == .above || loss(best) < 0.055 { return (named(best)!, nil) }
        // Nothing stands out everywhere, such as on a busy screen print. Light letters with a dark outline do, or the other way around.
        func light(_ name: String) -> Float { color(name).lab.x }
        let all = names + [Self.paper], letters = chosen ?? all.max { light($0) < light($1) }!
        return (named(letters)!, named(all.max { abs(light($0) - light(letters)) < abs(light($1) - light(letters)) }!))
    }
}

/// A title, drawn once for one size and then only put on.
public struct Headline: Sendable {
    struct Request: Equatable { var text: String, font: Typeface, isCentered: Bool, hasOutline: Bool, lines: Int, columns: Int, rows: Int }

    /// What decides about the colours of the letters.
    struct Scene: Equatable { var look: Look, sheet: Sheet, title: Title, place: CGRect, stencils: ObjectIdentifier }

    let request: Request, scene: Scene
    /// With a little room around it for the outline, and so the edges of the letters stay soft.
    let place: CGRect
    let ink: Title.Ink, outline: Title.Ink?, isBehind: Bool
    /// Red is the letters, green the letters with their outline.
    nonisolated(unsafe) let texture: any MTLTexture
}

extension Press {
    /// Draws the title for a print this many pixels wide. The letters of an older one are used again if they haven't changed.
    public func headline(_ title: Title?, _ look: Look, _ stencils: Stencils, on sheet: Sheet, width: Int, label: Lettering? = nil, reusing old: Headline? = nil) throws -> Headline? {
        guard let title, !title.words.isEmpty else { return nil }
        let layout = title.layout(on: sheet, subject: stencils.mask?.subject, avoiding: label.flatMap { $0.request.caption.style == .card ? $0.place : nil })
        let (block, place) = (layout.block, layout.place)
        guard !block.rows.isEmpty, block.size.width > 0 else { return nil }
        // Moving an ink doesn't change its colour.
        var still = look
        for index in still.plates.indices { (still.plates[index].x, still.plates[index].y) = (0, 0) }
        let scene = Headline.Scene(look: still, sheet: sheet, title: title, place: place, stencils: ObjectIdentifier(stencils.texture))
        let (ink, outline) = if let old, old.scene == scene { (old.ink, old.outline) } else { try title.ink(look, on: title.place == .above ? [look.stock.light] : colors(stencils, still, on: sheet, in: layout)) }
        let scale = Double(width) / sheet.paper.width, size = place.width * scale / block.size.width * block.scale
        /// Half of it is under the letters.
        let stroke = outline == nil ? 0 : 0.1 * size * Title.Block.size, edge = (stroke / 2).rounded(.up) + 1
        let columns = Int((place.width * scale).rounded(.up) + 2 * edge), rows = Int((place.height * scale).rounded(.up) + 2 * edge)
        // Whole pixels, so the letters stay sharp as long as the ink is in its place.
        let spot = CGRect(x: ((place.minX * scale).rounded() - edge) / scale, y: ((place.minY * scale).rounded() - edge) / scale, width: Double(columns) / scale, height: Double(rows) / scale)
        let request = Headline.Request(text: title.text, font: title.font, isCentered: title.place == .above ? sheet.isCentered : layout.isBehind, hasOutline: outline != nil, lines: block.rows.count, columns: columns, rows: rows)
        if let old, old.request == request { return Headline(request: request, scene: scene, place: spot, ink: ink, outline: outline, isBehind: layout.isBehind, texture: old.texture) }

        guard let context = CGContext(data: nil, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4, space: CGColorSpace(name: CGColorSpace.linearSRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = context.data else { throw Problem.outOfMemory }
        func color(_ parts: [CGFloat]) -> CGColor { CGColor(colorSpace: context.colorSpace!, components: parts)! }
        context.setFillColor(color([0, 0, 0, 1]))
        context.fill(CGRect(x: 0, y: 0, width: columns, height: rows))
        context.setShouldSmoothFonts(false)
        context.translateBy(x: edge, y: Double(rows) - edge)
        context.scaleBy(x: size, y: size)
        // Both are added up, so the outline goes under the letters without taking anything from them.
        context.setBlendMode(.plusLighter)
        func draw() {
            for row in block.rows {
                context.textPosition = CGPoint(x: row.x, y: -row.baseline)
                CTLineDraw(row.line, context)
            }
        }
        draw()
        if stroke > 0 {
            context.setTextDrawingMode(.stroke)
            context.setLineJoin(.round)
            context.setLineWidth(stroke / size)
            context.setStrokeColor(color([0, 1, 0, 1]))
            draw()
        }
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: columns, height: rows, mipmapped: false)
        guard let texture = device.makeTexture(descriptor: description) else { throw Problem.outOfMemory }
        texture.replace(region: MTLRegionMake2D(0, 0, columns, rows), mipmapLevel: 0, withBytes: bytes, bytesPerRow: columns * 4)
        return Headline(request: request, scene: scene, place: spot, ink: ink, outline: outline, isBehind: layout.isBehind, texture: texture)
    }
    /// What's behind the letters, from a print the size of a stamp. Only that knows what each style makes of a photo.
    private func colors(_ stencils: Stencils, _ look: Look, on sheet: Sheet, in layout: Title.Layout) throws -> [Light] {
        let long = 160, steps = 14, art = sheet.art, photo = sheet.photo
        let print = try picture(stencils, look, on: sheet, long: long)
        guard let data = print.dataProvider?.data as Data? else { throw Problem.failed }
        return (0..<steps * steps).compactMap { step -> Light? in
            let x = layout.place.minX + layout.place.width * (Double(step % steps) + 0.5) / Double(steps), y = layout.place.minY + layout.place.height * (Double(step / steps) + 0.5) / Double(steps)
            // Nobody sees the letters there.
            if layout.isBehind, let subject = stencils.mask?.subject,
               subject.share(x: photo.minX + (x - art.minX) / art.width * photo.width, y: photo.minY + (y - art.minY) / art.height * photo.height) > 0.5 { return nil }
            let at = min(max(Int(y * Double(long)), 0), print.height - 1) * print.bytesPerRow + min(max(Int(x * Double(long)), 0), print.width - 1) * 4
            return Light(Light.decoded(Float(data[at + 2]) / 255), Light.decoded(Float(data[at + 1]) / 255), Light.decoded(Float(data[at]) / 255))
        }
    }
}
