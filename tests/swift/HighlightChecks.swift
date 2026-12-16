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
    for file in [root.appendingPathComponent("catalog.sqlite"), run.appendingPathComponent("run.sqlite")] {
        let seed = file.appendingPathExtension("seed")
        try FileManager.default.copyItem(at: file, to: seed)
        write(seed, "PRAGMA journal_mode=WAL; PRAGMA wal_checkpoint(TRUNCATE);")
        try Data(contentsOf: seed).write(to: file, options: .atomic)
    }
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
    let ratings = root.appendingPathComponent("keeper-ratings.sqlite")
    let votesOnly = try library.exportTraining()
    write(ratings, "DELETE FROM frame_votes")
    let votesPreview = try library.reviewTraining(votesOnly)
    precondition(votesPreview.voteCount == 1 && votesPreview.count == 0)
    let restored = try library.importTraining(votesPreview)
    let vote = try library.frameChoice(right, left)
    precondition(restored == 1 && vote == .tie)
    let duplicateVotes = try library.importTraining(votesPreview)
    precondition(duplicateVotes == 0)
    var malformed = try JSONSerialization.jsonObject(with: votesOnly) as! [String:Any]
    var pair = (malformed["frameVotes"] as! [[String:Any]])[0]
    malformed["frameVotes"] = [pair, pair]
    do {
        _ = try library.reviewTraining(JSONSerialization.data(withJSONObject: malformed))
        fatalError("Duplicate pair accepted")
    } catch CatalogIssue.invalid {}
    pair["choice"] = 3
    malformed["frameVotes"] = [pair]
    do {
        _ = try library.reviewTraining(JSONSerialization.data(withJSONObject: malformed))
        fatalError("Invalid pair choice accepted")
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
    precondition(check.existingVotes == 1 && check.voteCount == 0)
    write(ratings, "DELETE FROM ratings; DELETE FROM frame_votes")
    let mixed = try library.reviewTraining(exported)
    precondition(mixed.count == 3 && mixed.voteCount == 1)
    write(database, "UPDATE assets SET modified_at='v2' WHERE asset_id='c'")
    let stale = try library.reviewTraining(exported)
    precondition(stale.unavailableVotes == 1 && stale.voteCount == 0)
    do {
        _ = try library.importTraining(mixed)
        fatalError("Stale comparison accepted")
    } catch CatalogIssue.invalid {}
    write(database, "UPDATE assets SET modified_at='v1' WHERE asset_id='c'")
    let afterRollback = try library.reviewTraining(exported)
    precondition(afterRollback.count == 3 && afterRollback.voteCount == 1)
    try library.chooseFrame(.right, left, right)
    let imported = try library.importTraining(mixed)
    let newer = try library.frameChoice(left, right)
    precondition(imported == 3 && newer == .right)
    let learned = try library.highlights(year: "2000", personalized: true)
    precondition(learned.map(\.id) == ["a","b","c"])
    for (pick,expected) in zip(learned,[77.5,48.55,25]) { precondition(abs(pick.score - expected) < 0.00001) }
    let original = """
    <script id="data" type="application/json">{"version":"d33b202c020cbde1","photos":[
      {"id":"a","year":"2000","scores":[90,80,20,50,60]},
      {"id":"b","year":"2000","scores":[80,70,70,30,60]},
      {"id":"c","year":"2000","scores":[70,60,10,20,60]}],"pairs":[["b","a"],["a","c"]]}</script>
    <script>throw new Error("Never execute")</script>
    """
    let answers = """
    {"version":"d33b202c020cbde1","ratings":{"photos":{"a":{"keeper":"No","must":true},"b":{"keeper":"Maybe"}},
    "pairs":{"0":"b","1":"tie"}}}
    """
    func legacyReview(_ json: String, _ html: String) throws -> RankingImport {
        try library.reviewRanking(ratings: Data(json.utf8), page: Data(html.utf8))
    }
    write(ratings, "DELETE FROM ratings; DELETE FROM frame_votes")
    let archive = try legacyReview(answers, original)
    precondition(archive.review.count == 2 && archive.review.voteCount == 2 && archive.pairings.count == 2)
    precondition(archive.report.contains("Warmth proxy · 1/3 keepers · 1/1 preferences matched"))
    precondition(archive.report.contains("Technical · 1/3 keepers · 0/1 preferences matched"))
    let onlyKeepers = try library.importTraining(archive.review, includeVotes: false)
    let pending = try legacyReview(answers, original)
    precondition(onlyKeepers == 2 && pending.review.count == 0 && pending.review.voteCount == 2)
    let accepted = try library.importTraining(pending.review)
    let preferred = try library.frameChoice(ranked[0].photo, ranked[2].photo)
    let equal = try library.frameChoice(left, right)
    precondition(accepted == 2 && preferred == .right && equal == .tie)
    for (json,html) in [
        (answers.replacingOccurrences(of: "d33b202c020cbde1", with: "other"),original),
        (answers,original.replacingOccurrences(of: "d33b202c020cbde1", with: "other")),
        (answers.replacingOccurrences(of: #""0":"b""#, with: #""0":"c""#),original),
        (answers.replacingOccurrences(of: #""1":"tie""#, with: #""8":"tie""#),original),
        (answers,original + original)] {
        do {
            _ = try legacyReview(json, html)
            fatalError("Mismatched legacy files accepted")
        } catch CatalogIssue.invalid {}
    }

}
