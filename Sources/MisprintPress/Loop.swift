import Foundation

/// Hand-printed animation: the same picture printed twelve times, never quite in the same place.
public enum Loop {
    public static let frameCount = 12, framesPerSecond = 12

    /// How one print differs from the one before it.
    public struct Frame: Equatable, Sendable {
        /// Moves each ink, measured against the long side of the paper.
        var wobbles: [SIMD2<Float>]
        /// Moves each ink's pattern, in specks or squares.
        var shifts: [SIMD2<Float>]
        var seed: Float

        public static let still = Frame(wobbles: Array(repeating: .zero, count: 4), shifts: Array(repeating: .zero, count: 4), seed: 0)
    }

    /// How far an ink strays from where you put it.
    static let reach: Float = 0.0016

    /// Frame 12 is frame 0 again. Each ink jumps around a small circle in equal steps that close after
    /// twelve, so no step is bigger than another, the one from the last frame to the first included.
    public static func frame(_ number: Int) -> Frame {
        let index = ((number % frameCount) + frameCount) % frameCount
        let turns: [Float] = [5, 7, 5, 7], starts: [Float] = [0, 0.3, 0.55, 0.8]
        let wobbles = (0..<4).map { ink in
            let angle = (turns[ink] * Float(index) / Float(frameCount) + starts[ink]) * 2 * .pi
            return SIMD2(cos(angle), sin(angle)) * reach
        }
        // Whole numbers, so squares stay on their grid.
        let shifts = (0..<4).map { ink in SIMD2(Float((index * 5 + ink * 3) % 12), Float((index * 7 + ink * 5) % 12)) }
        return Frame(wobbles: wobbles, shifts: shifts, seed: Float(index))
    }
}
