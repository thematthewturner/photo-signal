import Foundation

package struct AlbumReview: Sendable {
    package let title: String
    package let photos: [Photo]

    package init(title: String, selected: [Photo], allowed: Set<Photo>) throws {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 100, !selected.isEmpty,
              Set(selected.map(\.id)).count == selected.count,
              selected.allSatisfy({ allowed.contains($0) && !$0.id.isEmpty && $0.revision?.isEmpty == false })
        else { throw CatalogIssue.invalid }
        self.title = clean
        self.photos = selected
    }

    package func commit(confirmed: Bool, current: [Photo], accessible: [String:String],
                        create: (String,[String]) throws -> Void) throws {
        guard confirmed else { return }
        guard current == photos, accessible.count == photos.count,
              photos.allSatisfy({ accessible[$0.id] == $0.revision }) else { throw CatalogIssue.invalid }
        try create(title, photos.map(\.id))
    }
}

extension Library {
    package func reviewedPhotos(month: String, ids: [String]) throws -> [Photo] {
        guard !ids.isEmpty, Set(ids).count == ids.count else { throw CatalogIssue.invalid }
        var found = [String:Photo]()
        for start in stride(from: 0, to: ids.count, by: 200) {
            let batch = Array(ids.dropFirst(start).prefix(200))
            for row in try page(month: month, query: "", favorites: false, ids: batch) {
                guard found.updateValue(row, forKey: row.id) == nil else { throw CatalogIssue.invalid }
            }
        }
        guard found.count == ids.count else { throw CatalogIssue.invalid }
        return ids.compactMap { found[$0] }
    }
}
