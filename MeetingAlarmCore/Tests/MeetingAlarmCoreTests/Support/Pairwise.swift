/// Pairwise (all-pairs) test rows: every value of each factor meets every
/// value of every other factor in at least one row. Most bugs need only one
/// or two particular values, so this finds them without the full product.
enum Pairwise {
    struct Pair: Hashable {
        let factorA: Int, valueA: Int, factorB: Int, valueB: Int
    }

    /// - Parameter sizes: how many values each factor has.
    /// - Returns: rows of value indices, one per factor. Always the same.
    static func rows(_ sizes: [Int]) -> [[Int]] {
        let all = allPairs(sizes)
        var uncovered = Set(all)
        var rows: [[Int]] = []
        for seed in all where uncovered.contains(seed) {
            var row = [Int?](repeating: nil, count: sizes.count)
            row[seed.factorA] = seed.valueA
            row[seed.factorB] = seed.valueB
            for factor in sizes.indices where row[factor] == nil {
                let gains = (0..<sizes[factor]).map { value in
                    sizes.indices.count { other in
                        guard let otherValue = row[other] else { return false }
                        return uncovered.contains(pair(factor, value, other, otherValue))
                    }
                }
                // Ties rotate through the values instead of favouring the first.
                let best = gains.max()!
                let candidates = gains.indices.filter { gains[$0] == best }
                row[factor] = candidates[rows.count % candidates.count]
            }
            let complete = row.map { $0! }
            uncovered.subtract(pairs(in: complete))
            rows.append(complete)
        }
        return rows
    }

    static func allPairs(_ sizes: [Int]) -> [Pair] {
        sizes.indices.flatMap { a in
            sizes.indices.dropFirst(a + 1).flatMap { b in
                (0..<sizes[a]).flatMap { x in (0..<sizes[b]).map { pair(a, x, b, $0) } }
            }
        }
    }

    static func pairs(in row: [Int]) -> [Pair] {
        row.indices.flatMap { a in row.indices.dropFirst(a + 1).map { pair(a, row[a], $0, row[$0]) } }
    }

    private static func pair(_ a: Int, _ x: Int, _ b: Int, _ y: Int) -> Pair {
        a < b ? Pair(factorA: a, valueA: x, factorB: b, valueB: y) : Pair(factorA: b, valueA: y, factorB: a, valueB: x)
    }
}
