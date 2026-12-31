import Foundation
import ImageIO

/// What a photo's file says about how it was taken. Where it was taken is left out on purpose.
public struct Shot: Hashable, Sendable {
    /// The maker is on its own, because phones put it in a different place than cameras: "Apple" and "iPhone 17 Pro", but "Canon EOS R5".
    public var maker: String?, camera: String?, lens: String?
    /// The way photographers write them: "24 mm", "f/1.78", "1/121 s", "ISO 250", "+0.7 ev", "5712 × 4284".
    public var focalLength: String?, aperture: String?, time: String?, iso: String?, correction: String?, size: String?
    public var date: Date?

    /// Whether a camera left any trace. Every picture has a size, so that doesn't count.
    public var isKnown: Bool { maker != nil || camera != nil || lens != nil || focalLength != nil || aperture != nil || time != nil || iso != nil }

    public init() {}

    init(_ properties: [CFString: Any]) {
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:], tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        /// Cameras write 0 for what they don't know, such as the aperture of an old lens.
        func number(_ key: CFString) -> Double? { ((exif[key] as? NSNumber)?.doubleValue).flatMap { $0.isFinite && $0 > 0 ? $0 : nil } }

        maker = Self.clean(tiff[kCGImagePropertyTIFFMake])?.split(separator: " ").first.map { brand in
            // SONY shouts and samsung whispers, but DJI is just short.
            brand.count > 3 && (brand == brand.uppercased() || brand == brand.lowercased()) ? brand.capitalized : String(brand)
        }
        camera = Self.clean(tiff[kCGImagePropertyTIFFModel])
        // Phones only repeat their own name here, and lenses without electronics give "0.0 mm f/0.0".
        lens = Self.clean(exif[kCGImagePropertyExifLensModel]).flatMap { lens in
            (camera.map { lens.localizedCaseInsensitiveContains($0) } ?? false) || !lens.contains(where: { "123456789".contains($0) }) ? nil : lens
        }
        let real = number(kCGImagePropertyExifFocalLength), equivalent = number(kCGImagePropertyExifFocalLenIn35mmFilm)
        // Nobody knows the real one of a phone, which is about 7 mm. On a camera it's the one written on the lens.
        let isPhone = if let real, let equivalent { equivalent > real * 3 } else { real == nil }
        focalLength = (isPhone ? equivalent : real).map { "\(Self.short($0, places: $0 < 10 ? 1 : 0)) mm" }
        aperture = number(kCGImagePropertyExifFNumber).map { "f/\(Self.short($0, places: 2))" }
        time = number(kCGImagePropertyExifExposureTime).map { $0 < 0.3 ? "1/\(Int((1 / $0).rounded())) s" : "\(Self.short($0, places: 1)) s" }
        // 65535 stands for "more than fits in here".
        iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first.flatMap { $0 > 0 && $0 < 65535 ? "ISO \($0)" : nil }
        correction = ((exif[kCGImagePropertyExifExposureBiasValue] as? NSNumber)?.doubleValue).flatMap { value in
            guard value.isFinite, abs(value) < 20 else { return nil }
            let text = Self.short(abs(value), places: 1)
            return text == "0" ? "0 ev" : "\(value < 0 ? "−" : "+")\(text) ev"
        }
        if let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int {
            let isTurned = (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
            size = isTurned ? "\(height) × \(width)" : "\(width) × \(height)"
        }
        date = (exif[kCGImagePropertyExifDateTimeOriginal] as? String).flatMap { try? Date($0, strategy: Self.stamp) }
    }

    /// The camera's own clock, whatever time zone that was in. It's read and shown in the same one, so it never shifts.
    /// It's strict, because a clock that was never set gives 0000:00:00.
    private static let stamp = Date.ParseStrategy(format: "\(year: .defaultDigits):\(month: .twoDigits):\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)",
                                                  locale: Locale(identifier: "en_US_POSIX"), timeZone: .gmt, isLenient: false)

    public var dateText: String? {
        date.map { date in
            var style = Date.FormatStyle(date: .numeric, time: .shortened)
            style.timeZone = .gmt
            return date.formatted(style)
        }
    }

    private static func clean(_ value: Any?) -> String? {
        let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)) ?? ""
        return text.isEmpty ? nil : String(text.prefix(60))
    }

    /// No more decimals than needed: 1.78, 2.4, 4.
    private static func short(_ value: Double, places: Int) -> String {
        var text = String(format: "%.\(places)f", value)
        if text.contains(".") { while text.hasSuffix("0") { text.removeLast() } }
        return text.hasSuffix(".") ? String(text.dropLast()) : text
    }
}

/// What someone wants to show of it.
public struct Details: Codable, Hashable, Sendable {
    public enum Style: String, Codable, CaseIterable, Sendable {
        case none, centered, line, card

        public var title: String { self == .line ? "Sides" : rawValue.capitalized }
    }

    public enum Item: String, Codable, CodingKeyRepresentable, CaseIterable, Sendable {
        case camera, maker, focalLength, aperture, time, iso, correction, lens, size, date, photographer, place

        public var title: String {
            switch self {
            case .focalLength: "Focal length"
            case .time: "Shutter"
            case .iso: "ISO"
            case .photographer: "Shot by"
            default: rawValue.capitalized
            }
        }

