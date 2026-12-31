import Foundation

/// The pattern behind the grain: 64 by 64 heights spread so evenly that specks never clump or line up
/// (void and cluster, Robert Ulichney 1993). It repeats without a seam.
struct Specks: Sendable {
    static let size = 64

    /// 0 to 1, row by row.
    let heights: [Float]
    /// For a share of the paper in 255ths, the height that leaves exactly that much covered.
    let levels: [Float]

    static let shared = Specks()

    private init() {
        let size = Self.size, count = size * size, reach = 6
        var bump: [Float] = []
        for y in -reach...reach { for x in -reach...reach { bump.append(exp(Float(-(x * x + y * y)) / (2 * 1.9 * 1.9))) } }
        var random = Generator(state: 7)
        var isOn = [Bool](repeating: false, count: count), crowd = [Float](repeating: 0, count: count), rank = [Int](repeating: 0, count: count)

        func set(_ place: Int, _ on: Bool) {
            isOn[place] = on
            let (row, column) = (place / size, place % size)
            var index = 0
            for y in -reach...reach {
                let line = ((row + y + size) % size) * size
                for x in -reach...reach {
                    crowd[line + (column + x + size) % size] += on ? bump[index] : -bump[index]
                    index += 1
                }
            }
        }
        /// The tightest cluster among the points that are on, or the largest gap among those that are off.
        func find(_ on: Bool) -> Int {
            var best = -1, value: Float = on ? -.infinity : .infinity
            for place in 0..<count where isOn[place] == on && (on ? crowd[place] > value : crowd[place] < value) { (best, value) = (place, crowd[place]) }
            return best
        }

        let first = count / 10
        var placed = 0
        while placed < first {
            let place = Int(random.next() % UInt64(count))
            if !isOn[place] { set(place, true); placed += 1 }
        }
        while true {
            let cluster = find(true)
            set(cluster, false)
            let gap = find(false)
            set(gap, true)
            if gap == cluster { break }
        }
        let (start, startCrowd) = (isOn, crowd)
        for number in (0..<first).reversed() { let place = find(true); rank[place] = number; set(place, false) }
        (isOn, crowd) = (start, startCrowd)
        for number in first..<count { let place = find(false); rank[place] = number; set(place, true) }
        let heights = rank.map { (Float($0) + 0.5) / Float(count) }
        self.heights = heights

        // The shader rounds the squares into hills, which changes how much lies below a height. Measure it.
        let steps = 4
        var samples: [Float] = []
        samples.reserveCapacity(count * steps * steps)
        func round(_ value: Float) -> Float { value * value * (3 - 2 * value) }
        for y in 0..<size {
            for x in 0..<size {
                let (right, below) = ((x + 1) % size, ((y + 1) % size) * size)
                let (a, b, c, d) = (heights[y * size + x], heights[y * size + right], heights[below + x], heights[below + right])
                for v in 0..<steps {
                    let down = round((Float(v) + 0.5) / Float(steps))
                    for u in 0..<steps {
                        let across = round((Float(u) + 0.5) / Float(steps))
                        samples.append((a + (b - a) * across) * (1 - down) + (c + (d - c) * across) * down)
                    }
                }
            }
        }
        samples.sort()
        levels = (0...255).map { samples[min($0 * samples.count / 255, samples.count - 1)] }
    }

    /// The same numbers every time, so a print looks the same tomorrow.
    private struct Generator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state >> 33
        }
    }
}
