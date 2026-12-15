import Foundation
import Darwin

/// A closed WAL database may have no shared-memory index. macOS SQLite can
/// refuse even a read-only SELECT in that state. Never mark a live file
/// immutable. Pin an APFS clone for the lifetime of this display query only.
final class LibraryReadSnapshot {
    private var directory: URL?
    deinit {
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    func path(_ file: URL) throws -> String {
        let manager = FileManager.default
        guard manager.fileExists(atPath: file.path) else { throw CatalogIssue.missing }
        guard try file.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey]).isSymbolicLink == false,
              let resolved = realpath(file.path, nil) else { throw CatalogIssue.unsafePath }
        defer { free(resolved) }
        let source = String(cString: resolved)
        func closed() throws -> Bool {
            for suffix in ["-wal", "-shm", "-journal"] {
                var info = stat()
                if lstat(source + suffix, &info) == 0 { return false }
                guard errno == ENOENT else { throw CatalogIssue.unreadable }
            }
            return true
        }
        guard try closed() else { return source }
        let fd = open(source, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw CatalogIssue.unreadable }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw CatalogIssue.unsafePath }
        var versions = [UInt8](repeating: 0, count: 2)
        guard pread(fd, &versions, 2, 18) == 2, versions == [2, 2] else { return source }
        if directory == nil {
            let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try manager.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            directory = folder
        }
        let clone = directory!.appendingPathComponent(UUID().uuidString)
        guard fclonefileat(fd, AT_FDCWD, clone.path, 0) == 0 else { throw CatalogIssue.unreadable }
        var after = stat()
        guard try closed(), lstat(source, &after) == 0, after.st_ino == info.st_ino,
              after.st_dev == info.st_dev, after.st_size == info.st_size,
              after.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec,
              after.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec else { throw CatalogIssue.unreadable }
        guard let canonical = realpath(clone.path, nil) else { throw CatalogIssue.unreadable }
        defer { free(canonical) }
        return URL(fileURLWithPath: String(cString: canonical)).absoluteString + "?mode=ro&immutable=1"
    }
}
