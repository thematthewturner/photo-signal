import Foundation
import PhotoSignalCore
import CryptoKit

func checkBatch(root: URL) async throws {
    try await checkSingleRequest(root: root.appendingPathComponent("single"))
    let month = "2000-01"
    let cache = root.appendingPathComponent("sandbox-cache/" + month)
    let image = cache.appendingPathComponent("images-768/unit.jpg")
    let run = root.appendingPathComponent("cloud-index/" + month)
    try FileManager.default.createDirectory(at: run, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: image.deletingLastPathComponent(), withIntermediateDirectories: true)
    let bytes = try fixtureJPEG()
    try bytes.write(to: image)
    let service = try OfflineService(response: fixtureResponse(syntheticClassification))
    let contract = try fixtureContract()
    func prepare(favorite: Bool, version: String = "revision") throws {
        let row: [String:Any] = ["asset_id":"PRIVATE-ID","sample_id":"unit","width":16,"height":8,
                                 "modified_at":version,"created_at":"2000-01-01","favorite":favorite,
                                 "files":["768":"images-768/unit.jpg"]]
        let manifest = try JSONSerialization.data(withJSONObject: row)
        try manifest.write(to: cache.appendingPathComponent("manifest.jsonl"))
        let hash = SHA256.hash(data: manifest).map { String(format:"%02x", $0) }.joined()
        let people: [String:Any] = ["status":"complete","manifest_sha256":hash,
                                    "associations":["PRIVATE-ID":["PRIVATE-LABEL"]]]
        try JSONSerialization.data(withJSONObject: people).write(to: run.appendingPathComponent("apple-people.json"))
    }
    func index(_ active: Bool) async throws -> BatchPhase {
        try await NativeIndex.run(base: root, month: month, contract: contract, transport: service, authorized: { active })
    }
    try prepare(favorite: false)
    let paused = try await index(false)
    let calls = await service.calls
    precondition(paused == .paused && calls == 0)
    let finished = try await index(true)
    precondition(finished == .complete)
    let library = Library(base: root)
    let rows = try library.page(month: month, query: "frame", favorites: false)
    precondition(rows.count == 1 && !rows[0].favorite)
    let highlights = try library.highlights(year: "2000", personalized: false)
    precondition(highlights.count == 1 && highlights[0].score == 60)
    try library.rate(highlights[0], keeper: 2)
    let rated = try library.highlights(year: "2000", personalized: false)
    precondition(rated[0].rating == 2)
    do {
        _ = try library.highlights(year: "2000", personalized: true)
        fatalError("Training with one rating should fail")
    } catch HighlightError.insufficientRatings {}
    try await checkPicks(library: library, rows: rows, month: month)
    let selection = try library.reviewedPhotos(month: month, ids: rows.map(\.id))
    let album = try AlbumReview(title: " Sample ", selected: selection, allowed: Set(rows))
    var writes = 0
    func record(_ title: String, _ ids: [String]) {
        precondition(title == "Sample" && ids == ["PRIVATE-ID"])
        writes += 1
    }
    let accessible = ["PRIVATE-ID":"revision"]
    try album.commit(confirmed: false, current: rows, accessible: accessible, create: record)
    for invalid in [[:], ["PRIVATE-ID":"old"], ["other":"revision"]] {
        do {
            try album.commit(confirmed: true, current: rows, accessible: invalid, create: record)
            fatalError("Stale or inaccessible reference accepted")
        } catch CatalogIssue.invalid {}
    }
    for (title, photos, allowed) in [(" ",rows,Set(rows)),("Test",rows + rows,Set(rows)),("Test",rows,Set<Photo>())] {
        do {
            _ = try AlbumReview(title: title, selected: photos, allowed: allowed)
            fatalError("Invalid album accepted")
        } catch CatalogIssue.invalid {}
    }
    do {
        try album.commit(confirmed: true, current: [], accessible: accessible, create: record)
        fatalError("Changed selection accepted")
    } catch CatalogIssue.invalid {}
    precondition(writes == 0)
    try album.commit(confirmed: true, current: rows, accessible: accessible, create: record)
    precondition(writes == 1)
    try library.saveCollection(title: " Example ", month: month, photos: rows, reasons: [rows[0].id:"strong lines"])
    let collections = try library.collections()
    let resolved = try library.resolve(collections[0])
    precondition(collections[0].reasons(for: resolved)[rows[0].id] == "strong lines")
    precondition(collections.count == 1 && collections[0].title == "Example" && resolved == rows)
    for invalid in [[],rows + rows] {
        do {
            try library.saveCollection(title: "Invalid", month: month, photos: invalid)
            fatalError("Invalid membership accepted")
        } catch CatalogIssue.invalid {}
    }
    try prepare(favorite: true)
    let repeated = try await index(true)
    let saved = try library.page(month: month, query: "PRIVATE-LABEL", favorites: true)
    let charged = await service.calls
    precondition(repeated == .complete && saved.count == 1 && charged == 1)
    let changed = IndexContract(prompt: contract.prompt + Data("2".utf8), schema: contract.schema)
    do {
        _ = try await NativeIndex.run(base: root, month: month, contract: changed, transport: service, authorized: { true })
        fatalError("Mismatched pipeline reused")
    } catch IndexIssue.incompatible {}
    // A regenerated preview can change even when the asset timestamp is stable.
    try (bytes + Data([0])).write(to: image)
    let drift = try await index(true)
    let driftCalls = await service.calls
    precondition(drift == .gaps && driftCalls == 1)
    try prepare(favorite: false, version: "changed")
    let edited = try await index(true)
    let editedCalls = await service.calls
    precondition(edited == .gaps && editedCalls == 1)
    try bytes.write(to: image)
    try prepare(favorite: false, version: "changed")
    let review = try await index(true)
    let visible = try library.page(month: month, query: "", favorites: false)
    let after = await service.calls
    precondition(review == .gaps && visible.isEmpty && after == 1)
    let outdated = try library.resolve(collections[0])
    let preserved = try library.collections()
    precondition(outdated.isEmpty && preserved == collections)
    try NativeIndex.retireEmptyMonth(base: root, month: month, contract: contract)
    let empty = try library.page(month: month, query: "", favorites: false)
    precondition(empty.isEmpty)
    try CatalogUpgrade.rehearse(in: root)
    let inspection = try CatalogInspection(copy: root)
    precondition(inspection.attempts == 1 && inspection.assets == 1 && inspection.held == 0)
}

