import Foundation

public enum SearchMode: String, Sendable, CaseIterable {
    case combined, keyword, vector
}

public struct SearchResult: Sendable, Identifiable, Equatable {
    public var id: String { path }
    public let path: String
    public let page: Int?
    public let snippet: [Snippet.Piece]
    public let score: Double
    public let keywordRank: Int?
    public let vectorRank: Int?
    public let similarity: Float?
    public let matchedWords: [String]

    /// A sentence telling the user why this file is in the list.
    public var reason: String {
        var parts: [String] = []
        if let keywordRank { parts.append("words: \(matchedWords.joined(separator: ", ")) (#\(keywordRank))") }
        if let vectorRank, let similarity {
            parts.append("meaning: \(String(format: "%.2f", similarity)) similarity (#\(vectorRank))")
        }
        return "Matched " + parts.joined(separator: " · ")
    }
}

public enum Query {
    private static let stopWords: Set<String> = [
        "a", "am", "an", "and", "are", "at", "be", "by", "can", "do", "does", "for", "from", "how", "i", "in",
        "is", "it", "my", "of", "on", "or", "our", "s", "t", "that", "the", "this", "to", "was", "we", "what",
        "when", "where", "which", "while", "why", "with", "you", "your",
    ]

    /// An FTS5 expression matching any meaningful word. Each word is quoted, so punctuation
    /// typed by the user can never be read as query syntax.
    public static func ftsExpression(_ query: String) -> String? {
        let words = query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let useful = words.filter { !stopWords.contains($0) }
        let chosen = useful.isEmpty ? words : useful
        return chosen.isEmpty ? nil : chosen.map { "\"\($0)\"" }.joined(separator: " OR ")
    }
}

public enum Fusion {
    /// Reciprocal rank fusion: an item scores 1 / (k + rank) in each list it appears in. It uses only
    /// positions, so BM25 scores and cosine similarities never need to share a scale.
    public static func reciprocalRank<ID: Hashable & Comparable>(_ lists: [[ID]], k: Double = 60)
        -> [(id: ID, score: Double)] {
        var scores: [ID: Double] = [:]
        for list in lists {
            for (position, id) in list.enumerated() { scores[id, default: 0] += 1 / (k + Double(position + 1)) }
        }
        return scores.map { (id: $0.key, score: $0.value) }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.id < $1.id }
    }
}

public struct Searcher: Sendable {
    let store: Store
    let embedder: Embedder
    /// How many files each ranking contributes to the fusion.
    private let depth = 50

    public init(store: Store, embedder: Embedder) {
        self.store = store
        self.embedder = embedder
    }

    public func search(_ query: String, mode: SearchMode = .combined, limit: Int = 20) async throws -> [SearchResult] {
        var keyword: [KeywordHit] = []
        let match = Query.ftsExpression(query)
        if mode != .vector, let match {
            var seen: Set<Int64> = []
            // Several passages may come from one file, so ask for more than `depth` and keep each file's best.
            keyword = try await store.keywordHits(match: match, limit: depth * 10)
                .filter { seen.insert($0.fileID).inserted }
            keyword = Array(keyword.prefix(depth))
        }
        var vector: [VectorHit] = []
        if mode != .keyword, let queryVector = await embedder.vector(for: query) {
            vector = try await store.vectorHits(query: queryVector, limit: depth)
        }

        let ranked = Fusion.reciprocalRank([keyword.map(\.fileID), vector.map(\.fileID)])
        var results: [SearchResult] = []
        for entry in ranked.prefix(limit) {
            let k = keyword.firstIndex { $0.fileID == entry.id }
            let v = vector.firstIndex { $0.fileID == entry.id }
            // Show the passage with the typed words if there is one, else the closest in meaning.
            guard let id = k.map({ keyword[$0].passageID }) ?? v.map({ vector[$0].passageID }),
                  let passage = try await store.passage(id: id) else { continue }
            var marked = passage.text
            if k != nil, let match, let highlighted = try await store.highlighted(passageID: id, match: match) {
                marked = highlighted
            }
            results.append(SearchResult(
                path: passage.path, page: passage.page, snippet: Snippet.make(marked: marked), score: entry.score,
                keywordRank: k.map { $0 + 1 }, vectorRank: v.map { $0 + 1 }, similarity: v.map { vector[$0].similarity },
                matchedWords: Snippet.matchedWords(marked: marked)))
        }
        return results
    }
}
