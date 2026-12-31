import Foundation
import ImageIO

/// What a photo's file says about how it was taken. Where it was taken is left out on purpose.
public struct Shot: Hashable, Sendable {
    public var camera: String?, lens: String?
    /// The way photographers write them: "24 mm", "f/1.78", "1/121 s", "ISO 250", "+0.7 ev", "5712 × 4284".
    public var focalLength: String?, aperture: String?, time: String?, iso: String?, correction: String?, size: String?
    public var date: Date?

    /// Whether a camera left any trace. Every picture has a size, so that doesn't count.
    public var isKnown: Bool { camera != nil || lens != nil || focalLength != nil || aperture != nil || time != nil || iso != nil }

    public init() {}

    init(_ properties: [CFString: Any]) {
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:], tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        /// Cameras write 0 for what they don't know, such as the aperture of an old lens.
        func number(_ key: CFString) -> Double? { ((exif[key] as? NSNumber)?.doubleValue).flatMap { $0.isFinite && $0 > 0 ? $0 : nil } }

        let model = Self.clean(tiff[kCGImagePropertyTIFFModel])
        camera = Self.camera(make: Self.clean(tiff[kCGImagePropertyTIFFMake]), model: model)
        // Phones only repeat their own name here, and lenses without electronics give "0.0 mm f/0.0".
        lens = Self.clean(exif[kCGImagePropertyExifLensModel]).flatMap { lens in
            (model.map { lens.localizedCaseInsensitiveContains($0) } ?? false) || !lens.contains(where: { "123456789".contains($0) }) ? nil : lens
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

    /// "Sony ILCE-7M4", but not "Apple iPhone 17 Pro" or "Canon Canon EOS R5".
    private static func camera(make: String?, model: String?) -> String? {
        guard let model, var brand = make?.split(separator: " ").first.map(String.init) else { return model ?? make }
        if brand.lowercased() == "apple" || model.hasPrefix("Galaxy") || model.localizedCaseInsensitiveContains(brand) { return model }
        // SONY shouts and samsung whispers, but DJI is just short.
        if brand.count > 3, brand == brand.uppercased() || brand == brand.lowercased() { brand = brand.capitalized }
        return "\(brand) \(model)"
    }
}

/// What someone wants to show of it.
public struct Details: Codable, Hashable, Sendable {
    public enum Style: String, Codable, CaseIterable, Sendable {
        case none, line, card

        public var title: String { rawValue.capitalized }
    }

    public var style = Style.none
    public var showsCamera = true, showsSettings = true, showsDate = true
    public var photographer = ""
    /// These belong to one photo. An empty camera means the one from the file.
    public var camera = "", place = ""

    public init(style: Style = .none) { self.style = style }

    /// The same choices for another photo.
    public var forNextPhoto: Details {
        var next = self
        (next.camera, next.place) = ("", "")
        return next
    }
}

/// The words on a print.
public struct Caption: Hashable, Sendable {
    let isCard: Bool
    /// On a card, one block above the other. In a line, one on the left and one on the right.
    let first: [String], second: [String]

    /// Nothing, when there's nothing to say.
    public init?(_ details: Details, for shot: Shot) {
        func typed(_ text: String) -> String? {
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        let camera = details.showsCamera ? typed(details.camera) ?? shot.camera : nil
        let photographer = typed(details.photographer), place = typed(details.place), date = details.showsDate ? shot.dateText : nil
        isCard = details.style == .card
        switch details.style {
        case .none: return nil
        case .line:
            let settings = details.showsSettings ? [shot.iso, shot.focalLength, shot.correction, shot.aperture, shot.time].compactMap(\.self) : []
            let credit = [photographer.map { "Shot by \($0)" }, place].compactMap(\.self)
            first = [camera, credit.isEmpty ? nil : credit.joined(separator: ", ")].compactMap(\.self)
            second = [settings.isEmpty ? nil : settings.joined(separator: "   "), date].compactMap(\.self)
        case .card:
            func row(_ name: String, _ value: String?) -> String? { value.map { "\(name): \($0)".uppercased() } }
            first = [camera?.uppercased(), row("Shot by", photographer), row("Place", place)].compactMap(\.self)
            // The size alone isn't worth a card.
            let settings = details.showsSettings && shot.isKnown ? [row("Lens", shot.lens), row("Image size", shot.size), row("Focal length", shot.focalLength), row("Exposure time", shot.time),
                                                                    row("Aperture", shot.aperture), shot.iso?.replacingOccurrences(of: "ISO ", with: "ISO: ")].compactMap(\.self) : []
            second = settings + [row("Date", date)].compactMap(\.self)
        }
        if first.isEmpty, second.isEmpty { return nil }
    }

    /// For VoiceOver.
    public var text: String { (first + second).joined(separator: ", ") }
}
