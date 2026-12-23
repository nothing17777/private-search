import Foundation
@testable import PrivateSearchCore

let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// A throwaway folder of documents with its own index, inside the build directory.
struct Sandbox {
    let root: String
    let documents: String
    let store: Store
    let embedder: Embedder

    init() async throws {
        let url = repository.appendingPathComponent(".build/test-tmp/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("docs"), withIntermediateDirectories: true)
        root = Scanner.canonical(url.path)
        documents = root + "/docs"
        store = try Store(path: root + "/index.sqlite")
        embedder = try Embedder()
        try await store.addFolder(documents)
    }

    func path(_ name: String) -> String { documents + "/" + name }

    func write(_ name: String, _ text: String) throws {
        try FileManager.default.createDirectory(
            atPath: (path(name) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try text.write(toFile: path(name), atomically: true, encoding: .utf8)
    }

    @discardableResult
    func index() async throws -> IndexSummary {
        try await Indexer(store: store, embedder: embedder).run()
    }

    func search(_ query: String, mode: SearchMode = .combined) async throws -> [String] {
        try await Searcher(store: store, embedder: embedder).search(query, mode: mode)
            .map { ($0.path as NSString).lastPathComponent }
    }

    func cleanUp() { try? FileManager.default.removeItem(atPath: root) }
}
