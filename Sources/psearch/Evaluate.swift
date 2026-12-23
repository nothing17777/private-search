import Foundation
import PrivateSearchCore

extension CLI {
    static func seconds(_ duration: Duration) -> Double { duration / .seconds(1) }

    static func freshStore(in work: URL) throws -> Store {
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: work.path + "/index.sqlite" + suffix)
        }
        return try Store(path: work.path + "/index.sqlite")
    }

    static func evaluate(folder: URL, work: URL, verbose: Bool) async throws {
        let corpus = work.appendingPathComponent("corpus")
        try SampleMedia.buildCorpus(evaluationFolder: folder, output: corpus)
        let (store, embedder) = (try freshStore(in: work), try Embedder())
        try await store.addFolder(corpus.path)
        let clock = ContinuousClock()
        let start = clock.now
        _ = try await Indexer(store: store, embedder: embedder).run()
        let elapsed = seconds(clock.now - start)

        let counts = try await store.counts()
        let queries = try Evaluation.queries(from: folder.appendingPathComponent("queries.tsv"))
        print("\(counts.files) documents, \(counts.passages) passages, \(queries.count) queries")
        print(String(format: "indexed in %.1f s (includes OCR)\n", elapsed))

        let searcher = Searcher(store: store, embedder: embedder)
        var ranks: [SearchMode: [Int?]] = [:]
        for mode in SearchMode.allCases {
            ranks[mode] = try await Evaluation.ranks(queries, mode: mode, searcher: searcher)
        }

        print("| Queries | Ranking | recall@5 | MRR |\n|---|---|---|---|")
        // Some paraphrases turned out to share a word with their target. Keyword search finding the
        // target is the test for that, and the stricter group is reported on its own.
        let groups: [(String, (Int) -> Bool)] = [
            ("all", { _ in true }),
            ("keyword", { queries[$0].kind == "keyword" }),
            ("paraphrase", { queries[$0].kind == "paraphrase" }),
            ("paraphrase, no shared word", { queries[$0].kind == "paraphrase" && ranks[.keyword]![$0] == nil }),
            ("image and PDF", { queries[$0].kind == "image" }),
        ]
        for (name, belongs) in groups {
            let chosen = queries.indices.filter(belongs)
            for mode in [SearchMode.keyword, .vector, .combined] {
                let m = Metrics(ranks: chosen.map { ranks[mode]![$0] })
                print(String(format: "| %@ (%d) | %@ | %.3f | %.3f |", name, m.count, mode.rawValue,
                             m.recallAt5, m.meanReciprocalRank))
            }
        }

        if verbose {
            print("\nrank of the right file (keyword / vector / combined), - means not returned")
            for (i, item) in queries.enumerated() {
                let row = [SearchMode.keyword, .vector, .combined].map { ranks[$0]![i].map(String.init) ?? "-" }
                print("\(row.joined(separator: " / "))\t\(item.kind)\t\(item.query)")
            }
        }
    }
}
