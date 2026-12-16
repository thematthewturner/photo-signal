import CryptoKit
import Foundation
import PhotoSignalCore
import SQLite3
import CoreGraphics
import ImageIO

func checkLibrary(root: URL, preserve: Bool = false) throws {
    let library = Library(base: root)
    let month = "2000-01"
    let folder = root.appendingPathComponent("cloud-index/" + month)
    let images = root.appendingPathComponent("sandbox-cache/2000-01/images-768")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
    let preview = images.appendingPathComponent("test.jpg")
    let destination = CGImageDestinationCreateWithURL(preview as CFURL, "public.jpeg" as CFString, 1, nil)!
    let image = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    CGImageDestinationAddImage(destination, image.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(destination))
    let hash = SHA256.hash(data: try Data(contentsOf: preview)).map { String(format: "%02x", $0) }.joined()
    func write(_ url: URL, _ sql: String) {
        var db: OpaquePointer?
        precondition(sqlite3_open(url.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
    }
    write(root.appendingPathComponent("catalog.sqlite"), """
        CREATE TABLE people(asset_id,source,name);
        INSERT INTO people VALUES('a','user_confirmed','Sample'),('a','prediction','Unconfirmed'),('a','apple_photos','Imported');
        CREATE TABLE assets(asset_id TEXT PRIMARY KEY,created_at,favorite,width,height,media_type,active,modified_at);
        CREATE TABLE semantic_metadata(asset_id TEXT PRIMARY KEY,source_modified_at,input_sha256,classification_json);
        CREATE VIRTUAL TABLE search_fts USING fts5(asset_id UNINDEXED,text);
        INSERT INTO assets VALUES('a','2000-01-02',1,8,8,1,1,'v1'),('b','2000-01-01',0,8,8,1,1,'v2');
        ALTER TABLE assets ADD COLUMN camera_model TEXT;
        UPDATE assets SET camera_model='Test Camera';
        INSERT INTO semantic_metadata SELECT asset_id,'v1','\(hash)','{"caption":"blue","image_type":"photo"}' FROM assets;
        INSERT INTO search_fts SELECT asset_id,'blue' FROM assets;
        """)
    write(folder.appendingPathComponent("run.sqlite"), """
        CREATE TABLE jobs(asset_id,active,status,path,input_sha256,source_modified_at,analysis_input_sha256);
        INSERT INTO jobs VALUES('a',1,'success','/unused/images-768/test.jpg','\(hash)','v1',NULL),
                               ('b',1,'success','/unused/images-768/test.jpg','\(hash)','v1',NULL);
        """)
    let months = try library.months()
    precondition(months == [month])
    let results = try library.page(month: month, query: "blue", favorites: true)
    precondition(results.map(\.id) == ["a"])
    let all = try library.page(month: month, query: "", favorites: false)
    precondition(all == results)
    let invalid = try library.page(month: month, query: "' OR 1=1 --", favorites: false)
    precondition(invalid.isEmpty)
    _ = try library.thumbnail(results[0], month: month, size: 128)
    let profile = try LibraryProfile(base: root)
    precondition(profile.total == 2 && profile.favorites == 1 && profile.classified == 1)
    precondition(profile.kinds == ["Photo": 1] && profile.scenes == ["Unknown": 1] && profile.years == ["2000": 2])
    if preserve { return }
    let closedFiles = [folder.appendingPathComponent("run.sqlite"), root.appendingPathComponent("catalog.sqlite")]
    for file in closedFiles {
        let seed = file.appendingPathExtension("seed")
        try FileManager.default.copyItem(at: file, to: seed)
        write(seed, "PRAGMA journal_mode=WAL; PRAGMA wal_checkpoint(TRUNCATE);")
        try Data(contentsOf: seed).write(to: file, options: .atomic)
    }
    let original = try closedFiles.map { try Data(contentsOf: $0) }
    try checkLibraryWAL(root: root, month: month, files: closedFiles)
    let closedPage = try library.page(month: month, query: "blue", favorites: true)
    precondition(closedPage == results)
    for (file, bytes) in zip(closedFiles, original) {
        let current = try Data(contentsOf: file)
        precondition(current == bytes && current[18] == 2)
        for suffix in ["-wal","-shm","-journal"] {
            precondition(!FileManager.default.fileExists(atPath: file.path + suffix))
        }
        write(file, "PRAGMA journal_mode=DELETE;")
    }
    try library.createGroup("Travel", tag: false, photos: all)
    try library.createGroup("Travel", tag: true, photos: [])
    let groups = try Library(base: root).groups()
    precondition(groups.count == 2 && !groups[0].tag && groups[1].tag && groups[0].count == 1)
    try library.updateGroup(groups[1], photos: all + all, remove: false)
    try library.updateGroup(groups[0], photos: all, remove: true)
    let filteredFolder = try library.page(month: month, query: "", favorites: false, group: groups[0].id)
    let tagged = try library.page(month: month, query: "blue", favorites: true, group: groups[1].id)
    precondition(filteredFolder.isEmpty && tagged == all)
    var filters = LibraryFilters()
    filters.kind = .photo
    filters.shape = .square
    filters.camera = "test camera"
    filters.person = "sample"
    func match(_ expected: [Photo]) throws {
        let rows = try library.page(month: month, query: "blue", favorites: true, group: groups[1].id, filters: filters)
        precondition(rows == expected)
    }
    try match(all)
    filters.person = "Unconfirmed"
    try match([])
    filters.person = "Imported"
    try match(all)
    filters.camera = "' OR 1=1 --"
    try match([])
    filters.camera = ""
    filters.kind = .screenshot
    try match([])
    filters.kind = .any
    filters.shape = .landscape
    try match([])
    filters.shape = .portrait
    try match([])

    do {
        try library.createGroup(" travel ", tag: true, photos: all)
        fatalError("Duplicate tag")
    } catch CatalogIssue.invalid {}
    try Data("corrupt".utf8).write(to: preview)
    do {
        _ = try library.thumbnail(results[0], month: month, size: 128)
        fatalError("Unexpected preview")
    } catch CatalogIssue.invalid {}
}
