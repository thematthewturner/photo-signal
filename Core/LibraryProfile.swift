import Foundation
import SQLite3

package struct LibraryProfile: Sendable {
    package private(set) var total = 0
    package private(set) var favorites = 0
    package private(set) var classified = 0
    package private(set) var kinds = [String:Int]()
    package private(set) var scenes = [String:Int]()
    package private(set) var years = [String:Int]()

    package init(base: URL) throws {
        try CatalogReader.readDisplay(base.appendingPathComponent("catalog.sqlite")) { reader in
            try reader.rows("""
                SELECT substr(a.created_at,1,4),a.favorite,
                    CASE WHEN json_valid(s.classification_json) THEN json_extract(s.classification_json,'$.image_type') END,
                    CASE WHEN json_valid(s.classification_json) THEN json_extract(s.classification_json,'$.scene.indoor_outdoor') END
                FROM assets a LEFT JOIN semantic_metadata s ON a.asset_id=s.asset_id
                    AND s.source_modified_at IS a.modified_at
                WHERE a.active=1 AND a.media_type=1
                """) { row in
                try Task.checkCancellation()
                total += 1
                if sqlite3_column_int(row,1) == 1 { favorites += 1 }
                let year = Store.text(row,0) ?? ""
                years[year.count == 4 && year.allSatisfy(\.isNumber) ? year : "Undated", default: 0] += 1
                guard let kind = Store.text(row,2), let type = LibraryFilters.Kind(rawValue: kind),
                      type != .any else { return }
                classified += 1
                kinds[kind.capitalized, default: 0] += 1
                let scene = Store.text(row,3) ?? ""
                let key = ["indoor","outdoor","mixed","unclear"].contains(scene) ? scene.capitalized : "Unknown"
                scenes[key, default: 0] += 1
            }
        }
    }
}
