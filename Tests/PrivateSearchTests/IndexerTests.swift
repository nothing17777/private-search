import Foundation
import Testing
@testable import PrivateSearchCore

@Suite struct IndexerTests {
    @Test func addsSkipsUpdatesRenamesAndDeletes() async throws {
        let box = try await Sandbox()
        defer { box.cleanUp() }
        try box.write("a.txt", "giraffes eat acacia leaves")
        try box.write("nested/b.md", "submarines dive deep")
        #expect(try await box.index() == IndexSummary(added: 2))
        #expect(try await box.index() == IndexSummary(unchanged: 2))

        try box.write("a.txt", "penguins huddle for warmth in winter")
        #expect(try await box.index() == IndexSummary(updated: 1, unchanged: 1))
        #expect(try await box.search("giraffes", mode: .keyword).isEmpty)
        #expect(try await box.search("penguins", mode: .keyword) == ["a.txt"])

        try FileManager.default.moveItem(atPath: box.path("a.txt"), toPath: box.path("c.txt"))
        #expect(try await box.index() == IndexSummary(added: 1, removed: 1, unchanged: 1))
        #expect(try await box.search("penguins", mode: .keyword) == ["c.txt"])

        try FileManager.default.removeItem(atPath: box.path("nested"))
        #expect(try await box.index() == IndexSummary(removed: 1, unchanged: 1))
        #expect(try await box.search("submarines", mode: .keyword).isEmpty)
    }

    @Test func reportsProblemFilesAndRetriesUnreadableOnes() async throws {
        let box = try await Sandbox()
        defer { box.cleanUp() }
        try box.write("empty.txt", "")
        try box.write("huge.txt", String(repeating: "word ", count: 1_100_000))
        try box.write("locked.txt", "walrus")
        try Data([0, 1, 2]).write(to: URL(fileURLWithPath: box.path("binary.txt")))
        try Data("not a pdf".utf8).write(to: URL(fileURLWithPath: box.path("broken.pdf")))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: box.path("locked.txt"))

        #expect(try await box.index() == IndexSummary(skipped: 2, failed: 3))
        #expect(try await box.store.problems().count == 5)

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: box.path("locked.txt"))
        #expect(try await box.index() == IndexSummary(updated: 1, unchanged: 2, failed: 2))
        #expect(try await box.search("walrus", mode: .keyword) == ["locked.txt"])
    }

    @Test func ignoresHiddenFilesLinksAndUnknownTypes() async throws {
        let box = try await Sandbox()
        defer { box.cleanUp() }
        try box.write(".secret.txt", "hidden")
        try box.write("node_modules/x.js", "dependency")
        try box.write("movie.mov", "video")
        try FileManager.default.createSymbolicLink(atPath: box.path("loop"), withDestinationPath: box.documents)
        #expect(try await box.index() == IndexSummary())
    }

    @Test func keepsTheIndexWhenAFolderIsTemporarilyUnavailable() async throws {
        let box = try await Sandbox()
        defer { box.cleanUp() }
        try box.write("sub/a.txt", "narwhal")

        try await box.index()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: box.path("sub"))
        #expect(try await box.index().removed == 0)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: box.path("sub"))

        // The whole chosen folder disappearing looks like an unplugged drive.
        try FileManager.default.moveItem(atPath: box.documents, toPath: box.root + "/away")
        #expect(try await box.index().removed == 0)
        #expect(try await box.search("narwhal", mode: .keyword) == ["a.txt"])

        try await box.store.removeFolder(box.documents)
        #expect(try await box.search("narwhal").isEmpty)
    }

    @Test func cancellingKeepsFinishedFilesAndTheNextRunCompletes() async throws {
        let box = try await Sandbox()
        defer { box.cleanUp() }
        for i in 0..<12 { try box.write("\(i).txt", "note number \(i)") }
        let indexer = Indexer(store: box.store, embedder: box.embedder, maxConcurrent: 1)

        let run = Task {
            try await indexer.run { update in
                if update.done == 3 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        await #expect(throws: CancellationError.self) { try await run.value }
        #expect(try await box.store.counts().files == 3)
        #expect(try await box.index() == IndexSummary(added: 9, unchanged: 3))
    }
}

@Suite struct SearchTests {
    @Test func findsByWordsAndByMeaningAndSaysWhy() async throws {
        let box = try await Sandbox()
        defer { box.cleanUp() }
        try box.write("pets.txt", "Feed the kitten twice a day and clean its litter box.")
        try box.write("money.txt", "The central bank raised interest rates to slow inflation.")
        try box.write("car.txt", "Change the engine oil and rotate the tires.")
        try await box.index()

        #expect(try await box.search("tires", mode: .keyword) == ["car.txt"])
        #expect(try await box.search("caring for a young cat", mode: .vector).first == "pets.txt")

        let results = try await Searcher(store: box.store, embedder: box.embedder).search("engine oil")
        let top = try #require(results.first)
        #expect(top.path == box.path("car.txt"))
        #expect(top.keywordRank == 1)
        #expect(top.matchedWords.joined(separator: " ") == "engine oil")
        #expect(top.reason.contains("words: ") && top.reason.contains("meaning: "))
    }

    @Test func oneResultPerFileEvenWithManyPassages() async throws {
        let box = try await Sandbox()
        defer { box.cleanUp() }
        try box.write("long.txt", String(repeating: "The lighthouse keeper wrote in a journal. ", count: 80))
        try await box.index()
        #expect(try await box.store.counts().passages > 3)
        #expect(try await box.search("lighthouse") == ["long.txt"])
    }
}

@Suite struct EvaluationDataTests {
    @Test func everyQueryPointsAtADocument() throws {
        let folder = repository.appendingPathComponent("Eval")
        let queries = try Evaluation.queries(from: folder.appendingPathComponent("queries.tsv"))
        var names = Set(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("corpus").path))
        let rendered = try String(contentsOf: folder.appendingPathComponent("rendered.tsv"), encoding: .utf8)
        names.formUnion(rendered.split(separator: "\n").map { String($0.prefix { $0 != "\t" }) })
        #expect(queries.count == 40)
        #expect(names.count == 61)
        #expect(queries.allSatisfy { names.contains($0.expected) })
    }
}
