import AppKit
import PrivateSearchCore
import SwiftUI

/// The state behind the window. Main-actor bound; slow work happens inside the core's actors.
@MainActor @Observable
final class AppModel {
    var query = "" { didSet { if query != oldValue { search() } } }
    var mode = SearchMode.combined { didSet { search() } }
    var results: [SearchResult] = []
    var selection: SearchResult.ID?
    var folders: [String] = []
    var counts = (files: 0, passages: 0)
    var problems: [(path: String, note: String)] = []
    var progress: IndexProgress?
    var isIndexing = false
    var isSearching = false
    var startupError: String?
    var errorMessage: String?
    var previewURL: URL?
    var focusRequests = 0

    var selected: SearchResult? { results.first { $0.id == selection } }

    private var store: Store?
    private var embedder: Embedder?
    private var indexTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var shownQuery = ""
    private let databasePath: String

    init(arguments: [String]) {
        // `--db <file>` keeps demos and tests away from the real index.
        if let i = arguments.firstIndex(of: "--db"), i + 1 < arguments.count {
            databasePath = arguments[i + 1]
        } else {
            databasePath = URL.applicationSupportDirectory.appendingPathComponent("private-search/index.sqlite").path
        }
    }

    func start() async {
        guard store == nil else { return }
        do {
            embedder = try Embedder()
            store = try Store(path: databasePath)
        } catch {
            startupError = "\(error)"
            return
        }
        await refresh()
        if !folders.isEmpty { reindex() }  // pick up changes made while the app was closed
    }

    func refresh() async {
        guard let store else { return }
        do {
            folders = try await store.folders()
            counts = try await store.counts()
            problems = try await store.problems()
        } catch {
            errorMessage = "\(error)"
        }
    }

    // MARK: Folders and indexing

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Index"
        guard panel.runModal() == .OK else { return }
        Task { await add(folders: panel.urls.map(\.path)) }
    }

    func add(folders paths: [String]) async {
        guard let store else { return }
        do {
            for path in paths { try await store.addFolder(path) }
        } catch {
            errorMessage = "\(error)"
        }
        await refresh()
        reindex()
    }

    func remove(folder: String) {
        Task {
            await stopIndexing()  // otherwise a running pass could write the folder's files back
            do { try await store?.removeFolder(folder) } catch { errorMessage = "\(error)" }
            await refresh()
            search()
        }
    }

    func reindex() {
        guard let store, let embedder else { return }
        let previous = indexTask
        previous?.cancel()
        isIndexing = true
        indexTask = Task {
            await previous?.value  // only one pass writes at a time
            do {
                _ = try await Indexer(store: store, embedder: embedder).run { update in
                    await MainActor.run { self.progress = update }
                }
                errorMessage = nil
            } catch is CancellationError {
                // Finished files stay indexed; the next pass continues from there.
            } catch {
                errorMessage = "Indexing stopped: \(error)"
            }
            if !Task.isCancelled {
                isIndexing = false
                progress = nil
            }
            await refresh()
            search()
        }
    }

    func stopIndexing() async {
        indexTask?.cancel()
        await indexTask?.value
        isIndexing = false
        progress = nil
    }

    // MARK: Searching

    func search() {
        searchTask?.cancel()
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let store, let embedder, !text.isEmpty else {
            results = []
            selection = nil
            isSearching = false
            return
        }
        isSearching = true
        let mode = mode
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(150))  // wait for a pause in typing
            guard !Task.isCancelled else { return }
            do {
                let found = try await Searcher(store: store, embedder: embedder).search(text, mode: mode)
                guard !Task.isCancelled else { return }
                results = found
                // A new query starts at the top; re-running one (after indexing) keeps the user's place.
                if text != shownQuery || selected == nil { selection = found.first?.id }
                shownQuery = text
            } catch {
                errorMessage = "Search failed: \(error)"
            }
            isSearching = false
        }
    }

    // MARK: Acting on a result

    func moveSelection(by step: Int) {
        guard !results.isEmpty else { return }
        let current = results.firstIndex { $0.id == selection } ?? -1
        selection = results[min(max(current + step, 0), results.count - 1)].id
    }

    func open() {
        guard let selected else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: selected.path))
    }

    func quickLook() {
        previewURL = selected.map { URL(fileURLWithPath: $0.path) }
    }

    func reveal() {
        guard let selected else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: selected.path)])
    }
}