        /// Adds what photographers write around a bare number. Anything else stays as it was typed.
        func written(_ text: String) -> String {
            guard text.wholeMatch(of: /[+\-−]?\d+([.,]\d+)?/) != nil || self == .time && text.wholeMatch(of: /\d+\/\d+/) != nil else { return text }
            return switch self {
            case .focalLength: "\(text) mm"
            case .aperture: "f/\(text)"
            case .time: "\(text) s"
            case .iso: "ISO \(text)"
            case .correction: "\(text) ev"
            default: text
            }
        }
    }

    public var style = Style.none, font = Typeface.apple
    public var shown = Set(Item.allCases).subtracting([.correction, .lens, .size, .date])
    /// What someone typed instead of what the file says.
    public private(set) var typed: [Item: String] = [:]

    public init(style: Style = .none) { self.style = style }

    private enum Key: CodingKey { case style, font, shown, typed, photographer }

    /// Before there were fonts, only the layout and the name were worth keeping.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        style = try values.decode(Style.self, forKey: .style)
        font = try values.decodeIfPresent(Typeface.self, forKey: .font) ?? font
        shown = try values.decodeIfPresent(Set<Item>.self, forKey: .shown) ?? shown
        typed = try values.decodeIfPresent([Item: String].self, forKey: .typed) ?? [.photographer: values.decodeIfPresent(String.self, forKey: .photographer) ?? ""]
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode(style, forKey: .style)
        try values.encode(font, forKey: .font)
        try values.encode(shown, forKey: .shown)
        try values.encode(typed, forKey: .typed)
    }

    /// Whoever types something wants to see it. Without any text, the file has the say again.
    public mutating func type(_ text: String, for item: Item) {
        typed[item] = text.isEmpty ? nil : String(text.prefix(100))
        if !text.isEmpty { shown.insert(item) }
    }

    /// The same choices for another photo. Only the name of whoever takes them stays.
    public var forNextPhoto: Details {
        var next = self
        next.typed = typed.filter { $0.key == .photographer }
        return next
    }
}

extension Shot {
    public subscript(item: Details.Item) -> String? {
        switch item {
        case .camera: camera
        case .maker: maker
        case .focalLength: focalLength
        case .aperture: aperture
        case .time: time
        case .iso: iso
        case .correction: correction
        case .lens: lens
        case .size: size
        case .date: dateText
        case .photographer, .place: nil
        }
    }
}

/// The words on a print.
public struct Caption: Hashable, Sendable {
    let style: Details.Style, font: Typeface
    /// Only if it isn't part of the camera's name already.
    let maker: String?
    /// The camera comes first, if there is one. On a card, one block is above the other. On the sides, one is on the left and one on the right.
    let first: [String], second: [String]

    /// Nothing, when there's nothing to say.
    public init?(_ details: Details, for shot: Shot) {
        func value(_ item: Details.Item) -> String? {
            guard details.shown.contains(item) else { return nil }
            let text = (details.typed[item] ?? "").split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? shot[item] : item.written(text)
        }
        /// Two spaces, so nobody has to guess where one value ends.
        func row(_ values: [String?], _ space: String = "  ") -> String? {
            let values = values.compactMap(\.self)
            return values.isEmpty ? nil : values.joined(separator: space)
        }
        (style, font) = (details.style, details.font)
        let model = value(.camera), brand = value(.maker).flatMap { brand in model?.localizedCaseInsensitiveContains(brand) == true ? nil : brand }
        let photographer = value(.photographer).map { "Shot by \($0)" }, camera = row([brand, model], " ")
        switch style {
        case .none: return nil
        case .centered:
            (maker, first) = (brand, [model].compactMap(\.self))
            /// "24mm" and "ISO250", as phones write it below a photo.
            func tight(_ item: Details.Item) -> String? {
                value(item)?.replacing(/^(\S*\d) (mm|s|ev)$/) { "\($0.1)\($0.2)" }.replacing(/^ISO (\d+)$/) { "ISO\($0.1)" }
            }
            second = [row([.focalLength, .aperture, .time, .iso, .correction].map(tight)), row([value(.lens), value(.size)]), row([photographer, value(.place), value(.date)])].compactMap(\.self)
        case .line:
            maker = nil
            first = [camera, row([photographer, value(.place)], ", ")].compactMap(\.self)
            second = [row([.iso, .focalLength, .correction, .aperture, .time].map(value), "   "), row([value(.lens), value(.size)], "   "), value(.date)].compactMap(\.self)
        case .card:
            maker = nil
            func line(_ name: String, _ item: Details.Item) -> String? { value(item).map { "\(name): \($0)".uppercased() } }
            first = [camera?.uppercased(), line("Shot by", .photographer), line("Place", .place)].compactMap(\.self)
            second = [line("Lens", .lens), line("Image size", .size), line("Focal length", .focalLength), line("Exposure time", .time), line("Aperture", .aperture),
                      line("ISO", .iso)?.replacing("ISO: ISO ", with: "ISO: "), line("Correction", .correction), line("Date", .date)].compactMap(\.self)
        }
        if maker == nil, first.isEmpty, second.isEmpty { return nil }
    }

    /// The line with the camera in the centered layout, in three pieces.
    var title: (before: String, camera: String?, maker: String?)? { style == .centered && (maker != nil || !first.isEmpty) ? ("Shot on", first.first, maker) : nil }

    /// For VoiceOver.
    public var text: String { ((title.map { [[$0.before, $0.camera, $0.maker].compactMap(\.self).joined(separator: " ")] } ?? first) + second).joined(separator: ", ") }
}
