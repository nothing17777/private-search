import Foundation
import PrivateSearchCore

let usage = """
    usage: psearch [--db <file>] <command>
      index <folder>...          add folders and bring the index up to date
      search [--mode combined|keyword|vector] <words>...
      status                     show folders, counts and files that could not be read
      samples <Eval folder> <output folder>
      eval <Eval folder> <work folder> [--verbose]
      bench <passage count> <work folder>
    """

@main
struct CLI {
    static func main() async {
        do {
            try await run(Array(CommandLine.arguments.dropFirst()))
        } catch {
            FileHandle.standardError.write(Data("error: \(error)\n".utf8))
            exit(1)
        }
    }

    /// Removes `name value` from the arguments and returns the value.
    static func option(_ name: String, from arguments: inout [String]) -> String? {
        guard let i = arguments.firstIndex(of: name), i + 1 < arguments.count else { return nil }
        let value = arguments[i + 1]
        arguments.removeSubrange(i...i + 1)
        return value
    }

    static func run(_ input: [String]) async throws {
        var arguments = input
        let database = option("--db", from: &arguments) ?? defaultDatabase
        let mode = option("--mode", from: &arguments).flatMap(SearchMode.init) ?? .combined
        guard let command = arguments.first else { print(usage); return }
        let rest = Array(arguments.dropFirst())

        switch command {
        case "index" where !rest.isEmpty:
            // Check before opening the store, so a typo does not create an empty index.
            for folder in rest {
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: folder, isDirectory: &isDirectory), isDirectory.boolValue
                else { throw ExtractionError(description: "not a folder: \(folder)") }
            }
            let (store, embedder) = (try Store(path: database), try Embedder())
            for folder in rest { try await store.addFolder(folder) }
            let s = try await Indexer(store: store, embedder: embedder).run()
            print("\(s.added) added, \(s.updated) updated, \(s.removed) removed, \(s.unchanged) unchanged, "
                  + "\(s.skipped) skipped, \(s.failed) failed")
            try await printStatus(store)
        case "search" where !rest.isEmpty:
            let searcher = Searcher(store: try Store(path: database), embedder: try Embedder())
            let results = try await searcher.search(rest.joined(separator: " "), mode: mode, limit: 5)
            if results.isEmpty { print("No matches.") }
            for (i, result) in results.enumerated() {
                print("\(i + 1). \(result.path)\(result.page.map { " (page \($0))" } ?? "")")
                print("   \(result.snippet.map(\.text).joined())")
                print("   \(result.reason)")
            }
        case "status":
            try await printStatus(try Store(path: database))
        case "samples" where rest.count == 2:
            try SampleMedia.buildCorpus(evaluationFolder: URL(fileURLWithPath: rest[0]),
                                        output: URL(fileURLWithPath: rest[1]))
        case "eval" where rest.count >= 2:
            try await evaluate(folder: URL(fileURLWithPath: rest[0]), work: URL(fileURLWithPath: rest[1]),
                               verbose: rest.contains("--verbose"))
        case "bench" where rest.count == 2:
            try await benchmark(passages: Int(rest[0]) ?? 1000, work: URL(fileURLWithPath: rest[1]))
        default:
            print(usage)
            exit(2)
        }
    }

    static var defaultDatabase: String {
        URL.applicationSupportDirectory.appendingPathComponent("private-search/index.sqlite").path
    }

    static func printStatus(_ store: Store) async throws {
        for folder in try await store.folders() { print("folder: \(folder)") }
        let counts = try await store.counts()
        print("\(counts.files) files, \(counts.passages) passages indexed")
        for problem in try await store.problems() { print("not indexed: \(problem.path): \(problem.note)") }
    }
}
