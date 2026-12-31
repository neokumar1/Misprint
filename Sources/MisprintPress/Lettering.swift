import AppKit
import Metal

extension Caption {
    /// Where every word goes. It's measured against the paper, so a print looks the same at every size.
    struct Layout {
        struct Row { var line: CTLine, x: Double, baseline: Double }

        /// The strip below the photo, or the card on it. The long side of the paper is 1.
        var place: CGRect
        /// From the top left corner of the place, in units of which the long side has this many.
        var rows: [Row] = [], unit = 1000.0
        var corner = 0.0
    }

    /// The parts of the strip with words on its sides, measured against the width of the paper.
    private struct Strip {
        static let top = 0.026, bottom = 0.038, side = 0.035
        /// On a narrow sheet everything goes below each other and can be larger.
        let title: Double, text: Double, isNarrow: Bool

        init(isNarrow: Bool) { (title, text, self.isNarrow) = isNarrow ? (0.050, 0.030, true) : (0.030, 0.0195, false) }
    }

    /// The same for centered words. On a narrow sheet all of it grows.
    private struct Center {
        static let title = 0.0195, text = 0.0148, first = 0.0555, step = 0.026, bottom = 0.0405, narrow = 1.5
    }

    /// How much paper the words need below the photo, measured against the width of the paper.
    func strip(isNarrow: Bool) -> Double {
        if style == .card { return 0 }
        if style == .centered { return (Center.first + Double((title == nil ? 0 : 1) + second.count - 1) * Center.step + Center.bottom) * (isNarrow ? Center.narrow : 1) }
        let strip = Strip(isNarrow: isNarrow), rows = isNarrow ? first.count + second.count : max(first.count, second.count)
        return Strip.top + strip.title * 1.25 + Double(rows - 1) * strip.text * 1.5 + Strip.bottom
    }

    func layout(on sheet: Sheet) -> Layout {
        switch style {
        case .card: card(on: sheet)
        case .centered: centered(on: sheet)
        case .none, .line: line(on: sheet)
        }
    }

    private func centered(on sheet: Sheet) -> Layout {
        // Apple's type gets wider when it's small. Phones set this line at 20 points, so it's set like that on every sheet.
        let unit = 20 / Center.title, width = unit / (sheet.isNarrow ? Center.narrow : 1)
        var rows = second.map { [Words($0, Center.text * unit)] }
        if let title {
            let size = Center.title * unit
            rows.insert([Words(title.before, size), title.camera.map { Words($0, size, isStrong: true, isFirst: true) }, title.maker.map { Words($0, size, isFirst: true) }].compactMap(\.self), at: 0)
        }
        return Layout(place: CGRect(x: 0, y: sheet.art.maxY, width: sheet.paper.width, height: sheet.paper.height - sheet.art.maxY), rows: rows.enumerated().map { index, words in
            let (line, size) = set(words, room: width * (1 - 2 * Strip.side))
            return Layout.Row(line: line, x: (width - size) / 2, baseline: (Center.first + Double(index) * Center.step) * unit)
        }, unit: width / sheet.paper.width)
    }

    private func line(on sheet: Sheet) -> Layout {
        let width = sheet.paper.width * 1000, strip = Strip(isNarrow: sheet.isNarrow), side = max(sheet.art.minX * 1000, Strip.side * width)
        var layout = Layout(place: CGRect(x: 0, y: sheet.art.maxY, width: sheet.paper.width, height: sheet.paper.height - sheet.art.maxY))
        func baseline(_ row: Int) -> Double { (Strip.top + strip.title + Double(row) * strip.text * 1.5) * width }
        func add(_ texts: [String], from start: Int, room: Double, isRight: Bool) {
            for (index, text) in texts.enumerated() {
                let isTitle = index == 0 && !isRight && start == 0
                let (line, size) = set([Words(text, isTitle ? strip.title * width : strip.text * width, isStrong: isTitle, isFirst: start + index == 0)], room: room)
                layout.rows.append(Layout.Row(line: line, x: isRight ? width - side - size : side, baseline: baseline(start + index)))
            }
        }
        let room = width - 2 * side
        if strip.isNarrow {
            add(first, from: 0, room: room, isRight: false)
            add(second, from: first.count, room: room, isRight: false)
        } else {
            add(second, from: 0, room: first.isEmpty ? room : room * 0.56, isRight: true)
            let taken = layout.rows.map { width - side - $0.x }.max() ?? 0
            add(first, from: 0, room: taken > 0 ? room - taken - 0.03 * width : room, isRight: false)
        }
        return layout
    }

