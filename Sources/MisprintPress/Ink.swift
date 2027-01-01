import simd

/// A colour in linear light, where overlapping inks can be calculated.
public typealias Light = SIMD3<Float>

public extension Light {
    init(hex: UInt32) {
        let encoded = SIMD3(Float(hex >> 16 & 255), Float(hex >> 8 & 255), Float(hex & 255)) / 255
        self.init((0..<3).map { Self.decoded(encoded[$0]) })
    }

    static func decoded(_ value: Float) -> Float { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
    static func encoded(_ value: Float) -> Float { value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055 }

    /// Red, green and blue from 0 to 1, the way pictures store them.
    var encoded: SIMD3<Float> { SIMD3((0..<3).map { Self.encoded(Swift.min(Swift.max(self[$0], 0), 1)) }) }
    var luminance: Float { dot(self, SIMD3(0.2126, 0.7152, 0.0722)) }

    /// Oklab, where equal distances look about equally different.
    var lab: SIMD3<Float> {
        let long = cbrt(Swift.max(dot(self, SIMD3(0.4122214708, 0.5363325363, 0.0514459929)), 0))
        let middle = cbrt(Swift.max(dot(self, SIMD3(0.2119034982, 0.6806995451, 0.1073969566)), 0))
        let short = cbrt(Swift.max(dot(self, SIMD3(0.0883024619, 0.2817188376, 0.6299787005)), 0))
        let cones = SIMD3(long, middle, short)
        return SIMD3(dot(cones, SIMD3(0.2104542553, 0.7936177850, -0.0040720468)),
                     dot(cones, SIMD3(1.9779984951, -2.4285922050, 0.4505937099)),
                     dot(cones, SIMD3(0.0259040371, 0.7827717662, -0.8086757660)))
    }
}

/// An ink. It's stored by name, so names can't change once people have saved looks.
public struct Ink: Hashable, Sendable, Identifiable {
    public let name: String, hex: UInt32
    /// How much a solid area covers what's underneath instead of tinting it.
    let hiding: Float

    public var id: String { name }
    public var light: Light { Light(hex: hex) }

    /// Colours close to those of real stencil printers, in the order of the rainbow.
    public static let all: [Ink] = [
        Ink("Black", 0x2B2B2B, hiding: 0.15), Ink("Gray", 0x88898A), Ink("White", 0xFFFFFF, hiding: 0.7),
        Ink("Brown", 0x925F52), Ink("Burgundy", 0x914E72), Ink("Crimson", 0xE45D50), Ink("Scarlet", 0xF65058), Ink("Red", 0xFF665E),
        Ink("Coral", 0xFF7477, hiding: 0.12), Ink("Orange", 0xFF6C2F), Ink("Gold", 0xAC936E, hiding: 0.45), Ink("Sunflower", 0xFFB511), Ink("Yellow", 0xFFE800),
        Ink("Leaf", 0x67B346), Ink("Green", 0x00A95C), Ink("Mint", 0x82D8D5), Ink("Teal", 0x00838A), Ink("Aqua", 0x5EC8E5),
        Ink("Sky", 0x62A8E5), Ink("Blue", 0x0078BF), Ink("Steel", 0x375E77), Ink("Cobalt", 0x3255A4), Ink("Prussian", 0x0F3F69), Ink("Navy", 0x3D5588), Ink("Indigo", 0x484D7A),
        Ink("Purple", 0x765BA7), Ink("Violet", 0x9D7AD2), Ink("Hot Pink", 0xFF48B0, hiding: 0.12),
    ]

    public static func named(_ name: String) -> Ink { all.first { $0.name == name } ?? all[0] }

    private init(_ name: String, _ hex: UInt32, hiding: Float = 0.08) { (self.name, self.hex, self.hiding) = (name, hex, hiding) }

    /// What a solid area looks like on top of something else.
    public func printed(on base: Light, coverage: Float = 1) -> Light {
        simd_mix(base, simd_mix(base * light, light, Light(repeating: hiding)), Light(repeating: coverage))
    }

    /// Black or white, whichever is easier to read on a solid area of this ink.
    public var prefersWhiteText: Bool { (1.05 / (light.luminance + 0.05)) > ((light.luminance + 0.05) / 0.05) }
}

public struct Paper: Hashable, Sendable, Identifiable {
    public let name: String, hex: UInt32
    /// How strongly the fibres and the cloudiness of the sheet show.
    let grain: Float, clouds: Float

    public var id: String { name }
    public var light: Light { Light(hex: hex) }

    public static let all: [Paper] = [
        Paper(name: "White", hex: 0xFBFAF7, grain: 0.030, clouds: 0.014), Paper(name: "Natural", hex: 0xF2EADB, grain: 0.042, clouds: 0.026),
        Paper(name: "Newsprint", hex: 0xE8E2D2, grain: 0.060, clouds: 0.040), Paper(name: "Fog", hex: 0xD3D0CA, grain: 0.046, clouds: 0.028),
        Paper(name: "Kraft", hex: 0xC29C6D, grain: 0.070, clouds: 0.052), Paper(name: "Blush", hex: 0xF0D3D6, grain: 0.042, clouds: 0.026),
        Paper(name: "Lemon", hex: 0xF3E6A9, grain: 0.042, clouds: 0.026), Paper(name: "Ice", hex: 0xCFE0EA, grain: 0.042, clouds: 0.026),
    ]

    /// Only for plain photos. See-through inks can't be seen on these.
    public static let dark: [Paper] = [Paper(name: "Black", hex: 0x111110, grain: 0.030, clouds: 0.020), Paper(name: "Graphite", hex: 0x3B3A38, grain: 0.040, clouds: 0.026)]

    public var isDark: Bool { Self.dark.contains(self) }

    public static func named(_ name: String) -> Paper { (all + dark).first { $0.name == name } ?? all[1] }
}
