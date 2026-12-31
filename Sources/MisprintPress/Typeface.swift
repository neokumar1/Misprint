import AppKit

/// The type of the words on a print. Every Mac has all of these.
public enum Typeface: String, Codable, CaseIterable, Sendable {
    case apple, wide, rounded, serif, mono, helvetica, futura, typewriter

    public var title: String { rawValue.capitalized }

    /// Strong is for the camera, the other one for everything else.
    public func font(_ size: Double, isStrong: Bool = false) -> NSFont {
        let apple = NSFont.systemFont(ofSize: size, weight: isStrong ? .bold : .regular)
        func cut(_ design: NSFontDescriptor.SystemDesign) -> NSFont { apple.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: size) } ?? apple }
        func named(_ regular: String, _ strong: String) -> NSFont { NSFont(name: isStrong ? strong : regular, size: size) ?? apple }
        return switch self {
        case .apple: apple
        case .wide: .systemFont(ofSize: size, weight: isStrong ? .black : .semibold, width: .expanded)
        case .rounded: cut(.rounded)
        case .serif: cut(.serif)
        case .mono: cut(.monospaced)
        case .helvetica: named("HelveticaNeue", "HelveticaNeue-Bold")
        case .futura: named("Futura-Medium", "Futura-Bold")
        case .typewriter: named("AmericanTypewriter", "AmericanTypewriter-Bold")
        }
    }
}