    private func card(on sheet: Sheet) -> Layout {
        let short = min(sheet.paper.width, sheet.paper.height) * 1000, art = sheet.art, size = short * 0.019, padding = size * 1.4, step = size * 1.42, gap = first.isEmpty || second.isEmpty ? 0 : size * 0.6
        let room = art.width * 1000 * 0.72 - 2 * padding
        var layout = Layout(place: .zero, corner: size * 0.9 / 1000), widest = 0.0
        for (index, text) in (first + second).enumerated() {
            let isFirst = index < first.count, (line, width) = set([Words(text, size, isFirst: isFirst)], room: room)
            widest = max(widest, width)
            layout.rows.append(Layout.Row(line: line, x: padding, baseline: padding + Double(index) * step + size * 0.86 + (isFirst ? 0 : gap)))
        }
        let box = CGSize(width: (widest + 2 * padding) / 1000, height: (Double(layout.rows.count - 1) * step + size + gap + 2 * padding) / 1000), margin = short * 0.03 / 1000
        layout.place = CGRect(x: art.maxX - margin - box.width, y: art.maxY - margin - box.height, width: box.width, height: box.height)
        return layout
    }

    /// A few words in one weight and colour.
    private struct Words {
        var text: String, size: Double, isStrong: Bool, isFirst: Bool

        init(_ text: String, _ size: Double, isStrong: Bool = false, isFirst: Bool = false) { (self.text, self.size, self.isStrong, self.isFirst) = (text, size, isStrong, isFirst) }
    }

    /// Red is the first colour and green the second.
    private static let colors = [[1, 0, 0, 1], [0, 1, 0, 1]].map { (parts: [CGFloat]) in CGColor(colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB)!, components: parts)! }

    /// Sets a line of type. If there isn't enough room it gets smaller, down to 60 percent, and after that the longest part is cut off.
    private func set(_ words: [Words], room: Double) -> (CTLine, width: Double) {
        func line(_ words: [Words], _ scale: Double) -> (CTLine, width: Double) {
            let text = NSMutableAttributedString()
            for part in words {
                // A little more than a space, because the pieces belong together less than the words in them.
                if text.length > 0 { text.append(NSAttributedString(string: " ", attributes: [.font: font.font(part.size * scale), .kern: part.size * scale * 0.16])) }
                text.append(NSAttributedString(string: part.text, attributes: [.font: font.font(part.size * scale, isStrong: part.isStrong), .init(kCTForegroundColorAttributeName as String): Self.colors[part.isFirst ? 0 : 1]]))
            }
            let line = CTLineCreateWithAttributedString(text)
            return (line, CTLineGetTypographicBounds(line, nil, nil, nil))
        }
        var words = words, result = line(words, 1), scale = 1.0
        if result.width > room {
            scale = max(room / result.width * 0.995, 0.6)
            result = line(words, scale)
        }
        while result.width > room, let longest = words.indices.max(by: { words[$0].text.count < words[$1].text.count }), words[longest].text.count > 2 {
            words[longest].text = words[longest].text.dropLast(words[longest].text.hasSuffix("…") ? 2 : 1).trimmingCharacters(in: .whitespaces) + "…"
            result = line(words, scale)
        }
        return result
    }
}

