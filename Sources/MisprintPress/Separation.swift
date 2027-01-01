import Dispatch
import simd

// How a photo becomes inks. The method is Overprint's (https://github.com/chuwd19/overprint, see THIRD-PARTY.txt).
//
// A dot that covers part of the paper reflects that part of the light, and inks are printed one after
// another, each on the result of the last. Going backwards from a colour to the amount of each ink has
// no formula, so this starts with a good guess and corrects it four times. The GPU runs the same steps
// for every pixel (see `split` in Shaders.swift).

/// The amounts of up to four inks, from 0 to 1.
public typealias Amounts = SIMD4<Float>

public struct Separation: Sendable {
    let paper: Light, inks: [Ink]
    private let colors: [Light]

    /// The eye notices wrong brightness before wrong colour, so errors should end up in the colour.
    static let weight = Light(0.26, 0.62, 0.12)

    public init(_ inks: [Ink], on paper: Paper) { self.init(inks, on: paper.light) }

    init(_ inks: [Ink], on paper: Light) {
        (self.inks, self.paper) = (inks, paper)
        colors = inks.map { simd_min($0.light, Light(repeating: 1 - 0.0035)) }
    }

    /// The colour these amounts give on the paper.
    public func color(_ amounts: Amounts) -> Light {
        var result = paper
        for (index, ink) in inks.enumerated() { result = ink.printed(on: result, coverage: amounts[index]) }
        return result
    }

    /// The amounts that come closest to a colour.
    public func amounts(for target: Light) -> Amounts {
        let count = inks.count
        func dot(_ index: Int, on base: Light) -> Light { simd_mix(base * colors[index], colors[index], Light(repeating: inks[index].hiding)) }

        var steps = simd_float4x3()
        for index in 0..<count { steps[index] = dot(index, on: paper) - paper }
        var amounts = simd_clamp(solve(steps, toward: target - paper), .zero, .one)

        for _ in 0..<4 {
            var result = paper, layers = simd_float4x3(), passed = simd_float4x3()
            for index in 0..<count {
                layers[index] = dot(index, on: result) - result
                passed[index] = 1 - amounts[index] * (1 - (1 - inks[index].hiding) * colors[index])
                result += amounts[index] * layers[index]
            }
            let scale = 1 / simd_max(result, Light(repeating: 0.004))
            var above = scale
            for index in (0..<count).reversed() {
                steps[index] = layers[index] * above
                above *= passed[index]
            }
            let change = solve(steps, toward: (target - result) * scale)
            amounts = simd_clamp(amounts + simd_clamp(change, Amounts(repeating: -0.6), Amounts(repeating: 0.6)), .zero, .one)
        }
        return amounts
    }

    /// Weighted least squares with a little damping, so similar inks don't fight each other.
    private func solve(_ steps: simd_float4x3, toward target: Light) -> Amounts {
        var matrix = matrix_identity_float4x4, goal = Amounts.zero, sum: Float = 0
        for row in inks.indices {
            goal[row] = simd_dot(Self.weight * steps[row], target)
            for column in inks.indices { matrix[column][row] = simd_dot(Self.weight * steps[row], steps[column]) }
            sum += matrix[row][row]
        }
        for index in inks.indices { matrix[index][index] += max(sum * 1e-3, 1e-6) }
        return matrix.inverse * goal
    }
}

// MARK: - Choosing inks

extension Separation {
    /// Inks that suit a photo: close to its colours, but preferring sets that make a good poster, with one
    /// dark ink for the drawing and bright ones far apart on the colour wheel.
    public static func inks(for colors: [Light], on paper: Paper, count: Int) -> [Ink] {
        let paper = paper.light
        // An ink that only lightens the paper would be chosen for highlights, which should be bare paper.
        let choices = Ink.all.filter { paper.luminance < 0.45 || $0.printed(on: paper).luminance < paper.luminance - 0.01 }
        func some(_ step: Int) -> [Light] { stride(from: 0, to: colors.count, by: step).map { colors[$0] } }
        let few = some(max(colors.count / 50, 1)), more = some(max(colors.count / 150, 1)), most = some(max(colors.count / 450, 1))

        @Sendable func cost(_ inks: [Ink], _ colors: [Light]) -> Float {
            let separation = Separation(inks, on: paper)
            let error = colors.reduce(Float(0)) { sum, color in
                sum + simd_distance_squared(color.lab, separation.color(separation.amounts(for: color)).lab)
            } / Float(max(colors.count, 1))
            return error * (1 + 2.5 * dullness(inks, on: paper))
        }
        func best(_ sets: [[Ink]]) -> (inks: [Ink], cost: Float) {
            func ranked(_ sets: [[Ink]], _ colors: [Light]) -> [([Ink], Float)] {
                // Every set is on its own, so all cores can work on them.
                let costs = [Float](unsafeUninitializedCapacity: sets.count) { buffer, count in
                    nonisolated(unsafe) let places = buffer
                    DispatchQueue.concurrentPerform(iterations: sets.count) { places.initializeElement(at: $0, to: cost(sets[$0], colors)) }
                    count = sets.count
                }
                return zip(sets, costs).sorted { $0.1 < $1.1 }
            }
            let good = ranked(sets, few).prefix(40).map(\.0), better = ranked(good, more).prefix(8).map(\.0)
            let winner = ranked(better, most)[0]
            return (winner.0, winner.1)
        }

        var winner: (inks: [Ink], cost: Float)
        if count == 1 {
            winner = best(choices.map { [$0] })
        } else {
            winner = best(choices.indices.flatMap { a in choices.indices.dropFirst(a + 1).map { [choices[a], choices[$0]] } })
            while winner.inks.count < count {
                let inks = winner.inks
                winner = best(choices.filter { !inks.contains($0) }.map { inks + [$0] })
                // An early choice can turn out wrong once there's another ink.
                for place in winner.inks.indices {
                    let inks = winner.inks
                    let swap = best(choices.filter { !inks.contains($0) }.map { ink in var set = inks; set[place] = ink; return set })
                    if swap.cost < winner.cost { winner = swap }
                }
            }
        }
        return winner.inks.sorted { $0.light.luminance < $1.light.luminance }
    }

    /// 0 for a classic poster set. It grows as a set gets pale, muddy or all alike.
    private static func dullness(_ inks: [Ink], on paper: Light) -> Float {
        let labs = inks.map(\.light.lab), colors = labs.filter { hypot($0.y, $0.z) > 0.06 }, darkness = labs.map(\.x)
        var result = max(0, darkness.min()! - 0.5) * 2.5
        if colors.count > 1 {
            var gap = Float.pi
            for a in colors.indices {
                for b in colors.indices.dropFirst(a + 1) {
                    let turn = abs(atan2(colors[a].z, colors[a].y) - atan2(colors[b].z, colors[b].y))
                    gap = min(gap, min(turn, 2 * .pi - turn))
                }
            }
            result += max(0, 1 - gap / (colors.count == 2 ? 0.75 * .pi : 0.55 * .pi))
        }
        if !colors.isEmpty { result += max(0, 1 - colors.map { hypot($0.y, $0.z) }.reduce(0, +) / Float(colors.count) / 0.16) }
        result += 0.6 * Float(max(labs.count - colors.count - 1, 0))
        if inks.count > 1 {
            result += max(0, 0.28 - (darkness.max()! - darkness.min()!)) * 2.5
            let solid = Separation(inks, on: paper).color(.one).lab
            if solid.x > 0.35, solid.x < 0.65, hypot(solid.y, solid.z) < 0.08 { result += 0.6 }
        }
        return result
    }
}
