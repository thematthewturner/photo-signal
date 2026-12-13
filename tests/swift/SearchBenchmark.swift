import Foundation
import PhotoSignalCore
import SQLite3
import CryptoKit

func benchmarkLibrary(root: URL, seedOnly: Bool = false) throws {
    let jpeg = try fixtureJPEG()
    let hash = SHA256.hash(data: jpeg).map { String(format: "%02x", $0) }.joined()
    let images = root.appendingPathComponent("sandbox-cache/2000-01/images-768")
    try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
    try jpeg.write(to: images.appendingPathComponent("test.jpg"))
    let month = root.appendingPathComponent("cloud-index/2000-01")
    try FileManager.default.createDirectory(at: month, withIntermediateDirectories: true)
    func seed(_ url: URL, _ sql: String) {
        var db: OpaquePointer?
        precondition(sqlite3_open(url.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
    }
    seed(root.appendingPathComponent("catalog.sqlite"), """
        CREATE TABLE assets(asset_id TEXT PRIMARY KEY,created_at TEXT,favorite,width,height,media_type,active,modified_at);
        CREATE INDEX assets_order ON assets(active,created_at DESC,asset_id);
        CREATE TABLE semantic_metadata(asset_id TEXT PRIMARY KEY,source_modified_at,input_sha256,classification_json);
        CREATE VIRTUAL TABLE search_fts USING fts5(asset_id UNINDEXED,text);
        WITH RECURSIVE ids(i) AS (SELECT 0 UNION ALL SELECT i+1 FROM ids WHERE i<49999)
        INSERT INTO assets SELECT i,printf('2000-01-%02d',1+i%28),0,8,8,1,1,'v1' FROM ids;
        INSERT INTO semantic_metadata SELECT asset_id,'v1','\(hash)','{"caption":"test"}' FROM assets;
        INSERT INTO search_fts SELECT asset_id,CASE WHEN asset_id%10=0 THEN 'red' ELSE 'blue' END FROM assets;
        """)
    seed(month.appendingPathComponent("run.sqlite"), """
        CREATE TABLE jobs(asset_id TEXT,active,status,path,input_sha256,source_modified_at,analysis_input_sha256);
        CREATE INDEX jobs_asset_version ON jobs(asset_id,source_modified_at);
        WITH RECURSIVE ids(i) AS (SELECT 0 UNION ALL SELECT i+1 FROM ids WHERE i<49999)
        INSERT INTO jobs SELECT i,1,'success','/unused/images-768/test.jpg','\(hash)','v1',NULL FROM ids;
        """)
    if seedOnly { return }
    let library = Library(base: root)
    for term in ["", "red", "blue"] {
        var times = [Double]()
        for i in 0...20 {
            let start = DispatchTime.now().uptimeNanoseconds
            let page = try library.page(month: "2000-01", query: term, favorites: false)
            precondition(page.count == 200)
            if i > 0 { times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6) }
        }
        times.sort()
        print(term, "median ms", (times[9]+times[10])/2, "p95 ms", times[18])
    }
}
