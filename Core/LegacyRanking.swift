import Foundation
import CryptoKit

private struct RankingPage: Decodable {
    struct Item: Decodable {
        let id, year: String
        let scores: [Double]
    }
    let photos: [Item]
    let pairs: [[String]]
    let version: String
}

private struct RankingExport: Decodable {
    struct Ratings: Decodable {
        struct Label: Decodable {
            let keeper: String?
            let must: Bool?
        }
        let photos: [String:Label]
        let pairs: [String:String]
    }
    let version: String
    let ratings: Ratings
}

package struct RankingImport: Sendable {
    package let review: TrainingReview
    package let report: String
    package let pairings: [String]
    package let skippedPairs: Int
}

extension Library {
    /// Decode only the JSON payload. Never render or execute the selected page.
    package func reviewRanking(ratings: Data, page html: Data) throws -> RankingImport {
        let marker = Data(#"<script id="data" type="application/json">"#.utf8)
        guard html.count <= 128 * 1024 * 1024, ratings.count <= 16 * 1024 * 1024,
              let start = html.range(of: marker)?.upperBound,
              html.range(of: marker, in: start..<html.endIndex) == nil,
              let end = html.range(of: Data("</script>".utf8), in: start..<html.endIndex)?.lowerBound
        else { throw CatalogIssue.invalid }
        let page = try JSONDecoder().decode(RankingPage.self, from: html.subdata(in: start..<end))
        let file = try JSONDecoder().decode(RankingExport.self, from: ratings)
        let ids = page.photos.map(\.id)
        let names = ["Current Top 25 score","Technical","Warmth proxy","Significance proxy","Yearbook blend"]
        guard !ids.isEmpty, ids.count <= 500, Set(ids).count == ids.count,
              ids.allSatisfy({ !$0.isEmpty && $0 != "tie" && $0.utf8.allSatisfy { (32...126).contains($0) } }),
              page.photos.allSatisfy({ $0.scores.count == names.count && $0.year.count == 4 && Int($0.year) != nil }),
              page.pairs.count <= 30, file.version == page.version,
              Set(file.ratings.photos.keys).isSubset(of: Set(ids)),
              Set(file.ratings.pairs.keys).isSubset(of: Set(page.pairs.indices.map(String.init)))
        else { throw CatalogIssue.invalid }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let quoted = try ids.map { String(decoding: try encoder.encode($0), as: UTF8.self) }
        let encoded = "[" + quoted.joined(separator: ", ") + "]"
        let digest = SHA256.hash(data: Data(encoded.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        guard digest == file.version else { throw CatalogIssue.invalid }

        let index = Dictionary(uniqueKeysWithValues: page.photos.map { ($0.id,$0) })
        var examples = [[String:Any]](), votes = [[String:Any]](), descriptions = [String]()
        var seen = Set<[String]>(), skipped = 0
        var wins = Array(repeating: 0, count: names.count), decided = 0
        for id in ids {
            let label = file.ratings.photos[id]
            let keeper = label?.must == true ? "Yes" : label?.keeper
            examples.append(["id":id, "labels":keeper.map { ["keeper":$0] } ?? [:]])
        }
        let indexed = Set(try months())
        for (position, pair) in page.pairs.enumerated() {
            try Task.checkCancellation()
            guard pair.count == 2, pair[0] != pair[1], seen.insert(pair.sorted()).inserted,
                  let left = index[pair[0]], let right = index[pair[1]] else { throw CatalogIssue.invalid }
            guard let vote = file.ratings.pairs[String(position)] else { continue }
            guard vote == "tie" || pair.contains(vote) else { throw CatalogIssue.invalid }
            if vote != "tie" {
                decided += 1
                for m in names.indices where left.scores[m] != right.scores[m] {
                    if vote == (left.scores[m] > right.scores[m] ? left.id : right.id) { wins[m] += 1 }
                }
            }
            var matches = [Photo]()
            for id in pair.sorted() {
                var month: String?
                try CatalogReader.readDisplay(base.appendingPathComponent("catalog.sqlite")) { reader in
                    try reader.rows("SELECT created_at FROM assets WHERE asset_id=? AND active=1", parameters: [id]) {
                        month = Store.text($0,0).map { String($0.prefix(7)) }
                    }
                }
                guard let month, indexed.contains(month), month.hasPrefix(index[id]!.year) else { break }
                let rows = try self.page(month: month, query: "", favorites: false, ids: [id])
                guard rows.count == 1, let photo = rows.first, photo.id == id, photo.revision?.isEmpty == false else { break }
                matches.append(photo)
            }
            guard matches.count == 2, matches[0].hash != matches[1].hash else { skipped += 1; continue }
            let frames = matches.map { ["id":$0.id,"digest":$0.hash,"revision":$0.revision!] }
            let choice = vote == "tie" ? 0 : (vote == matches[0].id ? -1 : 1)
            votes.append(["first":frames[0], "second":frames[1], "choice":choice])
            let titles = matches.map { photo in
                String(photo.date.prefix(10)) + " " + String(photo.caption.prefix(65)) + (vote == photo.id ? " ✓" : "")
            }
            descriptions.append("Pair \(position+1)" + (vote == "tie" ? " · Tie" : "") + "\n" + titles.joined(separator: "\n"))
        }
        let payload = try JSONSerialization.data(withJSONObject: ["methods":names, "examples":examples, "frameVotes":votes])
        let review = try reviewTraining(payload)
        var lines = [String]()
        let years = Set(page.photos.map(\.year)).sorted()
        for m in names.indices {
            var keepers = 0, total = 0
            for year in years {
                let top = page.photos.filter { $0.year == year }.sorted { $0.scores[m] > $1.scores[m] }.prefix(10)
                for item in top {
                    let label = file.ratings.photos[item.id]
                    if label?.keeper == "Yes" || label?.must == true { keepers += 1 }
                    total += 1
                }
            }
            lines.append("\(names[m]) · \(keepers)/\(total) keepers · \(wins[m])/\(decided) preferences matched")
        }
        return RankingImport(review: review, report: lines.joined(separator: "\n"),
                             pairings: descriptions, skippedPairs: skipped)
    }
}
