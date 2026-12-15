import Foundation
import SQLite3
import PhotoSignalCore

// Reference values from rank_yearly_photos.score, refined_features and fit_weights.
func checkHighlights(root: URL) throws {
    let run = root.appendingPathComponent("cloud-index/2000-01")
    try FileManager.default.createDirectory(at: run, withIntermediateDirectories: true)
    func write(_ file: URL, _ sql: String) {
        var db: OpaquePointer?
        precondition(sqlite3_open(file.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
    }
    write(root.appendingPathComponent("catalog.sqlite"), """
        CREATE TABLE assets(asset_id TEXT PRIMARY KEY,created_at,favorite,width,height,media_type,active,modified_at);
        CREATE TABLE semantic_metadata(asset_id TEXT PRIMARY KEY,source_modified_at,input_sha256,classification_json);
        CREATE TABLE people(asset_id,source);
        INSERT INTO people VALUES('a','apple_photos'),('a','apple_photos'),('b','apple_photos'),('c','local');
        INSERT INTO assets VALUES('a','2000-01-01',1,4000,2000,1,1,'v1'),('b','2000-01-02',0,4000,2000,1,1,'v1'),
            ('c','2000-01-03',0,4000,2000,1,1,'v1'),('d','2000-01-04',0,4000,2000,1,1,'v1'),
            ('e','2000-01-01T00:00:20Z',0,4000,2000,1,1,'v1');
        INSERT INTO semantic_metadata VALUES
            ('a','v1','a','{"image_type":"photo","caption":"smiling birthday","search_phrases":["smiling birthday"],"quality":{"blur":"none","obstruction":"none","exposure_issue":"none"}}'),
            ('b','v1','b','{"image_type":"photo","caption":"laughing hug","quality":{"blur":"mild","obstruction":"none","exposure_issue":"none"}}'),
            ('c','v1','c','{"image_type":"photo","caption":"frame","quality":{"blur":"none","obstruction":"none","exposure_issue":"none"}}'),
            ('d','v1','c','{"image_type":"photo","caption":"frame","quality":{"blur":"none","obstruction":"none","exposure_issue":"none"}}'),
            ('e','v1','e','{"image_type":"photo","caption":"burst"}');
        """)
    write(run.appendingPathComponent("run.sqlite"), """
        CREATE TABLE jobs(asset_id,active,status,path,input_sha256,source_modified_at,analysis_input_sha256);
        INSERT INTO jobs VALUES('a',1,'success','a','a','v1',NULL),('b',1,'success','b','b','v1',NULL),
            ('c',1,'success','c','c','v1',NULL),('d',1,'success','d','c','v1',NULL),('e',1,'success','e','e','v1',NULL);
        """)
    let library = Library(base: root)
    let ranked = try library.highlights(year: "2000", personalized: false)
    precondition(ranked.map(\.id) == ["a","c","b"] && ranked.map(\.score) == [92,63,51])
    let ordered = try library.highlights(year: "2000", personalized: false, varied: false)
    precondition(ordered.map(\.id) == ["a","c","b","e"])
    let left = ranked[0].photo, right = ranked[1].photo
    let unseen = try library.frameChoice(left, right)
    precondition(unseen == nil)
    try library.chooseFrame(.left, left, right)
    let flipped = try Library(base: root).frameChoice(right, left)
    precondition(flipped == .right)
    try library.chooseFrame(.tie, right, left)
    let tied = try library.frameChoice(left, right)
    precondition(tied == .tie)
    do {
        try library.chooseFrame(.left, left, left)
        fatalError("Same frame accepted twice")
    } catch CatalogIssue.invalid {}
    let legacy = Data("""
        {"methods":["Baseline","Technical","Warmth proxy","Significance proxy"],"examples":[
            {"id":"a","labels":{"keeper":"Maybe","must":true}},
            {"id":"b","labels":{"keeper":"Maybe"}},
            {"id":"c","labels":{"keeper":"Yes"}},
            {"id":"d","labels":{}},
            {"id":"e","digest":"changed","labels":{"keeper":"No"}},
            {"id":"missing","labels":{"keeper":"Yes"}}]}
        """.utf8)
    let preview = try library.reviewTraining(legacy)
    precondition(preview.count == 3 && preview.unversioned == 3 && preview.unavailable == 2 && preview.unrated == 1)
    let unchanged = try library.highlights(year: "2000", personalized: false)
    precondition(unchanged.allSatisfy { $0.rating == nil })
    let database = root.appendingPathComponent("catalog.sqlite")
    write(database, "UPDATE assets SET active=0 WHERE asset_id='a'")
    do {
        try library.chooseFrame(.right, left, right)
        fatalError("Unavailable frame accepted")
    } catch CatalogIssue.invalid {}
    write(database, "UPDATE assets SET active=1 WHERE asset_id='a'")
    let retainedVote = try library.frameChoice(left, right)
    precondition(retainedVote == .tie)
    write(database, "UPDATE assets SET active=0 WHERE asset_id='b'")
    do {
        _ = try library.importTraining(preview)
        fatalError("Changed catalog accepted")
    } catch CatalogIssue.invalid {}
    write(database, "UPDATE assets SET active=1 WHERE asset_id='b'")
    let rolledBack = try library.reviewTraining(legacy)
    precondition(rolledBack.existing == 0 && rolledBack.count == 3)
    try library.rate(ranked[1], keeper: 0)
    let added = try library.importTraining(preview)
    precondition(added == 2)
    let duplicate = try library.importTraining(preview)
    precondition(duplicate == 0)
    let exported = try library.exportTraining()
    let check = try library.reviewTraining(exported)
    precondition(check.count == 0 && check.existing == 3 && check.unavailable == 0)
    let repeated = String(decoding: legacy, as: UTF8.self).replacingOccurrences(of: "missing", with: "a")
    do {
        _ = try library.reviewTraining(Data(repeated.utf8))
        fatalError("Duplicate training example accepted")
    } catch CatalogIssue.invalid {}
    let learned = try library.highlights(year: "2000", personalized: true)
    precondition(learned.map(\.id) == ["a","b","c"])
    for (pick,expected) in zip(learned,[77.5,48.55,25]) { precondition(abs(pick.score - expected) < 0.00001) }
}