private func checkSingleRequest(root: URL) async throws {
    let cache = root.appendingPathComponent("sandbox-cache/2000-01")
    try FileManager.default.createDirectory(at: cache.appendingPathComponent("images-768"), withIntermediateDirectories: true)
    var manifest = Data()
    for i in 1...2 {
        let file = "images-768/test\(i).jpg"
        var bytes = try fixtureJPEG()
        bytes.append(UInt8(i))
        try bytes.write(to: cache.appendingPathComponent(file))
        let row: [String:Any] = ["asset_id":"test\(i)", "sample_id":"test\(i)", "width":16,"height":8,
                                "modified_at":"revision","created_at":"2000-01-01","favorite":false,"files":["768":file]]
        manifest.append(try JSONSerialization.data(withJSONObject: row))
        manifest.append(10)
    }
    try manifest.write(to: cache.appendingPathComponent("manifest.jsonl"))
    let service = try OfflineService(response: fixtureResponse(syntheticClassification))
    let phase = try await NativeIndex.run(base: root, month: "2000-01", contract: fixtureContract(),
                                          transport: service, singleRequest: true, authorized: { true })
    let calls = await service.calls
    precondition(phase == .singleSaved && calls == 1)
    let progress = root.appendingPathComponent("cloud-index/2000-01/progress.json")
    for pass in 1...3 {
        if pass > 1 {
            _ = try await NativeIndex.run(base: root, month: "2000-01", contract: fixtureContract(),
                                          transport: service, singleRequest: true, authorized: { true })
        }
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: progress)) as? [String:Any]
        let counts = saved?["counts"] as? [String:Int]
        let total = min(pass, 2)
        let dispatched = await service.calls
        precondition(dispatched == total && saved?["batch_limit"] as? Int == 1)
        precondition(saved?["batch_new_requests"] as? Int == (pass == 3 ? 0 : 1))
        precondition(counts?["success"] == total && (counts?["waiting"] ?? 0) == 2 - total)
        let inspection = try CatalogInspection(copy: root)
        precondition(inspection.attempts == total && inspection.assets == 2 && inspection.held == 0)
    }
}
