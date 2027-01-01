import Foundation

public enum Texture: String, Codable, CaseIterable, Sendable {
    case grain, dots, lines, hatch, linocut, screenprint, photocopy, dither, smooth
    /// The photo as it is, without any inks.
    case photo

    public var title: String {
        switch self {
        case .grain: "Grain"
        case .dots: "Dots"
        case .lines: "Lines"
        case .hatch: "Hatch"
        case .linocut: "Linocut"
        case .screenprint: "Screenprint"
        case .photocopy: "Photocopy"
        case .dither: "Dither"
        case .smooth: "Smooth"
        case .photo: "Photo"
        }
    }

    /// How many specks, dots, strokes or squares fit along the long side of the paper, from the finest to the coarsest.
    var count: ClosedRange<Double> {
        switch self {
        case .grain, .smooth, .photo: 220...1300
        case .dots: 36...300
        case .lines: 48...400
        case .hatch: 50...320
        case .linocut: 32...240
        case .screenprint: 24...400
        case .photocopy: 200...1000
        case .dither: 90...720
        }
    }

    /// Whether the pattern is part of the plate. The others fall differently on every print.
    var isFixed: Bool { [.dots, .lines, .linocut, .screenprint].contains(self) }

    /// The number of its program in Shaders.swift.
    var program: UInt32 {
        switch self {
        case .grain: 0
        case .dots: 1
        case .dither: 2
        case .photo: 3
        case .lines: 4
        case .hatch: 5
        case .linocut: 6
        case .screenprint: 7
        case .photocopy: 8
        case .smooth: 9
        }
    }
}

/// One ink on the press and how far it's out of place.
public struct Plate: Codable, Hashable, Sendable {
    public var ink: String
    /// Measured against the long side of the paper, right and down.
    public var x = 0.0, y = 0.0

    /// Further than this, a print falls apart.
    public static let reach = 0.25

    public init(_ ink: String, x: Double = 0, y: Double = 0) { (self.ink, self.x, self.y) = (ink, x, y) }

    public mutating func move(x: Double, y: Double) {
        self.x = min(max(self.x + x, -Self.reach), Self.reach)
        self.y = min(max(self.y + y, -Self.reach), Self.reach)
    }
}

/// Everything about a print except the photo.
public struct Look: Codable, Hashable, Sendable {
    public static let inkCount = 1...4

    public var plates: [Plate]
    public var paper = "Natural"
    public var texture = Texture.grain
    /// From 0, very fine, to 1, very coarse.
    public var coarseness = 0.4
    /// Leaves an edge of bare paper around the print.
    public var hasBorder = true
    /// Whether Misprint may choose other inks for the next photo.
    public var picksInks = false

    public init(_ plates: [Plate], paper: String = "Natural", texture: Texture = .grain, coarseness: Double = 0.4, hasBorder: Bool = true, picksInks: Bool = false) {
        (self.plates, self.paper, self.texture, self.coarseness, self.hasBorder, self.picksInks) = (plates, paper, texture, coarseness, hasBorder, picksInks)
    }

    public var inks: [Ink] { plates.map { Ink.named($0.ink) } }

    /// What it's printed on. Around a plain photo, white is really white, so the border disappears on a white page.
    var stock: Paper { texture == .photo && paper == "White" ? Paper(name: "White", hex: 0xFFFFFF, grain: 0, clouds: 0) : .named(paper) }

    /// The size of one speck, dot or square, measured against the long side of the paper.
    var dotSize: Double {
        let count = texture.count
        return 1 / (count.upperBound * pow(count.lowerBound / count.upperBound, min(max(coarseness, 0), 1)))
    }
}

/// The shape of the sheet.
public enum Format: String, Codable, CaseIterable, Sendable {
    case original, square, portrait, story, wide

    public var title: String {
        switch self {
        case .original: "Original"
        case .square: "Square"
        case .portrait: "Portrait 4:5"
        case .story: "Story 9:16"
        case .wide: "Wide 16:9"
        }
    }

