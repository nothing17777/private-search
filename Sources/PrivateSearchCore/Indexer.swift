import Foundation

public struct IndexProgress: Sendable {
    public let done: Int
    public let total: Int
    public let current: String
}

public struct IndexSummary: Sendable, Equatable {
    public var added = 0, updated = 0, removed = 0, unchanged = 0, skipped = 0, failed = 0
}

/// Brings the store up to date with the chosen folders.
public struct Indexer: Sendable {
    private struct Extracted: Sendable {
        let file: ScannedFile
        var passages: [(text: String, page: Int?)] = []
        var status = FileRecord.Status.indexed
        var note: String?
    }

    let store: Store
    let embedder: Embedder
    let maxConcurrent: Int

    public init(store: Store, embedder: Embedder, maxConcurrent: Int = 4) {
        self.store = store
        self.embedder = embedder
        self.maxConcurrent = max(1, maxConcurrent)
    }

    public func run(progress: @Sendable (IndexProgress) async -> Void = { _ in }) async throws -> IndexSummary {
        try await store.useModel(revision: embedder.revision)
        let folders = try await store.folders()
        let scan = try Scanner.scan(folders)
        let known = try await store.fileStates()

        var summary = IndexSummary()
        let gone = known.keys.filter { path in
            scan.files[path] == nil && !scan.unreadable.contains { Scanner.isInside(path, $0) }
        }
        try await store.remove(paths: gone)
        summary.removed = gone.count

        let changed = scan.files.values.filter { file in
            guard let old = known[file.path] else { return true }
            return old.modified != file.state.modified || old.size != file.state.size
        }.sorted { $0.path < $1.path }
        summary.unchanged = scan.files.count - changed.count

        // At most `maxConcurrent` files are being read at once; each finished one makes room for the next.
        try await withThrowingTaskGroup(of: Extracted.self) { group in
            var waiting = changed.makeIterator()
            for _ in 0..<maxConcurrent {
                if let file = waiting.next() { group.addTask { try await Self.extract(file) } }
            }
            var done = 0
            while let item = try await group.next() {
                try Task.checkCancellation()
                try await save(item)
                switch item.status {
                case .indexed: if known[item.file.path] == nil { summary.added += 1 } else { summary.updated += 1 }
                case .skipped: summary.skipped += 1
                case .failed: summary.failed += 1
                }
                done += 1
                await progress(IndexProgress(done: done, total: changed.count, current: item.file.path))
                if let file = waiting.next() { group.addTask { try await Self.extract(file) } }
            }
        }
        return summary
    }

    /// Reading, OCR and splitting. Runs in parallel; only cancellation is allowed to escape.
    private static func extract(_ file: ScannedFile) async throws -> Extracted {
        try Task.checkCancellation()
        var result = Extracted(file: file)
        if file.state.size > file.kind.byteLimit {
            result.status = .skipped
            result.note = "too large (limit \(file.kind.byteLimit / 1_000_000) MB)"
            return result
        }
        do {
            for page in try await Extractor.extract(path: file.path, kind: file.kind) {
                result.passages += Chunker.split(page.text).map { ($0, page.page) }
            }
            if result.passages.isEmpty {
                result.status = .skipped
                result.note = "no text found"
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            result.status = .failed
            result.note = (error as? ExtractionError)?.description ?? error.localizedDescription
        }
        return result
    }

    private func save(_ item: Extracted) async throws {
        var passages: [NewPassage] = []
        for passage in item.passages {
            try Task.checkCancellation()
            let vector = await embedder.vector(for: passage.text)
            passages.append(NewPassage(text: passage.text, page: passage.page, vector: vector))
        }
        // A failed file gets an impossible timestamp so it is retried next run: fixing
        // its permissions would not change the real one.
        let state = item.status == .failed ? FileState(modified: -1, size: item.file.state.size) : item.file.state
        try await store.save(
            FileRecord(path: item.file.path, state: state, status: item.status, note: item.note), passages: passages)
    }
}
