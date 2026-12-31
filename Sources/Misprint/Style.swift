import MisprintPress
import SwiftUI

extension Color {
    init(_ light: Light) { let c = light.encoded; self.init(.sRGB, red: Double(c.x), green: Double(c.y), blue: Double(c.z)) }
    init(_ ink: Ink) { self.init(ink.light) }
    init(_ paper: Paper) { self.init(paper.light) }

    /// What the paper lies on.
    static let table = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(srgbRed: 0.082, green: 0.078, blue: 0.075, alpha: 1) : NSColor(srgbRed: 0.847, green: 0.835, blue: 0.812, alpha: 1) })
}

extension Font {
    /// Misprint's own voice: Apple's font at its widest and heaviest.
    static func poster(_ size: CGFloat) -> Font { .system(size: size, weight: .black).width(.expanded) }
}

/// Blocks of solid colour that give way a little when pressed.
struct BlockButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}
