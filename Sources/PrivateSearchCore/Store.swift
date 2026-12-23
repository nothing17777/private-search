import Foundation

public struct FileState: Sendable {
    public let modified: Double
    public let size: Int
}

public struct FileRecord: Sendable {
    public enum Status: String, Sendable { case indexed, skipped, failed }
    public let path: String
    public let state: FileState
    public let status: Status
    public let note: String?
}

public struct NewPassage: Sendable {
    public let text: String
    public let page: Int?
    public let vector: [Float]?
}

public struct KeywordHit: Sendable {
    public let passageID: Int64
    public let fileID: Int64
}

public struct VectorHit: Sendable {
    public let passageID: Int64
    public let fileID: Int64
    public let similarity: Float
}

public struct StoredPassage: Sendable {
    public let path: String
    public let text: String
    public let page: Int?
}

/// All persistent state. An actor, so the indexer and searches can share one SQLite connection safely.
public actor Store {
    private let db: SQLiteDatabase
    /// Every vector in one contiguous matrix, built on first search and dropped on any write.
    private var cache: (passages: [Int64], files: [Int64], matrix: [Float])?

    public init(path: String) throws {
        let directory = (path as NSString).deletingLastPathComponent
        if !directory.isEmpty {
            // The index holds the text of the user's files, so only the user may read it.
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        db = try SQLiteDatabase(path: path)
        try db.script("""
            PRAGMA journal_mode = WAL;
            PRAGMA foreign_keys = ON;
            PRAGMA secure_delete = ON;
            CREATE TABLE IF NOT EXISTS folders (path TEXT PRIMARY KEY);
            CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS files (
                id INTEGER PRIMARY KEY, path TEXT NOT NULL UNIQUE, modified REAL NOT NULL,
                size INTEGER NOT NULL, status TEXT NOT NULL, note TEXT);
            CREATE TABLE IF NOT EXISTS passages (
                id INTEGER PRIMARY KEY, file_id INTEGER NOT NULL REFERENCES files(id) ON DELETE CASCADE,
                page INTEGER, text TEXT NOT NULL, vector BLOB);
            CREATE INDEX IF NOT EXISTS passages_by_file ON passages(file_id);
            CREATE VIRTUAL TABLE IF NOT EXISTS passages_fts USING fts5(
                text, content='passages', content_rowid='id', tokenize='porter unicode61');
            CREATE TRIGGER IF NOT EXISTS passages_added AFTER INSERT ON passages BEGIN
                INSERT INTO passages_fts(rowid, text) VALUES (new.id, new.text);
            END;
            CREATE TRIGGER IF NOT EXISTS passages_removed AFTER DELETE ON passages BEGIN
                INSERT INTO passages_fts(passages_fts, rowid, text) VALUES ('delete', old.id, old.text);
            END;
            """)
        // Deleted words must also leave the full-text index, not just the tables.
        try db.run("INSERT INTO passages_fts(passages_fts, rank) VALUES ('secure-delete', 1)")
    }

    /// Vectors from different model revisions cannot be compared, so a change forces a fresh index.
    public func useModel(revision: Int) throws {
        var stored: String?
        try db.run("SELECT value FROM meta WHERE key = 'model'") { stored = $0.text(0) }
        guard stored != String(revision) else { return }
        try db.transaction {
            try db.run("DELETE FROM files")
            try db.run("INSERT OR REPLACE INTO meta VALUES ('model', ?)", [.text(String(revision))])
        }
        cache = nil
    }

    // MARK: Folders

    public func folders() throws -> [String] {
        var result: [String] = []
        try db.run("SELECT path FROM folders ORDER BY path") { result.append($0.text(0)) }
        return result
    }

    public func addFolder(_ path: String) throws {
        try db.run("INSERT OR IGNORE INTO folders VALUES (?)", [.text(Scanner.canonical(path))])
    }

    /// Forgets the folder and everything only it covered.
    public func removeFolder(_ path: String) throws {
        try db.run("DELETE FROM folders WHERE path = ?", [.text(path)])
        let remaining = try folders()
        let orphans = try fileStates().keys.filter { file in !remaining.contains { Scanner.isInside(file, $0) } }
        try remove(paths: orphans)
    }

    // MARK: Files

    public func fileStates() throws -> [String: FileState] {
        var result: [String: FileState] = [:]
        try db.run("SELECT path, modified, size FROM files") {
            result[$0.text(0)] = FileState(modified: $0.double(1), size: Int($0.int(2)))
        }
        return result
    }

    /// Replaces one file and its passages in a single transaction, so a cancelled run never leaves half a file.
    public func save(_ file: FileRecord, passages: [NewPassage] = []) throws {
        try db.transaction {
            try db.run("DELETE FROM files WHERE path = ?", [.text(file.path)])
            try db.run("INSERT INTO files (path, modified, size, status, note) VALUES (?, ?, ?, ?, ?)", [
                .text(file.path), .double(file.state.modified), .int(Int64(file.state.size)),
                .text(file.status.rawValue), file.note.map(SQLValue.text) ?? .null,
            ])
            let fileID = db.lastInsertedID
            for passage in passages {
                try db.run("INSERT INTO passages (file_id, page, text, vector) VALUES (?, ?, ?, ?)", [
                    .int(fileID), passage.page.map { .int(Int64($0)) } ?? .null, .text(passage.text),
                    passage.vector.map { .blob(Vectors.encode($0)) } ?? .null,
                ])
            }
        }
        cache = nil
    }

    public func remove(paths: [String]) throws {
        guard !paths.isEmpty else { return }
        try db.transaction {
            for path in paths { try db.run("DELETE FROM files WHERE path = ?", [.text(path)]) }
        }
        cache = nil
    }

    /// Files that could not be indexed, with the reason.
    public func problems() throws -> [(path: String, note: String)] {
        var result: [(String, String)] = []
        try db.run("SELECT path, note FROM files WHERE note IS NOT NULL ORDER BY path") {
            result.append(($0.text(0), $0.text(1)))
        }
        return result
    }

    public func counts() throws -> (files: Int, passages: Int) {
        var result = (0, 0)
        try db.run("SELECT (SELECT COUNT(*) FROM files WHERE status = 'indexed'), (SELECT COUNT(*) FROM passages)") {
            result = (Int($0.int(0)), Int($0.int(1)))
        }
        return result
    }

    // MARK: Search

    /// Best passages first, by FTS5's BM25 (lower is better).
    public func keywordHits(match: String, limit: Int) throws -> [KeywordHit] {
        var hits: [KeywordHit] = []
        try db.run("""
            SELECT p.id, p.file_id FROM passages_fts JOIN passages p ON p.id = passages_fts.rowid
            WHERE passages_fts MATCH ? ORDER BY bm25(passages_fts), p.id LIMIT ?
            """, [.text(match), .int(Int64(limit))]) {
            hits.append(KeywordHit(passageID: $0.int(0), fileID: $0.int(1)))
        }
        return hits
    }

    /// The passage with matched words wrapped in \u{2} and \u{3}. Only fetched for results that are
    /// shown, because highlighting every match made common words slow.
    public func highlighted(passageID: Int64, match: String) throws -> String? {
        var result: String?
        try db.run("""
            SELECT highlight(passages_fts, 0, char(2), char(3)) FROM passages_fts
            WHERE passages_fts MATCH ? AND rowid = ?
            """, [.text(match), .int(passageID)]) { result = $0.text(0) }
        return result
    }

    /// The closest passage of each file, best files first.
    public func vectorHits(query: [Float], limit: Int) throws -> [VectorHit] {
        let index = try loadVectors(dimension: query.count)
        var best: [Int64: VectorHit] = [:]
        for (row, similarity) in Vectors.similarities(matrix: index.matrix, query: query).enumerated() {
            let file = index.files[row]
            if let current = best[file], current.similarity >= similarity { continue }
            best[file] = VectorHit(passageID: index.passages[row], fileID: file, similarity: similarity)
        }
        let sorted = best.values.sorted { ($0.similarity, -$0.passageID) > ($1.similarity, -$1.passageID) }
        return Array(sorted.prefix(limit))
    }

    public func passage(id: Int64) throws -> StoredPassage? {
        var result: StoredPassage?
        try db.run("SELECT f.path, p.text, p.page FROM passages p JOIN files f ON f.id = p.file_id WHERE p.id = ?",
                   [.int(id)]) {
            result = StoredPassage(path: $0.text(0), text: $0.text(1), page: $0.isNull(2) ? nil : Int($0.int(2)))
        }
        return result
    }

    private func loadVectors(dimension: Int) throws -> (passages: [Int64], files: [Int64], matrix: [Float]) {
        if let cache { return cache }
        var loaded: (passages: [Int64], files: [Int64], matrix: [Float]) = ([], [], [])
        try db.run("SELECT id, file_id, vector FROM passages WHERE vector IS NOT NULL") { row in
            let bytes = row.blob(2)
            guard bytes.count == dimension else { return }
            loaded.passages.append(row.int(0))
            loaded.files.append(row.int(1))
            loaded.matrix += Vectors.decode(bytes)
        }
        cache = loaded
        return loaded
    }
}
