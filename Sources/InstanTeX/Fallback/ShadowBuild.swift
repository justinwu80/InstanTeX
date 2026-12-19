import CryptoKit
import Foundation

/// Mirrors a project into a cache folder and overlays unsaved editor buffers,
/// so a background build sees the current text without saving the user's
/// files or writing build output next to them.
enum ShadowBuild {
    struct TooLarge: LocalizedError {
        var errorDescription: String? { "The project folder is too large to mirror for background builds." }
    }

    static let maxFiles = 4000
    static let maxTotalBytes = 400 * 1024 * 1024
    static let maxFileBytes = 100 * 1024 * 1024
    static let maxDepth = 8

    /// Build products and editor files that the mirror leaves out.
    static let skippedExtensions: Set<String> = [
        "aux", "log", "out", "toc", "lof", "lot", "fls", "fdb_latexmk", "bbl", "blg", "bcf", "xdv", "dvi",
        "nav", "snm", "vrb", "synctex", "gz", "idx", "ind", "ilg", "glo", "gls", "glg", "run", "swp"
    ]
    static let skippedDirectories: Set<String> = ["node_modules", "build", "_minted", "__pycache__"]
    private static let manifestName = ".instantex-mirror"

    static var cacheRoot: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("com.instantex.app/Builds", isDirectory: true)
    }

    static func directory(for sourceDirectory: URL) -> URL {
        let digest = SHA256.hash(data: Data(sourceDirectory.standardizedFileURL.path.utf8))
        let name = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        return cacheRoot.appendingPathComponent(name, isDirectory: true)
    }

    /// Prepares the mirror and returns the root file inside it.
    /// - Parameters:
    ///   - root: The real main document.
    ///   - overlays: Unsaved text keyed by path relative to the root's folder.
    ///   - mirror: Copy the root's folder. Scratchpads have nothing to copy.
    static func prepare(root: URL, overlays: [String: String], mirror: Bool) throws -> URL {
        let fm = FileManager.default
        let source = root.deletingLastPathComponent().standardizedFileURL
        let target = directory(for: source)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)

        var mirrored = Set<String>()
        if mirror {
            // The root's PDF is the build output. A copied PDF could look
            // current to latexmk and be exported in place of a fresh build.
            let output = root.deletingPathExtension().lastPathComponent + ".pdf"
            mirrored = try copyTree(from: source, to: target, skipping: Set(overlays.keys).union([output]))
        }
        // Drop files that left the project since the previous build.
        let manifest = target.appendingPathComponent(manifestName)
        let previous = (try? String(contentsOf: manifest, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
        for path in previous where !mirrored.contains(path) && overlays[path] == nil {
            try? fm.removeItem(at: target.appendingPathComponent(path))
        }

        for (path, content) in overlays {
            let url = target.appendingPathComponent(path)
            guard url.standardizedFileURL.path.hasPrefix(target.standardizedFileURL.path + "/") else { continue }
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? String(contentsOf: url, encoding: .utf8)) != content {
                try content.write(to: url, atomically: true, encoding: .utf8)
            }
        }
        try (mirrored.union(overlays.keys)).sorted().joined(separator: "\n")
            .write(to: manifest, atomically: true, encoding: .utf8)
        return target.appendingPathComponent(root.lastPathComponent)
    }

    /// Copies files whose size or modification date changed. Returns the
    /// relative paths of every mirrored file.
    private static func copyTree(from source: URL, to target: URL, skipping: Set<String>) throws -> Set<String> {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = fm.enumerator(at: source, includingPropertiesForKeys: keys,
                                             options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let prefix = source.path.hasSuffix("/") ? source.path : source.path + "/"
        var paths = Set<String>()
        var totalBytes = 0
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: Set(keys))
            if values.isDirectory == true {
                if skippedDirectories.contains(url.lastPathComponent) || enumerator.level >= maxDepth {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard values.isRegularFile == true,
                  !skippedExtensions.contains(url.pathExtension.lowercased()),
                  let size = values.fileSize, size <= maxFileBytes,
                  url.standardizedFileURL.path.hasPrefix(prefix) else { continue }
            let relative = String(url.standardizedFileURL.path.dropFirst(prefix.count))
            totalBytes += size
            if paths.count >= maxFiles || totalBytes > maxTotalBytes { throw TooLarge() }
            guard !skipping.contains(relative) else { continue }
            paths.insert(relative)

            let destination = target.appendingPathComponent(relative)
            let existing = try? destination.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            if existing?.fileSize == size, existing?.contentModificationDate == values.contentModificationDate {
                continue
            }
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.removeItem(at: destination)
            try fm.copyItem(at: url, to: destination)
            if let date = values.contentModificationDate {
                try? fm.setAttributes([.modificationDate: date], ofItemAtPath: destination.path)
            }
        }
        return paths
    }
}