/// The words of a print, drawn once for one size and then only put on.
public struct Lettering: Sendable {
    struct Request: Equatable { var caption: Caption, sheet: Sheet, look: Look, width: Int }

    let request: Request
    let place: CGRect, corner: Double
    /// Of the words that matter most, and of the others.
    let first: Light, second: Light
    /// Red is how much of the first colour goes where, green the second.
    nonisolated(unsafe) let texture: any MTLTexture

    /// The brightest a card gets, however bright the photo behind it is. The shader keeps to it, too.
    static let cardLuminance: Float = 0.10

    /// Every colour can be read: at least 4.5 to 1 against what's behind it.
    static func colors(_ caption: Caption, _ look: Look) -> (first: Light, second: Light) {
        let paper = look.stock
        if caption.style == .card {
            // The card wears the lightest ink. A dark one is mixed with white until it can be read.
            let ink = look.texture == .photo ? Ink.named("Yellow").light : look.inks.map(\.light).max { $0.luminance < $1.luminance } ?? .one
            let needed = (cardLuminance + 0.05) * 4.6 - 0.05, white = max((needed - ink.luminance) / (1 - ink.luminance), 0)
            return (ink + (.one - ink) * white, Light(repeating: 0.93))
        }
        let behind = paper.light.luminance + 0.05
        return paper.isDark ? (Light(repeating: 0.85), Light(repeating: behind * 6 - 0.05)) : (Light(repeating: 0.006), Light(repeating: max(behind / 4.8 - 0.05, 0.004)))
    }
}

extension Press {
    /// Draws the words for a print this many pixels wide. An older label is used again if nothing about it has changed.
    public func label(_ caption: Caption?, _ look: Look, on sheet: Sheet, width: Int, reusing old: Lettering? = nil) throws -> Lettering? {
        guard let caption else { return nil }
        // Moving an ink doesn't change the words.
        var plain = look
        for index in plain.plates.indices { (plain.plates[index].x, plain.plates[index].y) = (0, 0) }
        (plain.coarseness, plain.picksInks) = (0, false)
        let request = Lettering.Request(caption: caption, sheet: sheet, look: plain, width: width)
        if let old, old.request == request { return old }

        // Whole pixels, so the letters stay sharp.
        let layout = caption.layout(on: sheet), scale = Double(width) / sheet.paper.width
        let left = (layout.place.minX * scale).rounded(.down), top = (layout.place.minY * scale).rounded(.down)
        let columns = Int((layout.place.maxX * scale).rounded(.up) - left), rows = Int((layout.place.maxY * scale).rounded(.up) - top)
        guard columns > 0, rows > 0, let context = CGContext(data: nil, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4, space: CGColorSpace(name: CGColorSpace.linearSRGB)!,
                                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let bytes = context.data else { throw Problem.failed }
        context.setFillColor(CGColor(colorSpace: context.colorSpace!, components: [0, 0, 0, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: columns, height: rows))
        context.setShouldSmoothFonts(false)
        context.translateBy(x: layout.place.minX * scale - left, y: Double(rows) - (layout.place.minY * scale - top))
        context.scaleBy(x: scale / layout.unit, y: scale / layout.unit)
        for row in layout.rows {
            context.textPosition = CGPoint(x: row.x, y: -row.baseline)
            CTLineDraw(row.line, context)
        }
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: columns, height: rows, mipmapped: false)
        guard let texture = device.makeTexture(descriptor: description) else { throw Problem.outOfMemory }
        texture.replace(region: MTLRegionMake2D(0, 0, columns, rows), mipmapLevel: 0, withBytes: bytes, bytesPerRow: columns * 4)
        let colors = Lettering.colors(caption, look)
        return Lettering(request: request, place: CGRect(x: left / scale, y: top / scale, width: Double(columns) / scale, height: Double(rows) / scale),
                     corner: layout.corner, first: colors.first, second: colors.second, texture: texture)
    }
}
