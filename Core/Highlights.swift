import Foundation
import SQLite3

package struct Highlight: Identifiable, Sendable {
    package var id: String { photo.id }
    package let photo: Photo
    package let score: Double
    package let reasons: [String]
    package let rating: Int?
    let features: SIMD3<Double>
    let scene: String
    let timestamp: Double

    static func fit(_ samples: [(SIMD3<Double>,Int)]) -> SIMD3<Double>? {
        let prior = SIMD3<Double>(0.25,0.30,0.45)
        guard Set(samples.map { $0.1 }).count > 1 else { return nil }
        var best = prior, minimum = Double.infinity
        for t in 2...10 {
            for w in 2..<(19-t) {
                let weights = SIMD3<Double>(Double(t),Double(w),Double(20-t-w)) / 20
                // Sorted score groups let us sum positive pairwise margins without
                // materializing or traversing the Cartesian product of ratings.
                var groups = [[Double]](repeating: [], count: 3)
                for (features, label) in samples {
                    guard groups.indices.contains(label) else { return nil }
                    groups[label].append((features * weights).sum())
                }
                for i in groups.indices { groups[i].sort() }
                var loss = 0.0, pairs = 0
                for y in 1...2 {
                    for z in 0..<y {
                        let lower = groups[z]
                        pairs += groups[y].count * lower.count
                        var end = lower.count, sum = 0.0
                        for score in groups[y].reversed() {
                            let threshold = score - 10
                            while end > 0 && lower[end - 1] > threshold {
                                end -= 1
                                sum += lower[end]
                            }
                            loss += max(0, sum - Double(lower.count - end) * threshold) * Double(y-z)
                        }
                    }
                }
                let delta = weights - prior
                let value = loss / Double(pairs) + 2 * (delta * delta).sum()
                if value < minimum { minimum = value; best = weights }
            }
        }
        return best
    }

    static func select(_ input: [Highlight], limit: Int, varied: Bool) -> [Highlight] {
        let sorted = input.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return ($0.photo.date,$0.id) < ($1.photo.date,$1.id)
        }
        var result = [Highlight](), hashes = Set<String>(), ids = Set<String>()
        var days = [String:Int](), months = [String:Int](), scenes = [String:Int]()
        while result.count < limit {
            var winner: Highlight?, high = -Double.infinity
            for item in sorted {
                if item.score <= high { break }
                if hashes.contains(item.photo.hash) || ids.contains(item.id) { continue }
                let day = String(item.photo.date.prefix(10))
                var adjusted = item.score
                if varied {
                    if days[day, default: 0] >= 2 || result.contains(where: { abs($0.timestamp - item.timestamp) <= 90 }) { continue }
                    adjusted -= Double(4 * months[item.photo.month, default: 0])
                    adjusted -= Double(7 * days[day, default: 0])
                    adjusted -= Double(3 * scenes[item.scene, default: 0])
                }
                if adjusted > high { winner = item; high = adjusted }
            }
            guard let pick = winner else { break }
            result.append(pick)
            hashes.insert(pick.photo.hash)
            ids.insert(pick.id)
            days[String(pick.photo.date.prefix(10)), default: 0] += 1
            months[pick.photo.month, default: 0] += 1
            if !pick.scene.isEmpty { scenes[pick.scene, default: 0] += 1 }
        }
        return result
    }
}

extension Library {
    func ratingStore() throws -> Store {
        let db = try Store(base.appendingPathComponent("keeper-ratings.sqlite"))
        try db.script("""
            CREATE TABLE IF NOT EXISTS ratings(asset TEXT, digest TEXT, revision TEXT, technical REAL,
            warmth REAL, significance REAL, keeper INTEGER CHECK(keeper BETWEEN 0 AND 2),
            PRIMARY KEY(asset,digest,revision))
            """)
        try db.script("""
            CREATE TABLE IF NOT EXISTS frame_votes(
                a TEXT NOT NULL, hash_a TEXT NOT NULL, revision_a TEXT NOT NULL,
                b TEXT NOT NULL, hash_b TEXT NOT NULL, revision_b TEXT NOT NULL,
                vote INTEGER NOT NULL CHECK(vote IN (-1,0,1)),
                PRIMARY KEY(a,hash_a,revision_a,b,hash_b,revision_b));
            """)
        return db
    }

    package func rate(_ pick: Highlight, keeper: Int) throws {
        guard (0...2).contains(keeper),
              try reviewedPhotos(month: pick.photo.month, ids: [pick.id]) == [pick.photo] else { throw CatalogIssue.invalid }
        let db = try ratingStore()
        try db.execute("INSERT OR REPLACE INTO ratings VALUES(?,?,?,?,?,?,?)",
            [.text(pick.id),.text(pick.photo.hash),.text(pick.photo.revision ?? ""),
             .double(pick.features.x),.double(pick.features.y),.double(pick.features.z),.int(Int64(keeper))])
    }

