import Foundation
import PrivateSearchCore

/// Deterministic, so every run indexes the same text.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64 = 42
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension CLI {
    static func benchmark(passages target: Int, work: URL) async throws {
        let words = """
            account bread bridge budget camera class cloud coffee concert deadline design dinner doctor engine exam
            flight garden grade guitar harbor invoice journey kitchen lecture library market matrix meeting memory
            museum network notebook office orange package paper pencil planet project receipt recipe rent report
            river schedule season server signal station student summer syllabus system table teacher ticket train
            travel update valley window winter
            """.split(whereSeparator: \.isWhitespace).map(String.init)
        var random = SeededGenerator()
        func sentence() -> String {
            (0..<Int.random(in: 8...14, using: &random))
                .map { _ in words.randomElement(using: &random)! }.joined(separator: " ") + ". "
        }

        let corpus = work.appendingPathComponent("corpus")
        try? FileManager.default.removeItem(at: corpus)
        try FileManager.default.createDirectory(at: corpus, withIntermediateDirectories: true)
        var written = 0, files = 0
        while written < target {
            var text = ""
            // About ten passages per file.
            while Chunker.split(text).count < min(10, target - written) { text += sentence() }
            written += Chunker.split(text).count
            try text.write(to: corpus.appendingPathComponent("note-\(files).txt"), atomically: true, encoding: .utf8)
            files += 1
        }

        let (store, embedder) = (try freshStore(in: work), try Embedder())
        try await store.addFolder(corpus.path)
        let indexer = Indexer(store: store, embedder: embedder)
        let clock = ContinuousClock()
        var start = clock.now
        _ = try await indexer.run()
        let indexing = seconds(clock.now - start)
        start = clock.now
        _ = try await indexer.run()
        let rescan = seconds(clock.now - start)
        let counts = try await store.counts()
        print("\(counts.files) files, \(counts.passages) passages")
        print(String(format: "index: %.1f s (%.0f passages/s); unchanged rescan: %.3f s",
                     indexing, Double(counts.passages) / indexing, rescan))

        let searcher = Searcher(store: store, embedder: embedder)
        // Queries use the corpus's own words, so each one matches many passages: a hard case for keyword search.
        let queries = (0..<40).map { _ in
            (0..<3).map { _ in words.randomElement(using: &random)! }.joined(separator: " ")
        }
        start = clock.now
        _ = try await searcher.search("first search loads the vectors")
        print(String(format: "first search (loads vectors): %.1f ms", seconds(clock.now - start) * 1000))
        for mode in [SearchMode.keyword, .vector, .combined] {
            var times: [Double] = []
            for _ in 0..<3 {
                for query in queries {
                    let begin = clock.now
                    _ = try await searcher.search(query, mode: mode)
                    times.append(seconds(clock.now - begin) * 1000)
                }
            }
            times.sort()
            print(String(format: "%@ search: median %.1f ms, p95 %.1f ms (%d runs)", mode.rawValue,
                         times[times.count / 2], times[times.count * 95 / 100], times.count))
        }
    }
}
