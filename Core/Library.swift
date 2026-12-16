import Foundation
import CryptoKit
import SQLite3
import ImageIO

package struct Photo: Identifiable, Sendable, Hashable {
    package let id: String
    package let date: String
    package let favorite: Bool
    package let caption: String
    package let width: Int
    package let height: Int
    package let month: String
    package let revision: String?
    let path: String
    let hash: String
}

package struct LibraryFilters: Sendable {
    package enum Shape: String, CaseIterable, Sendable {
        case any, landscape, portrait, square
    }
    package enum Kind: String, CaseIterable, Sendable {
        case any, photo, screenshot, document, illustration, other, unclear
    }
    package var shape: Shape = .any
    package var kind: Kind = .any
    package var person = ""
    package var camera = ""
    package init() {}
    package var count: Int {
        [shape != .any, kind != .any, !person.isEmpty, !camera.isEmpty].filter { $0 }.count
    }

    func apply(_ conditions: inout [String], _ parameters: inout [String]) throws {
        guard [person, camera].allSatisfy({ $0.count <= 200 && !$0.contains("\0") }) else {
            throw CatalogIssue.invalid
        }
        switch shape {
        case .landscape: conditions.append("a.width>a.height")
        case .portrait: conditions.append("a.width<a.height")
        case .square: conditions.append("a.width=a.height")
        case .any: break
        }
        if shape != .any { conditions.append("a.width>0 AND a.height>0") }
        if kind != .any {
            conditions.append("json_extract(s.classification_json,'$.image_type')=?")
            parameters.append(kind.rawValue)
        }
        if !person.isEmpty {
            conditions.append("""
                a.asset_id IN (SELECT p.asset_id FROM library.people p
                   WHERE p.name=? COLLATE NOCASE AND p.source IN ('user_confirmed','apple_photos'))
                """)
            parameters.append(person)
        }
        if !camera.isEmpty {
            conditions.append("a.camera_model=? COLLATE NOCASE")
            parameters.append(camera)
        }
    }
}

