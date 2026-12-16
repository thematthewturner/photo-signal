import Foundation
import Darwin

/// Only private clones may be marked immutable. Capture every input before
/// opening the first database and validate the whole set before returning rows.
final class LibraryReadSnapshot {
    private struct Stamp: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let modified, changed: Int
        let modifiedNS, changedNS: Int

        static func read(_ path: String) throws -> Stamp? {
            var s = stat()
            guard lstat(path, &s) == 0 else {
                if errno == ENOENT { return nil }
                throw CatalogIssue.unreadable
            }
            guard s.st_mode & S_IFMT == S_IFREG else { throw CatalogIssue.unsafePath }
            return Stamp(device: s.st_dev, inode: s.st_ino, size: s.st_size,
                         modified: s.st_mtimespec.tv_sec, changed: s.st_ctimespec.tv_sec,
                         modifiedNS: s.st_mtimespec.tv_nsec, changedNS: s.st_ctimespec.tv_nsec)
        }
    }

    private struct Input {
        let file: URL
        let source: String
        let stamps: [Stamp?]
        let closed: Bool

        static func resolve(_ file: URL) throws -> String {
            guard try Stamp.read(file.path) != nil, let path = realpath(file.path, nil) else { throw CatalogIssue.missing }
            defer { free(path) }
            return String(cString: path)
        }

        init(_ file: URL) throws {
            self.file = file
            let path = try Self.resolve(file)
            source = path
            stamps = try ["", "-wal", "-journal"].map { try Stamp.read(path + $0) }
            let shm = try Stamp.read(path + "-shm")
            closed = stamps[1] == nil && stamps[2] == nil && shm == nil
        }

        func validate() throws {
            let now = try Input(file)
            guard source == now.source, stamps == now.stamps, closed == now.closed else {
                throw CatalogIssue.unreadable
            }
        }
    }

    private var directory: URL?
    private var pinned = [URL:String]()
    private let inputs: [Input]
    private let onClone: ((URL) throws -> Void)?

    init(files: [URL], onClone: ((URL) throws -> Void)? = nil) throws {
        inputs = try files.map(Input.init)
        self.onClone = onClone
    }

    deinit {
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    func validate() throws {
        for input in inputs.reversed() { try input.validate() }
    }

    func path(_ file: URL) throws -> String {
        if let path = pinned[file] { return path }
        guard let input = inputs.first(where: { $0.file == file }) else { throw CatalogIssue.invalid }
        guard input.closed else { return input.source }
        if directory == nil {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            directory = folder
        }
        guard let directory else { throw CatalogIssue.unreadable }
        let clone = directory.appendingPathComponent(UUID().uuidString)
        // Opening and closing a raw descriptor on a live SQLite file can
        // release process-wide SQLite locks. Clone by path instead.
        guard clonefile(input.source, clone.path, UInt32(CLONE_NOFOLLOW)) == 0 else { throw CatalogIssue.unreadable }
        guard try Stamp.read(clone.path) != nil else { throw CatalogIssue.unsafePath }
        try onClone?(file)
        try input.validate()
        guard let canonical = realpath(clone.path, nil) else { throw CatalogIssue.unreadable }
        defer { free(canonical) }
        let path = URL(fileURLWithPath: String(cString: canonical)).absoluteString + "?mode=ro&immutable=1"
        pinned[file] = path
        return path
    }
}
