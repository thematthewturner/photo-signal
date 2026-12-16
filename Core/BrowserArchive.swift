import Foundation

/// Opaque storage values stay intact, including drafts, recipes and unknown fields.
package struct BrowserArchive: Sendable {
    package let data: Data
    let values: [String:String]

    package init(_ input: Data) throws {
        guard input.count <= 16 * 1024 * 1024 else { throw CatalogIssue.invalid }
        let keys = try JSONDecoder().decode([String:String].self, from: input)
        let pattern = #"^photosignal-(october-viewer-v1|viewer-[0-9]{4}-(0[1-9]|1[0-2])-v2(-draft)?|top25-[0-9]{4}-v1|human-grades-v2|review-[a-zA-Z0-9_.-]{1,100})$"#
        guard !keys.isEmpty, keys.keys.allSatisfy({ key in
            key.range(of: pattern, options: .regularExpression) == key.startIndex..<key.endIndex
        }) else { throw CatalogIssue.invalid }
        values = keys
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        data = try encoder.encode(keys)
    }
}

package struct BrowserReview: Sendable {
    let archive: BrowserArchive
    let groups: [PhotoCollection]
    package let unavailable: Int
    package let archivedOnly: Int
    package var count: Int { groups.count }
    package var references: Int { groups.reduce(0) { $0 + $1.count } }
}

private struct BrowserGeneration: Codable {
    let storage: [String:String]
    let groups: [PhotoCollection]
}

extension Library {
    private var browserFolder: URL { base.appendingPathComponent("browser-imports-v1") }

    package func reviewBrowser(_ archive: BrowserArchive) throws -> BrowserReview {
        var groups = [PhotoCollection]()
        var unavailable = 0, archived = 0
        for key in archive.values.keys.sorted() {
            let month: String
            if key == "photosignal-october-viewer-v1" { month = "2026-10" }
            else if key.hasPrefix("photosignal-viewer-") && key.hasSuffix("-v2") {
                month = String(key.dropFirst("photosignal-viewer-".count).prefix(7))
            } else { archived += 1; continue }
            guard let raw = archive.values[key], let state = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String:Any]
            else { throw CatalogIssue.invalid }
            guard state["collections"] == nil || state["collections"] is [[String:Any]],
                  state["selected"] == nil || state["selected"] is [String] else { throw CatalogIssue.invalid }
            var items = state["collections"] as? [[String:Any]] ?? []
            if let selected = state["selected"] as? [String], !selected.isEmpty {
                items.append(["name":"Selection · " + month, "ids":selected])
            }
            for (index,item) in items.enumerated() {
                guard let title = item["name"] as? String, let ids = item["ids"] as? [String],
                      Set(ids).count == ids.count, ids.allSatisfy({ !$0.isEmpty && !$0.utf8.contains(0) })
                else { throw CatalogIssue.invalid }
                if ids.isEmpty { archived += 1; continue }
                let recipe = item["recipe"] as? [String:Any]
                let reasons = recipe?["reasons"] as? [String:[String]] ?? [:]
                var found = [String:Photo]()
                if try months().contains(month) {
                    for start in stride(from: 0, to: ids.count, by: 200) {
                        try Task.checkCancellation()
                        let batch = Array(ids.dropFirst(start).prefix(200))
                        for photo in try page(month: month, query: "", favorites: false, ids: batch) {
                            guard found.updateValue(photo, forKey: photo.id) == nil else { throw CatalogIssue.invalid }
                        }
                    }
                }
                let members = ids.map { id -> PhotoCollection.Member in
                    let photo = found[id]
                    if photo == nil { unavailable += 1 }
                    return .init(id: id, revision: photo?.revision, digest: photo?.hash ?? "unresolved",
                                 reason: reasons[id]?.joined(separator: " · "))
                }
                let encoded = try JSONSerialization.data(withJSONObject: [key,index,item], options: [.sortedKeys])
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                let hex = sha256(encoded + (try encoder.encode(members)))
                let uuid = [8,4,4,4,12].reduce(into: [String]()) { parts, length in
                    let offset = parts.reduce(0) { $0 + $1.count }
                    parts.append(String(hex.dropFirst(offset).prefix(length)))
                }.joined(separator: "-")
                guard let id = UUID(uuidString: uuid) else { throw CatalogIssue.invalid }
                let group = PhotoCollection(id: id, title: title, month: month, members: members)
                try group.validate()
                groups.append(group)
            }
        }
        return BrowserReview(archive: archive, groups: groups, unavailable: unavailable, archivedOnly: archived)
    }

    package func importBrowser(_ preview: BrowserReview) throws -> Bool {
        let fm = FileManager.default
        try fm.createDirectory(at: browserFolder, withIntermediateDirectories: true, attributes: [.posixPermissions:0o700])
        guard try browserFolder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
            throw CatalogIssue.unsafePath
        }
        let file = browserFolder.appendingPathComponent(sha256(preview.archive.data) + ".json")
        if fm.fileExists(atPath: file.path) {
            guard try generation(file).storage == preview.archive.values else { throw CatalogIssue.invalid }
            return false
        }
        guard try reviewBrowser(preview.archive).groups == preview.groups else { throw CatalogIssue.invalid }
        let value = BrowserGeneration(storage: preview.archive.values, groups: preview.groups)
        let temporary = browserFolder.appendingPathComponent(UUID().uuidString + ".pending")
        defer { try? fm.removeItem(at: temporary) }
        try JSONEncoder().encode(value).write(to: temporary, options: .withoutOverwriting)
        try fm.moveItem(at: temporary, to: file)
        return true
    }

    private func generation(_ file: URL) throws -> BrowserGeneration {
        let info = try file.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink == false else { throw CatalogIssue.unsafePath }
        let value = try JSONDecoder().decode(BrowserGeneration.self, from: Data(contentsOf: file))
        let archive = try BrowserArchive(JSONEncoder().encode(value.storage))
        guard sha256(archive.data) + ".json" == file.lastPathComponent else { throw CatalogIssue.invalid }
        return value
    }

    func importedGroups() throws -> [PhotoCollection] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: browserFolder.path) else { return [] }
        guard try browserFolder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
            throw CatalogIssue.unsafePath
        }
        var groups = [UUID:PhotoCollection]()
        for file in try fm.contentsOfDirectory(at: browserFolder, includingPropertiesForKeys: nil) where file.pathExtension == "json" {
            for group in try generation(file).groups {
                try group.validate()
                guard validMonth(group.month) else { throw CatalogIssue.invalid }
                if let previous = groups[group.id], previous != group { throw CatalogIssue.invalid }
                groups[group.id] = group
            }
        }
        return Array(groups.values)
    }
}