package struct Library: Sendable {
    package let base: URL
    package init(base: URL) { self.base = base }

    package func months() throws -> [String] {
        let directory = base.appendingPathComponent("cloud-index")
        if !FileManager.default.fileExists(atPath: directory.path) { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { name in
                validMonth(name) && FileManager.default.fileExists(atPath: directory.appendingPathComponent(name + "/run.sqlite").path)
            }.sorted(by: >)
    }

    func validMonth(_ month: String) -> Bool {
        month.range(of: #"^[0-9]{4}-(0[1-9]|1[0-2])$"#, options: .regularExpression) != nil && month.count == 7
    }

    /// Return only the requested window of display fields. Keep large JSON out of the UI model.
    package func page(month: String, query: String, favorites: Bool, offset: Int = 0, ids: [String]? = nil, group: String? = nil, filters: LibraryFilters = LibraryFilters(), limit: Int = 200, onClone: ((URL) throws -> Void)? = nil) throws -> [Photo] {
        guard validMonth(month), offset >= 0, query.count <= 500, (1...50000).contains(limit) else { throw CatalogIssue.invalid }
        let run = base.appendingPathComponent("cloud-index/\(month)/run.sqlite")
        let catalog = base.appendingPathComponent("catalog.sqlite")
        let snapshot = try LibraryReadSnapshot(files: [run, catalog] + (group == nil ? [] : [organization]), onClone: onClone)
        let photos = try page(in: snapshot, month: month, query: query, favorites: favorites, offset: offset,
                              ids: ids, group: group, filters: filters, limit: limit)
        try snapshot.validate()
        return photos
    }

    func page(in snapshot: LibraryReadSnapshot, month: String, query: String = "", favorites: Bool = false,
              offset: Int, ids: [String]? = nil, group: String? = nil, filters: LibraryFilters = LibraryFilters(),
              limit: Int = 200) throws -> [Photo] {
        let run = base.appendingPathComponent("cloud-index/\(month)/run.sqlite")
        let catalog = base.appendingPathComponent("catalog.sqlite")
        var photos: [Photo] = []
        try CatalogReader.readLibrary(run, snapshot: snapshot) { reader in
            try reader.rows("ATTACH DATABASE ? AS library", parameters: [snapshot.path(catalog)]) { _ in }
            guard sqlite3_db_readonly(reader.db, "library") == 1 else { throw CatalogIssue.unsafePath }
            var conditions = ["j.active=1", "j.status='success'", "a.active=1", "a.media_type=1",
                              "j.source_modified_at IS a.modified_at", "s.source_modified_at IS a.modified_at",
                              "s.input_sha256=coalesce(j.analysis_input_sha256,j.input_sha256)"]
            var parameters = [String]()
            if let group {
                try reader.rows("ATTACH DATABASE ? AS organizer", parameters: [snapshot.path(organization)]) { _ in }
                guard sqlite3_db_readonly(reader.db, "organizer") == 1 else { throw CatalogIssue.unsafePath }
                conditions.append("a.asset_id IN (SELECT asset_id FROM organizer.members WHERE group_id=?)")
                parameters.append(group)
            }
            if let ids {
                guard !ids.isEmpty, ids.count <= 200 else { throw CatalogIssue.invalid }
                conditions.append("a.asset_id IN (" + Array(repeating: "?", count: ids.count).joined(separator: ",") + ")")
                parameters += ids
            }
            try filters.apply(&conditions, &parameters)
            if favorites { conditions.append("a.favorite=1") }
            let tokens = query.split { !$0.isLetter && !$0.isNumber }
            if !tokens.isEmpty {
                conditions.append("a.asset_id IN (SELECT asset_id FROM library.search_fts WHERE search_fts MATCH ?)")
                parameters.append(tokens.map { "\"" + $0 + "\"" }.joined(separator: " AND "))
            } else if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
            // Keep small month scans on the monthly ledger. Starting with a
            // date-ordered scan of the entire catalog is costly for sparse months.
            let join = tokens.isEmpty && ids == nil ? "CROSS JOIN" : "JOIN"
            parameters.append(String(limit))
            parameters.append(String(offset))
            try reader.rows("""
                SELECT a.asset_id,a.created_at,a.favorite,a.width,a.height,j.path,j.input_sha256,
                       json_extract(s.classification_json,'$.caption'),a.modified_at
                FROM jobs j \(join) library.assets a USING(asset_id)
                \(join) library.semantic_metadata s USING(asset_id)
                WHERE \(conditions.joined(separator: " AND "))
                ORDER BY a.created_at DESC,a.asset_id LIMIT ? OFFSET ?
                """, parameters: parameters) { row in
                try Task.checkCancellation()
                func text(_ index: Int32) -> String {
                    sqlite3_column_text(row, index).map { String(cString: $0) } ?? ""
                }
                photos.append(Photo(id: text(0), date: text(1), favorite: sqlite3_column_int(row, 2) != 0,
                                    caption: text(7), width: Int(sqlite3_column_int(row, 3)),
                                    height: Int(sqlite3_column_int(row, 4)), month: month, revision: sqlite3_column_type(row, 8) == SQLITE_NULL ? nil : text(8), path: text(5), hash: text(6)))
            }
        }
        return photos
    }

    func verifiedBytes(_ photo: Photo, month: String) throws -> Data {
        guard validMonth(month), photo.month == month else { throw CatalogIssue.invalid }
        // Resolve historical absolute paths within the active copy, never the source catalog.
        let file = URL(fileURLWithPath: photo.path)
        guard file.deletingLastPathComponent().lastPathComponent == "images-768",
              file.pathExtension.lowercased() == "jpg" else { throw CatalogIssue.unsafePath }
        let cache = base.appendingPathComponent("sandbox-cache/\(month)/images-768")
        let local = cache.appendingPathComponent(file.lastPathComponent)
        guard FileManager.default.fileExists(atPath: local.path) else { throw CatalogIssue.missing }
        guard local.resolvingSymlinksInPath().path == base.resolvingSymlinksInPath()
            .appendingPathComponent("sandbox-cache/\(month)/images-768/\(file.lastPathComponent)").path else {
            throw CatalogIssue.unsafePath
        }
        let handle = try FileHandle(forReadingFrom: local)
        defer { try? handle.close() }
        let limit = 4 * 1024 * 1024
        guard let data = try handle.read(upToCount: limit + 1), data.count <= limit,
              SHA256.hash(data: data).map({String(format: "%02x", $0)}).joined() == photo.hash else { throw CatalogIssue.invalid }
        return data
    }

    package func thumbnail(_ photo: Photo, month: String, size: Int) throws -> CGImage {
        guard (1...768).contains(size) else { throw CatalogIssue.invalid }
        let data = try verifiedBytes(photo, month: month)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: size
              ] as CFDictionary) else { throw CatalogIssue.invalid }
        return image
    }
}