    package func highlights(year: String, personalized: Bool, varied: Bool = true, limit: Int = 25) throws -> [Highlight] {
        guard year.count == 4, Int(year) != nil, (1...500).contains(limit) else { throw CatalogIssue.invalid }
        var ratings = [[String]:Int](), samples = [(SIMD3<Double>,Int)]()
        let db = try ratingStore()
        try db.execute("SELECT * FROM ratings ORDER BY asset,digest,revision") { row in
            let key = (0...2).map { Store.text(row,Int32($0)) ?? "" }
            let label = Int(sqlite3_column_int(row,6))
            ratings[key] = label
            samples.append((SIMD3(sqlite3_column_double(row,3),sqlite3_column_double(row,4),sqlite3_column_double(row,5)),label))
        }
        let weights = personalized ? Highlight.fit(samples) : nil
        if personalized && weights == nil { throw HighlightError.insufficientRatings }
        var candidates = [Highlight]()
        let clock = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions.insert(.withFractionalSeconds)
        let catalog = base.appendingPathComponent("catalog.sqlite")
        let selected = try months().filter { $0.hasPrefix(year + "-") }
        let files = selected.map { base.appendingPathComponent("cloud-index/\($0)/run.sqlite") }
        let snapshot = try LibraryReadSnapshot(files: [catalog] + files)
        try CatalogReader.readLibrary(catalog, snapshot: snapshot) { reader in
            for month in selected {
                var offset = 0
                while true {
                    try Task.checkCancellation()
                    let page = try page(in: snapshot, month: month, offset: offset, limit: 800)
                    if page.isEmpty { break }
                    let byID = Dictionary(grouping: page, by: \.id)
                    let slots = Array(repeating: "?", count: page.count).joined(separator: ",")
                    try reader.rows("""
                        SELECT s.asset_id,s.classification_json,s.source_modified_at,
                        (SELECT count(*) FROM people p WHERE p.asset_id=s.asset_id AND p.source='apple_photos')
                        FROM semantic_metadata s WHERE s.asset_id IN (\(slots))
                        """, parameters: page.map(\.id)) { row in
                        guard let id = Store.text(row,0), let photo = byID[id]?.first,
                              photo.revision == Store.text(row,2), let raw = Store.text(row,1),
                              let record = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String:Any],
                              ["photo","panorama"].contains(record["image_type"] as? String ?? ""),
                              let captured = clock.date(from: photo.date) ?? fractional.date(from: photo.date) ??
                                clock.date(from: photo.date + "T00:00:00Z") else { return }
                        let key = [id,photo.hash,photo.revision ?? ""]
                        let count = Int(sqlite3_column_int(row,3))
                        if let candidate = Highlight(photo,record,count,captured,weights,ratings[key]) { candidates.append(candidate) }
                    }
                    offset += page.count
                    if page.count < 800 { break }
                }
            }
        }
        try snapshot.validate()
        return Highlight.select(candidates, limit: limit, varied: varied)
    }
}

package enum HighlightError: Error { case insufficientRatings }

extension Highlight {
    private static let moment = #"\b(birthday|wedding|graduation|celebration|concert|sunset|wildlife|hiking|landmark)\b"#
    private static let event = #"\b(birthday|wedding|graduation|anniversary|reunion|recital|christmas|thanksgiving|concert)\b"#
    private static let families = [(#"\bsmil\w*\b"#,25), (#"\b(laugh\w*|giggling)\b"#,35),
        (#"\b(hug\w*|embrac\w*|cuddl\w*|holding hands|arms? around)\b"#,40),
        (#"\b(high.five|cheering|dancing together|playing together)\b"#,25)]

    init?(_ photo: Photo, _ record: [String:Any], _ people: Int, _ date: Date,
          _ weights: SIMD3<Double>?, _ rating: Int?) {
        let quality = record["quality"] as? [String:String] ?? [:]
        let strong = quality["blur"] == "strong" || quality["obstruction"] == "strong"
        if strong && weights == nil { return nil }
        let blur = ["none":0,"mild":12,"strong":45][quality["blur"] ?? ""] ?? 8
        let obstruction = ["none":0,"partial":12,"strong":35][quality["obstruction"] ?? ""] ?? 8
        let exposure = ["none":0,"bright":16,"dark":16,"mixed":10][quality["exposure_issue"] ?? ""] ?? 8
        let technical = 100 - blur - obstruction - exposure - ((record["needs_higher_resolution"] as? Bool == true) ? 8 : 0)
        let phrases = (record["search_phrases"] as? [String] ?? []).joined(separator: " ")
        func matches(_ pattern: String, _ text: String) -> Bool {
            text.range(of: pattern, options: [.regularExpression,.caseInsensitive]) != nil
        }
        var evidence = photo.caption
        for (field,key) in [("activities","label"),("relationships","relation")] {
            for entry in record[field] as? [[String:Any]] ?? [] where entry["certainty"] as? String == "clear" {
                evidence += " " + (entry[key] as? String ?? "")
            }
        }
        let warmth = Self.families.reduce(0) { $0 + (matches($1.0,evidence) ? $1.1 : 0) }
        let context = photo.caption + " " + phrases
        let occasion = matches(Self.event,context) ? 28 : (matches(Self.moment,context) ? 10 : 0)
        let significance = (photo.favorite ? 55 : 0) + 9 * min(people,2) + occasion
        let values = SIMD3<Double>(Double(max(0,technical)),Double(min(100,warmth)),Double(min(100,significance)))
        var notes = [String]()
        if strong { notes.append("Strong blur or obstruction flagged") }
        if blur + obstruction + exposure == 0 { notes.append("No technical issue flagged") }
        if photo.favorite { notes.append("Apple Photos favorite") }
        let moment = matches(Self.moment,phrases)
        if moment { notes.append("Distinctive scene or occasion") }
        if weights != nil && warmth > 0 { notes.append("Expression or interaction") }
        let pixels = Double(photo.width) * Double(photo.height)
        let bonus = min(4,log2(max(1,pixels / 1_000_000)))
        let baseline = Double(technical - 40 + (photo.favorite ? 24 : 0) + (moment ? 5 : 0)) + bonus
        self.init(photo: photo, score: weights.map { ($0 * values).sum() } ?? baseline, reasons: notes,
                  rating: rating, features: values,
                  scene: ((record["scene"] as? [String:Any])?["settings"] as? [String])?.first?.lowercased() ?? "",
                  timestamp: date.timeIntervalSince1970)
    }
}
