import Foundation

public struct LabelledQuery: Sendable {
    public let kind: String
    public let query: String
    public let expected: String  // file name of the one relevant document
}

public struct Metrics: Sendable {
    public let count: Int
    public let recallAt5: Double
    public let meanReciprocalRank: Double

    /// `ranks` holds the 1-based position of the right file for each query, or nil if it was not returned.
    public init(ranks: [Int?]) {
        count = ranks.count
        let n = Double(max(ranks.count, 1))
        recallAt5 = Double(ranks.filter { ($0 ?? .max) <= 5 }.count) / n
        meanReciprocalRank = ranks.reduce(0) { $0 + ($1.map { 1 / Double($0) } ?? 0) } / n
    }
}

public enum Evaluation {
    public static func queries(from url: URL) throws -> [LabelledQuery] {
        try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map { row in
            let columns = row.split(separator: "\t").map(String.init)
            return LabelledQuery(kind: columns[0], query: columns[1], expected: columns[2])
        }
    }

    public static func ranks(_ queries: [LabelledQuery], mode: SearchMode, searcher: Searcher) async throws -> [Int?] {
        var ranks: [Int?] = []
        for item in queries {
            let results = try await searcher.search(item.query, mode: mode, limit: 50)
            let position = results.firstIndex { ($0.path as NSString).lastPathComponent == item.expected }
            ranks.append(position.map { $0 + 1 })
        }
        return ranks
    }
}
