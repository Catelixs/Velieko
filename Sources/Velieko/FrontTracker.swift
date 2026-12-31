import Foundation

/// Lets the pictures around one picture of a video decide together what stands in front, and moves them along with what
/// moves. Alone, every picture has a little doubt of its own, and then a curl or a gap in the hair would flicker.
enum FrontTracker {
    /// `mask`: how much is in front at each place; nil when nothing was found. `light`: the picture without colour.
    /// Both have the same size, rows from the top.
    struct Picture { let mask: [UInt8]?, light: [UInt8] }
    /// How much says "in front", out of how much, at each place.
    struct Votes { var yes: [Float], all: [Float] }

    /// The picture is cut in blocks; each is looked up in the others with a little of what is around it.
    private static let block = 16, half = 12
    /// So much difference in light says it is something else.
    private static let limit: Float = 24

    /// `sides`: the pictures before and after, the nearest first. All of the same size, at least a block wide and high.
    static func votes(_ own: Picture, _ sides: [[Picture]], _ width: Int, _ height: Int) -> Votes {
        let count = width * height
        var votes = Votes(yes: own.mask.map { $0.map(Float.init) } ?? [Float](repeating: 0, count: count), all: [Float](repeating: own.mask == nil ? 0 : 255, count: count))
        let wide = (width + block - 1) / block, high = (height + block - 1) / block
        // Nothing found in this picture: then everything the others see is worth a look.
        let first = own.mask == nil ? Picture(mask: [UInt8](repeating: 0, count: count), light: own.light) : own
        let doubt = doubtful([first] + sides.flatMap { $0 }, width, height, wide, high)
        for side in sides {
            // Things go on the way they went: the place in the last picture is the first guess for the next.
            var moves = [Move](repeating: Move(), count: wide * high)
            for other in side {
                own.light.withUnsafeBufferPointer { a in
                    other.light.withUnsafeBufferPointer { b in
                        let look = Look(a: a.baseAddress!, b: b.baseAddress!, width: width, height: height)
                        for n in moves.indices where doubt[n] {
                            let x = n % wide, y = n / wide
                            var near = [Move()]
                            if x > 0 { near.append(moves[n - 1]) }
                            if y > 0 { near.append(moves[n - wide]) }
                            if x < wide - 1 { near.append(moves[n + 1]) }
                            if y < high - 1 { near.append(moves[n + wide]) }
                            let found = look.find(min(x * block + block / 2, width - 1), min(y * block + block / 2, height - 1), moves[n], near)
                            moves[n] = found.move
                            guard let mask = other.mask else { continue }
                            let trust = max(0.02, 1 - found.difference / limit)
                            for row in y * block..<min((y + 1) * block, height) {
                                let there = min(max(row + found.move.y, 0), height - 1) * width
                                for column in x * block..<min((x + 1) * block, width) {
                                    let i = row * width + column, j = there + min(max(column + found.move.x, 0), width - 1)
                                    let difference = Float(max(0, abs(Int(a[i]) - Int(b[j])) - 4)), weight = trust * max(0.05, 1 - difference / limit)
                                    votes.yes[i] += weight * Float(mask[j])
                                    votes.all[i] += weight * 255
                                }
                            }
                        }
                    }
                }
            }
        }
        return votes
    }

    private struct Move: Equatable { var x = 0, y = 0 }

    /// Only the blocks where the pictures do not all say the same.
    private static func doubtful(_ pictures: [Picture], _ width: Int, _ height: Int, _ wide: Int, _ high: Int) -> [Bool] {
        var least = [UInt8](repeating: 255, count: wide * high), most = [UInt8](repeating: 0, count: wide * high)
        for mask in pictures.lazy.compactMap(\.mask) {
            mask.withUnsafeBufferPointer { mask in
                for y in stride(from: 0, to: height, by: 2) {
                    for x in stride(from: 0, to: width, by: 2) {
                        let n = y / block * wide + x / block, value = mask[y * width + x]
                        if value < least[n] { least[n] = value }
                        if value > most[n] { most[n] = value }
                    }
                }
            }
        }
        return least.indices.map { Int(most[$0]) > Int(least[$0]) + 40 }
    }

    /// Finds a piece of picture `a` in picture `b`.
    private struct Look {
        let a: UnsafePointer<UInt8>, b: UnsafePointer<UInt8>, width: Int, height: Int

        /// The best of the guesses, and from there step by step to where it fits even better.
        func find(_ x: Int, _ y: Int, _ guess: Move, _ near: [Move]) -> (move: Move, difference: Float) {
            var best = guess, least = difference(x, y, guess, .infinity)
            func attempt(_ move: Move) {
                guard move != best else { return }
                let now = difference(x, y, move, least)
                if now < least { (best, least) = (move, now) }
            }
            near.forEach(attempt)
            var step = 4
            while step > 0 {
                let from = best
                attempt(Move(x: from.x + step, y: from.y))
                attempt(Move(x: from.x - step, y: from.y))
                attempt(Move(x: from.x, y: from.y + step))
                attempt(Move(x: from.x, y: from.y - step))
                if best == from { step /= 2 }
            }
            return (best, least)
        }

        /// The average difference for each place; endless when it is more than `most` or falls outside the picture.
        private func difference(_ x: Int, _ y: Int, _ move: Move, _ most: Float) -> Float {
            let left = max(x - half, 0, -move.x), right = min(x + half, width, width - move.x)
            let top = max(y - half, 0, -move.y), bottom = min(y + half, height, height - move.y)
            guard right - left >= half / 2, bottom - top >= half / 2 else { return .infinity }
            // Every second row is enough.
            let places = (right - left) * ((bottom - top + 1) / 2), enough = most == .infinity ? Int.max : Int(most * Float(places)) + 1
            var sum = 0
            for row in stride(from: top, to: bottom, by: 2) {
                let one = a + row * width, two = b + (row + move.y) * width + move.x
                var line: Int32 = 0
                for i in left..<right { line &+= abs(Int32(one[i]) - Int32(two[i])) }
                sum += Int(line)
                if sum > enough { return .infinity }
            }
            return Float(sum) / Float(places)
        }
    }
}
