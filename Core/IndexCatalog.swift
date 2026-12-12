import Foundation
import SQLite3

/// Additive compatibility migration. Legacy versions can still open the same
/// tables. No destructive table rebuild or change to user data is required.
final class IndexCatalog {
    let db: Store
    init(base: URL) throws {
        db = try Store(base.appendingPathComponent("catalog.sqlite"))
        try db.transaction {
            let version = try db.integer("PRAGMA user_version")
            guard version == 0 || version == 1 else { throw IndexIssue.incompatible }
            try db.script("""
            CREATE TABLE IF NOT EXISTS assets (
              asset_id TEXT PRIMARY KEY, created_at TEXT, modified_at TEXT, media_type INTEGER,
              width INTEGER, height INTEGER, duration REAL, favorite INTEGER, active INTEGER NOT NULL DEFAULT 1,
              camera_model TEXT, filename TEXT, albums TEXT, raw_json TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS assets_created ON assets(active,created_at DESC);
            CREATE INDEX IF NOT EXISTS assets_media ON assets(active,media_type,created_at DESC);
            CREATE INDEX IF NOT EXISTS assets_favorite ON assets(active,favorite,created_at DESC);
            CREATE INDEX IF NOT EXISTS assets_order ON assets(active,created_at DESC,asset_id);
            CREATE INDEX IF NOT EXISTS assets_camera ON assets(camera_model);
            CREATE TABLE IF NOT EXISTS people (
              asset_id TEXT NOT NULL REFERENCES assets(asset_id), name TEXT COLLATE NOCASE NOT NULL,
              source TEXT NOT NULL, confirmed_at TEXT, PRIMARY KEY(asset_id,name,source)
            );
            CREATE INDEX IF NOT EXISTS people_name ON people(name,source,asset_id);
            CREATE TABLE IF NOT EXISTS analysis (
              asset_id TEXT PRIMARY KEY REFERENCES assets(asset_id), face_count INTEGER,
              source_modified_at TEXT, pipeline_version TEXT, labels_json TEXT, ocr_text TEXT,
              raw_json TEXT NOT NULL, updated_at TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS analysis_faces ON analysis(face_count,asset_id);
            CREATE TABLE IF NOT EXISTS vectors (
              asset_id TEXT NOT NULL REFERENCES assets(asset_id), model TEXT NOT NULL,
              revision INTEGER NOT NULL, source_modified_at TEXT, data BLOB NOT NULL,
              PRIMARY KEY(asset_id,model,revision)
            );
            CREATE TABLE IF NOT EXISTS collections (
              collection_id INTEGER PRIMARY KEY, name TEXT NOT NULL, query_json TEXT NOT NULL, created_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS collection_items (
              collection_id INTEGER REFERENCES collections(collection_id), asset_id TEXT REFERENCES assets(asset_id),
              PRIMARY KEY(collection_id,asset_id)
            );
            CREATE VIRTUAL TABLE IF NOT EXISTS search_fts USING fts5(asset_id UNINDEXED, text, tokenize='unicode61');
            CREATE TABLE IF NOT EXISTS import_state(path TEXT PRIMARY KEY, size INTEGER, mtime REAL);
            CREATE TABLE IF NOT EXISTS semantic_metadata (
              asset_id TEXT PRIMARY KEY REFERENCES assets(asset_id), source_modified_at TEXT,
              model TEXT NOT NULL, input_sha256 TEXT NOT NULL, prompt_sha256 TEXT NOT NULL,
              classification_json TEXT NOT NULL, search_text TEXT NOT NULL, updated_at TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS semantic_input_hash ON semantic_metadata(input_sha256,model,prompt_sha256);
            CREATE TABLE IF NOT EXISTS signal_versions(
                asset_id TEXT PRIMARY KEY, revision TEXT, pipeline TEXT NOT NULL,
                analyzed_hash TEXT NOT NULL, current_hash TEXT NOT NULL
            );
            PRAGMA user_version=1;
            """)
        }
    }

