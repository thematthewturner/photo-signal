import Foundation

package struct PhotoCollection: Codable, Sendable, Equatable {
    struct Member: Codable, Sendable, Equatable {
        let id: String
        let revision: String?
        let digest: String
        let reason: String?
    }
    let id: UUID
    package let title: String
    package let month: String
    let members: [Member]
    package func reasons(for photos: [Photo]) -> [String:String] {
        let visible = Set(photos.map(\.id))
        var reasons = [String:String]()
        for member in members where visible.contains(member.id) {
            reasons[member.id] = member.reason
        }
        return reasons
    }
    package var count: Int { members.count }

    func validate() throws {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              title.count <= 120, !members.isEmpty,
              members.allSatisfy({ !$0.id.isEmpty && !$0.digest.isEmpty }),
              Set(members.map(\.id)).count == count else { throw CatalogIssue.invalid }
    }
}

extension Library {
    private var folder: URL { base.appendingPathComponent("collections-v1", isDirectory: true) }

    package func saveCollection(title: String, month: String, photos: [Photo], reasons: [String:String] = [:]) throws {
        guard validMonth(month), photos.allSatisfy({ $0.month == month }) else { throw CatalogIssue.invalid }
        let item = PhotoCollection(id: UUID(), title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                   month: month, members: photos.map {
            .init(id: $0.id, revision: $0.revision, digest: $0.hash, reason: reasons[$0.id])
        })
        try item.validate()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        guard try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
            throw CatalogIssue.unsafePath
        }
        try JSONEncoder().encode(item).write(to: folder.appendingPathComponent(item.id.uuidString + ".json"),
                                             options: .atomic)
    }

    package func collections() throws -> [PhotoCollection] {
        try (localGroups() + importedGroups()).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private func localGroups() throws -> [PhotoCollection] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        guard try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
            throw CatalogIssue.unsafePath
        }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.map { url in
                let info = try url.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink == false else { throw CatalogIssue.unsafePath }
                let item = try JSONDecoder().decode(PhotoCollection.self, from: Data(contentsOf: url))
                try item.validate()
                guard validMonth(item.month), item.id.uuidString == url.deletingPathExtension().lastPathComponent
                else { throw CatalogIssue.invalid }
                return item
            }
    }

    package func resolve(_ collection: PhotoCollection) throws -> [Photo] {
        var matches = [String:Photo]()
        for start in stride(from: 0, to: collection.count, by: 200) {
            let ids = collection.members.dropFirst(start).prefix(200).map(\.id)
            for photo in try page(month: collection.month, query: "", favorites: false, ids: ids) {
                guard matches.updateValue(photo, forKey: photo.id) == nil else { throw CatalogIssue.invalid }
            }
        }
        return collection.members.compactMap { member in
            guard member.digest != "unresolved", let photo = matches[member.id], photo.revision == member.revision,
                  photo.hash == member.digest else { return nil }
            return photo
        }
    }
}
