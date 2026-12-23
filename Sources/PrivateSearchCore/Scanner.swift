import Foundation

struct ScannedFile: Sendable {
    let path: String
    let state: FileState
    let kind: FileKind
}

struct ScanResult {
    var files: [String: ScannedFile] = [:]
    /// Folders that could not be listed. What was indexed under them is kept, not treated as deleted.
    var unreadable: [String] = []
}

enum Scanner {
    private static let ignoredFolders: Set<String> = ["node_modules", "DerivedData"]
    /// Folders that Finder shows as a single item; their insides are not the user's documents.
    private static let packageExtensions: Set<String> = ["app", "bundle", "framework", "photoslibrary"]

    /// Resolves symlinks once, so stored paths and scanned paths are always spelled the same way.
    static func canonical(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    static func isInside(_ path: String, _ folder: String) -> Bool {
        path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
    }

    static func scan(_ folders: [String]) throws -> ScanResult {
        var result = ScanResult()
        var pending = folders
        while let folder = pending.popLast() {
            try Task.checkCancellation()
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else {
                // A folder that no longer exists really was deleted, unless it is a chosen root:
                // that is more likely an unplugged drive.
                var info = stat()
                if stat(folder, &info) == 0 || folders.contains(folder) { result.unreadable.append(folder) }
                continue
            }
            for name in names where !name.hasPrefix(".") {
                let path = folder + "/" + name
                var info = stat()
                // lstat does not follow symlinks, which avoids loops and escaping the chosen folder.
                guard lstat(path, &info) == 0 else { continue }
                if info.st_mode & S_IFMT == S_IFDIR {
                    let ext = (name as NSString).pathExtension.lowercased()
                    if !ignoredFolders.contains(name) && !packageExtensions.contains(ext) { pending.append(path) }
                } else if info.st_mode & S_IFMT == S_IFREG, let kind = FileKind(path: path) {
                    let time = info.st_mtimespec
                    let modified = Double(time.tv_sec) + Double(time.tv_nsec) / 1e9
                    result.files[path] = ScannedFile(
                        path: path, state: FileState(modified: modified, size: Int(info.st_size)), kind: kind)
                }
            }
        }
        return result
    }
}