    func importMetadata(_ metadata: [String: Any], input: IndexInput, people: [String]?) throws {
        var merged: [String:Any] = [:]
        try db.execute("SELECT raw_json FROM assets WHERE asset_id=?", [.text(input.asset)]) { row in
            guard let existing = Store.text(row, 0),
                  let object = try JSONSerialization.jsonObject(with: Data(existing.utf8)) as? [String:Any]
            else { throw CatalogIssue.invalid }
            merged = object
        }
        merged.merge(metadata) { _, new in new }
        merged["modified_at"] = input.version
        let resources = merged["resources"] as? [[String:Any]] ?? []
        let albums = merged["albums"] as? [[String:Any]] ?? []
        let filename = merged["filename"] as? String ?? resources.compactMap { $0["filename"] as? String }.joined(separator: " ")
        let titles = albums.compactMap { $0["title"] as? String }.joined(separator: " ")
        let raw = String(decoding: try JSONSerialization.data(withJSONObject: merged), as: UTF8.self)
        try db.execute("""
            INSERT INTO assets(asset_id,created_at,modified_at,media_type,width,height,duration,favorite,filename,albums,raw_json)
            VALUES(?,?,?,1,?,?,0,?,?,?,?) ON CONFLICT(asset_id) DO UPDATE SET
            created_at=excluded.created_at,modified_at=excluded.modified_at,media_type=1,width=excluded.width,
            height=excluded.height,favorite=excluded.favorite,filename=excluded.filename,albums=excluded.albums,
            raw_json=excluded.raw_json,active=1
            """, [.text(input.asset), .optional(merged["created_at"] as? String), .optional(input.version),
                  .int(Int64(merged["width"] as? Int ?? 0)), .int(Int64(merged["height"] as? Int ?? 0)),
                  .int((merged["favorite"] as? Bool ?? false) ? 1 : 0), .text(filename), .text(titles), .text(raw)])
        if let people {
            try db.execute("DELETE FROM people WHERE asset_id=? AND source='apple_photos'", [.text(input.asset)])
            for name in people where !name.isEmpty {
                try db.execute("INSERT OR IGNORE INTO people VALUES(?,?,'apple_photos',?)",
                               [.text(input.asset),.text(name),.text(Date().ISO8601Format())])
            }
        }
        try refreshSearch(input.asset)
    }

    func refreshSearch(_ asset: String) throws {
        try db.execute("DELETE FROM search_fts WHERE rowid=(SELECT rowid FROM assets WHERE asset_id=?)", [.text(asset)])
        try db.execute("""
            INSERT INTO search_fts(rowid,asset_id,text)
            SELECT a.rowid,a.asset_id,coalesce(a.filename,'') || ' ' || coalesce(a.albums,'') || ' ' ||
            coalesce(a.camera_model,'') || ' ' || coalesce((SELECT group_concat(name,' ') FROM people
            WHERE asset_id=a.asset_id),'') || ' ' || coalesce(n.ocr_text,'') || ' ' ||
            coalesce(n.labels_json,'') || ' ' || coalesce(s.search_text,'')
            FROM assets a LEFT JOIN analysis n ON n.asset_id=a.asset_id AND n.source_modified_at IS a.modified_at
            LEFT JOIN semantic_metadata s ON s.asset_id=a.asset_id AND s.source_modified_at IS a.modified_at
            WHERE a.asset_id=? AND a.active=1
            """, [.text(asset)])
    }

    func save(input: IndexInput, classification: String, analyzed: String, contract: IndexContract) throws {
        guard let value = try JSONSerialization.jsonObject(with: Data(classification.utf8)) as? [String:Any],
              let caption = value["caption"] as? String else { throw ServiceFailure.invalidResponse }
        var words = [caption] + (value["search_phrases"] as? [String] ?? [])
        let scene = value["scene"] as? [String:Any] ?? [:]
        for key in ["settings","background_elements","lighting","weather_visible"] {
            words += scene[key] as? [String] ?? []
        }
        if let type = value["image_type"] as? String { words.append(type) }
        for key in ["activities","objects","animals"] {
            words += (value[key] as? [[String:Any]] ?? []).compactMap { $0["label"] as? String }
        }
        for item in value["visible_text"] as? [[String:Any]] ?? [] where item["legibility"] as? String == "clear" {
            if let text = item["text"] as? String { words.append(text) }
        }
        try db.transaction {
            guard try db.integer("SELECT count(*) FROM assets WHERE asset_id=? AND modified_at IS ? AND active=1",
                                 [.text(input.asset), .optional(input.version)]) == 1 else { throw CatalogIssue.invalid }
            try db.execute("INSERT OR REPLACE INTO semantic_metadata VALUES(?,?,?,?,?,?,?,?)",
                           [.text(input.asset),.optional(input.version),.text(contract.model),.text(analyzed),
                            .text(sha256(contract.prompt)),.text(classification),.text(words.joined(separator: " ")),
                            .text(Date().ISO8601Format())])
            try db.execute("INSERT OR REPLACE INTO signal_versions VALUES(?,?,?,?,?)",
                           [.text(input.asset),.optional(input.version),.text(contract.pipeline),.text(analyzed),.text(input.preview)])
            try refreshSearch(input.asset)
        }
    }
}

package enum CatalogUpgrade {
    /// Private rehearsal only. A disposable copy is required, never a user-selected live root.
    package static func rehearse(in folder: URL) throws {
        let root = folder.resolvingSymlinksInPath()
        guard root.path.hasPrefix(FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/"),
              FileManager.default.fileExists(atPath: root.appendingPathComponent("catalog.sqlite").path)
        else { throw CatalogIssue.unsafePath }
        let catalog = try IndexCatalog(base: root)
        try CatalogReader(db: catalog.db.handle).validate()
        guard try catalog.db.integer("PRAGMA user_version") == 1 else { throw CatalogIssue.invalid }
        // The same user tables and rows are readable after switching back. Keep
        // additive state for a future forward migration.
        try catalog.db.transaction { try catalog.db.script("PRAGMA user_version=0") }
        try CatalogReader(db: catalog.db.handle).validate()
    }
}