    /// Width divided by height, or nothing when the photo decides.
    var aspect: Double? {
        switch self {
        case .original: nil
        case .square: 1
        case .portrait: 4 / 5
        case .story: 9 / 16
        case .wide: 16 / 9
        }
    }
}

/// Which part of the photo is on the sheet.
public struct Crop: Codable, Hashable, Sendable {
    public static let zooms = 1.0...6.0

    /// The middle of what's visible, from 0 to 1 across the photo.
    public var x = 0.5, y = 0.5
    public var zoom = 1.0

    public init(x: Double = 0.5, y: Double = 0.5, zoom: Double = 1) { (self.x, self.y, self.zoom) = (x, y, zoom) }
}

/// Where everything goes. The long side of the paper is 1, so a print looks the same at every size.
public struct Sheet: Equatable, Sendable {
    static let border = 0.045
    /// Around a centered caption. This one is measured against the width of the paper.
    static let thinBorder = 0.0245

    /// The paper, the printed area on it, and the part of the photo that's printed (0 to 1).
    public let paper: CGSize, art: CGRect, photo: CGRect
    /// Whether words go below each other instead of side by side.
    let isNarrow: Bool
    /// Where a title above the photo goes. Without one, there's no height.
    let titled: CGRect
    /// Whether everything around the photo is in the middle.
    let isCentered: Bool

    /// Most captions get more paper below the photo. One on a card doesn't need any.
    public init(photo aspect: Double, format: Format = .original, crop: Crop = Crop(), hasBorder: Bool = true, caption: Caption? = nil, title: Title? = nil) {
        let isThin = caption?.style == .centered, border: Double
        let isNarrow = (format.aspect ?? aspect) < 0.7, strip = caption?.strip(isNarrow: isNarrow) ?? 0
        self.isNarrow = isNarrow
        isCentered = isThin
        // A title stands on the edges of the photo, or a little in from the edges of the paper.
        let side = Title.side, title = title.flatMap { $0.place == .above && !$0.words.isEmpty ? $0.block(tallest: Title.tallest(aboveShape: format.aspect ?? aspect)).size.height : nil }
        /// The paper above the photo, for a sheet and a border of this width.
        func top(_ width: Double, _ border: Double) -> Double {
            guard let title else { return border }
            return max(border, side * width) + title * (width - 2 * (border > 0 ? border : side * width)) + side * width
        }
        if let shape = format.aspect {
            paper = shape >= 1 ? CGSize(width: 1, height: 1 / shape) : CGSize(width: shape, height: 1)
            border = !hasBorder ? 0 : isThin ? Self.thinBorder * paper.width : Self.border
            let top = top(paper.width, border)
            art = CGRect(x: border, y: top, width: paper.width - 2 * border, height: paper.height - top - (strip > 0 ? strip * paper.width : border))
        } else {
            func borders(_ width: Double) -> Double { !hasBorder ? 0 : isThin ? Self.thinBorder * width : Self.border }
            func height(_ width: Double) -> Double { top(width, borders(width)) + (width - 2 * borders(width)) / aspect + (strip > 0 ? strip * width : borders(width)) }
            // Either the width or the height is 1, whichever leaves the photo smaller. The height grows evenly with the width, so two of them give all others.
            let low = height(0.5), step = (height(1) - low) / 0.5, width = min(1, 0.5 + (1 - low) / step)
            border = borders(width)
            art = CGRect(x: border, y: top(width, border), width: width - 2 * border, height: (width - 2 * border) / aspect)
            paper = CGSize(width: width, height: height(width))
        }
        let left = border > 0 ? border : side * paper.width, room = paper.width - 2 * left
        titled = CGRect(x: left, y: art.minY - side * paper.width - (title ?? 0) * room, width: room, height: (title ?? 0) * room)
        let shape = art.width / art.height, zoom = min(max(crop.zoom, Crop.zooms.lowerBound), Crop.zooms.upperBound)
        let size = CGSize(width: min(shape / aspect, 1) / zoom, height: min(aspect / shape, 1) / zoom)
        photo = CGRect(x: min(max(crop.x - size.width / 2, 0), 1 - size.width), y: min(max(crop.y - size.height / 2, 0), 1 - size.height),
                       width: size.width, height: size.height)
    }

    /// The size in pixels when the long side gets this many. Even numbers, because videos need them.
    public func pixels(long: Int) -> (width: Int, height: Int) {
        func even(_ value: Double) -> Int { max(Int((value * Double(long) / 2).rounded()) * 2, 2) }
        return (even(paper.width), even(paper.height))
    }
}

/// A look with a name, to use again.
public struct NamedLook: Codable, Hashable, Sendable, Identifiable {
    public var name: String, look: Look
    public var id: String { name }

    public init(_ name: String, _ look: Look) { (self.name, self.look) = (name, look) }

    public static let included = [
        NamedLook("Zine", Look([Plate("Blue"), Plate("Hot Pink", x: 0.009, y: 0.006)], coarseness: 0.42)),
        NamedLook("Gig Poster", Look([Plate("Navy"), Plate("Scarlet", x: 0.003, y: 0.002), Plate("Sunflower", x: -0.003)], texture: .screenprint, coarseness: 0.35)),
        NamedLook("Sun Print", Look([Plate("Prussian")], paper: "White", texture: .smooth)),
        NamedLook("Woodcut", Look([Plate("Black"), Plate("White", x: 0.003, y: 0.002)], paper: "Kraft", texture: .linocut, coarseness: 0.4)),
        NamedLook("Sunday", Look([Plate("Blue"), Plate("Hot Pink", x: 0.004, y: 0.002), Plate("Yellow", x: -0.004, y: 0.003)], paper: "Newsprint", texture: .dots, coarseness: 0.45)),
        NamedLook("Headline", Look([Plate("Black")], paper: "Newsprint", texture: .dots, coarseness: 0.35)),
        NamedLook("Parcel", Look([Plate("Black"), Plate("White", x: 0.004, y: 0.003)], paper: "Kraft", coarseness: 0.4)),
        NamedLook("Flyer", Look([Plate("Black")], paper: "Lemon", texture: .photocopy, coarseness: 0.4)),
        NamedLook("Banknote", Look([Plate("Teal"), Plate("Brown", x: 0.002, y: 0.002)], texture: .lines, coarseness: 0.25)),
        NamedLook("Sketchbook", Look([Plate("Indigo")], texture: .hatch, coarseness: 0.35)),
        NamedLook("1984", Look([Plate("Black")], paper: "White", texture: .dither, coarseness: 0.45)),
        NamedLook("Night Bus", Look([Plate("Navy"), Plate("Coral", x: 0.012, y: 0.004)], paper: "Blush", coarseness: 0.5)),
        NamedLook("Folk Tale", Look([Plate("Navy"), Plate("Scarlet", x: -0.003, y: 0.002), Plate("Sunflower", x: 0.003)], texture: .linocut, coarseness: 0.55)),
        NamedLook("Arcade", Look([Plate("Purple"), Plate("Hot Pink", x: 0.006), Plate("Aqua", x: -0.006)], paper: "White", texture: .dither, coarseness: 0.6)),
        NamedLook("Orchard", Look([Plate("Green"), Plate("Scarlet", x: 0.006, y: 0.005), Plate("Sunflower", x: -0.004)], paper: "Natural", texture: .grain, coarseness: 0.3)),
        NamedLook("Matinee", Look([Plate("Teal"), Plate("Orange", x: 0.003, y: 0.003)], texture: .smooth)),
        NamedLook("Basement Show", Look([Plate("Cobalt"), Plate("Hot Pink", x: 0.008, y: -0.004)], paper: "White", texture: .photocopy, coarseness: 0.5)),
        NamedLook("Violet Hour", Look([Plate("Purple"), Plate("Orange", x: -0.008, y: 0.006)], paper: "Lemon", texture: .dots, coarseness: 0.3)),
    ]
}
